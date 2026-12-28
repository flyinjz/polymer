// Grid-snapped pane dragging: wherever a dragged pane is released it lands on a column or a
// stack slot of the layout grid, never at an arbitrary pixel offset. While dragging, the panes
// go blank and the window shows only their shapes, already in the arrangement a release gives.
import Polymer

/// A pane drag in progress. The window hides its panes while `lifted` is set; only the shapes
/// follow `target`, so moving the pointer inside one slot evaluates nothing.
@MainActor
@Observable
final class PaneDragModel {
    private(set) var lifted: PaneID?
    private(set) var target: DropTarget?
    @ObservationIgnored private(set) var layout = PaneLayout.standard
    @ObservationIgnored private(set) var frames: [PaneID: Rect] = [:]

    func lift(_ pane: PaneID, layout: PaneLayout, frames: [PaneID: Rect]) {
        self.layout = layout
        self.frames = frames
        target = nil
        lifted = pane
    }

    func aim(_ target: DropTarget?) { if target != self.target { self.target = target } }

    func drop() { lifted = nil; target = nil }
}

/// The snapped destination of a dragged pane: the new layout, every pane's frame in it, the
/// destination slot, and a short description of the slot ("new column before lyrics", ...).
struct PaneDropPreview: Equatable {
    var pane: PaneID
    var target: DropTarget
    var layout: PaneLayout
    var frames: [PaneID: Rect]
    var slot: Rect
    var label: String
}

enum PaneDrag {
    /// The grid slot `moving` would land in for a pointer at `point` (in the panes' area).
    /// Over another pane's leading or trailing quarter starts a new column there; anywhere
    /// else over the pane stacks above or below its midpoint. A point over the dragged pane
    /// itself, or outside `area`, keeps `previous` (no flicker, no free placement).
    static func target(point: Point, frames: [PaneID: Rect], layout: PaneLayout, moving: PaneID,
                       area: Size? = nil, previous: DropTarget? = nil) -> DropTarget? {
        if let area, !Rect(origin: .zero, size: area).contains(point) { return previous }
        // Over its own current slot: hold the last target (or nothing yet).
        if let own = frames[moving], own.contains(point) { return previous }
        let others = frames.filter { $0.key != moving }
        guard !others.isEmpty else { return previous }
        // The pane under the pointer; in a gap, the nearest pane's slot.
        let hit: (pane: PaneID, rect: Rect)
        if let inside = others.first(where: { $0.value.contains(point) }) {
            hit = (inside.key, inside.value)
        } else if let nearest = others.min(by: { distance(point, $0.value) < distance(point, $1.value) }) {
            hit = (nearest.key, nearest.value)
        } else {
            return previous
        }
        guard let column = layout.columnIndex(of: hit.pane),
              let index = layout.columns[column].panes.firstIndex(of: hit.pane) else { return previous }
        let rect = hit.rect
        if point.x < rect.minX + rect.width * 0.25 { return .newColumn(index: column) }
        if point.x > rect.maxX - rect.width * 0.25 { return .newColumn(index: column + 1) }
        return .stack(column: column, index: point.y < rect.midY ? index : index + 1)
    }

    /// The layout with `moving` at `target`, the frames that layout produces, and the slot the
    /// pane snaps into.
    static func preview(layout: PaneLayout, moving: PaneID, target: DropTarget, size: Size,
                        gap: Double, info: Double) -> PaneDropPreview? {
        var next = layout
        next.move(moving, to: target)
        let frames = PaneGeometry.frames(next, size: size, gap: gap, info: info)
        guard let slot = frames[moving] else { return nil }
        return PaneDropPreview(pane: moving, target: target, layout: next, frames: frames, slot: slot,
                               label: label(for: target, layout: next, moving: moving))
    }

    /// "new column before library", "stack below browse" — the destination in words.
    static func label(for target: DropTarget, layout: PaneLayout, moving: PaneID) -> String {
        switch target {
        case .newColumn(let index):
            if index + 1 < layout.columns.count, let after = layout.columns[index + 1].panes.first(where: { $0 != moving }) {
                return "new column before \(after.label)"
            }
            if index > 0, let before = layout.columns[index - 1].panes.last(where: { $0 != moving }) {
                return "new column after \(before.label)"
            }
            return "new column"
        case .stack(let column, _):
            guard layout.columns.indices.contains(column),
                  let position = layout.columns[column].panes.firstIndex(of: moving) else {
                return "snap to grid"
            }
            let panes = layout.columns[column].panes
            if position > 0 { return "stack below \(panes[position - 1].label)" }
            if position + 1 < panes.count { return "stack above \(panes[position + 1].label)" }
            return "column"
        }
    }

    private static func distance(_ p: Point, _ r: Rect) -> Double {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return dx * dx + dy * dy
    }
}

extension PaneID {
    var label: String { element.label }
}

/// What the window shows while a pane is held: every pane as a blank shape with its name, in the
/// arrangement a release would give, the held one in the accent. The shapes glide to a new
/// arrangement; frame sizes do not animate in the view tree, so a canvas draws them.
struct PaneShapes: View {
    let model: PaneDragModel
    let fonts: UIFonts
    let gap: Double
    let info: Double
    let size: Size
    @State private var motion = PaneShapesMotion()
    @Environment(\.theme) private var theme
    @Environment(\.skin) private var skin

    var body: some View {
        if let held = model.lifted {
            let preview = model.target.flatMap {
                PaneDrag.preview(layout: model.layout, moving: held, target: $0, size: size, gap: gap, info: info)
            }
            let goal = preview?.frames ?? model.frames
            let start = model.frames, motion = motion, c = theme.colors
            let radius = gap <= 0 ? 0 : skin.radius, name = fonts.title
            let fill = skin.pane == .bare ? c.textPrimary.opacity(0.05) : skin.glassTint.opacity(skin.panelOpacity)
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                Canvas { g, _ in
                    let now = motion.frames(toward: goal, from: start, at: timeline.time)
                    for pane in PaneID.allCases.filter({ $0 != held }) + [held] {
                        guard let f = now[pane] else { continue }
                        let on = pane == held, line = on ? 2.0 : 1.0, r = min(radius, f.width / 2, f.height / 2)
                        g.fill(Path(roundedRect: f, cornerRadius: r), with: .color(fill))
                        if on { g.fill(Path(roundedRect: f, cornerRadius: r), with: .color(c.accent.opacity(0.16))) }
                        let edge = Rect(x: f.minX + line / 2, y: f.minY + line / 2, width: max(0, f.width - line), height: max(0, f.height - line))
                        g.stroke(Path(roundedRect: edge, cornerRadius: max(0, r - line / 2)),
                                 with: .color(on ? c.accent : c.textPrimary.opacity(0.14)), lineWidth: line)
                        g.opacity = on ? 1 : 0.5
                        g.draw(Text(pane.label.capitalizedFirst), at: Point(x: f.midX, y: f.midY))
                        g.opacity = 1
                    }
                }
            }
            .font(Font(name.face, size: 13, fallbacks: name.fallbacks))
            .foregroundStyle(c.textPrimary)
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .accessibilityIdentifier("pane-shapes")
        }
    }
}

/// Eases the shapes from where they are to a new arrangement in `duration` seconds.
@MainActor
final class PaneShapesMotion {
    static let duration = 0.18
    private var from: [PaneID: Rect] = [:], to: [PaneID: Rect] = [:]
    private var began = 0.0

    func frames(toward goal: [PaneID: Rect], from start: [PaneID: Rect], at now: Double) -> [PaneID: Rect] {
        if to.isEmpty { from = start; to = start }
        if goal != to {
            from = current(now)
            to = goal
            began = now
        }
        return current(now)
    }

    private func current(_ now: Double) -> [PaneID: Rect] {
        let t = min(1, max(0, (now - began) / Self.duration)), e = 1 - (1 - t) * (1 - t) * (1 - t)
        guard e < 1 else { return to }
        return to.reduce(into: [:]) { out, item in
            let b = item.value, a = from[item.key] ?? b
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * e }
            out[item.key] = Rect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: mix(a.width, b.width), height: mix(a.height, b.height))
        }
    }
}
