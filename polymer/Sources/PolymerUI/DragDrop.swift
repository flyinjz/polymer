// Drag and drop inside the app: `.draggable(payload)` starts a drag after
// the pointer moves 4 points (on the drag-gesture machinery), draws a
// preview under the pointer, and `.dropDestination(for:)` views of a
// matching payload type are told when the drag is over them and receive the
// drop. Files dropped from the OS go to `.dropDestination(action:)` (Gestures.swift).
import PolymerBase
import PolymerRender

/// The drag in progress in one tree.
@MainActor
final class DragSession {
    let payload: Any
    let start: Point
    var location: Point
    weak var source: DraggableNode?
    /// A custom preview, laid out at its ideal size; nil draws the source itself.
    var preview: Node?
    weak var target: DropTargetNode?

    init(payload: Any, start: Point, source: DraggableNode) {
        self.payload = payload; self.start = start; location = start; self.source = source
    }

    func draw(_ list: inout DisplayList) {
        let d = Point(x: location.x - start.x, y: location.y - start.y)
        if let preview {
            // The preview's top-left corner sits just below and right of the pointer.
            list.translated(by: Point(x: location.x + 8, y: location.y + 8)) { l in preview.draw(&l) }
        } else if let s = source, s.isMounted {
            let f = s.screenFrame
            let shift = Point(x: f.minX - s.contentFrame.minX + d.x, y: f.minY - s.contentFrame.minY + d.y)
            list.withOpacity(0.6) { l in l.translated(by: shift) { l in s.draw(&l) } }
        }
    }
}

extension View {
    /// Lets the view be dragged onto a `.dropDestination(for:)` of the payload's type
    /// (or the element type, when the payload is an array). `payload` is read when the
    /// drag starts. The preview is the view itself, faded, following the pointer.
    public func draggable<T>(_ payload: @autoclosure @escaping @MainActor () -> T) -> some View {
        DraggableView<Self, T, EmptyView>(content: self, payload: payload, preview: nil)
    }

    /// Like `draggable(_:)`, with `preview` drawn at the pointer instead of the view itself.
    public func draggable<T, Preview: View>(_ payload: @autoclosure @escaping @MainActor () -> T,
                                            @ViewBuilder preview: () -> Preview) -> some View {
        DraggableView(content: self, payload: payload, preview: preview())
    }

    /// Accepts drags whose payload is a `T` (or `[T]`). `action` gets the items and the drop point
    /// in this view's own coordinates (0,0 at its top-left) and returns whether it took them.
    /// `isTargeted` is told when a matching drag enters and leaves the view (draw a drop
    /// indicator from it). For list reordering, put one on each row and use the point's y.
    public func dropDestination<T>(for type: T.Type, action: @escaping @MainActor ([T], Point) -> Bool,
                                   isTargeted: @escaping @MainActor (Bool) -> Void = { _ in }) -> some View {
        DropTargetView(content: self, accepts: { p in (p as? T).map { [$0] as [Any] } ?? (p as? [T]).map { $0 as [Any] } },
                       action: { action($0.compactMap { $0 as? T }, $1) }, isTargeted: isTargeted)
    }
}

struct DraggableView<Content: View, T, Preview: View>: View, PrimitiveView {
    let content: Content
    let payload: @MainActor () -> T
    let preview: Preview?

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? DraggableNode) ?? DraggableNode()
        n.tree = c.tree
        n.payload = payload
        if let preview {
            let ctx = c
            n.makePreview = { reconcile(preview, nil, ctx) }
        } else {
            n.makePreview = nil
        }
        let gesture = DragGesture(minimumDistance: 4)
            .onChanged { [weak n] v in n?.dragChanged(v) }
            .onEnded { [weak n] v in n?.dragEnded(v) }
        n.setChild(0, content.gesture(gesture), c)
        return n
    }
}

final class DraggableNode: PassthroughNode {
    weak var tree: TreeState?
    var payload: (@MainActor () -> Any)?
    var makePreview: (@MainActor () -> Node)?

    func dragChanged(_ v: DragGesture.Value) {
        guard let tree, let payload else { return }
        let session: DragSession
        if let s = tree.drag, s.source === self {
            session = s
        } else {
            session = DragSession(payload: payload(), start: v.startLocation, source: self)
            if let make = makePreview {
                let p = make()
                p.place(Rect(origin: .zero, size: p.measure(.unspecified)))
                session.preview = p
            }
            tree.drag = session
        }
        session.location = v.location
        retarget(session)
        tree.queue.requestFrame()
    }

    func dragEnded(_ v: DragGesture.Value) {
        guard let tree, let session = tree.drag, session.source === self else { return }
        session.location = v.location
        retarget(session)
        tree.drag = nil
        session.preview?.unmount()
        if let t = session.target, let items = t.accepts?(session.payload) {
            t.isTargeted?(false)
            let s = t.screenFrame
            _ = t.action?(items, Point(x: v.location.x - s.minX, y: v.location.y - s.minY))
        }
        tree.queue.requestFrame()
    }

    /// Finds the innermost drop destination under the pointer that takes the payload.
    private func retarget(_ s: DragSession) {
        var root: Node = self
        while let p = root.parent { root = p }
        var n = root.hitTest(s.location)
        var found: DropTargetNode?
        while let node = n {
            if let d = node as? DropTargetNode, d.isEnabled, d.accepts?(s.payload) != nil { found = d; break }
            n = node.parent
        }
        if found !== s.target {
            s.target?.isTargeted?(false)
            s.target = found
            found?.isTargeted?(true)
        }
    }
}

struct DropTargetView<Content: View>: View, PrimitiveView {
    let content: Content
    let accepts: @MainActor (Any) -> [Any]?
    let action: @MainActor ([Any], Point) -> Bool
    let isTargeted: @MainActor (Bool) -> Void

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? DropTargetNode) ?? DropTargetNode()
        n.accepts = accepts
        n.action = action
        n.isTargeted = isTargeted
        n.isEnabled = c.environment.isEnabled && c.environment.allowsHitTesting
        n.setChild(0, content, c)
        return n
    }
}

final class DropTargetNode: PassthroughNode {
    var accepts: (@MainActor (Any) -> [Any]?)?
    var action: (@MainActor ([Any], Point) -> Bool)?
    var isTargeted: (@MainActor (Bool) -> Void)?
    var isEnabled = true
    override var takesInput: Bool { isEnabled }

    /// The whole area takes drops, not only what the content draws.
    override func hitTest(_ p: Point) -> Node? {
        if let h = super.hitTest(p) { return h }
        return isEnabled && contentFrame.contains(p) ? self : nil
    }
}

extension ViewTree {
    /// True while an in-app drag (`.draggable`) is in progress.
    public var isDragging: Bool { state.drag != nil }
}
