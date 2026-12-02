// Watching a folder tree for changes: FSEvents on macOS, ReadDirectoryChangesW
// on Windows, inotify on Linux. Backends feed raw changes into a shared
// `FileChangeBatcher`, which coalesces them per path and delivers one sorted
// batch per latency window on the main actor. `HeadlessFileWatcher` is the
// deterministic fake: checks inject changes and get the batch at once.
import PolymerBase
import Synchronization

/// One change below a watched folder.
public struct FileChange: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        case created
        /// Contents or metadata changed (also: replaced by a rename).
        case modified
        case removed
        /// The OS dropped events (buffer overflow, volume remounted): look at
        /// everything below `path` again.
        case rescan
    }
    /// Full path ('/' separators).
    public var path: String
    public var kind: Kind
    public init(_ path: String, _ kind: Kind) { self.path = path; self.kind = kind }
}

/// Merges changes per path between deliveries: created+modified is created,
/// created+removed is nothing, removed+created is modified, anything+rescan
/// is rescan; changes below a rescanned folder are dropped. `drain()` returns
/// them sorted by path.
public struct FileChangeCoalescer: Sendable {
    private var pending: [String: FileChange.Kind] = [:]
    public init() {}

    public var isEmpty: Bool { pending.isEmpty }

    public mutating func add(_ change: FileChange) {
        let p = change.path
        guard let old = pending[p] else { pending[p] = change.kind; return }
        switch (old, change.kind) {
        case (_, .rescan), (.rescan, _): pending[p] = .rescan
        case (.created, .modified), (.created, .created): pending[p] = .created
        case (.created, .removed): pending[p] = nil
        case (.removed, .created), (.removed, .modified): pending[p] = .modified
        case (_, let k): pending[p] = k
        }
    }

    public mutating func drain() -> [FileChange] {
        let rescans = pending.compactMap { $0.value == .rescan ? $0.key : nil }
        var out: [FileChange] = []
        out.reserveCapacity(pending.count)
        for (path, kind) in pending {
            if kind != .rescan, rescans.contains(where: { path.hasPrefix($0 + "/") }) { continue }
            out.append(FileChange(path, kind))
        }
        pending.removeAll(keepingCapacity: true)
        return out.sorted { $0.path < $1.path }
    }
}

/// Collects changes from any thread and hands them to `handler` on the main
/// actor, coalesced, at most once per `latency`. Backends use one per watch.
public final class FileChangeBatcher: Sendable {
    private struct State {
        var coalescer = FileChangeCoalescer()
        var scheduled = false
        var cancelled = false
    }
    private let state = Mutex(State())
    private let latency: Duration
    private let handler: @MainActor @Sendable ([FileChange]) -> Void

    public init(latency: Duration, handler: @escaping @MainActor @Sendable ([FileChange]) -> Void) {
        self.latency = latency
        self.handler = handler
    }

    public func add(_ changes: [FileChange]) {
        guard !changes.isEmpty else { return }
        let schedule = state.withLock { s -> Bool in
            guard !s.cancelled else { return false }
            for c in changes { s.coalescer.add(c) }
            defer { s.scheduled = true }
            return !s.scheduled
        }
        guard schedule else { return }
        let latency = latency
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: latency)
            self?.deliver()
        }
    }

    public func cancel() { state.withLock { $0.cancelled = true } }

    @MainActor private func deliver() {
        let batch = state.withLock { s -> [FileChange] in
            s.scheduled = false
            return s.cancelled ? [] : s.coalescer.drain()
        }
        if !batch.isEmpty { handler(batch) }
    }
}

/// Watches folder trees; `Platform.fileWatcher`.
public protocol FileWatcher: Sendable {
    /// Watches `path` and everything below it. `handler` gets batches on the
    /// main actor, at most one per `latency`, coalesced per path and sorted.
    /// Cancel the returned timer to stop. Throws if `path` is not a folder.
    @MainActor func watch(_ path: String, latency: Duration,
                          handler: @escaping @MainActor @Sendable ([FileChange]) -> Void) throws(FileError) -> ClockTimer
}

/// Headless watcher: records watches; `inject(_:)` stands in for the OS and
/// delivers the coalesced batch at once to every watch above the changes.
public final class HeadlessFileWatcher: FileWatcher {
    private struct Watch {
        var id: Int
        var path: String
        var handler: @MainActor @Sendable ([FileChange]) -> Void
    }
    private struct State {
        var nextID = 0
        var watches: [Watch] = []
    }
    private let state = Mutex(State())
    public init() {}

    /// Folders being watched, in the order the watches started.
    public var watchedPaths: [String] { state.withLock { $0.watches.map(\.path) } }

    @MainActor public func watch(_ path: String, latency: Duration,
                                 handler: @escaping @MainActor @Sendable ([FileChange]) -> Void) throws(FileError) -> ClockTimer {
        let id = state.withLock { s -> Int in
            s.nextID += 1
            s.watches.append(Watch(id: s.nextID, path: path, handler: handler))
            return s.nextID
        }
        return ClockTimer { [weak self] in self?.state.withLock { $0.watches.removeAll { $0.id == id } } }
    }

    /// Delivers `changes` (coalesced, sorted) to each watch whose folder
    /// contains them. Returns how many watches got a batch.
    @MainActor @discardableResult
    public func inject(_ changes: [FileChange]) -> Int {
        let watches = state.withLock { $0.watches }
        var delivered = 0
        for w in watches {
            var c = FileChangeCoalescer()
            for change in changes where change.path == w.path || change.path.hasPrefix(w.path + "/") { c.add(change) }
            let batch = c.drain()
            if !batch.isEmpty { w.handler(batch); delivered += 1 }
        }
        return delivered
    }
}
