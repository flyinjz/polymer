// Drag gestures: `DragGesture` with `minimumDistance`, `.onChanged`, `.onEnded`,
// and `.gesture(_:)` / `.highPriorityGesture(_:)` / `.simultaneousGesture(_:)`.
import PolymerBase

/// A dragging motion that invokes callbacks as the pointer moves after exceeding `minimumDistance`.
public struct DragGesture {
    public struct Value: Equatable, Sendable {
        public var startLocation: Point
        public var location: Point
        public var translation: Size
        public var predictedEndLocation: Point
        public var predictedEndTranslation: Size
        /// The modifier keys held now (Polymer's own: ⌥ while resizing turns snapping off).
        public var modifiers: EventModifiers

        public init(startLocation: Point, location: Point, predictedEndLocation: Point? = nil, modifiers: EventModifiers = []) {
            self.modifiers = modifiers
            self.startLocation = startLocation
            self.location = location
            self.translation = Size(width: location.x - startLocation.x, height: location.y - startLocation.y)
            let pred = predictedEndLocation ?? location
            self.predictedEndLocation = pred
            self.predictedEndTranslation = Size(width: pred.x - startLocation.x, height: pred.y - startLocation.y)
        }
    }

    public var minimumDistance: Double
    /// For touch: the direction this drag wants. A finger that moves mostly the other way
    /// scrolls the list under it instead, so a row can swipe sideways inside a vertical list.
    /// Nil: the drag takes any touch that starts on it. A pointer is not affected.
    public var touchAxis: Axis?
    var onChangedAction: (@MainActor (Value) -> Void)?
    var onEndedAction: (@MainActor (Value) -> Void)?

    public init(minimumDistance: Double = 10) {
        self.minimumDistance = max(0, minimumDistance)
    }

    /// Takes a touch only when the finger moves along `axis`; see `touchAxis`.
    public func touchAxis(_ axis: Axis) -> DragGesture {
        var copy = self
        copy.touchAxis = axis
        return copy
    }

    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
        var copy = self
        copy.onChangedAction = action
        return copy
    }

    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
        var copy = self
        copy.onEndedAction = action
        return copy
    }
}

enum DragGesturePriority {
    case normal
    case high
    case simultaneous
}

extension View {
    public func gesture(_ gesture: DragGesture) -> some View {
        DragGestureView(content: self, gesture: gesture, priority: .normal)
    }

    public func highPriorityGesture(_ gesture: DragGesture) -> some View {
        DragGestureView(content: self, gesture: gesture, priority: .high)
    }

    public func simultaneousGesture(_ gesture: DragGesture) -> some View {
        DragGestureView(content: self, gesture: gesture, priority: .simultaneous)
    }
}

struct DragGestureView<Content: View>: View, PrimitiveView {
    let content: Content
    let gesture: DragGesture
    let priority: DragGesturePriority

    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? DragGestureNode) ?? DragGestureNode()
        n.gesture = gesture
        n.priority = priority
        n.isEnabled = c.environment.isEnabled && c.environment.allowsHitTesting
        n.setChild(0, content, c)
        return n
    }
}

final class DragGestureNode: PassthroughNode {
    var gesture = DragGesture()
    var priority: DragGesturePriority = .normal
    var isEnabled: Bool = true
    override var takesInput: Bool { isEnabled }

    override func hitTest(_ p: Point) -> Node? {
        if let h = super.hitTest(p) { return h }
        return isEnabled && contentFrame.contains(p) ? self : nil
    }
}

/// Active drag state managed by `ViewTree` across pointerDown/pointerMoved/pointerUp/pointerExited.
@MainActor
struct ActiveDragSession {
    weak var node: DragGestureNode?
    var startLocation: Point
    var lastLocation: Point
    var isActive: Bool
}

// Files dropped onto the window from the OS file manager.

extension View {
    /// Accepts files dropped on this view's area. `action` gets the file paths
    /// ('/' separators) and the drop point in the view tree's coordinates, and
    /// returns whether it took them; if it returns false the drop goes to the
    /// next enclosing `dropDestination`. SwiftUI's is `dropDestination(for:)`
    /// with `URL`s; Polymer has no Foundation, so paths are strings.
    public func dropDestination(action: @escaping @MainActor ([String], Point) -> Bool) -> some View {
        DropView(content: self, action: action)
    }
}

struct DropView<Content: View>: View, PrimitiveView {
    let content: Content
    let action: @MainActor ([String], Point) -> Bool
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node {
        let n = (existing as? DropNode) ?? DropNode()
        n.action = action
        n.isEnabled = c.environment.isEnabled
        n.setChild(0, content, c)
        return n
    }
}

final class DropNode: PassthroughNode {
    var action: (@MainActor ([String], Point) -> Bool)?
    var isEnabled = true

    /// The whole area takes drops, not only what the content draws.
    override func hitTest(_ p: Point) -> Node? {
        if let h = super.hitTest(p) { return h }
        return contentFrame.contains(p) ? self : nil
    }
}

extension ViewTree {
    /// Delivers dropped files to the innermost `dropDestination` under `point`.
    /// Returns true when one accepted them.
    @discardableResult
    public func dropFiles(_ paths: [String], at point: Point) -> Bool {
        _ = update()
        var n = root?.hitTest(point)
        while let node = n {
            if let d = node as? DropNode, d.isEnabled, let action = d.action, action(paths, point) { return true }
            n = node.parent
        }
        return false
    }
}
