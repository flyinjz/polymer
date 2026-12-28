// Things a pointer can act on: Button and tap handlers.
import PolymerBase

/// Runs `action` when clicked: pressed and released over it, or Space or
/// Return while it has focus. Its look comes from the `ButtonStyle` in the
/// environment (`.buttonStyle(_:)`); the default draws the label as it is.
/// The whole label area is clickable.
public struct Button<Label: View>: View, PrimitiveView {
    let action: @MainActor () -> Void
    let label: Label

    public init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action; self.label = label()
    }

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let reuse = (existing as? TapNode).flatMap { $0.isButton ? $0 : nil }
        let n = reuse ?? TapNode(isButton: true)
        n.action = action
        n.isEnabled = c.environment.isEnabled
        n.isInert = !c.environment.allowsHitTesting
        let style = c.environment.buttonStyle
        if style is PlainButtonStyle {
            n.setChild(0, label, c)
        } else {
            func styled<S: ButtonStyle>(_ s: S) {
                let label = label
                let l = ButtonStyleConfiguration.Label { existing, c in reconcile(label, existing, c) }
                n.setChild(0, StyledButtonBody(style: s, label: l, pressed: n.pressed), c)
            }
            styled(style)
        }
        return n
    }
}

extension Button where Label == Text {
    public init(_ title: String, action: @escaping @MainActor () -> Void) {
        self.init(action: action) { Text(title) }
    }
}

extension View {
    /// Runs `action` when the view is clicked. Only what the view draws is clickable.
    public func onTapGesture(perform action: @escaping @MainActor () -> Void) -> some View {
        TapView(content: self, action: action)
    }
}

struct TapView<Content: View>: View, PrimitiveView {
    let content: Content
    let action: @MainActor () -> Void
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let reuse = (existing as? TapNode).flatMap { $0.isButton ? nil : $0 }
        let n = reuse ?? TapNode(isButton: false)
        n.action = action
        n.clickAction = nil
        n.isEnabled = c.environment.isEnabled
        n.isInert = !c.environment.allowsHitTesting
        n.setChild(0, content, c)
        return n
    }
}

final class TapNode: PassthroughNode {
    let isButton: Bool
    var action: (@MainActor () -> Void)?
    /// Set by `.onClick`: gets the modifiers and click count of a pointer click.
    var clickAction: (@MainActor (PointerClick) -> Void)?
    /// Whether the pointer is holding the button down; button styles read it as `isPressed`.
    let pressed = StateStorage(false)
    init(isButton: Bool) { self.isButton = isButton; super.init() }

    override var role: String { "Button" }
    override var isElement: Bool { isButton }
    var isEnabled = true
    /// Inert (inside `.allowsHitTesting(false)`) it takes no clicks and lets them pass outward.
    override var takesInput: Bool { !isInert }
    override var detail: String { isButton && !isEnabled ? "disabled" : "" }
    override var tapAction: (@MainActor () -> Void)? { isEnabled && !isInert ? action : nil }
    override var acceptsFocus: Bool { isButton && isEnabled && !isInert }

    /// Space and Return press a focused button.
    override func handle(_ press: KeyPress) -> KeyPress.Result {
        guard isButton, isEnabled, press.phase == .down, press.modifiers.isEmpty,
              press.key == .space || press.key == .return, let action else { return .ignored }
        action()
        return .handled
    }

    override func hitTest(_ p: Point) -> Node? {
        if let h = super.hitTest(p) { return h }
        return isButton && contentFrame.contains(p) ? self : nil
    }
}

// Pointer states: button styles that see whether a button is held down
// (`ButtonStyle`, `isPressed`) and `.onHover`. The tree tracks the
// pointer through `ViewTree.pointerMoved/Down/Up`.

/// How a button looks, given its label and whether it is held down (SwiftUI's `ButtonStyle`).
public protocol ButtonStyle {
    associatedtype Body: View
    @ViewBuilder @MainActor func makeBody(configuration: Configuration) -> Body
    typealias Configuration = ButtonStyleConfiguration
}

/// What a button style is given.
public struct ButtonStyleConfiguration {
    /// The button's label, as written.
    public struct Label: View, PrimitiveView {
        let make: @MainActor (Node?, ResolveContext) -> Node
        func resolve(_ existing: Node?, _ c: ResolveContext) -> Node { make(existing, c) }
    }
    public let label: Label
    /// True while the pointer holds the button down over it.
    public let isPressed: Bool
}

/// Draws the label as it is. The default until PolymerDesign gives buttons a look.
public struct PlainButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

extension ButtonStyle where Self == PlainButtonStyle {
    public static var plain: PlainButtonStyle { PlainButtonStyle() }
}

extension View {
    /// Sets the look of buttons in this view.
    public func buttonStyle<S: ButtonStyle>(_ style: S) -> some View {
        EnvironmentModifier(content: self) { $0.buttonStyle = style }
    }
}

/// Views used inside the framework (here and in PolymerDesign) whose name would only clutter the element tree.
public protocol HiddenFromElementTree {}

/// The body of a styled button: re-evaluated when `pressed` changes.
struct StyledButtonBody<S: ButtonStyle>: View, HiddenFromElementTree, LinksNestedProperties {
    let style: S
    var nestedProperties: Any { style }
    let label: ButtonStyleConfiguration.Label
    let pressed: StateStorage<Bool>
    var body: some View { style.makeBody(configuration: ButtonStyleConfiguration(label: label, isPressed: pressed.value)) }
}

// MARK: Hover

extension View {
    /// Runs `action(true)` when the pointer enters the view's frame and `action(false)` when it leaves.
    public func onHover(perform action: @escaping @MainActor (Bool) -> Void) -> some View {
        HoverView(content: self, action: action)
    }
}

struct HoverView<Content: View>: View, PrimitiveView {
    let content: Content
    let action: @MainActor (Bool) -> Void
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? HoverNode) ?? HoverNode()
        n.action = action
        c.tree.registerHover(n)
        n.setChild(0, content, c)
        return n
    }
}

final class HoverNode: PassthroughNode {
    var action: (@MainActor (Bool) -> Void)?
    var isHovered = false
    /// In `TreeState.hoverNodes`; it stays there until it leaves the tree for good.
    var isRegistered = false
}

/// The pointer's shape over a view (SwiftUI `PointerStyle`; the names that differ say what they mean).
public enum PointerStyle: Sendable, Equatable {
    case `default`, horizontalText, link, grabIdle, grabActive, columnResize, rowResize
}

extension View {
    /// The pointer's shape while it is over this view; the innermost view that sets one wins, and
    /// a drag keeps the shape of the view it began on. nil: whatever is around the view says.
    public func pointerStyle(_ style: PointerStyle?) -> some View {
        PointerStyleView(content: self, style: style)
    }
}

struct PointerStyleView<Content: View>: View, PrimitiveView {
    let content: Content
    let style: PointerStyle?
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? PointerStyleNode) ?? PointerStyleNode()
        n.style = style
        n.setChild(0, content, c)
        return n
    }
}

final class PointerStyleNode: PassthroughNode {
    var style: PointerStyle?
}

extension ViewTree {
    /// The shape the pointer should have where it is now: the innermost `pointerStyle` under it,
    /// an insertion bar over editable text.
    public var pointerStyle: PointerStyle {
        guard let p = pointer else { return .default }
        var n: Node? = if let drag = activeDrag, drag.isActive, let node = drag.node, node.isMounted { node } else {
            contextMenuRoot?.hitTest(p) ?? root?.hitTest(p)
        }
        while let node = n {
            if let s = (node as? PointerStyleNode)?.style { return s }
            if let t = node as? any TextEditableNode, t.isTextEditableEnabled { return .horizontalText }
            n = node.parent
        }
        return .default
    }
}

struct WeakHoverNode { weak var node: HoverNode? }

extension Node {
    /// True when `p` (screen points) is inside the node and not cut off by an enclosing scroll view or clip.
    func isUnderPointer(_ p: Point) -> Bool {
        guard screenFrame.contains(p) else { return false }
        var n = parent
        while let x = n {
            if x.clipsContent, !x.screenFrame.contains(p) { return false }
            n = x.parent
        }
        return true
    }
}

extension TreeState {
    func registerHover(_ n: HoverNode) {
        if !n.isRegistered { n.isRegistered = true; hoverNodes.append(WeakHoverNode(node: n)) }
    }

    /// Tells hover handlers whose state changed: leaving first, then entering.
    func updateHover(_ pointer: Point?) {
        hoverNodes.removeAll { $0.node.map { !$0.isMounted } ?? true }
        let all = hoverNodes.compactMap(\.node)
        let inside = all.map { n in pointer.map { n.isUnderPointer($0) } ?? false }
        for (n, i) in zip(all, inside) where n.isHovered && !i { n.isHovered = false; n.action?(false) }
        for (n, i) in zip(all, inside) where !n.isHovered && i { n.isHovered = true; n.action?(true) }
    }
}
