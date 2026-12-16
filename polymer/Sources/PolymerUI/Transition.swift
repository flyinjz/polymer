// Transitions: how a view comes in and goes out when an animated change
// inserts or removes it (`.transition(.opacity)`, `.move(edge:)`, `.slide`).
// A removed view is kept, unhit-testable, and drawn where it was until its
// removal animation ends. With reduce motion, moves become fades.
// Also matched geometry: a view with the same id in a namespace glides
// from where the last one was (a tab underline).
import PolymerBase
import PolymerRender

/// A side of a box.
public enum Edge: Hashable, Sendable { case top, leading, bottom, trailing }

private enum ReduceMotionKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// True when the user asked for less motion (the OS setting). Transitions then
    /// fade instead of moving; read it to tone down other motion.
    public var accessibilityReduceMotion: Bool {
        get { self[ReduceMotionKey.self] }
        set { self[ReduceMotionKey.self] = newValue }
    }
}

/// How a view is inserted and removed (SwiftUI's `AnyTransition`).
public struct AnyTransition: Hashable, Sendable {
    struct Part: Hashable, Sendable {
        enum Kind: Hashable, Sendable { case opacity, offset(Point), move(Edge) }
        var kind: Kind
        var animation: Animation?
    }
    var insertion: [Part]
    var removal: [Part]

    /// No visible change.
    public static let identity = AnyTransition(insertion: [], removal: [])
    /// Fades in and out.
    public static let opacity = AnyTransition(insertion: [Part(kind: .opacity)], removal: [Part(kind: .opacity)])
    /// Comes in from the leading edge, leaves towards the trailing edge.
    public static let slide = asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .trailing))

    /// Moves in from and out to `edge`, by the view's own size.
    public static func move(edge: Edge) -> AnyTransition {
        AnyTransition(insertion: [Part(kind: .move(edge))], removal: [Part(kind: .move(edge))])
    }
    /// Comes in from and leaves to (x, y) points away.
    public static func offset(x: Double = 0, y: Double = 0) -> AnyTransition {
        let p = Part(kind: .offset(Point(x: x, y: y)))
        return AnyTransition(insertion: [p], removal: [p])
    }
    /// One transition in, another out.
    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition {
        AnyTransition(insertion: insertion.insertion, removal: removal.removal)
    }
    /// Both at once (a slide that also fades).
    public func combined(with other: AnyTransition) -> AnyTransition {
        AnyTransition(insertion: insertion + other.insertion, removal: removal + other.removal)
    }
    /// Runs with `animation` whatever animation made the change (a fade quicker than the slide it is combined with).
    public func animation(_ animation: Animation?) -> AnyTransition {
        func set(_ p: [Part]) -> [Part] { p.map { Part(kind: $0.kind, animation: animation) } }
        return AnyTransition(insertion: set(insertion), removal: set(removal))
    }

    /// The parts with moves replaced by one fade (reduce motion).
    static func reduced(_ parts: [Part]) -> [Part] {
        var out = parts.filter { $0.kind == .opacity }
        if out.isEmpty, let first = parts.first { out.append(Part(kind: .opacity, animation: first.animation)) }
        return out
    }
}

extension View {
    /// How this view comes in and goes out when an animated change (`withAnimation`,
    /// `.animation(_:value:)`) inserts or removes it.
    public func transition(_ t: AnyTransition) -> some View { TransitionView(content: self, transition: t) }
}

struct TransitionView<Content: View>: View, PrimitiveView {
    let content: Content
    let transition: AnyTransition
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n: TransitionNode
        let reduce = c.environment.accessibilityReduceMotion
        if let e = existing as? TransitionNode {
            n = e
        } else {
            n = TransitionNode()
            // Views present on the very first tree build appear settled (no phantom slide/fade in).
            if !c.tree.initialResolve {
                n.begin(reduce ? AnyTransition.reduced(transition.insertion) : transition.insertion, inserting: true, c.animation, c.tree)
            }
        }
        n.transition = transition
        n.reduceMotion = reduce
        n.tree = c.tree
        n.setChild(0, content, c)
        return n
    }
}

final class TransitionNode: Node, AnimatableTicking {
    var transition = AnyTransition.identity
    var reduceMotion = false
    weak var tree: TreeState?
    private var parts: [AnyTransition.Part] = []
    private var amounts: [AnimatedDouble] = []
    private(set) var isLeaving = false
    /// While leaving: what enclosing views moved it by and clipped it to, when it was removed.
    private var leaveShift = Point.zero
    private var leaveClip = Rect.zero

    override var role: String { "Transition" }
    override var isElement: Bool { false }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { children.first?.measure(p) ?? .zero }
    override func placeChildren(in r: Rect) { children.first?.place(r) }

    /// Starts parts at 1 (inserting, animating to 0) or 0 (leaving, animating to 1).
    /// Returns false when nothing animates.
    @discardableResult
    func begin(_ p: [AnyTransition.Part], inserting: Bool, _ animation: Animation?, _ tree: TreeState) -> Bool {
        parts = []; amounts = []
        for part in p {
            guard let a = part.animation ?? animation else { continue }
            var d = AnimatedDouble(inserting ? 1 : 0)
            _ = d.set(inserting ? 0 : 1, animation: a)
            parts.append(part); amounts.append(d)
        }
        if parts.isEmpty { return false }
        tree.registerAnimatable(self)
        return true
    }

    var isAnimating: Bool { amounts.contains { $0.isActive } }

    func tick(_ dt: Double) -> Bool {
        var active = false
        for i in amounts.indices where amounts[i].step(dt) { active = true }
        if !active {
            parts.removeAll(); amounts.removeAll()
            if isLeaving { finishLeaving() }
        }
        return active
    }

    /// Opacity and offset now.
    private var effect: (Double, Point) {
        var opacity = 1.0, offset = Point.zero
        for (i, p) in parts.enumerated() {
            let a = amounts[i].current
            switch p.kind {
            case .opacity: opacity *= min(max(1 - a, 0), 1)
            case .offset(let o): offset = offset + Point(x: o.x * a, y: o.y * a)
            case .move(let e):
                let s = frame.size
                switch e {
                case .leading: offset.x -= s.width * a
                case .trailing: offset.x += s.width * a
                case .top: offset.y -= s.height * a
                case .bottom: offset.y += s.height * a
                }
            }
        }
        return (opacity, offset)
    }

    override var contentShift: Point { parts.isEmpty ? .zero : effect.1 }

    override func draw(_ list: inout DisplayList) {
        guard !parts.isEmpty else { super.draw(&list); return }
        let (opacity, offset) = effect
        list.withOpacity(opacity) { l in l.translated(by: offset) { l in children.first?.draw(&l) } }
    }

    override func hitTest(_ p: Point) -> Node? {
        let s = contentShift
        return children.first?.hitTest(Point(x: p.x - s.x, y: p.y - s.y))
    }

    /// Removed from the tree: leave with the removal transition when the change was animated
    /// and this view itself was removed, with only its own modifiers (or a body it is) around it,
    /// not as part of a larger view.
    override func unmount() {
        guard !isLeaving, let tree else { super.unmount(); return }
        var p = parent
        while let x = p, !x.isMounted {
            guard x.children.count == 1 else { super.unmount(); return }
            p = x.parent
        }
        guard p != nil else { super.unmount(); return }
        let removal = reduceMotion ? AnyTransition.reduced(transition.removal) : transition.removal
        // Where it is on screen, and the clips around it, while the tree above is still intact.
        var shift = Point.zero, clip = Rect(x: -1e9, y: -1e9, width: 2e9, height: 2e9)
        var n: Node? = parent
        while let x = n {
            if x.clipsContent { clip = clip.intersection(x.screenFrame) }
            shift = shift + x.contentShift
            n = x.parent
        }
        guard begin(removal, inserting: false, tree.passAnimation, tree) else { super.unmount(); return }
        isLeaving = true
        leaveShift = shift
        leaveClip = clip
        tree.leaving.append(self)
    }

    private func finishLeaving() {
        tree?.leaving.removeAll { $0 === self }
        isLeaving = false
        super.unmount()
    }

    /// Draws a leaving view where it was.
    func drawLeaving(_ list: inout DisplayList) {
        list.clipped(to: leaveClip) { l in l.translated(by: leaveShift) { l in draw(&l) } }
    }
}

extension TreeState {
    /// Draws over the tree (ViewTree.render): views leaving with a transition, then a drag preview.
    func drawOverlays(_ list: inout DisplayList) {
        for n in leaving { n.drawLeaving(&list) }
        drag?.draw(&list)
    }
}

// MARK: Matched geometry

/// Groups `matchedGeometryEffect` ids (SwiftUI's `@Namespace`). Declare it in a view:
/// `@Namespace private var tabs`.
@propertyWrapper
public struct Namespace: DynamicProperty, LinkedProperty {
    /// One namespace; ids are matched only within it.
    public struct ID: Hashable {
        let storage: NamespaceStorage
        public static func == (a: ID, b: ID) -> Bool { a.storage === b.storage }
        public func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(storage)) }
    }
    final class Box { var storage = NamespaceStorage() }
    let box = Box()
    public init() {}
    public var wrappedValue: ID { ID(storage: box.storage) }

    func link(_ l: inout PropertyLinker) {
        if l.index < l.storages.count, let kept = l.storages[l.index] as? NamespaceStorage {
            box.storage = kept
        } else if l.index < l.storages.count {
            l.storages[l.index] = box.storage
        } else {
            l.storages.append(box.storage)
        }
        l.index += 1
    }
}

/// Where each id of a namespace was last drawn (window coordinates).
public final class NamespaceStorage {
    var frames: [AnyHashable: Rect] = [:]
}

extension View {
    /// Makes this view glide from where the last view with `id` in `namespace` was, when an
    /// animated change moves it or puts it in that one's place (a tab underline under the
    /// selected tab). Position and size animate; only this view is laid out again each frame.
    public func matchedGeometryEffect<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        MatchedGeometryView(content: self, id: AnyHashable(id), namespace: namespace)
    }
}

struct MatchedGeometryView<Content: View>: View, PrimitiveView {
    let content: Content
    let id: AnyHashable
    let namespace: Namespace.ID
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n: MatchedGeometryNode
        if let e = existing as? MatchedGeometryNode {
            n = e
        } else {
            n = MatchedGeometryNode()
            // A new view in an old one's place starts from where that one was.
            if c.animation != nil { n.from = namespace.storage.frames[id] }
        }
        n.id = id
        n.storage = namespace.storage
        n.animation = c.animation
        n.tree = c.tree
        n.setChild(0, content, c)
        return n
    }
}

final class MatchedGeometryNode: Node, AnimatableTicking {
    var id: AnyHashable = 0
    var storage: NamespaceStorage?
    var animation: Animation?
    weak var tree: TreeState?
    /// Screen frame to start from on the next placement.
    var from: Rect?
    private var start = Rect.zero, target = Rect.zero
    private var progress = AnimatedDouble(1)
    private var placed = false

    override var isElement: Bool { false }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { children.first?.measure(p) ?? .zero }

    /// What enclosing scroll views and offsets move this view by on screen.
    private var screenShift: Point {
        let f = screenFrame
        return Point(x: f.minX - frame.minX, y: f.minY - frame.minY)
    }

    override func placeChildren(in r: Rect) {
        let shown = current
        if r != target {
            let s = screenShift
            let wasPlaced = placed
            target = r
            placed = true
            if let f = from {
                start = f.offsetBy(dx: -s.x, dy: -s.y)
            } else if wasPlaced {
                start = shown
            } else {
                start = r
            }
            from = nil
            if start != r, let a = animation {
                progress = AnimatedDouble(0)
                if progress.set(1, animation: a) { tree?.registerAnimatable(self) }
            } else {
                progress = AnimatedDouble(1)
            }
        }
        placeChild()
    }

    private var current: Rect {
        guard progress.isActive else { return target }
        let p = progress.current
        func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * p }
        return Rect(x: lerp(start.minX, target.minX), y: lerp(start.minY, target.minY),
                    width: max(0, lerp(start.width, target.width)), height: max(0, lerp(start.height, target.height)))
    }

    private func placeChild() {
        guard let child = children.first else { return }
        let r = current
        _ = child.measure(ProposedViewSize(r.size))
        child.place(r)
    }

    var isAnimating: Bool { progress.isActive }

    func tick(_ dt: Double) -> Bool {
        let active = progress.step(dt)
        placeChild()
        return active
    }

    override func draw(_ list: inout DisplayList) {
        super.draw(&list)
        let s = screenShift
        storage?.frames[id] = current.offsetBy(dx: s.x, dy: s.y)
    }
}
