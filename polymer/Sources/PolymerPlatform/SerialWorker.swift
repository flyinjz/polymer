// Slow system calls (opening an audio device, say) off the main actor, one at a time.
import Synchronization

/// Runs jobs one at a time, in order, off the main actor, and hands each result back on it, also in
/// order. What a job holds is let go on the worker.
public final class SerialWorker: Sendable {
    private struct Lists {
        var jobs: [@Sendable () -> Void] = []
        var results: [@MainActor @Sendable () -> Void] = []
    }
    private let lists = Mutex(Lists())
    /// Held while jobs run, so there is one at a time.
    private let running = Mutex<Void>(())

    public init() {}

    public func run<T: Sendable>(_ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void) {
        lists.withLock {
            $0.jobs.append { [self] in
                let result = job()
                lists.withLock { $0.results.append { then(result) } }
            }
        }
        Task.detached(priority: .userInitiated) { [self] in
            work()
            await deliver()
        }
    }

    /// Waits for every job and hands over the results before returning (checks, quitting).
    @MainActor public func finish() {
        repeat { work(); deliver() } while running.withLock { _ in   // a job the other thread took is over first
            lists.withLock { !$0.jobs.isEmpty || !$0.results.isEmpty }
        }
    }

    private func work() {
        running.withLock { _ in
            while let job = lists.withLock({ $0.jobs.isEmpty ? nil : $0.jobs.removeFirst() }) { job() }
        }
    }

    @MainActor private func deliver() {
        while let result = lists.withLock({ $0.results.isEmpty ? nil : $0.results.removeFirst() }) { result() }
    }
}
