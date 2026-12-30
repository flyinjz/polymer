// A label that floats by a view, over everything else in the window: over later views, clips,
// scroll views and menus. It takes no room, no clicks and no keys. Hover text uses it.
import PolymerBase
import PolymerRender

extension View {
    /// While `isPresented`, shows `label` under this view's leading edge, `gap` points away: above
    /// it when there is no room below, and always inside the window. A press hides it until it is
    /// presented again.
    public func floatingLabel<Label: View>(isPresented: Bool, maxWidth: Double = 320, gap: Double = 6,
                                           @ViewBuilder label: () -> Label) -> some View {
        FloatingLabelView(content: self, label: isPresented ? label() : nil, maxWidth: maxWidth, gap: gap)
    }
}

private struct FloatingLabelView<Content: View, Label: View>: View, PrimitiveView {
    let content: Content
    let label: Label?
    let maxWidth: Double
    let gap: Double

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? FloatingLabelNode) ?? FloatingLabelNode()
        n.tree = c.tree; n.maxWidth = maxWidth; n.gap = gap
        n.setChild(0, content, c)
        if let label { n.setChild(1, label, c) } else { n.removeChildren(from: 1); n.dismissed = false }
        return n
    }
}

final class FloatingLabelNode: Node {
    weak var tree: TreeState?
    var maxWidth = 320.0, gap = 6.0
    var dismissed = false

    override var isElement: Bool { false }
    override var layoutPriority: Double { children[0].layoutPriority }
    override var zIndex: Double { children[0].zIndex }
    override func sizeThatFits(_ p: ProposedViewSize) -> Size { children[0].measure(p) }
    override func placeChildren(in r: Rect) { children[0].place(r) }
    override func hitTest(_ p: Point) -> Node? { children[0].hitTest(p) }

    override func draw(_ list: inout DisplayList) {
        children[0].draw(&list)
        if children.count > 1, !dismissed { tree?.floating.append(self) }
    }

    /// Places the label by the view's place on screen and draws it (after everything else).
    func drawLabel(_ list: inout DisplayList, window: Size) {
        guard children.count > 1 else { return }
        let label = children[1], margin = 6.0, view = screenFrame
        let s = label.measure(ProposedViewSize(width: max(1, min(maxWidth, window.width - 2 * margin)), height: nil))
        let below = view.maxY + gap, above = view.minY - gap - s.height
        let y = below + s.height + margin <= window.height || above < margin ? below : above
        label.place(Rect(x: max(margin, min(view.minX, window.width - margin - s.width)),
                         y: max(margin, min(y, window.height - margin - s.height)), width: s.width, height: s.height))
        label.draw(&list)
    }
}
