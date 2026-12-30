// Table (G1): a virtualised table for very long lists (a 100k-track library).
// Only the rows that fit are built, in fixed slots that are reused as the
// table scrolls: a scroll within a row moves pixels only, a scroll past a row
// re-evaluates only the slots that get a new row (one per row scrolled). The table
// scrolls itself (wheel, keys, scroll bar look), so nothing grows with the
// row count except the app's own data.
import PolymerApp
import PolymerBase
import PolymerPlatform
import PolymerUI

/// A table column: a title, a width and how to show a row's value as text.
public struct TableColumn<Row> {
    public enum Width: Equatable, Sendable {
        /// Exactly this many points.
        case fixed(Double)
        /// At least `min` points; the space fixed columns leave is shared by `weight`.
        case flexible(min: Double, weight: Double = 1)
    }

    public var id: String
    public var title: String
    public var width: Width
    public var alignment: TextAlignment
    public var isSortable: Bool
    /// Digits all take one width (numbers, times), so columns of them line up.
    public var monospacedDigits: Bool
    /// Drawn in the secondary text colour (every column but the main one, usually).
    public var isSecondary: Bool
    public var value: @MainActor (Row) -> String
    /// A glyph drawn in the cell (a badge after the text, or in place of it on the playing row).
    public var marker: (@MainActor (Row, _ isPlaying: Bool) -> TableMarker?)?

    public init(_ title: String, id: String? = nil, width: Width = .flexible(min: 60), alignment: TextAlignment = .leading,
                sortable: Bool = true, monospacedDigits: Bool = false, secondary: Bool = false,
                value: @escaping @MainActor (Row) -> String) {
        self.id = id ?? title; self.title = title; self.width = width; self.alignment = alignment
        self.isSortable = sortable; self.monospacedDigits = monospacedDigits; self.isSecondary = secondary; self.value = value
    }

    /// The same column with a marker (see `TableMarker`).
    public func marker(_ marker: @escaping @MainActor (Row, _ isPlaying: Bool) -> TableMarker?) -> TableColumn {
        var c = self
        c.marker = marker
        return c
    }
}

/// The sort the header shows (↑ ascending, ↓ descending). The app sorts its rows when it changes.
public struct TableSort: Equatable, Hashable, Sendable {
    public var column: String
    public var ascending: Bool
    public init(column: String, ascending: Bool = true) { self.column = column; self.ascending = ascending }
}

/// A glyph in a cell: in its own font (an icon font), the accent or the muted text colour,
/// at `opacity`; `replacesValue` shows it instead of the text (a now-playing speaker), else it
/// sits at the cell's trailing edge after the text (a quality badge).
public struct TableMarker {
    public var text: String
    public var font: Font?
    public var accent: Bool
    public var opacity: Double
    public var replacesValue: Bool
    public init(_ text: String, font: Font? = nil, accent: Bool = false, opacity: Double = 1, replacesValue: Bool = false) {
        self.text = text; self.font = font; self.accent = accent; self.opacity = opacity; self.replacesValue = replacesValue
    }
}

/// A group heading row: a bold title and a quieter detail ("Album" + "12 tracks · 48:10").
public struct TableHeading: Equatable, Sendable {
    public var title: String
    public var detail: String
    public init(_ title: String, detail: String = "") { self.title = title; self.detail = detail }
}

/// Column widths for a total width: fixed ones as given, flexible ones share what is left.
public func tableColumnWidths<Row>(_ columns: [TableColumn<Row>], totalWidth: Double) -> [Double] {
    var fixed = 0.0, weights = 0.0, mins = 0.0
    for c in columns {
        switch c.width {
        case .fixed(let w): fixed += w
        case .flexible(let m, let wt): weights += wt; mins += m
        }
    }
    let spare = max(0, totalWidth - fixed - mins)
    return columns.map { c in
        switch c.width {
        case .fixed(let w): return w
        case .flexible(let m, let wt): return (m + (weights > 0 ? spare * wt / weights : 0)).rounded(.down)
        }
    }
}

/// A SwiftUI-`Table`-like list of rows by index. Selection holds row ids (they survive re-sorting).
/// Click selects, ⇧-click extends from the anchor, ⌘-click toggles, double-click (or Return) runs
/// `onActivate`; arrows (⇧ extends), Page Up/Down, Home/End and ⌘A work while it has focus.
/// Text that does not fit ends in "…". Header cells are `column-<id>` and rows `row-<index>` in the
/// element tree. With `dragsRows`, a row drags the selection (or itself) as `[ID]` to any
/// `.dropDestination(for: ID.self)`.
/// Group headings: the sorted row indices in `headings` are drawn as `heading(i)` at
/// `headingHeight`; they are not selectable and stripes restart after each. Typing letters jumps
/// to the next row whose `typeSelect` text starts with them (folded; 1 s pause starts afresh).
/// Delete / ⌫ run `onDelete`; rows dropped on a row run `onMoveRows(ids, before: index)`.
public struct PolymerTable<Row, ID: Hashable>: View {
    let rowCount: Int
    let row: @MainActor (Int) -> Row
    let rowID: @MainActor (Int) -> ID
    let columns: [TableColumn<Row>]
    @Binding var selection: Set<ID>
    @Binding var sort: TableSort?
    let playingRow: Int?
    let rowHeight: Double
    let headerHeight: Double
    let headerFont: Font?
    let dragsRows: Bool
    let striped: Bool
    let columnLines: Bool
    let activatesOnClick: Bool
    let contentVersion: Int
    let onActivate: (@MainActor (Int) -> Void)?
    let onColumnResize: (@MainActor (String, Double) -> Void)?
    let onColumnMove: (@MainActor (String, Int) -> Void)?
    let menu: (@MainActor (Set<ID>) -> [MenuEntry])?
    let headings: [Int]
    let heading: (@MainActor (Int) -> TableHeading)?
    let headingHeight: Double
    let headingFont: Font?
    let typeSelect: (@MainActor (Int) -> String)?
    let onDelete: (@MainActor (Set<ID>) -> Void)?
    let onMoveRows: (@MainActor ([ID], Int) -> Void)?
    let headerLines: Bool
    let quietHeader: Bool
    let cellPadding: Double
    let headerPadding: Double
    let sideInset: Double
    let showsScrollBar: Bool

    @State private var offset = 0.0
    @State private var viewport = Size.zero
    @State private var anchor: Int? = nil
    @State private var cursor: Int? = nil
    @State private var typed = ""
    @State private var typedAt: Duration = .zero
    @Environment(\.theme) private var theme

    /// - Parameters:
    ///   - contentVersion: bump it when row values change in place, so visible rows show the new text.
    ///   - onColumnResize / onColumnMove: header drag hooks; the app stores the new width or order.
    ///   - menu: right-click menu for the selection (a right-click on an unselected row selects it first).
    ///   - cellPadding / headerPadding: the text's inset from each side of its column, in rows and in the header.
    ///   - sideInset: room left of the first column and right of the last, in the header, the rows and the group headings;
    ///     rows still fill the whole width.
    ///   - showsScrollBar: false for an app without scroll bars (wheel, trackpad and keys still scroll).
    public init(rowCount: Int, row: @escaping @MainActor (Int) -> Row, id: @escaping @MainActor (Int) -> ID,
                columns: [TableColumn<Row>], selection: Binding<Set<ID>>, sort: Binding<TableSort?>,
                playingRow: Int? = nil, rowHeight: Double = 24, headerHeight: Double? = nil, headerFont: Font? = nil,
                striped: Bool = false, columnLines: Bool = false, activatesOnClick: Bool = false,
                contentVersion: Int = 0, dragsRows: Bool = false,
                onActivate: (@MainActor (Int) -> Void)? = nil,
                onColumnResize: (@MainActor (String, Double) -> Void)? = nil,
                onColumnMove: (@MainActor (String, Int) -> Void)? = nil,
                menu: (@MainActor (Set<ID>) -> [MenuEntry])? = nil,
                headings: [Int] = [], headingHeight: Double? = nil, headingFont: Font? = nil, heading: (@MainActor (Int) -> TableHeading)? = nil,
                typeSelect: (@MainActor (Int) -> String)? = nil,
                onDelete: (@MainActor (Set<ID>) -> Void)? = nil,
                onMoveRows: (@MainActor ([ID], Int) -> Void)? = nil,
                headerLines: Bool = true, quietHeader: Bool = false,
                cellPadding: Double = 6, headerPadding: Double = 6, sideInset: Double = 0, showsScrollBar: Bool = true) {
        self.headerLines = headerLines; self.quietHeader = quietHeader
        self.cellPadding = cellPadding; self.headerPadding = headerPadding; self.sideInset = sideInset; self.showsScrollBar = showsScrollBar
        self.rowCount = rowCount; self.row = row; self.rowID = id; self.columns = columns
        self._selection = selection; self._sort = sort; self.playingRow = playingRow
        self.rowHeight = rowHeight; self.headerHeight = headerHeight ?? rowHeight; self.headerFont = headerFont
        self.dragsRows = dragsRows; self.striped = striped; self.contentVersion = contentVersion
        self.columnLines = columnLines; self.activatesOnClick = activatesOnClick
        self.onActivate = onActivate; self.onColumnResize = onColumnResize; self.onColumnMove = onColumnMove
        self.menu = menu
        self.headings = heading == nil ? [] : headings; self.heading = heading
        self.headingHeight = headingHeight ?? rowHeight + 12; self.headingFont = headingFont
        self.typeSelect = typeSelect; self.onDelete = onDelete; self.onMoveRows = onMoveRows
    }

    private var bodyHeight: Double { max(0, viewport.height - headerHeight - 1) }
    /// Slots built: the rows that fit plus one for the partly shown row.
    private var slotCount: Int { min(rowCount, Int((bodyHeight / rowHeight).rounded(.up)) + 1) }
    private var maxOffset: Double { max(0, top(rowCount) - bodyHeight) }

    // Geometry with headings: row `i` starts at i·rowHeight plus the extra height of the headings above it.
    private var headingExtra: Double { headingHeight - rowHeight }

    /// How many headings come before row `i` (binary search; headings are sorted).
    private func headingsBefore(_ i: Int) -> Int {
        var lo = 0, hi = headings.count
        while lo < hi { let mid = (lo + hi) / 2; if headings[mid] < i { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    private func isHeading(_ i: Int) -> Bool {
        let k = headingsBefore(i)
        return k < headings.count && headings[k] == i
    }

    /// Where row `i` starts in the content.
    private func top(_ i: Int) -> Double {
        headings.isEmpty ? Double(i) * rowHeight : Double(i) * rowHeight + Double(headingsBefore(i)) * headingExtra
    }

    private func height(_ i: Int) -> Double { isHeading(i) ? headingHeight : rowHeight }

    /// The row at content position `y`.
    private func rowAt(_ y: Double) -> Int {
        if headings.isEmpty { return Int(y / rowHeight) }
        var lo = 0, hi = max(0, rowCount - 1)
        while lo < hi { let mid = (lo + hi + 1) / 2; if top(mid) <= y { lo = mid } else { hi = mid - 1 } }
        return lo
    }

    /// Stripes alternate per row and restart after each heading.
    private func isStriped(_ i: Int) -> Bool {
        guard striped else { return false }
        if headings.isEmpty { return i % 2 == 1 }
        let k = headingsBefore(i)
        return (k == 0 ? i : i - headings[k - 1] - 1) % 2 == 1
    }

    public var body: some View {
        let widths = tableColumnWidths(columns, totalWidth: viewport.width - 2 * sideInset)
        let first = rowAt(offset)
        VStack(alignment: .leading, spacing: 0) {
            header(widths).tableFont(headerFont)
            HairlineDivider()
            // The rows sit in an overlay of the space the table was given, so how many are built
            // never changes the table's size.
            Color.clear
                .overlay(
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        // Slot `s` shows the visible row whose index is `s` modulo the slot count, so a
                        // scroll past a row gives a new row to one slot; the others only move.
                        ForEach(0..<slotCount) { slot in
                            let index = first + ((slot - first % slotCount) + slotCount) % slotCount
                            slotView(index, widths: widths)
                                .offset(y: top(index) - offset)
                        }
                    }
                    .frame(height: bodyHeight, alignment: .topLeading)
                )
                .overlay(scrollBar)
                .clipped()
            .onScrollWheel { wheel in scroll(by: wheel.dy) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onSizeChange { viewport = $0; offset = min(offset, maxOffset) }
        .focusable()
        .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press) }
        .polymerCustomizable("polymer.table")
    }

    // MARK: Header

    private func header(_ widths: [Double]) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<columns.count) { i in
                TableHeaderCell(title: columns[i].title, width: widths[i], height: headerHeight, padding: headerPadding,
                                alignment: columns[i].alignment, lines: headerLines, quiet: quietHeader,
                                indicator: sort?.column == columns[i].id ? (sort!.ascending ? "↑" : "↓") : nil,
                                onSort: columns[i].isSortable ? { toggleSort(columns[i].id) } : nil,
                                onResize: onColumnResize.map { hook in { w in hook(columns[i].id, w) } },
                                onMove: onColumnMove.map { hook in { dx in hook(columns[i].id, moveTarget(i, dx: dx, widths: widths)) } })
                    .accessibilityIdentifier("column-" + columns[i].id)
            }
        }
        .padding(horizontal: sideInset)
        .frame(height: headerHeight, alignment: .leading)
    }

    private func toggleSort(_ column: String) {
        if let s = sort, s.column == column { sort = TableSort(column: column, ascending: !s.ascending) }
        else { sort = TableSort(column: column, ascending: true) }
    }

    /// Where column `i` lands after a header drag of `dx` points.
    private func moveTarget(_ i: Int, dx: Double, widths: [Double]) -> Int {
        var j = i, rest = dx
        while rest > 0, j + 1 < widths.count, rest > widths[j + 1] / 2 { rest -= widths[j + 1]; j += 1 }
        while rest < 0, j > 0, -rest > widths[j - 1] / 2 { rest += widths[j - 1]; j -= 1 }
        return j
    }

    // MARK: Rows

    @ViewBuilder
    private func slotView(_ index: Int, widths: [Double]) -> some View {
        if index < rowCount, let heading, isHeading(index) {
            TableHeadingView(index: index, version: contentVersion, height: headingHeight, heading: heading(index), titleFont: headingFont,
                             inset: sideInset > 0 ? sideInset + cellPadding : 8)
                .accessibilityIdentifier("row-\(index)")
        } else if index < rowCount {
            let id = rowID(index)
            let item = row(index)
            let selected = selection.contains(id), playing = playingRow == index, stripe = isStriped(index)
            TableRowView(index: index, version: contentVersion, widths: widths, height: rowHeight, padding: cellPadding, inset: sideInset,
                         isSelected: selected, isPlaying: playing, isStriped: stripe, columnLines: columnLines,
                         cells: TableCells(columns: columns, item: item))
                .onClick { click in clickRow(index, click) }
                .tableRowDrag(dragsRows ? { selection.contains(id) ? selectedInOrder : [id] } : nil)
                .tableRowDrop(onMoveRows.map { move in { ids in move(ids, index) } })
                .accessibilityIdentifier("row-\(index)")
                .tableRowMenu(menu.map { build in
                    { () -> [MenuEntry] in
                        if !selection.contains(id) { selection = [id]; anchor = index; cursor = index }
                        return build(selection.contains(id) ? selection : [id])
                    }
                })
        }
    }

    /// The selected ids in row order.
    private var selectedInOrder: [ID] {
        (0..<rowCount).compactMap { i in
            guard !isHeading(i) else { return nil }
            let id = rowID(i)
            return selection.contains(id) ? id : nil
        }
    }

    /// The ids of rows `a...b`, headings left out.
    private func ids(_ a: Int, _ b: Int) -> Set<ID> {
        Set((min(a, b)...max(a, b)).filter { !isHeading($0) }.map(rowID))
    }

    private func clickRow(_ index: Int, _ click: PointerClick) {
        let id = rowID(index)
        typed = ""
        if click.count >= 2 {
            selection = [id]; anchor = index; cursor = index
            onActivate?(index)
            return
        }
        if click.modifiers.contains(.shift), let a = anchor {
            selection = ids(a, index)
        } else if click.modifiers.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = index
        } else {
            selection = [id]; anchor = index
            if activatesOnClick { cursor = index; onActivate?(index); return }
        }
        cursor = index
    }

    // MARK: Scrolling and keys

    private func scroll(by dy: Double) -> Bool {
        let next = min(max(0, offset + dy), maxOffset)
        guard next != offset else { return false }
        offset = next
        return true
    }

    /// Scrolls just enough to show row `index`.
    private func reveal(_ index: Int) {
        let y = top(index), h = height(index)
        if y < offset { offset = y }
        else if y + h > offset + bodyHeight { offset = min(maxOffset, y + h - bodyHeight) }
    }

    /// The nearest row at or past `i` in `direction` that is not a heading (else the other way).
    private func selectable(_ i: Int, _ direction: Int) -> Int? {
        var j = i
        while j >= 0, j < rowCount, isHeading(j) { j += direction }
        if j >= 0, j < rowCount { return j }
        j = i
        while j >= 0, j < rowCount, isHeading(j) { j -= direction }
        return j >= 0 && j < rowCount ? j : nil
    }

    /// Type-select: the next row (from the cursor, wrapping) whose text starts with what was typed.
    /// A space with nothing typed before it is not taken, so it reaches the app (play and pause).
    private func typeSelect(_ characters: String) -> Bool {
        guard let typeSelect else { return false }
        let now = Platform.clock.uptime
        if now - typedAt > .seconds(1) { typed = "" }
        if typed.isEmpty, characters.allSatisfy({ $0 == " " }) { return false }
        typedAt = now
        let fresh = typed.isEmpty
        typed += Collation.fold(characters)
        let needle = typed
        let start = fresh ? (cursor ?? -1) + 1 : max(0, cursor ?? 0)
        for step in 0..<rowCount {
            let i = (start + step) % rowCount
            guard !isHeading(i), Collation.fold(typeSelect(i)).hasPrefix(needle) else { continue }
            selection = [rowID(i)]; anchor = i; cursor = i
            reveal(i)
            return true
        }
        return true
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard rowCount > 0 else { return .ignored }
        let page = max(1, Int(bodyHeight / rowHeight) - 1)
        let at = cursor ?? -1
        var target: Int
        switch press.key {
        case .downArrow: target = at + 1
        case .upArrow: target = at < 0 ? rowCount - 1 : at - 1
        case .pageDown: target = at + page
        case .pageUp: target = at - page
        case .home: target = 0
        case .end: target = rowCount - 1
        case .return:
            guard let c = cursor else { return .ignored }
            onActivate?(c)
            return .handled
        case .delete, .deleteForward:
            guard let onDelete, !selection.isEmpty else { return .ignored }
            onDelete(selection)
            return .handled
        default:
            if press.modifiers.contains(.command), press.characters.lowercased() == "a" {
                selection = rowCount == 0 ? [] : ids(0, rowCount - 1)
                return .handled
            }
            if press.modifiers.isDisjoint(with: [.command, .control, .option]), !press.characters.isEmpty,
               press.characters.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && $0.value < 0xF700 }),
               typeSelect(press.characters) {
                return .handled
            }
            return .ignored
        }
        let direction = target < at ? -1 : 1
        target = min(max(0, target), rowCount - 1)
        guard let row = selectable(target, direction) else { return .handled }
        target = row
        if press.modifiers.contains(.shift), let a = anchor {
            selection = ids(a, target)
        } else {
            selection = [rowID(target)]; anchor = target
        }
        cursor = target
        reveal(target)
        return .handled
    }

    @ViewBuilder
    private var scrollBar: some View {
        if showsScrollBar {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PolymerScrollBar(axis: .vertical, contentLength: top(rowCount),
                                 viewportLength: bodyHeight, offset: offset)
            }
        }
    }
}

/// A row's cells, compared by the row index and version instead of by their text (no strings are
/// made for a row whose slot did not change).
struct TableCells<Row> {
    let columns: [TableColumn<Row>]
    let item: Row
}

/// A group heading: the title in the primary colour and semibold, the detail after it, quieter.
private struct TableHeadingView: View, Equatable {
    let index: Int
    let version: Int
    let height: Double
    let heading: TableHeading
    let titleFont: Font?
    let inset: Double

    @Environment(\.theme) private var theme

    nonisolated static func == (a: TableHeadingView, b: TableHeadingView) -> Bool {
        a.index == b.index && a.version == b.version && a.height == b.height && a.inset == b.inset
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(heading.title).foregroundStyle(theme.colors.textPrimary).lineLimit(1).tableFont(titleFont)
            Text("   " + heading.detail).foregroundStyle(theme.colors.textMuted).lineLimit(1)
        }
        .padding(EdgeInsets(top: 0, leading: inset, bottom: 4, trailing: inset))
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottomLeading)
        .contentShape(Rectangle())
    }
}

private struct TableRowView<Row>: View, Equatable {
    let index: Int
    let version: Int
    let widths: [Double]
    let height: Double
    let padding: Double
    let inset: Double
    let isSelected: Bool
    let isPlaying: Bool
    let isStriped: Bool
    let columnLines: Bool
    let cells: TableCells<Row>

    @Environment(\.theme) private var theme
    /// The row the pointer is over, kept in the slot itself: moving between rows
    /// re-evaluates only the two rows that changed, not the table.
    @State private var hovered: Int? = nil
    private var isHovered: Bool { hovered == index }

    nonisolated static func == (a: TableRowView, b: TableRowView) -> Bool {
        a.index == b.index && a.version == b.version && a.widths == b.widths && a.height == b.height && a.padding == b.padding && a.inset == b.inset
            && a.isSelected == b.isSelected && a.isPlaying == b.isPlaying
            && a.isStriped == b.isStriped && a.columnLines == b.columnLines
    }

    var body: some View {
        let c = theme.colors
        let fill: Color = isSelected ? c.selection : isHovered ? c.hover : isStriped ? c.stripe : .clear
        // A rounded theme marks the row with an inset rounded fill; the edge bar would cut its corner.
        let radius = theme.radii.small
        let marked = isPlaying || (isSelected && radius <= 0)
        HStack(spacing: 0) {
            Rectangle().foregroundStyle(marked ? c.accent : .clear).frame(width: 2, height: radius > 0 ? height * 0.5 : height)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: inset))
            ForEach(0..<cells.columns.count) { i in
                let column = cells.columns[i]
                let marker = column.marker?(cells.item, isPlaying)
                // selected rows use the primary text colour: their fill is a dark accent tint, not a
                // solid bright accent, so dark-on-accent ink would vanish (especially on bright covers).
                let color = isSelected ? c.textPrimary : isPlaying ? c.accent : column.isSecondary ? c.textSecondary : c.textPrimary
                let width = max(0, widths[i] - (i == 0 ? 2 : 0))
                if let marker, marker.replacesValue {
                    markerText(marker, color: color)
                        .padding(horizontal: padding)
                        .frame(width: width, height: height, alignment: frameAlignment(column.alignment))
                        .overlay(columnLine(i))
                } else {
                    let text = Text(column.value(cells.item))
                    HStack(spacing: 4) {
                        (column.monospacedDigits ? text.monospacedDigit() : text)
                            .foregroundStyle(color)
                            .lineLimit(1)
                            .multilineTextAlignment(column.alignment)
                            .frame(maxWidth: .infinity, alignment: frameAlignment(column.alignment))
                        if let marker { markerText(marker, color: color) }
                    }
                    .padding(horizontal: padding)
                    .frame(width: width, height: height, alignment: frameAlignment(column.alignment))
                    .overlay(columnLine(i))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
        .background(ThemedSurfaceFill(color: fill, cornerRadius: radius).padding(horizontal: radius > 0 ? (inset > 0 ? inset : 6) : 0, vertical: radius > 0 ? 1 : 0))
        .animation(.easeOut(duration: 0.10), value: isHovered)
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .contentShape(Rectangle())
        .onHover { [index] inside in
            if inside { hovered = index } else if hovered == index { hovered = nil }
        }
    }

    private func frameAlignment(_ a: TextAlignment) -> Alignment {
        switch a { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }

    @ViewBuilder
    private func markerText(_ m: TableMarker, color: Color) -> some View {
        let text = Text(m.text).foregroundStyle(isSelected ? color : m.accent ? theme.colors.accent : theme.colors.textMuted)
        if let font = m.font { text.font(font).opacity(m.opacity) } else { text.opacity(m.opacity) }
    }

    /// A 1px line at the cell's right edge when the table draws column lines.
    @ViewBuilder
    private func columnLine(_ i: Int) -> some View {
        if columnLines, i < cells.columns.count - 1 {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle().foregroundStyle(theme.colors.hairline).frame(width: 1)
            }
        }
    }
}

/// Compared without its hooks: they act on the same table and column whenever the title is the same.
private struct TableHeaderCell: View, Equatable {
    let title: String
    let width: Double
    let height: Double
    let padding: Double
    let alignment: TextAlignment
    /// A 1px line at the right edge (the resize grip works either way).
    let lines: Bool
    /// Labels in the muted colour, the sorted column's in the primary one (meimei's header).
    let quiet: Bool
    let indicator: String?
    let onSort: (@MainActor () -> Void)?
    let onResize: (@MainActor (Double) -> Void)?
    let onMove: (@MainActor (Double) -> Void)?

    @Environment(\.theme) private var theme
    @State private var startWidth: Double? = nil

    nonisolated static func == (a: TableHeaderCell, b: TableHeaderCell) -> Bool {
        a.title == b.title && a.width == b.width && a.height == b.height && a.padding == b.padding && a.alignment == b.alignment && a.indicator == b.indicator
            && a.lines == b.lines && a.quiet == b.quiet
            && (a.onSort == nil) == (b.onSort == nil) && (a.onResize == nil) == (b.onResize == nil) && (a.onMove == nil) == (b.onMove == nil)
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(!quiet ? theme.colors.textSecondary : indicator != nil ? theme.colors.textPrimary : theme.colors.textMuted)
                .lineLimit(1)
            if let indicator { Text(indicator).foregroundStyle(theme.colors.accent) }
        }
        .padding(horizontal: padding)
        .frame(width: max(0, width), height: height, alignment: alignment == .trailing ? .trailing : .leading)
        .contentShape(Rectangle())
        .onTapGesture { onSort?() }
        .gesture(DragGesture(minimumDistance: 6).onEnded { v in onMove?(v.translation.width) })
        .overlay(resizeHandle)
        .frame(width: width, height: height, alignment: .leading)
    }

    /// The 1px line at the cell's right edge, with a wider invisible grip for resizing.
    private var resizeHandle: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Rectangle().foregroundStyle(lines ? theme.colors.hairline : Color(white: 0, opacity: 0.0001)).frame(width: 1, height: height)
                .padding(horizontal: 3)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        let base = startWidth ?? width
                        if startWidth == nil { startWidth = base }
                        onResize?(max(24, (base + v.translation.width).rounded()))
                    }
                    .onEnded { _ in startWidth = nil })
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func tableRowMenu(_ entries: (@MainActor () -> [MenuEntry])?) -> some View {
        if let entries { polymerContextMenu(entries) } else { self }
    }

    @ViewBuilder
    fileprivate func tableRowDrag<ID>(_ payload: (@MainActor () -> [ID])?) -> some View {
        if let payload { draggable(payload()) } else { self }
    }

    @ViewBuilder
    fileprivate func tableRowDrop<ID>(_ action: (@MainActor ([ID]) -> Void)?) -> some View {
        if let action { dropDestination(for: ID.self) { ids, _ in action(ids); return !ids.isEmpty } } else { self }
    }

    @ViewBuilder
    fileprivate func tableFont(_ font: Font?) -> some View {
        if let font { self.font(font) } else { self }
    }
}
