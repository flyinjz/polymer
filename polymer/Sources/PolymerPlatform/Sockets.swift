// TCP connections and secrets. An app reads and writes with async calls, so a protocol is written as plain
// loops; closing a socket, or cancelling the task that waits on it, ends the call with an error.
// Headless runs get `HeadlessSockets`, a network inside the process: nothing leaves it.
import Synchronization

public struct SocketError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public static let closed = SocketError("The connection was closed.")
    public static let timedOut = SocketError("The connection timed out.")
}

/// One TCP connection. One task reads at a time; any may send, and each `send` arrives whole and in order.
public protocol Socket: AnyObject, Sendable {
    /// Returns once the bytes are handed to the network, so a sender never runs far ahead of it.
    func send(_ bytes: [UInt8]) async throws(SocketError)
    /// The next bytes, at least one; empty when the other side has finished.
    func receive(atMost count: Int) async throws(SocketError) -> [UInt8]
    func close()
    /// The other side's address in numbers ("192.0.2.1"); nil when the backend can't tell.
    var remoteHost: String? { get }
}

extension Socket { public var remoteHost: String? { nil } }

public protocol SocketListener: AnyObject, Sendable {
    /// The port it got (the one asked for, or any free one for 0).
    var port: UInt16 { get }
    func accept() async throws(SocketError) -> any Socket
    func close()
}

public protocol Sockets: Sendable {
    func connect(host: String, port: UInt16, timeout: Double) async throws(SocketError) -> any Socket
    /// `loopbackOnly`: only this computer can reach it (checks).
    func listen(port: UInt16, loopbackOnly: Bool) async throws(SocketError) -> any SocketListener
}

/// Passwords, kept by the OS (the Keychain). Calls may wait for the user: never make them on the main actor.
public protocol SecretStore: Sendable {
    func secret(_ name: String) -> String?
    /// Saves, or removes for nil. False when the OS refused.
    @discardableResult func setSecret(_ name: String, _ value: String?) -> Bool
}

public final class HeadlessSecrets: SecretStore {
    private let values = Mutex<[String: String]>([:])
    public init() {}
    public func secret(_ name: String) -> String? { values.withLock { $0[name] } }
    public func setSecret(_ name: String, _ value: String?) -> Bool { values.withLock { $0[name] = value }; return true }
}

// MARK: - A queue one task waits on

/// Values handed from one task to another, in order. Ending it wakes whoever waits.
public final class AsyncInbox<Value: Sendable>: Sendable {
    private struct State {
        var values: [Value] = []
        var waiters: [(id: Int, continuation: CheckedContinuation<Value?, Never>)] = []
        var ended = false
        var next = 0
    }
    private let state = Mutex(State())
    public init() {}

    /// False once it has ended.
    @discardableResult public func put(_ value: Value) -> Bool {
        let (taken, waiter): (Bool, CheckedContinuation<Value?, Never>?) = state.withLock { s in
            if s.ended { return (false, nil) }
            if s.waiters.isEmpty { s.values.append(value); return (true, nil) }
            return (true, s.waiters.removeFirst().continuation)
        }
        waiter?.resume(returning: value)
        return taken
    }

    /// The next value; nil at the end, or when the waiting task is cancelled.
    public func take() async -> Value? {
        let id = state.withLock { s in s.next += 1; return s.next }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Value?, Never>) in
                let now: Value?? = state.withLock { s in
                    if !s.values.isEmpty { return .some(s.values.removeFirst()) }
                    if s.ended || Task.isCancelled { return .some(nil) }
                    s.waiters.append((id, c))
                    return nil
                }
                if let now { c.resume(returning: now) }
            }
        } onCancel: {
            let waiter = state.withLock { s in
                s.waiters.firstIndex { $0.id == id }.map { s.waiters.remove(at: $0).continuation }
            }
            waiter?.resume(returning: nil)
        }
    }

    public func end() {
        let waiting = state.withLock { s in
            s.ended = true
            defer { s.waiters = [] }
            return s.waiters
        }
        for w in waiting { w.continuation.resume(returning: nil) }
    }

    /// How many wait to be taken.
    public var count: Int { state.withLock { $0.values.count } }

    /// What was put and never taken.
    public func drain() -> [Value] { state.withLock { s in defer { s.values = [] }; return s.values } }
}

// MARK: - In process

/// A network inside the process: a listener on a port answers a connection to that port, whatever the host.
public final class HeadlessSockets: Sockets {
    private let listeners = Mutex<[UInt16: Listener]>([:])
    public init() {}

    public func connect(host: String, port: UInt16, timeout: Double) async throws(SocketError) -> any Socket {
        guard let l = listeners.withLock({ $0[port] }) else { throw SocketError("Nothing answers at \(host):\(port).") }
        let a = AsyncInbox<[UInt8]>(), b = AsyncInbox<[UInt8]>()
        guard l.pending.put(Pipe(reads: a, writes: b)) else { throw SocketError("Nothing answers at \(host):\(port).") }
        return Pipe(reads: b, writes: a)
    }

    public func listen(port: UInt16, loopbackOnly: Bool) async throws(SocketError) -> any SocketListener {
        let made: Listener? = listeners.withLock { all in
            var p = port
            if p == 0 { p = 40_000; while all[p] != nil { p += 1 } }
            guard all[p] == nil else { return nil }
            let taken = p
            let l = Listener(port: p) { [weak self] in self?.listeners.withLock { $0[taken] = nil } }
            all[p] = l
            return l
        }
        guard let made else { throw SocketError("Port \(port) is in use.") }
        return made
    }

    final class Listener: SocketListener {
        let port: UInt16
        let pending = AsyncInbox<Pipe>()
        private let onClose: @Sendable () -> Void
        init(port: UInt16, onClose: @escaping @Sendable () -> Void) { self.port = port; self.onClose = onClose }
        func accept() async throws(SocketError) -> any Socket {
            guard let s = await pending.take() else { throw .closed }
            return s
        }
        func close() {
            pending.end()
            for p in pending.drain() { p.close() }
            onClose()
        }
    }

    final class Pipe: Socket {
        private let reads: AsyncInbox<[UInt8]>, writes: AsyncInbox<[UInt8]>
        private let rest = Mutex<[UInt8]>([])
        private let closed = Atomic<Bool>(false)
        var remoteHost: String? { "127.0.0.1" }
        init(reads: AsyncInbox<[UInt8]>, writes: AsyncInbox<[UInt8]>) { self.reads = reads; self.writes = writes }

        func send(_ bytes: [UInt8]) async throws(SocketError) {
            guard !closed.load(ordering: .acquiring), bytes.isEmpty || writes.put(bytes) else { throw .closed }
        }

        func receive(atMost count: Int) async throws(SocketError) -> [UInt8] {
            var have = rest.withLock { r in defer { r = [] }; return r }
            if have.isEmpty { have = await reads.take() ?? [] }
            if closed.load(ordering: .acquiring) { throw .closed }
            guard have.count > count else { return have }
            let left = Array(have[count...])
            rest.withLock { $0 = left }
            return Array(have[..<count])
        }

        func close() {
            closed.store(true, ordering: .releasing)
            reads.end()
            writes.end()
        }
    }
}
