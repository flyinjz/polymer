import Synchronization

/// Writes of one file, where the newest always wins: a write that was asked for before one that is already
/// on disk is dropped, whichever thread gets to it first.
final class SaveQueue: Sendable {
    private let asked = Atomic<Int>(0)
    private let written = Mutex<Int>(0)

    /// Writes off the main actor. Skipped when another save was asked for meanwhile: that one has everything.
    func later(_ write: @escaping @Sendable () -> Void) {
        let n = asked.add(1, ordering: .relaxed).newValue
        Task.detached(priority: .utility) { [self] in
            guard asked.load(ordering: .relaxed) == n else { return }
            run(n, write)
        }
    }

    /// Writes before returning.
    func now(_ write: () -> Void) { run(asked.add(1, ordering: .relaxed).newValue, write) }

    /// A save was asked for and is not on disk yet (waits for one being written).
    var isPending: Bool { written.withLock { $0 < asked.load(ordering: .relaxed) } }

    private func run(_ n: Int, _ write: () -> Void) {
        written.withLock {
            guard n > $0 else { return }
            write()
            $0 = n
        }
    }
}
