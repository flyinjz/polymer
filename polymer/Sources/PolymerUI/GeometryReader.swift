// GeometryReader: content built from the size it is given. The content is
// built again only when that size changes (during layout), never per frame.
import PolymerBase

/// A point in a box as fractions of its width and height (0,0 top-left, 1,1 bottom-right).
public struct UnitPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public static let zero = UnitPoint(x: 0, y: 0)
    public static let center = UnitPoint(x: 0.5, y: 0.5)
    public static let leading = UnitPoint(x: 0, y: 0.5)
    public static let trailing = UnitPoint(x: 1, y: 0.5)
    public static let top = UnitPoint(x: 0.5, y: 0)
    public static let bottom = UnitPoint(x: 0.5, y: 1)
    public static let topLeading = UnitPoint(x: 0, y: 0)
    public static let topTrailing = UnitPoint(x: 1, y: 0)
    public static let bottomLeading = UnitPoint(x: 0, y: 1)
    public static let bottomTrailing = UnitPoint(x: 1, y: 1)
}

/// Which coordinates a frame is given in.
public enum CoordinateSpace: Hashable, Sendable {
    /// The view's own: its top-left corner is (0, 0).
    case local
    /// The window's (points from its top-left, after scrolling).
    case global
}

/// The size a `GeometryReader` was given, and where it is.
@MainActor
public struct GeometryProxy {
    public let size: Size
    weak var node: Node?

    /// The reader's frame in `space`. `.global` is read from the live tree when called.
    public func frame(in space: CoordinateSpace) -> Rect {
        switch space {
        case .local: return Rect(origin: .zero, size: size)
        case .global: return node?.screenFrame ?? Rect(origin: .zero, size: size)
        }
    }
}

/// A view that takes all the space offered and builds its content from that size
/// (SwiftUI's `GeometryReader`). Content sits at the top-left corner.
///
///     GeometryReader { proxy in
///         Cover().frame(width: min(proxy.size.width, proxy.size.height))
///     }
public struct GeometryReader<Content: View>: View, PrimitiveView {
    let content: @MainActor (GeometryProxy) -> Content

    public init(@ViewBuilder content: @escaping @MainActor (GeometryProxy) -> Content) { self.content = content }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? GeometryReaderNode) ?? GeometryReaderNode()
        var c = c
        c.stackAxis = nil
        let content = content
        var later = c
        later.animation = nil   // a rebuild for a new size is not part of the change that built this view
        n.context = later
        n.build = { [unowned n] size in n.setChild(0, content(GeometryProxy(size: size, node: n)), n.context!) }
        n.setChild(0, content(GeometryProxy(size: n.builtSize, node: n)), c)
        return n
    }
}

final class GeometryReaderNode: Node {
    var context: ResolveContext?
    var build: ((Size) -> Void)?
    /// The size the content was last built for.
    private(set) var builtSize = Size.zero

    override var role: String { "GeometryReader" }
    override var isElement: Bool { false }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { p.replacingUnspecified(Size(width: 10, height: 10)) }

    override func placeChildren(in r: Rect) {
        if r.size != builtSize {
            builtSize = r.size
            build?(r.size)
        }
        guard let child = children.first else { return }
        let s = child.measure(ProposedViewSize(r.size))
        child.place(Rect(origin: r.origin, size: s))
    }

    override func unmount() {
        build = nil
        context = nil
        super.unmount()
    }
}

// Where a view is on screen, read when needed: menus open under their
// button, popups clamp to the window, Customize hit-tests elements. Also
// the point a context menu was opened at, for menus drawn elsewhere.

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
