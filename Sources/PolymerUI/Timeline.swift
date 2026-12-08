// TimelineView: content rebuilt on the frame clock (`ViewTree.tick`), not
// by state. Only the timeline's own content is evaluated again; when its
// size stays the same it is placed in its old frame without asking the
// rest of the tree to lay out, so the frame's damage is what it draws.
// It stops asking for frames while it is scrolled or clipped out of view.
import PolymerBase
import PolymerRender

/// When a `TimelineView` updates (SwiftUI's timeline schedules).
public struct TimelineSchedule: Hashable, Sendable {
    /// Seconds between updates; nil for every display frame.
    public var minimumInterval: Double?
    /// True stops updates (and frame requests) until it is false again.
    public var paused: Bool

    /// Every display frame.
    public static let animation = TimelineSchedule(minimumInterval: nil, paused: false)
    /// Every display frame, or at most once per `minimumInterval` seconds; `paused` stops it.
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> TimelineSchedule {
        TimelineSchedule(minimumInterval: minimumInterval.map { max(0, $0) }, paused: paused)
    }
    /// Once every `interval` seconds.
    public static func periodic(by interval: Double) -> TimelineSchedule {
        TimelineSchedule(minimumInterval: max(0, interval), paused: false)
    }
    /// Once a minute.
    public static let everyMinute = TimelineSchedule(minimumInterval: 60, paused: false)
}

/// What a `TimelineView`'s content is built from.
public struct TimelineContext: Hashable, Sendable {
    /// Seconds since the view appeared, advanced by the frame clock (deterministic headless).
    public var time: Double
    /// Updates so far, starting at 0.
    public var frame: Int
}

/// A view whose content is rebuilt as time passes (SwiftUI's `TimelineView`).
///
///     TimelineView(.animation) { timeline in
///         Canvas { context, size in drawSpectrum(&context, size, at: timeline.time) }
///     }
public struct TimelineView<Content: View>: View, PrimitiveView {
    public typealias Context = TimelineContext

    let schedule: TimelineSchedule
    let content: @MainActor (Context) -> Content

    public init(_ schedule: TimelineSchedule, @ViewBuilder content: @escaping @MainActor (Context) -> Content) {
        self.schedule = schedule; self.content = content
    }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? TimelineNode) ?? TimelineNode()
        let content = content
        n.schedule = schedule
        var later = c
        later.animation = nil   // frame updates are not part of the change that built this view
        n.context = later
        n.build = { [unowned n] ctx in n.setChild(0, content(ctx), n.context!) }
        n.setChild(0, content(Context(time: n.time, frame: n.frames)), c)
        if !schedule.paused { c.tree.registerAnimatable(n) }
        return n
    }
}

final class TimelineNode: Node, AnimatableTicking {
    var schedule = TimelineSchedule.animation
    var context: ResolveContext?
    var build: ((TimelineContext) -> Void)?
    private(set) var time = 0.0
    private(set) var frames = 0
    private var sinceUpdate = 0.0
    private var lastProposal: ProposedViewSize?

    override var role: String { "TimelineView" }
    override var isElement: Bool { false }
    override var detail: String { "frame \(frames)" }

    override func sizeThatFits(_ p: ProposedViewSize) -> Size {
        lastProposal = p
        return children.first?.measure(p) ?? .zero
    }
    override func placeChildren(in r: Rect) { children.first?.place(r) }

    var isAnimating: Bool { isMounted && !schedule.paused && isOnScreen }

    /// False when an enclosing clip (a scroll view, `.clipped()`) or the window leaves none of it in view.
    var isOnScreen: Bool {
        var r = frame
        var n: Node = self
        while let p = n.parent {
            let s = p.contentShift
            r = r.offsetBy(dx: s.x, dy: s.y)
            if p.clipsContent, r.intersection(p.frame).isEmpty { return false }
            n = p
        }
        return !r.intersection(n.frame).isEmpty
    }

    func tick(_ dt: Double) -> Bool {
        guard isAnimating else { return false }
        time += dt
        sinceUpdate += dt
        if let m = schedule.minimumInterval, sinceUpdate + 1e-9 < m { return true }
        sinceUpdate = 0
        frames += 1
        let before = children.first?.frame.size
        build?(TimelineContext(time: time, frame: frames))
        guard let child = children.first else { return true }
        if let p = lastProposal, child.measure(p) == before {
            child.place(frame)   // same size: nothing outside needs to move
        } else {
            invalidateLayoutUpward()
            context?.tree.layoutRequested = true
        }
        return true
    }

    override func draw(_ list: inout DisplayList) {
        super.draw(&list)
        // Scrolled back into view: ask for frames again.
        if !schedule.paused, isOnScreen, let tree = context?.tree { tree.registerAnimatable(self) }
    }

    override func unmount() {
        build = nil
        context = nil
        super.unmount()
    }
}
