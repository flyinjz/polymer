// Work spread over several cores. A backend installs one that uses the OS's thread pool
// (`Platform.parallel`); without one everything runs in order on the calling thread.

/// Runs pieces of work at the same time and waits for all of them.
public protocol ParallelWork: Sendable {
    /// How many pieces run at once at most (1: one after another).
    var width: Int { get }
    /// Calls `body` once for every index in `0..<count`, from up to `width` threads at once, and
    /// returns when every call has returned. `body` must not touch state another index touches.
    func run(_ count: Int, _ body: @Sendable (Int) -> Void)
}

/// One piece after another on the calling thread (headless runs, and any OS without a pool).
public struct SerialWork: ParallelWork {
    public init() {}
    public var width: Int { 1 }
    public func run(_ count: Int, _ body: @Sendable (Int) -> Void) {
        for i in 0..<count { body(i) }
    }
}
