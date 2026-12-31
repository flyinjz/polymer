// TCP on this computer alone (127.0.0.1): the in-process network, then the backend's own.
import PolymerPlatform
import Synchronization

/// Runs `work` off the main actor and waits for it.
private func waited<T: Sendable>(_ seconds: Double = 20, _ work: @escaping @Sendable () async throws -> T) throws -> T {
    let out = Mutex<Result<T, any Error>?>(nil)
    let task = Task.detached {
        let r: Result<T, any Error>
        do { r = .success(try await work()) } catch { r = .failure(error) }
        out.withLock { $0 = r }
    }
    let clock = ContinuousClock(), start = clock.now
    while clock.now - start < .seconds(seconds) {
        if let r = out.withLock({ $0 }) { return try r.get() }
    }
    task.cancel()
    throw SocketError("no answer in \(seconds) s")
}

@MainActor let socketChecks: [Check] = [
    Check("net.sockets") { c in
        for (name, net) in [("in process", HeadlessSockets() as any Sockets), ("backend", Platform.sockets)] {
            let failures: [String] = try waited {
                var bad: [String] = []
                let listener = try await net.listen(port: 0, loopbackOnly: true)
                if listener.port == 0 { bad.append("a free port is named") }
                // The server sends back everything it reads.
                let server = Task {
                    let s = try await listener.accept()
                    while true {
                        let bytes = try await s.receive(atMost: 64 << 10)
                        if bytes.isEmpty { break }
                        try await s.send(bytes)
                    }
                    s.close()
                }
                let client = try await net.connect(host: "127.0.0.1", port: listener.port, timeout: 5)
                if client.remoteHost != "127.0.0.1" { bad.append("the other side is \(client.remoteHost ?? "unknown")") }
                // Three megabytes, sent while the echo is read, arrive whole and in order.
                let sent = (0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 9) }
                let sender = Task {
                    var i = 0
                    while i < sent.count { let n = min(100_000, sent.count - i); try await client.send(Array(sent[i..<i + n])); i += n }
                }
                var got: [UInt8] = []
                while got.count < sent.count {
                    let bytes = try await client.receive(atMost: 70_000)
                    if bytes.isEmpty || bytes.count > 70_000 { bad.append("a read of \(bytes.count) bytes"); break }
                    got += bytes
                }
                try await sender.value
                if got != sent { bad.append("the echo differs") }
                // Closing ends a read that waits; so does cancelling its task.
                let reading = Task { try await client.receive(atMost: 10) }
                try await Task.sleep(for: .milliseconds(20))
                client.close()
                if let r = try? await reading.value, !r.isEmpty { bad.append("a closed socket still reads") }
                _ = try? await server.value
                let second = Task { try await listener.accept() }
                let other = try await net.connect(host: "127.0.0.1", port: listener.port, timeout: 5), peer = try await second.value
                if peer.remoteHost != "127.0.0.1" { bad.append("whoever dialed is \(peer.remoteHost ?? "unknown")") }
                let cancelled = Task { try await other.receive(atMost: 10) }
                try await Task.sleep(for: .milliseconds(20))
                cancelled.cancel()
                if let r = try? await cancelled.value, !r.isEmpty { bad.append("a cancelled read still reads") }
                peer.close()
                // Closing the listener ends its accept and frees the port.
                let port = listener.port, accepting = Task { try await listener.accept() }
                try await Task.sleep(for: .milliseconds(20))
                listener.close()
                if (try? await accepting.value) != nil { bad.append("a closed listener accepts") }
                try await Task.sleep(for: .milliseconds(50))
                if (try? await net.connect(host: "127.0.0.1", port: port, timeout: 2)) != nil { bad.append("a closed port answers") }
                return bad
            }
            c.expect(failures.isEmpty, "\(name): " + failures.joined(separator: "; "))
        }
    },
]
