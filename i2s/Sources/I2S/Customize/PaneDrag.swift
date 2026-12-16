// Grid-snapped pane dragging: wherever a dragged pane is released it lands on a column or a
// stack slot of the layout grid — never at an arbitrary pixel offset. While dragging, the
// window shows the snapped destination slot and a lifted preview of the pane.
import Polymer

/// A pane drag in progress: which pane is lifted, where the pointer is (in the panes' area),
/// the starting layout/frames, and the grid slot it would snap to right now.
struct PaneDragSession: Equatable {
    var pane: PaneID
    var pointer: Point
    var target: DropTarget?
    var layout: PaneLayout
    var frames: [PaneID: Rect]
}

/// The drag state lives in an observable model so only the preview overlay re-renders while a
/// pane moves; the panes themselves are not re-evaluated per pointer move.
@MainActor
@Observable
final class PaneDragModel {
    var drag: PaneDragSession?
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

/// The live drag preview, drawn over the panes: the source slot dims, the snapped destination
/// slot lights up in the accent with guide lines, and a small lifted card follows the pointer.
struct PaneDragOverlay: View {
    let model: PaneDragModel
    let fonts: UIFonts
    let gap: Double
    let info: Double
    let size: Size
    @Environment(\.theme) private var theme

    var body: some View {
        if let drag = model.drag, let target = drag.target,
           let preview = PaneDrag.preview(layout: drag.layout, moving: drag.pane, target: target,
                                          size: size, gap: gap, info: info) {
            let slot = preview.slot
            let source = drag.frames[drag.pane] ?? slot
            let accent = theme.colors.accent
            ZStack(alignment: .topLeading) {
                // The old slot dims while the pane is lifted.
                Color(white: 0, opacity: 0.42)
                    .frame(width: source.width, height: source.height)
                    .offset(x: source.minX, y: source.minY)
                // Snap guides along the destination slot's edges.
                ForEach(0..<4) { i in
                    let isVertical = i < 2
                    let position = i == 0 ? slot.minX : i == 1 ? slot.maxX : i == 2 ? slot.minY : slot.maxY
                    accent.opacity(0.6)
                        .frame(width: isVertical ? 1 : size.width, height: isVertical ? size.height : 1)
                        .offset(x: isVertical ? position : 0, y: isVertical ? 0 : position)
                }
                // The snapped destination slot.
                ZStack(alignment: .topLeading) {
                    accent.opacity(0.15)
                    Color.clear.border(accent, width: 1.5)
                    CornerBrackets(color: accent)
                    Text("\(drag.pane.label)  →  \(preview.label)")
                        .font(fonts.time)
                        .foregroundStyle(theme.colors.accentText)
                        .lineLimit(1)
                        .padding(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                        .background(accent)
                        .offset(x: 10, y: 10)
                }
                .frame(width: slot.width, height: slot.height)
                .offset(x: slot.minX, y: slot.minY)
                .accessibilityIdentifier("pane-drop-slot")
                // A lifted preview card following the pointer.
                let cardWidth = min(max(230, source.width * 0.62), 340)
                let cardHeight = min(max(104, source.height * 0.42), 190)
                let cardX = min(max(drag.pointer.x - cardWidth / 2, 0), max(0, size.width - cardWidth))
                let cardY = min(max(drag.pointer.y - 26, 0), max(0, size.height - cardHeight))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 7) {
                        GripDots(color: theme.colors.textSecondary)
                        Text(drag.pane.label).font(fonts.small).foregroundStyle(theme.colors.textPrimary)
                        Spacer()
                        Text("drag to snap").font(fonts.time).foregroundStyle(accent)
                    }
                    .padding(horizontal: 11)
                    .frame(height: 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 1, opacity: 0.06))
                    Color(white: 1, opacity: 0.06).frame(height: 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preview.label).font(fonts.small).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                        Text("\(Int(slot.width)) × \(Int(slot.height)) pt").font(fonts.time).foregroundStyle(theme.colors.textMuted)
                    }
                    .padding(EdgeInsets(top: 10, leading: 11, bottom: 0, trailing: 11))
                    Spacer(minLength: 0)
                }
                .frame(width: cardWidth, height: cardHeight, alignment: .topLeading)
                .background(Color(white: 0.07, opacity: 0.94))
                .overlay(Color.clear.border(accent, width: 1.5))
                .background(Color(white: 0, opacity: 0.35).offset(x: 0, y: 8))
                .offset(x: cardX, y: cardY)
                .accessibilityIdentifier("pane-drag-card")
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// The four L-shaped marks at a slot's corners.
private struct CornerBrackets: View {
    let color: Color
    var body: some View {
        ZStack {
            bracket(.topLeading); bracket(.topTrailing); bracket(.bottomLeading); bracket(.bottomTrailing)
        }
    }

    private func bracket(_ corner: Alignment) -> some View {
        ZStack(alignment: corner) {
            color.frame(width: 14, height: 2)
            color.frame(width: 2, height: 14)
        }
        .frame(width: 14, height: 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
    }
}

/// Two rows of three dots: the pane's drag grip.
struct GripDots: View {
    var color: Color
    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<2) { _ in
                HStack(spacing: 2) {
                    ForEach(0..<3) { _ in
                        Circle().foregroundStyle(color).frame(width: 3, height: 3)
                    }
                }
            }
        }
    }
}

/// A pane's drag handle shown in Customize mode: a rounded glass pill with six dots that
/// brightens in the accent under the pointer. Dragging it lifts the pane for grid snapping.
struct PaneGrip: View {
    let pane: PaneID
    let drag: DragGesture
    @Environment(\.theme) private var theme
    @State private var hovered = false

    var body: some View {
        ZStack {
            Capsule().foregroundStyle(Color(white: 0, opacity: hovered ? 0.82 : 0.55))
            Capsule().foregroundStyle(Color.clear)
                .border(hovered ? theme.colors.accent : Color(white: 1, opacity: 0.24), width: 1)
            GripDots(color: hovered ? theme.colors.textPrimary : theme.colors.textSecondary)
        }
        .frame(width: 46, height: 18)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .gesture(drag)
        .accessibilityIdentifier("grip-\(pane.rawValue)")
        .help("Drag to snap \(pane.label) onto the grid")
    }
}
