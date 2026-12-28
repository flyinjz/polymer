// The main window's pane geometry as a pure function of the layout and the columns' area, and a
// free resize of one pane from an edge (meimei's PaneResize): panes keep usable minimum sizes,
// the library keeps room, and edges snap to other panes' edges and to other columns' widths.
// Both are plain values, so a self-test checks them without a window.
import Polymer

enum PaneGeometry {
    /// Height of the now-playing card, the one pane with its own height (meimei `WeightedStack`):
    /// its natural height (cover as wide as the pane allows, then the details) up to 60% of the
    /// column. meimei's column is 1 pt shorter than this area (measured: a 375 pt card in a 780 pt window).
    static func intrinsicHeight(width: Double, columnHeight: Double, info: Double) -> Double {
        let natural = 12 + min(width - 24, NowPlayingPanel.maxArtwork).rounded(.down) + info
        return min(natural, (0.6 * (columnHeight - 1)).rounded(.down))
    }

    /// The frame of every visible pane inside an area of `size`.
    /// `info`: the height of the details under the now-playing cover (`NowPlayingPanel.infoHeight`; 89 playing).
    static func frames(_ layout: PaneLayout, size: Size, gap: Double,
                       info: Double = 89) -> [PaneID: Rect] {
        let columns = layout.visibleColumns
        guard !columns.isEmpty else { return [:] }
        var flexible = columns.firstIndex { layout.isFlexible($0.index) } ?? columns.count - 1
        if !columns.indices.contains(flexible) { flexible = columns.count - 1 }
        var widths = columns.map { layout.columns[$0.index].width ?? PaneLayout.defaultWidth(of: layout.columns[$0.index]) }
        let fixed = widths.enumerated().reduce(0) { $0 + ($1.offset == flexible ? 0 : $1.element) }
        let room = size.width - gap * Double(columns.count - 1)
        widths[flexible] = max(0, room - fixed)
        // A narrow window: the fixed columns give up width (down to their minimum, evenly by what
        // they can spare) before the flexible one goes below its own minimum.
        let want = min(PaneResize.libraryMinWidth, max(0, room - PaneResize.minWidth * Double(columns.count - 1)))
        if widths[flexible] < want {
            let spare = widths.indices.filter { $0 != flexible }.map { max(0, widths[$0] - PaneResize.minWidth) }
            let total = spare.reduce(0, +)
            if total > 0 {
                let take = min(total, want - widths[flexible])
                var j = 0
                for i in widths.indices where i != flexible {
                    widths[i] = (widths[i] - take * spare[j] / total).rounded()
                    j += 1
                }
                widths[flexible] = max(0, room - widths.enumerated().reduce(0) { $0 + ($1.offset == flexible ? 0 : $1.element) })
            }
        }
        var out: [PaneID: Rect] = [:]
        var x = 0.0
        for (k, column) in columns.enumerated() {
            let c = layout.columns[column.index], spacing = gap
            let panes = column.panes
            // A resized column has weights for every pane: then the card takes its share too.
            let intrinsic = c.weights.isEmpty ? panes.filter(\.isIntrinsic) : []
            let flex = panes.filter { !intrinsic.contains($0) }
            let card = intrinsicHeight(width: widths[k], columnHeight: size.height, info: info)
            let free = max(0, size.height - spacing * Double(panes.count - 1) - Double(intrinsic.count) * card)
            let total = flex.reduce(0) { $0 + c.weight($1) }
            var y = 0.0
            for (i, p) in panes.enumerated() {
                // The last pane takes what is left, so every column ends on the same line.
                let share = intrinsic.contains(p) ? card : (total > 0 ? free * c.weight(p) / total : 0)
                let h = i == panes.count - 1 ? max(0, size.height - y) : share.rounded()
                out[p] = Rect(x: x, y: y, width: widths[k], height: h)
                y += h + spacing
            }
            x += widths[k] + gap
        }
        return out
    }
}

/// With a zero gap the panes touch: each boundary between two of them gets one shared line. The
/// lines above and below the panes belong to the window's rows, so nothing doubles.
struct PaneSeams: View {
    let frames: [PaneID: Rect]
    let width: Double
    let color: Color

    var body: some View {
        let rects = Self.seamRects(frames: frames, width: width)
        Canvas { g, _ in
            var path = Path()
            for r in rects { path.elements += Path(rect: r).elements }
            g.fill(path, with: .color(color))
        }
        .allowsHitTesting(false)
        .accessibilityIdentifier("pane-seams")
    }

    /// Disjoint rectangles: one vertical line per column boundary and one horizontal line per
    /// stack boundary, ending where the vertical ones begin.
    static func seamRects(frames: [PaneID: Rect], width w: Double) -> [Rect] {
        guard w > 0, !frames.isEmpty else { return [] }
        let columns = Dictionary(grouping: frames.values, by: \.minX).sorted { $0.key < $1.key }
            .map { $0.value.sorted { $0.minY < $1.minY } }
        var rects: [Rect] = []
        for (k, panes) in columns.enumerated() {
            let last = k == columns.count - 1, first = panes[0], bottom = panes[panes.count - 1].maxY
            let edge = first.maxX - (last ? 0 : w)
            if !last { rects.append(Rect(x: edge, y: first.minY, width: w, height: bottom - first.minY)) }
            for p in panes.dropLast() { rects.append(Rect(x: p.minX, y: p.maxY - w, width: edge - p.minX, height: w)) }
        }
        return rects
    }
}

/// A line two panes share, which drags to resize them: a column's trailing edge (named by its top
/// pane) or the bottom of a pane with another under it.
struct PaneBoundary: Hashable {
    enum Kind { case column, stack }
    var pane: PaneID
    var kind: Kind
    /// The area that takes the pointer: the gap, at least `minHit` across.
    var strip: Rect

    static let minHit = 8.0

    var id: String { "resize-\(pane.rawValue)-\(kind == .column ? "trailing" : "bottom")" }

    static func all(layout: PaneLayout, frames: [PaneID: Rect], gap: Double) -> [PaneBoundary] {
        let columns = layout.visibleColumns.map { $0.panes.filter { frames[$0] != nil } }.filter { !$0.isEmpty }
        let across = max(minHit, gap)
        var out: [PaneBoundary] = []
        for (k, panes) in columns.enumerated() {
            let top = frames[panes[0]]!, bottom = frames[panes[panes.count - 1]]!
            for p in panes.dropLast() {
                let f = frames[p]!
                out.append(PaneBoundary(pane: p, kind: .stack, strip: Rect(x: f.minX, y: f.maxY + (gap - across) / 2, width: f.width, height: across)))
            }
            if k < columns.count - 1 {
                out.append(PaneBoundary(pane: panes[0], kind: .column,
                                        strip: Rect(x: top.maxX + (gap - across) / 2, y: top.minY, width: across, height: bottom.maxY - top.minY)))
            }
        }
        return out
    }

    /// The layout with this boundary back where the design puts it (a double click).
    func reset(_ layout: PaneLayout) -> PaneLayout {
        var l = layout
        guard let c = l.columnIndex(of: pane) else { return l }
        switch kind {
        case .stack: l.columns[c].weights = [:]
        case .column:
            let visible = l.visibleColumns.map(\.index)
            guard let k = visible.firstIndex(of: c), k + 1 < visible.count else { return l }
            l.columns[l.isFlexible(c) ? visible[k + 1] : c].width = nil
        }
        return l
    }
}

/// A line a resized pane's edge locked on to.
struct PaneGuide: Equatable, Hashable, Sendable {
    enum Axis: Sendable { case x, y }
    var axis: Axis
    var position: Double
}

enum HorizontalEdge: Sendable { case leading, trailing }
enum VerticalEdge: Sendable { case top, bottom }

struct PaneResize {
    var pane: PaneID
    var horizontal: HorizontalEdge?
    var vertical: VerticalEdge?
    /// Pane frames when the drag began (visible panes only).
    var frames: [PaneID: Rect]
    var layout: PaneLayout
    var gap: Double
    /// The height of the now-playing details, for the card's natural height.
    var info = 89.0

    static let minWidth = 160.0, maxWidth = 560.0, libraryMinWidth = 360.0, minHeight = 80.0, snapDistance = 12.0

    struct Result {
        var layout: PaneLayout
        var rect: Rect
        var guides: [PaneGuide]
    }

    /// The layout after dragging by (`dx`, `dy`); `snapping` off is ⌥ held.
    func apply(dx: Double, dy: Double, snapping: Bool = true) -> Result {
        var result = Result(layout: layout, rect: frames[pane] ?? .zero, guides: [])
        guard let r = frames[pane], let c = layout.columnIndex(of: pane) else { return result }
        if let horizontal { resizeWidth(c, r, horizontal, dx, snapping, &result) }
        if let vertical { resizeHeight(c, r, vertical, dy, snapping, &result) }
        return result
    }

    private func resizeWidth(_ c: Int, _ r: Rect, _ edge: HorizontalEdge, _ dx: Double, _ snapping: Bool, _ result: inout Result) {
        let columns = visibleColumns
        guard let pos = columns.firstIndex(of: c) else { return }
        let neighborPos = edge == .trailing ? pos + 1 : pos - 1
        guard columns.indices.contains(neighborPos) else { return }
        // The fixed column on this boundary changes; the library absorbs it.
        let resized = layout.isFlexible(c) ? columns[neighborPos] : c
        guard let rr = columnRect(resized), let library = libraryColumnRect else { return }
        let own = resized == c
        func widthAt(_ b: Double) -> Double {
            switch (own, edge) {
            case (true, .trailing): b - rr.minX
            case (true, .leading): rr.maxX - b
            case (false, .trailing): rr.maxX - (b + gap)
            case (false, .leading): (b - gap) - rr.minX
            }
        }
        func edgeFor(_ w: Double) -> Double {
            switch (own, edge) {
            case (true, .trailing): rr.minX + w
            case (true, .leading): rr.maxX - w
            case (false, .trailing): rr.maxX - w - gap
            case (false, .leading): rr.minX + w + gap
            }
        }
        let upper = min(Self.maxWidth, rr.width + max(0, library.width - Self.libraryMinWidth))
        var b = (edge == .trailing ? r.maxX : r.minX) + dx
        if snapping {
            // The design's width for this column, and the other fixed columns' widths, so sides can match.
            var widths = [PaneLayout.defaultWidth(of: layout.columns[resized])]
            for other in columns where other != resized && !layout.isFlexible(other) { if let o = columnRect(other) { widths.append(o.width) } }
            if let target = nearest(widths.map(edgeFor), to: b) {
                b = target
                result.guides.append(PaneGuide(axis: .x, position: target))
            }
        }
        let width = min(upper, max(Self.minWidth, widthAt(b))).rounded()
        result.layout.columns[resized].width = width
        let landed = edgeFor(width)
        if edge == .trailing {
            result.rect.size.width = landed - r.minX
        } else {
            result.rect.origin.x = landed
            result.rect.size.width = r.maxX - landed
        }
        result.guides.removeAll { $0.axis == .x && abs($0.position - landed) > 0.5 }
    }

    private func resizeHeight(_ c: Int, _ r: Rect, _ edge: VerticalEdge, _ dy: Double, _ snapping: Bool, _ result: inout Result) {
        let stack = visiblePanes(in: c)
        guard let i = stack.firstIndex(of: pane) else { return }
        let j = edge == .bottom ? i + 1 : i - 1
        guard stack.indices.contains(j), let n = frames[stack[j]] else { return }
        var line = (edge == .bottom ? r.maxY : r.minY) + dy
        // The pair's combined height is fixed; trade it between them.
        let pair = r.height + n.height
        if snapping {
            func lineFor(_ mine: Double) -> Double { edge == .bottom ? r.minY + mine : r.maxY - mine }
            // Equal halves, the cover's natural height, and the panes' edges in other columns.
            var lines = [lineFor((pair / 2).rounded())]
            let height = (frames.values.map(\.maxY).max() ?? 0)
            let card = PaneGeometry.intrinsicHeight(width: r.width, columnHeight: height, info: info)
            if pane.isIntrinsic { lines.append(lineFor(card)) }
            if stack[j].isIntrinsic { lines.append(lineFor(pair - card)) }
            for (p, f) in frames where layout.columnIndex(of: p) != c { lines += [f.minY, f.maxY] }
            if let target = nearest(lines, to: line) {
                line = target
                result.guides.append(PaneGuide(axis: .y, position: target))
            }
        }
        var mine = edge == .bottom ? line - r.minY : r.maxY - line
        mine = min(pair - Self.minHeight, max(Self.minHeight, mine)).rounded()
        // Weights in points: every pane in the column at its current height.
        for p in stack { result.layout.columns[c].weights[p.rawValue] = frames[p]?.height ?? 0 }
        result.layout.columns[c].weights[pane.rawValue] = mine
        result.layout.columns[c].weights[stack[j].rawValue] = pair - mine
        if edge == .bottom {
            result.rect.size.height = mine
        } else {
            result.rect.origin.y = r.maxY - mine
            result.rect.size.height = mine
        }
        let landed = edge == .bottom ? result.rect.maxY : result.rect.minY
        result.guides.removeAll { $0.axis == .y && abs($0.position - landed) > 0.5 }
    }

    /// The detent nearest `x`, when it is within reach.
    private func nearest(_ detents: [Double], to x: Double) -> Double? {
        detents.filter { abs($0 - x) < Self.snapDistance }.min { abs($0 - x) < abs($1 - x) }
    }

    var visibleColumns: [Int] { layout.columns.indices.filter { !visiblePanes(in: $0).isEmpty } }

    func visiblePanes(in column: Int) -> [PaneID] { layout.columns[column].panes.filter { frames[$0] != nil } }

    private func columnRect(_ column: Int) -> Rect? {
        let rects = visiblePanes(in: column).compactMap { frames[$0] }
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    private var libraryColumnRect: Rect? { layout.columnIndex(of: .library).flatMap(columnRect) }
}
