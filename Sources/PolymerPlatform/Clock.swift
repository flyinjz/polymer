// Time: wall clock, local UTC offset, monotonic time, main-actor timers and
// sleep, and the display-frame tick that drives animations. `SystemClock`
// is shared; a backend only supplies the wall clock, the UTC offset and
// (optionally) a display-linked frame source. `ManualClock` is the
// deterministic fake: time moves only when a check advances it.
import PolymerBase
import Synchronization

/// The clock the app reads; `Platform.clock`.
public protocol PlatformClock: Sendable {
    /// Seconds since 1970-01-01 00:00 UTC. May jump when the user or the
    /// network changes the time: measure durations with `uptime`.
    var wallTime: Double { get }
    /// Seconds to add to UTC to get local time at `wallTime` (daylight saving included).
    func utcOffset(at wallTime: Double) -> Int
    /// Monotonic time since an arbitrary start; never jumps, keeps counting
    /// while the machine sleeps.
    var uptime: Duration { get }
    /// Suspends for `duration`; throws `CancellationError` if the task is cancelled.
    func sleep(for duration: Duration) async throws
    /// Runs `action` on the main actor after `delay`, then every `interval`
    /// if one is given, until the returned timer is cancelled.
    @MainActor func schedule(after delay: Duration, repeating interval: Duration?,
                             _ action: @escaping @MainActor @Sendable () -> Void) -> ClockTimer
    /// Calls `handler` once per display frame with the seconds since the
    /// previous frame, until cancelled. Window runners drive `ViewTree.tick` from it.
    @MainActor func frameTicks(_ handler: @escaping @MainActor @Sendable (Double) -> Void) -> ClockTimer
}

extension PlatformClock {
    /// Runs `action` once after `delay`.
    @MainActor @discardableResult
    public func schedule(after delay: Duration, _ action: @escaping @MainActor @Sendable () -> Void) -> ClockTimer {
        schedule(after: delay, repeating: nil, action)
    }
}

/// A running timer, frame tick or file watch; `cancel()` stops it (cancelling twice is harmless).
public final class ClockTimer: Sendable {
    private let onCancel: Mutex<(@Sendable () -> Void)?>
    public init(onCancel: @escaping @Sendable () -> Void) { self.onCancel = Mutex(onCancel) }
    public var isCancelled: Bool { onCancel.withLock { $0 == nil } }
    public func cancel() {
        let action = onCancel.withLock { a -> (@Sendable () -> Void)? in defer { a = nil }; return a }
        action?()
    }
}

/// The real clock. Monotonic time, sleep and timers use the standard
/// library's `ContinuousClock` and tasks on the main actor; the backend gives
/// the wall clock, the UTC offset and a display-linked frame source.
public struct SystemClock: PlatformClock {
    public typealias FrameSource = @MainActor @Sendable (@escaping @MainActor @Sendable (Double) -> Void) -> ClockTimer
    private let wall: @Sendable () -> Double
    private let offset: @Sendable (Double) -> Int
    private let frameSource: FrameSource?
    private static let origin = ContinuousClock.now

    /// `frameSource` nil: frames come from a 120 Hz timer.
    public init(wallTime: @escaping @Sendable () -> Double, utcOffset: @escaping @Sendable (Double) -> Int,
                frameSource: FrameSource? = nil) {
        wall = wallTime
        offset = utcOffset
        self.frameSource = frameSource
    }

    public var wallTime: Double { wall() }
    public func utcOffset(at wallTime: Double) -> Int { offset(wallTime) }
    public var uptime: Duration { ContinuousClock.now - Self.origin }
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }

    @MainActor public func schedule(after delay: Duration, repeating interval: Duration?,
                                    _ action: @escaping @MainActor @Sendable () -> Void) -> ClockTimer {
        let task = Task { @MainActor in
            var deadline = ContinuousClock.now + delay
            while true {
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                action()
                guard let interval, interval > .zero else { return }
                deadline += interval
                // Fell behind (machine slept, long frame): skip missed beats rather than bursting.
                let now = ContinuousClock.now
                if deadline < now { deadline = now + interval }
            }
        }
        return ClockTimer { task.cancel() }
    }

    @MainActor public func frameTicks(_ handler: @escaping @MainActor @Sendable (Double) -> Void) -> ClockTimer {
        if let frameSource { return frameSource(handler) }
        let last = Mutex(ContinuousClock.now)
        return schedule(after: .milliseconds(8), repeating: .nanoseconds(8_333_333)) {
            let now = ContinuousClock.now
            let dt = last.withLock { l -> Duration in defer { l = now }; return now - l }
            handler(min(max(dt.seconds, 1e-4), 0.1))
        }
    }
}

/// Deterministic clock for checks and headless runs. Time stands still until
/// `advance(by:)` or `stepFrame(_:)`; timers and sleepers due by then run in
/// deadline order (ties in the order they were scheduled).
public final class ManualClock: PlatformClock {
    private struct Timer {
        var id: Int
        var due: Duration
        var interval: Duration?
        var action: @MainActor @Sendable () -> Void
    }
    private struct State {
        var wall: Double
        var offset: Int
        var uptime: Duration = .zero
        var nextID = 0
        var timers: [Timer] = []
        var sleepers: [(id: Int, due: Duration, continuation: CheckedContinuation<Void, any Error>)] = []
        var frames: [(id: Int, handler: @MainActor @Sendable (Double) -> Void)] = []
    }
    private let state: Mutex<State>

    /// Starts at 2026-01-01 00:00 UTC with UTC as local time, unless told otherwise.
    public init(wallTime: Double = 1_767_225_600, utcOffset: Int = 0) {
        state = Mutex(State(wall: wallTime, offset: utcOffset))
    }

    public var wallTime: Double { state.withLock { $0.wall } }
    public func utcOffset(at wallTime: Double) -> Int { state.withLock { $0.offset } }
    public var uptime: Duration { state.withLock { $0.uptime } }

    /// Sets the wall clock (as the user changing the time would); monotonic time does not move.
    public func setWallTime(_ seconds: Double) { state.withLock { $0.wall = seconds } }
    public func setUTCOffset(_ seconds: Int) { state.withLock { $0.offset = seconds } }

    /// Timers still waiting to run.
    public var pendingTimerCount: Int { state.withLock { $0.timers.count } }
    /// Frame handlers currently receiving `stepFrame`.
    public var frameHandlerCount: Int { state.withLock { $0.frames.count } }

    public func sleep(for duration: Duration) async throws {
        let id = state.withLock { s -> Int in s.nextID += 1; return s.nextID }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                let resumeNow = state.withLock { s -> Bool in
                    if duration <= .zero { return true }
                    s.sleepers.append((id, s.uptime + duration, c))
                    return false
                }
                if resumeNow { c.resume() }
            }
        } onCancel: {
            let c = state.withLock { s -> CheckedContinuation<Void, any Error>? in
                guard let i = s.sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return s.sleepers.remove(at: i).continuation
            }
            c?.resume(throwing: CancellationError())
        }
    }

    @MainActor public func schedule(after delay: Duration, repeating interval: Duration?,
                                    _ action: @escaping @MainActor @Sendable () -> Void) -> ClockTimer {
        let id = state.withLock { s -> Int in
            s.nextID += 1
            s.timers.append(Timer(id: s.nextID, due: s.uptime + max(delay, .zero), interval: interval, action: action))
            return s.nextID
        }
        return ClockTimer { [weak self] in self?.state.withLock { $0.timers.removeAll { $0.id == id } } }
    }

    @MainActor public func frameTicks(_ handler: @escaping @MainActor @Sendable (Double) -> Void) -> ClockTimer {
        let id = state.withLock { s -> Int in
            s.nextID += 1
            s.frames.append((s.nextID, handler))
            return s.nextID
        }
        return ClockTimer { [weak self] in self?.state.withLock { $0.frames.removeAll { $0.id == id } } }
    }

    /// Moves wall and monotonic time forward, running each timer and waking
    /// each sleeper whose deadline is reached, earliest first.
    @MainActor public func advance(by duration: Duration) {
        let end = state.withLock { $0.uptime } + max(duration, .zero)
        while true {
            enum Next { case timer(@MainActor @Sendable () -> Void), sleeper(CheckedContinuation<Void, any Error>), done }
            let next = state.withLock { s -> Next in
                let t = s.timers.indices.min { (s.timers[$0].due, s.timers[$0].id) < (s.timers[$1].due, s.timers[$1].id) }
                let z = s.sleepers.indices.min { (s.sleepers[$0].due, s.sleepers[$0].id) < (s.sleepers[$1].due, s.sleepers[$1].id) }
                let tDue = t.map { s.timers[$0].due }, zDue = z.map { s.sleepers[$0].due }
                if let t, let tDue, tDue <= end, zDue == nil || tDue <= zDue! {
                    s.wall += (tDue - s.uptime).seconds
                    s.uptime = tDue
                    let timer = s.timers[t]
                    if let interval = timer.interval, interval > .zero {
                        s.timers[t].due += interval
                    } else {
                        s.timers.remove(at: t)
                    }
                    return .timer(timer.action)
                }
                if let z, let zDue, zDue <= end {
                    s.wall += (zDue - s.uptime).seconds
                    s.uptime = zDue
                    return .sleeper(s.sleepers.remove(at: z).continuation)
                }
                s.wall += (end - s.uptime).seconds
                s.uptime = end
                return .done
            }
            switch next {
            case .timer(let action): action()
            case .sleeper(let c): c.resume()
            case .done: return
            }
        }
    }

    /// Advances by one frame of `dt` seconds, then calls every frame handler with `dt`.
    @MainActor public func stepFrame(_ dt: Double = 1.0 / 60.0) {
        advance(by: .nanoseconds(Int64((dt * 1e9).rounded())))
        let handlers = state.withLock { $0.frames.map(\.handler) }
        for h in handlers { h(dt) }
    }
}

extension Duration {
    /// The duration in seconds, as a Double.
    var seconds: Double {
        let (s, a) = components
        return Double(s) + Double(a) / 1e18
    }
}
