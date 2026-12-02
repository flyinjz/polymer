// Files dropped onto the window from the OS file manager.
import PolymerBase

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
