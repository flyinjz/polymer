// One finger on a touch screen, turned into what the views already understand: a press
// and release (tap), a drag gesture, a scroll that follows the finger and flings on
// release, or a long press that opens the context menu. Shared by every touch backend.
import PolymerBase
import PolymerPlatform
import PolymerUI

@MainActor
public final class TouchTracker {
    /// Points a finger moves before a press becomes a scroll (UIKit's pan slop is about 10).
    public static let slop = 10.0
    /// Seconds a finger rests before the context menu opens.
    public static let longPress = 0.5
    /// The finger counts as stopped when it rested this long before lifting: no fling.
    static let restBeforeLift = 0.06

    public enum Mode: Equatable, Sendable {
        case idle
        /// Down, not yet moved past the slop: a tap, a long press or the start of a scroll.
        case pressed
        /// A drag gesture under the finger has it.
        case dragging
        case scrolling
        /// The long press opened a menu, or found none; lifting runs nothing.
        case longPressed
    }

    public private(set) var mode: Mode = .idle
    private var start = Point.zero, last = Point.zero
    private var held = 0.0
    /// The axis of a drag under the finger that wants one direction only: it waits for the
    /// first move past the slop to see whether the finger goes its way or scrolls.
    private var pendingAxis: Axis?
    /// Recent (point, time) samples for the release velocity; a small fixed ring.
    private var samples: [(Point, Double)] = []
    private var sampleNext = 0

    public init() {}

    /// Ticks are needed while a finger rests, to time the long press.
    public var needsTicks: Bool { mode == .pressed }

    public func handle(_ phase: TouchPhase, at p: Point, time: Double, tree: ViewTree) {
        switch phase {
        case .began:
            if mode != .idle { cancel(tree) }
            mode = .pressed
            start = p; last = p; held = 0
            samples.removeAll(keepingCapacity: true); sampleNext = 0
            record(p, time)
            // A finger on a moving list stops it, as on iOS.
            _ = tree.fling(at: p, vx: 0, vy: 0)
            tree.pointerMoved(to: p)
            tree.pointerDown(at: p)
            pendingAxis = nil
            if tree.pressHasDrag {
                if let axis = tree.pressDragAxis { pendingAxis = axis } else { mode = .dragging }
            }
        case .moved:
            record(p, time)
            switch mode {
            case .pressed:
                let dx = p.x - start.x, dy = p.y - start.y
                guard dx * dx + dy * dy >= Self.slop * Self.slop else { return }
                if let axis = pendingAxis, axis == .horizontal ? abs(dx) > abs(dy) : abs(dy) > abs(dx) {
                    pendingAxis = nil
                    mode = .dragging
                    tree.pointerMoved(to: p)
                    return
                }
                pendingAxis = nil
                tree.cancelPress()
                mode = .scrolling
                // The content follows the finger from where it went down.
                _ = tree.scroll(at: start, dx: start.x - p.x, dy: start.y - p.y)
                last = p
            case .dragging:
                tree.pointerMoved(to: p)
            case .scrolling:
                _ = tree.scroll(at: start, dx: last.x - p.x, dy: last.y - p.y)
                last = p
            case .longPressed, .idle:
                break
            }
        case .ended:
            record(p, time)
            switch mode {
            case .pressed, .dragging:
                _ = tree.pointerUp(at: p)
            case .scrolling:
                let v = velocity(at: time)
                if v.x != 0 || v.y != 0 { _ = tree.fling(at: start, vx: -v.x, vy: -v.y) }
            case .longPressed, .idle:
                break
            }
            // No hover on a touch screen: nothing stays highlighted under a lifted finger.
            tree.pointerExited()
            mode = .idle
        case .cancelled:
            cancel(tree)
        }
    }

    /// Times the long press. Called with every window tick.
    public func tick(_ dt: Double, tree: ViewTree) {
        guard mode == .pressed else { return }
        held += dt
        guard held >= Self.longPress else { return }
        tree.cancelPress()
        mode = .longPressed
        _ = tree.secondaryClick(at: start)
    }

    private func cancel(_ tree: ViewTree) {
        tree.cancelPress()
        tree.pointerExited()
        mode = .idle
    }

    private func record(_ p: Point, _ t: Double) {
        if samples.count < 8 { samples.append((p, t)) } else { samples[sampleNext] = (p, t) }
        sampleNext = (sampleNext + 1) % 8
    }

    /// Points per second over the last tenth of a second; zero when the finger rested first.
    func velocity(at end: Double) -> Point {
        let recent = samples.filter { end - $0.1 <= 0.1 }.sorted { $0.1 < $1.1 }
        guard recent.count >= 2, let first = recent.first, let newest = recent.last else { return .zero }
        // When the finger last moved: the newest sample at a new place.
        var moved = first.1
        for k in 1..<recent.count where recent[k].0 != recent[k - 1].0 { moved = recent[k].1 }
        let dt = newest.1 - first.1
        guard end - moved <= Self.restBeforeLift, dt > 1e-3 else { return .zero }
        return Point(x: (newest.0.x - first.0.x) / dt, y: (newest.0.y - first.0.y) / dt)
    }
}
