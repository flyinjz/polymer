// Pointer details a plain tap does not carry: the modifier keys held and
// the click count (`.onClick`), and scroll-wheel input a view can take
// before an enclosing scroll view does (`.onScrollWheel`). The host passes
// modifiers and click count to `ViewTree.pointerDown(at:modifiers:clickCount:)`.
import PolymerBase

/// One completed click: where, which modifier keys were held, and how many clicks in a row (2 is a double-click).
public struct PointerClick: Equatable, Sendable {
    public var location: Point
    public var modifiers: EventModifiers
    public var count: Int
    public init(location: Point = .zero, modifiers: EventModifiers = [], count: Int = 1) {
        self.location = location; self.modifiers = modifiers; self.count = count
    }
}

/// One scroll-wheel step over a view.
public struct ScrollWheel: Equatable, Sendable {
    public var location: Point
    public var dx: Double
    public var dy: Double
    public var modifiers: EventModifiers
}

extension View {
    /// Runs `action` when the view is clicked, with the modifier keys and click count.
    /// Only what the view draws is clickable. Use it where a plain `onTapGesture` is not enough
    /// (⇧/⌘ selection, double-click).
    public func onClick(perform action: @escaping @MainActor (PointerClick) -> Void) -> some View {
        ClickView(content: self, action: action)
    }

    /// Offers scroll-wheel input over the view to `action` before any enclosing scroll view.
    /// Return true when the view used it; false lets it scroll as usual.
    public func onScrollWheel(perform action: @escaping @MainActor (ScrollWheel) -> Bool) -> some View {
        ScrollWheelView(content: self, action: action)
    }
}

struct ClickView<Content: View>: View, PrimitiveView {
    let content: Content
    let action: @MainActor (PointerClick) -> Void
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let reuse = (existing as? TapNode).flatMap { $0.isButton ? nil : $0 }
        let n = reuse ?? TapNode(isButton: false)
        n.clickAction = action
        n.action = { [action] in action(PointerClick()) }
        n.isEnabled = c.environment.isEnabled
        n.isInert = !c.environment.allowsHitTesting
        n.setChild(0, content, c)
        return n
    }
}

struct ScrollWheelView<Content: View>: View, PrimitiveView {
    let content: Content
    let action: @MainActor (ScrollWheel) -> Bool
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ScrollWheelNode) ?? ScrollWheelNode()
        n.action = action
        n.isEnabled = c.environment.isEnabled && c.environment.allowsHitTesting
        n.setChild(0, content, c)
        return n
    }
}

final class ScrollWheelNode: PassthroughNode {
    var action: (@MainActor (ScrollWheel) -> Bool)?
    var isEnabled = true
    override var takesInput: Bool { isEnabled }
}

extension View {
    /// Makes the view's whole frame take clicks and scroll-wheel input, not only what it draws
    /// (nothing inside `.allowsHitTesting(false)`).
    public func contentShape(_ shape: Rectangle) -> some View {
        ContentShapeView(content: self)
    }
}

struct ContentShapeView<Content: View>: View, PrimitiveView {
    let content: Content
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? ContentShapeNode) ?? ContentShapeNode()
        n.isActive = c.environment.allowsHitTesting
        n.setChild(0, content, c)
        return n
    }
}

final class ContentShapeNode: PassthroughNode {
    var isActive = true
    override var takesInput: Bool { isActive }
    override func hitTest(_ p: Point) -> Node? {
        if let h = super.hitTest(p) { return h }
        guard isActive else { return nil }
        // Inside a stack or group a passthrough node is never placed itself; what it contains is.
        return contentFrame.contains(p) ? self : nil
    }
}

// MARK: Menus and dismissal

/// Closes the presentation the view is in: a menu (`.contextMenu`, `.popupMenu`) or a sheet
/// (SwiftUI's `DismissAction`). Call it: `dismiss()`. Does nothing outside a presentation.
public struct DismissAction: Equatable {
    let id: Int
    let action: @MainActor () -> Void
    public init(id: Int = 0, _ action: @escaping @MainActor () -> Void) { self.id = id; self.action = action }
    @MainActor public func callAsFunction() { action() }
    public static func == (a: DismissAction, b: DismissAction) -> Bool { a.id == b.id }
}

private enum DismissKey: EnvironmentKey {
    static var defaultValue: DismissAction { DismissAction(id: 0) {} }
}

private enum MenuSurfaceKey: EnvironmentKey {
    static let defaultValue = true
}

private enum MenuClosesOnTapKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Closes the menu or sheet the view is in.
    public var dismiss: DismissAction {
        get { self[DismissKey.self] }
        set { self[DismissKey.self] = newValue }
    }

    /// False when the menu content draws its own surface (PolymerDesign menus): the context
    /// menu layer then adds no padding, fill or border around it.
    public var drawsMenuSurface: Bool {
        get { self[MenuSurfaceKey.self] }
        set { self[MenuSurfaceKey.self] = newValue }
    }

    /// False for a popover (a panel of controls opened like a menu): a tap inside it runs and the
    /// popover stays; it closes on a click outside, Escape or `dismiss()`. A menu opened from
    /// inside it opens on top and closes back to it.
    public var menuClosesOnTap: Bool {
        get { self[MenuClosesOnTapKey.self] }
        set { self[MenuClosesOnTapKey.self] = newValue }
    }
}

extension View {
    /// Opens `menuItems` below the view on a primary click (a menu button). It closes like a
    /// context menu: a click outside, Escape, or after an item runs. While it is open, key presses
    /// go to the first `.onKeyPress` handler in the menu.
    public func popupMenu<MenuContent: View>(@ViewBuilder menuItems: @escaping @MainActor () -> MenuContent) -> some View {
        ContextMenuView(content: self, menuItems: menuItems, opensOnPrimaryClick: true)
    }
}
