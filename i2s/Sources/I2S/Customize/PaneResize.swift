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

    /// Space between panes stacked in a column: one point more than the gap, as measured. With
    /// no gap the panes touch, so a zero gap is a true seamless grid (seams are drawn once).
    static func stackSpacing(_ gap: Double) -> Double { gap <= 0 ? 0 : gap + 1 }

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
            let c = layout.columns[column.index], spacing = stackSpacing(gap)
            let panes = column.panes
            // A resized column has weights for every pane: then the card takes its share too.
            let intrinsic = c.weights.isEmpty ? panes.filter(\.isIntrinsic) : []
            let flex = panes.filter { !intrinsic.contains($0) }
            let card = intrinsicHeight(width: widths[k], columnHeight: size.height, info: info)
            let free = max(0, size.height - spacing * Double(panes.count - 1) - Double(intrinsic.count) * card)
            let total = flex.reduce(0) { $0 + c.weight($1) }
            var y = 0.0
            for p in panes {
                let h = intrinsic.contains(p) ? card : (total > 0 ? free * c.weight(p) / total : 0)
                out[p] = Rect(x: x, y: y, width: widths[k], height: h.rounded())
                y += h.rounded() + spacing
            }
            x += widths[k] + gap
        }
        return out
    }
}

/// With a zero gap the panes touch and share edges: drawing every pane's own border would give a
/// double-thick line between neighbours and a half-hidden line at the window edge. This draws one
/// even grid instead: an outer frame plus a single shared line on every seam between panes.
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

    /// Disjoint rectangles: the outer frame, one vertical line per column boundary, and one
    /// horizontal line per stack boundary (inset so they meet without doubling up).
    static func seamRects(frames: [PaneID: Rect], width: Double) -> [Rect] {
        let w = max(0, width)
        guard w > 0, !frames.isEmpty else { return [] }
        let all = Array(frames.values)
        let minX = all.map(\.minX).min()!, minY = all.map(\.minY).min()!
        let maxX = all.map(\.maxX).max()!, maxY = all.map(\.maxY).max()!
        var rects: [Rect] = [
            Rect(x: minX, y: minY, width: maxX - minX, height: w),                 // top
            Rect(x: minX, y: maxY - w, width: maxX - minX, height: w),             // bottom
            Rect(x: minX, y: minY + w, width: w, height: max(0, maxY - minY - 2 * w)),     // left (between the corners)
            Rect(x: maxX - w, y: minY + w, width: w, height: max(0, maxY - minY - 2 * w)), // right
        ]
        let byColumn = Dictionary(grouping: frames, by: { $0.value.minX })
        let xs = byColumn.keys.sorted()
        if xs.count > 1 {
            for k in 1..<xs.count {
                rects.append(Rect(x: xs[k] - w, y: minY + w, width: w, height: max(0, maxY - minY - 2 * w)))
            }
        }
        for x in xs {
            let panes = byColumn[x]!.map(\.value).sorted { $0.minY < $1.minY }
            guard panes.count > 1 else { continue }
            let isFirst = x == xs.first
            let colMinX = panes.map(\.minX).min()!, colMaxX = panes.map(\.maxX).max()!
            let x0 = colMinX + (isFirst ? w : 0)
            // The rightmost `w` of every column is either the outer border or the shared vertical
            // seam; ending just before it keeps all seam rectangles disjoint (no brighter joints).
            let x1 = colMaxX - w
            for k in 0..<(panes.count - 1) {
                let boundary = panes[k].maxY
                rects.append(Rect(x: x0, y: boundary - w, width: max(0, x1 - x0), height: w))
            }
        }
        return rects
    }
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

    static let minWidth = 160.0, maxWidth = 560.0, libraryMinWidth = 360.0, minHeight = 80.0, snapDistance = 8.0

    struct Result {
        var layout: PaneLayout
        var rect: Rect
        var guides: [PaneGuide]
    }

    /// The edges of `pane` that move something: only edges shared with a neighbour.
    static func movableEdges(of pane: PaneID, layout: PaneLayout, frames: [PaneID: Rect])
        -> (horizontal: [HorizontalEdge], vertical: [VerticalEdge]) {
        let probe = PaneResize(pane: pane, frames: frames, layout: layout, gap: 0)
        guard let c = layout.columnIndex(of: pane) else { return ([], []) }
        let columns = probe.visibleColumns
        guard let pos = columns.firstIndex(of: c) else { return ([], []) }
        var h: [HorizontalEdge] = []
        if pos > 0 { h.append(.leading) }
        if pos < columns.count - 1 { h.append(.trailing) }
        let stack = probe.visiblePanes(in: c)
        var v: [VerticalEdge] = []
        if let i = stack.firstIndex(of: pane) {
            if i > 0 { v.append(.top) }
            if i < stack.count - 1 { v.append(.bottom) }
        }
        return (h, v)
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
            // Snap to another fixed column's width, so side columns can match.
            for other in columns where other != resized && !layout.isFlexible(other) {
                guard let o = columnRect(other) else { continue }
                let target = edgeFor(o.width)
                if abs(b - target) < Self.snapDistance {
                    b = target
                    result.guides.append(PaneGuide(axis: .x, position: target))
                    break
                }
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
        if snapping, let snapped = snapY(line, excluding: c) {
            line = snapped
            result.guides.append(PaneGuide(axis: .y, position: snapped))
        }
        // The pair's combined height is fixed; trade it between them.
        let pair = r.height + n.height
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

    /// The nearest top or bottom edge of a pane in another column.
    private func snapY(_ y: Double, excluding column: Int) -> Double? {
        var best: (Double, Double)?
        for (p, f) in frames where layout.columnIndex(of: p) != column {
            for candidate in [f.minY, f.maxY] {
                let d = abs(candidate - y)
                if d < Self.snapDistance, best == nil || d < best!.0 { best = (d, candidate) }
            }
        }
        return best?.1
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
