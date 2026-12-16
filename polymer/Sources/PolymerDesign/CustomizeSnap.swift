// Snapping for moved Customize elements: text, images and controls snap to a per-element grid
// (text finer, images coarser), to their container's edges and centre, and back to their home
// position. The same machinery draws guide lines while dragging; panels snap on the layout grid
// instead (see i2s PaneDrag).
import PolymerBase
import PolymerUI

/// A guide line across the window while an element is dragged (window coordinates, points).
public struct SnapGuide: Equatable, Hashable, Sendable {
    public enum Axis: Sendable { case x, y }
    public var axis: Axis
    public var position: Double
    public init(axis: Axis, position: Double) { self.axis = axis; self.position = position }
}

/// Where a dragged element lands: the offset to apply, its final origin, the guides to show and
/// a short label for the snap ("centered", "grid 2 pt", "home", ...).
public struct ElementSnap: Equatable, Sendable {
    public var offset: Point
    public var origin: Point
    public var guides: [SnapGuide]
    public var label: String
    public var snapped: Bool
}

public enum CustomizeSnap {
    /// Keeps an element's origin inside its container so it can never be dragged out of view
    /// (an element wider than its container locks to the container's leading edge).
    public static func clamp(origin: Point, size: Size, container: Rect?) -> Point {
        guard let c = container, c.width > 0, c.height > 0 else { return origin }
        let maxX = max(c.minX, c.maxX - size.width)
        let maxY = max(c.minY, c.maxY - size.height)
        return Point(x: min(max(origin.x, c.minX), maxX), y: min(max(origin.y, c.minY), maxY))
    }

    /// Snaps a dragged element.
    /// - Parameters:
    ///   - baseOffset: the element's stored offset before this drag.
    ///   - startFrame: the element's frame (window coordinates) when the drag began.
    ///   - translation: how far the pointer moved since the drag began.
    ///   - container: the nearest clipping pane / sheet / window frame.
    ///   - grid: the snap grid step in points for this element.
    ///   - distance: how close an edge/centre/home must be to snap, in points.
    public static func result(baseOffset: Point, startFrame: Rect, translation: Size, container: Rect?,
                              grid: Double, distance: Double) -> ElementSnap {
        let step = max(1, grid)
        let rawOffset = Point(x: baseOffset.x + translation.width, y: baseOffset.y + translation.height)
        let naturalX = startFrame.minX - baseOffset.x, naturalY = startFrame.minY - baseOffset.y
        let rawX = naturalX + rawOffset.x, rawY = naturalY + rawOffset.y
        let w = startFrame.width, h = startFrame.height
        let activeX = abs(translation.width) > 0.01, activeY = abs(translation.height) > 0.01

        func stepText(_ value: Double) -> String {
            value == value.rounded() ? "\(Int(value))" : "\(value)"
        }
        func snapAxis(active: Bool, raw: Double, natural: Double, moved: Double, size: Double, isX: Bool)
            -> (origin: Double, label: String?, guide: SnapGuide?) {
            guard active else { return (raw, nil, nil) }
            // 1. Container edges and centre.
            if let c = container {
                let lo = isX ? c.minX : c.minY, mid = isX ? c.midX : c.midY, hi = isX ? c.maxX : c.maxY
                let opts: [(target: Double, line: Double, name: String)] = isX
                    ? [(lo, lo, "left edge"), (mid - size / 2, mid, "centered"), (hi - size, hi, "right edge")]
                    : [(lo, lo, "top edge"), (mid - size / 2, mid, "middle"), (hi - size, hi, "bottom edge")]
                var best: (target: Double, line: Double, name: String, d: Double)? = nil
                for o in opts {
                    let d = abs(raw - o.target)
                    if d <= distance, best == nil || d < best!.d { best = (o.target, o.line, o.name, d) }
                }
                if let b = best {
                    return (b.target, b.name, SnapGuide(axis: isX ? .x : .y, position: b.line))
                }
            }
            // 2. Back to where the element lives (offset zero).
            if abs(moved) <= distance {
                return (natural, "home", nil)
            }
            // 3. Per-element grid, anchored on the container (or the window).
            let anchor = container.map { isX ? $0.minX : $0.minY } ?? 0
            let snapped = anchor + ((raw - anchor) / step).rounded() * step
            return (snapped, "grid \(stepText(step)) pt", nil)
        }

        let sx = snapAxis(active: activeX, raw: rawX, natural: naturalX, moved: rawOffset.x, size: w, isX: true)
        let sy = snapAxis(active: activeY, raw: rawY, natural: naturalY, moved: rawOffset.y, size: h, isX: false)
        // Never leave the container: an element cannot be moved out of its pane or off the window.
        let target = Point(x: sx.origin, y: sy.origin)
        let clamped = clamp(origin: target, size: Size(width: w, height: h), container: container)
        let pinnedX = abs(clamped.x - sx.origin) > 0.05
        let pinnedY = abs(clamped.y - sy.origin) > 0.05
        var guides: [SnapGuide] = []
        if let g = sx.guide, !pinnedX { guides.append(g) }
        if let g = sy.guide, !pinnedY { guides.append(g) }
        // The label names alignment/home snaps; when both axes only snapped to the grid, say the grid.
        var parts: [String] = []
        if pinnedX || pinnedY { parts.append("locked to pane") }
        for label in [sx.label, sy.label].compactMap({ $0 }) where !label.hasPrefix("grid ") {
            let pinned = (label == sx.label && pinnedX) || (label == sy.label && pinnedY)
            if !pinned && !parts.contains(label) { parts.append(label) }
        }
        if parts.isEmpty {
            if let g = [sx.label, sy.label].compactMap({ $0 }).first(where: { $0.hasPrefix("grid ") }) { parts.append(g) }
        }
        return ElementSnap(
            offset: Point(x: clamped.x - naturalX, y: clamped.y - naturalY),
            origin: clamped,
            guides: guides,
            label: parts.joined(separator: " · "),
            snapped: activeX || activeY
        )
    }
}

/// Draws the live snap guides across the window (window coordinates). Place it as an overlay at
/// the window root; it reads `CustomizeState.snapGuides`, so only it re-evaluates during a drag.
public struct CustomizeSnapGuides: View {
    public let state: CustomizeState
    @Environment(\.theme) private var theme

    public init(state: CustomizeState) { self.state = state }

    public var body: some View {
        let guides = state.snapGuides
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if !guides.isEmpty {
                    ForEach(0..<guides.count, id: \.self) { i in
                        let g = guides[i]
                        if g.axis == .x {
                            theme.colors.accent.opacity(0.85)
                                .frame(width: 1, height: proxy.size.height)
                                .offset(x: g.position, y: 0)
                                .accessibilityIdentifier("snap-guide-\(i)")
                        } else {
                            theme.colors.accent.opacity(0.85)
                                .frame(width: proxy.size.width, height: 1)
                                .offset(x: 0, y: g.position)
                                .accessibilityIdentifier("snap-guide-\(i)")
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }
}
