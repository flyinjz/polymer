// macOS TCP (Network.framework) and the Keychain.
#if os(macOS)
import Foundation
import Network
import PolymerPlatform
import Security
import Synchronization

public final class MacSockets: Sockets {
    /// Connections finish their callbacks here; the work is done by whoever awaits.
    static let queue = DispatchQueue(label: "polymer.sockets", attributes: .concurrent)
    public init() {}

    public func connect(host: String, port: UInt16, timeout: Double) async throws(SocketError) -> any Socket {
        guard let p = NWEndpoint.Port(rawValue: port), port > 0 else { throw SocketError("Port \(port) can't be connected to.") }
        let options = NWProtocolTCP.Options()
        options.connectionTimeout = max(1, Int(timeout.rounded(.up)))
        options.enableKeepalive = true
        options.keepaliveIdle = 60
        options.noDelay = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: p, using: NWParameters(tls: nil, tcp: options))
        return try await MacSocket.open(connection, timeout: timeout)
    }

    public func listen(port: UInt16, loopbackOnly: Bool) async throws(SocketError) -> any SocketListener {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let p = NWEndpoint.Port(rawValue: port) ?? .any
        let made: NWListener?
        if loopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: p)
            made = try? NWListener(using: parameters)
        } else {
            made = try? NWListener(using: parameters, on: p)
        }
        guard let made else { throw SocketError("Port \(port) can't be opened.") }
        return try await MacSocketListener.open(made)
    }
}

/// Resumes a continuation the first time only.
private final class Once<T: Sendable>: Sendable {
    private let waiting: Mutex<CheckedContinuation<Result<T, SocketError>, Never>?>
    init(_ c: CheckedContinuation<Result<T, SocketError>, Never>) { waiting = Mutex(c) }
    func callAsFunction(_ result: Result<T, SocketError>) {
        let c = waiting.withLock { w in defer { w = nil }; return w }
        c?.resume(returning: result)
    }
}

private func plain(_ error: NWError) -> SocketError {
    switch error {
    case .posix(.ECONNREFUSED): SocketError("The connection was refused.")
    case .posix(.ETIMEDOUT): .timedOut
    case .posix(.ENETDOWN), .posix(.ENETUNREACH): SocketError("There is no network connection.")
    case .posix(.EHOSTUNREACH), .posix(.EHOSTDOWN): SocketError("The other computer can't be reached.")
    case .posix(.ECONNRESET), .posix(.EPIPE), .posix(.ENOTCONN), .posix(.ECANCELED): .closed
    case .dns: SocketError("The server's address was not found.")
    default: SocketError(error.localizedDescription)
    }
}

final class MacSocket: Socket {
    private let connection: NWConnection
    let remoteHost: String?
    private init(_ connection: NWConnection) {
        self.connection = connection
        guard case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint ?? connection.endpoint as NWEndpoint? else { remoteHost = nil; return }
        remoteHost = switch host {
        case .ipv4(let a): Self.numbers(a)
        case .ipv6(let a): a.asIPv4.map(Self.numbers) ?? "\(a)"
        default: nil
        }
    }
    private static func numbers(_ a: IPv4Address) -> String { a.rawValue.map { String($0) }.joined(separator: ".") }

    static func open(_ connection: NWConnection, timeout: Double) async throws(SocketError) -> MacSocket {
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Result<Void, SocketError>, Never>) in
                let once = Once(c)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: once(.success(()))
                    // Waiting means "not now": a peer that can't be reached is given up on, not waited for.
                    case .waiting(let e), .failed(let e): once(.failure(plain(e))); connection.cancel()
                    case .cancelled: once(.failure(.closed))
                    default: break
                    }
                }
                connection.start(queue: MacSockets.queue)
                MacSockets.queue.asyncAfter(deadline: .now() + timeout) {
                    if connection.state != .ready { once(.failure(.timedOut)); connection.cancel() }
                }
            }
        } onCancel: { connection.cancel() }
        try result.get()
        connection.stateUpdateHandler = nil
        return MacSocket(connection)
    }

    func send(_ bytes: [UInt8]) async throws(SocketError) {
        guard !bytes.isEmpty else { return }
        let connection = connection
        let result = await withCheckedContinuation { (c: CheckedContinuation<Result<Void, SocketError>, Never>) in
            connection.send(content: Data(bytes), completion: .contentProcessed { e in
                c.resume(returning: e.map { .failure(plain($0)) } ?? .success(()))
            })
        }
        try result.get()
    }

    func receive(atMost count: Int) async throws(SocketError) -> [UInt8] {
        let connection = connection
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Result<[UInt8], SocketError>, Never>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: count) { data, _, _, error in
                    if let data, !data.isEmpty { c.resume(returning: .success(Array(data))) }
                    else if let error { c.resume(returning: .failure(plain(error))) }
                    else { c.resume(returning: .success([])) }
                }
            }
        } onCancel: { connection.cancel() }
        return try result.get()
    }

    func close() { connection.cancel() }
    deinit { connection.cancel() }
}

final class MacSocketListener: SocketListener {
    let port: UInt16
    private let listener: NWListener
    private let pending: AsyncInbox<NWConnection>

    private init(_ listener: NWListener, port: UInt16, pending: AsyncInbox<NWConnection>) {
        self.listener = listener; self.port = port; self.pending = pending
    }

    static func open(_ listener: NWListener) async throws(SocketError) -> MacSocketListener {
        let pending = AsyncInbox<NWConnection>()
        listener.newConnectionHandler = { c in if !pending.put(c) { c.cancel() } }
        let result = await withCheckedContinuation { (c: CheckedContinuation<Result<UInt16, SocketError>, Never>) in
            let once = Once(c)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once(.success(listener.port?.rawValue ?? 0))
                case .waiting(let e), .failed(let e):
                    once(.failure(e == .posix(.EADDRINUSE) ? SocketError("The port is in use.") : plain(e)))
                    listener.cancel()
                case .cancelled: once(.failure(.closed)); pending.end()
                default: break
                }
            }
            listener.start(queue: MacSockets.queue)
        }
        return MacSocketListener(listener, port: try result.get(), pending: pending)
    }

    func accept() async throws(SocketError) -> any Socket {
        while let c = await pending.take() {
            // One that is gone before it is ready is passed over.
            if let s = try? await MacSocket.open(c, timeout: 10) { return s }
        }
        throw .closed
    }

    func close() {
        listener.cancel()
        pending.end()
        for c in pending.drain() { c.cancel() }
    }
    deinit { listener.cancel() }
}

/// Generic passwords in the login Keychain, under the app's name.
public final class MacSecrets: SecretStore {
    private let service: String
    public init(service: String = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName) { self.service = service }

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    public func secret(_ name: String) -> String? {
        var q = query(name)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setSecret(_ name: String, _ value: String?) -> Bool {
        guard let value else {
            let s = SecItemDelete(query(name) as CFDictionary)
            return s == errSecSuccess || s == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let changed = SecItemUpdate(query(name) as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard changed == errSecItemNotFound else { return changed == errSecSuccess }
        var q = query(name)
        q[kSecValueData] = data
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
#endif
