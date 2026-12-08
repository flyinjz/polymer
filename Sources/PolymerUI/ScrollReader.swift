// Scroll views driven and read from outside: `ScrollViewReader` scrolls to
// a view by its id (built or not, in lazy stacks), gliding when called inside
// `withAnimation`; `.onScrollGeometryChange` reports offset and sizes when
// they change. Scroll-wheel input to views with modifiers is `.onScrollWheel`
// (PointerEvents.swift).
import PolymerBase
import PolymerRender

/// Scrolls the scroll views inside a `ScrollViewReader` (SwiftUI's `ScrollViewProxy`).
@MainActor
public struct ScrollViewProxy {
    weak var node: ScrollReaderNode?

    /// Scrolls so the view with `id` (from `.id(_:)` or a `ForEach` element id) is in view:
    /// with `anchor` nil just enough to show it, otherwise so its `anchor` point lines up
    /// with the same point of the scroll view (`.center`, `.top`, ...). Inside
    /// `withAnimation` it glides with that animation (a spring for lyrics follow).
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
        guard let node else { return }
        let key = AnyHashable(id)
        guard let (scroll, rect) = Self.find(key, in: node) else {
            Logger("PolymerUI").warning("scrollTo: no view with id \(id) in a ScrollView inside this ScrollViewReader. Give it .id(\(id)) or use the ForEach element id.")
            return
        }
        let vp = scroll.frame, off = scroll.offset
        var target = off
        if let a = anchor {
            target = Point(x: rect.minX + a.x * (rect.width - vp.width) - vp.minX,
                           y: rect.minY + a.y * (rect.height - vp.height) - vp.minY)
        } else {
            let v = scroll.viewport
            if rect.minX < v.minX { target.x += rect.minX - v.minX } else if rect.maxX > v.maxX { target.x += min(rect.maxX - v.maxX, rect.minX - v.minX) }
            if rect.minY < v.minY { target.y += rect.minY - v.minY } else if rect.maxY > v.maxY { target.y += min(rect.maxY - v.maxY, rect.minY - v.minY) }
        }
        if !scroll.axes.contains(.horizontal) { target.x = off.x }
        if !scroll.axes.contains(.vertical) { target.y = off.y }
        if scroll.scroll(to: target, animation: AnimationTransaction.current) { node.tree?.registerAnimatable(scroll) }
        node.tree?.layoutRequested = true   // lazy stacks bring the rows now in view
        node.tree?.queue.requestFrame()
    }

    /// The scroll view holding `id` and the target's frame in that scroll view's content coordinates.
    static func find(_ id: AnyHashable, in root: Node) -> (ScrollNode, Rect)? {
        var result: (ScrollNode, Rect)?
        func visit(_ n: Node, _ scroll: ScrollNode?, _ shift: Point) {
            if result != nil { return }
            var scroll = scroll, shift = shift
            if let s = n as? ScrollNode { scroll = s; shift = .zero }
            if let s = scroll {
                if let i = n as? IDNode, i.id == id { result = (s, i.elementFrame.offsetBy(dx: shift.x, dy: shift.y)); return }
                if let f = n as? ForEachNode, let k = f.ids.firstIndex(of: id), k < f.children.count {
                    result = (s, f.children[k].elementFrame.offsetBy(dx: shift.x, dy: shift.y)); return
                }
                if let f = n as? LazyForEachNode, let k = f.ids.firstIndex(of: id) {
                    var p = f.parent
                    while let x = p, !(x is LazyStackNode) { p = x.parent }
                    if let stack = p as? LazyStackNode, let r = stack.itemRect(f, k) { result = (s, r.offsetBy(dx: shift.x, dy: shift.y)); return }
                }
            }
            let inner = n is ScrollNode ? shift : shift + n.contentShift
            for c in n.children { visit(c, scroll, inner) }
        }
        visit(root, nil, .zero)
        return result
    }
}

/// Gives its content a proxy that scrolls the scroll views inside it to a view by id
/// (SwiftUI's `ScrollViewReader`).
///
///     ScrollViewReader { proxy in
///         ScrollView { LazyVStack { ForEach(lines) { LyricLine($0) } } }
///             .onChange(of: current) { _, id in withAnimation(.spring()) { proxy.scrollTo(id, anchor: .center) } }
///     }
public struct ScrollViewReader<Content: View>: View, PrimitiveView {
    let content: @MainActor (ScrollViewProxy) -> Content
    public init(@ViewBuilder content: @escaping @MainActor (ScrollViewProxy) -> Content) { self.content = content }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ScrollReaderNode) ?? ScrollReaderNode()
        n.tree = c.tree
        n.setChild(0, content(ScrollViewProxy(node: n)), c)
        return n
    }
}

final class ScrollReaderNode: PassthroughNode {
    weak var tree: TreeState?
}

// MARK: Scroll geometry

/// A scroll view's position and sizes (SwiftUI's `ScrollGeometry`), in points.
public struct ScrollGeometry: Hashable, Sendable {
    /// How far the content has moved up and left.
    public var contentOffset: Point
    public var contentSize: Size
    /// The scroll view's own size.
    public var containerSize: Size
    /// The part of the content in view, in the content's coordinates.
    public var visibleRect: Rect { Rect(origin: contentOffset, size: containerSize) }
}

extension View {
    /// Runs `action` with the old and new value of `transform(geometry)` whenever it changes for the
    /// first scroll view inside this view (offset after scrolling, content size after layout).
    /// Reduce the geometry to what you need (`{ $0.contentOffset.y > 0 }`) so the action runs only then.
    public func onScrollGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping @MainActor (ScrollGeometry) -> T,
                                                     action: @escaping @MainActor (T, T) -> Void) -> some View {
        ScrollGeometryView(content: self, transform: transform, action: action)
    }
}

struct ScrollGeometryView<Content: View, T: Equatable>: View, PrimitiveView {
    let content: Content
    let transform: @MainActor (ScrollGeometry) -> T
    let action: @MainActor (T, T) -> Void

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ScrollGeometryNode<T>) ?? ScrollGeometryNode<T>()
        n.transform = transform
        n.action = action
        n.setChild(0, content, c)
        return n
    }
}

/// A plain node, not a passthrough: stacks draw what a passthrough contains directly, skipping its `draw`.
final class ScrollGeometryNode<T: Equatable>: Node {
    var transform: (@MainActor (ScrollGeometry) -> T)?
    var action: (@MainActor (T, T) -> Void)?
    private weak var scroll: ScrollNode?
    private var last: T?

    override var isElement: Bool { false }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { children.first?.measure(p) ?? .zero }
    override func placeChildren(in r: Rect) { children.first?.place(r) }

    /// Checked as the frame is drawn: after layout, scrolling and flings alike, with no per-scroll hook.
    override func draw(_ list: inout DisplayList) {
        super.draw(&list)
        if scroll == nil || scroll?.isMounted != true { scroll = first(where: { $0 is ScrollNode }) as? ScrollNode }
        guard let s = scroll, let transform else { return }
        let value = transform(ScrollGeometry(contentOffset: s.offset, contentSize: s.contentSize, containerSize: s.frame.size))
        guard let old = last else { last = value; return }
        guard value != old else { return }
        last = value
        action?(old, value)   // state it changes is evaluated for the next frame
    }
}
