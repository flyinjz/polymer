// Where a view is on screen, read when needed: menus open under their
// button, popups clamp to the window, Customize hit-tests elements. Also
// the point a context menu was opened at, for menus drawn elsewhere.
import PolymerBase

/// A handle to a view's on-screen frame. Attach it with `.frameAnchor(_:)`
/// and read `frame` when needed (a click, a menu opening): it is computed
/// from the live tree then, so it is right after scrolling and costs
/// nothing per frame. SwiftUI has no equivalent; `GeometryReader` and
/// `onGeometryChange` report sizes through layout instead.
@MainActor
public final class FrameAnchor {
    weak var node: Node?
    public init() {}

    /// The view's frame in the window's coordinates (points from the top-left),
    /// nil while it is not in the tree.
    public var frame: Rect? {
        guard let node, node.isMounted else { return nil }
        return node.screenFrame
    }

    /// The frame of the nearest container around this view: the first ancestor that clips
    /// (a pane, a sheet, a scroll view) or the root's frame when nothing clips. Customize
    /// uses it to snap a moved element to its container's edges and centre.
    public var containerFrame: Rect? {
        guard let node, node.isMounted else { return nil }
        var n = node.parent
        var rootFrame: Rect?
        while let x = n {
            if x.clipsContent, x.frame.width > 0, x.frame.height > 0 { return x.screenFrame }
            if x.parent == nil { rootFrame = x.screenFrame }
            n = x.parent
        }
        return rootFrame ?? node.screenFrame
    }
}

extension View {
    /// Ties `anchor` to this view, so `anchor.frame` reads where it is.
    public func frameAnchor(_ anchor: FrameAnchor) -> some View {
        FrameAnchorView(content: self, anchor: anchor)
    }
}

struct FrameAnchorView<Content: View>: View, PrimitiveView {
    let content: Content
    let anchor: FrameAnchor
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? FrameAnchorNode) ?? FrameAnchorNode()
        n.setChild(0, content, c)
        anchor.node = n
        return n
    }
}

final class FrameAnchorNode: PassthroughNode {}

private enum ContextMenuLocationKey: EnvironmentKey {
    static var defaultValue: Point? { nil }
}

extension EnvironmentValues {
    /// Inside a `.contextMenu { }`'s content: the point (window coordinates)
    /// the secondary click happened at. A menu that draws itself elsewhere
    /// (its own layer or popup window) reads it and shows nothing in place;
    /// a context menu with zero size closes at once.
    public var contextMenuLocation: Point? {
        get { self[ContextMenuLocationKey.self] }
        set { self[ContextMenuLocationKey.self] = newValue }
    }
}

extension View {
    /// Runs `action` with the view's size after layout, once at first and again whenever it
    /// changes (a table learns how many rows fit). The action runs before the frame is drawn;
    /// state it sets is laid out in the same `update()`.
    public func onSizeChange(perform action: @escaping @MainActor (Size) -> Void) -> some View {
        SizeChangeView(content: self, action: action)
    }
}

struct SizeChangeView<Content: View>: View, PrimitiveView {
    let content: Content
    let action: @MainActor (Size) -> Void
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? SizeChangeNode) ?? SizeChangeNode()
        n.action = action
        n.tree = c.tree
        n.setChild(0, content, c)
        return n
    }
}

final class SizeChangeNode: Node {
    var action: (@MainActor (Size) -> Void)?
    weak var tree: TreeState?
    private var reported: Size?
    override var isElement: Bool { false }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { children[0].measure(p) }
    override func placeChildren(in r: Rect) {
        children[0].place(r)
        guard r.size != reported, let action, let tree else { return }
        reported = r.size
        let s = r.size
        tree.pendingCallbacks.append { action(s) }
    }
}
