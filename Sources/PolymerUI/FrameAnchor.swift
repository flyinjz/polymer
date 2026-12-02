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
