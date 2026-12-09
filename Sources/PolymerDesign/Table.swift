// Table (G1): a virtualised table for very long lists (a 100k-track library).
// Only the rows that fit are built, in fixed slots that are reused as the
// table scrolls: a scroll within a row moves pixels only, a scroll past a row
// re-evaluates only the slots that get a new row (one per row scrolled). The table
// scrolls itself (wheel, keys, scroll bar look), so nothing grows with the
// row count except the app's own data.
import PolymerApp
import PolymerBase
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

    public init(_ title: String, id: String? = nil, width: Width = .flexible(min: 60), alignment: TextAlignment = .leading,
                sortable: Bool = true, monospacedDigits: Bool = false, secondary: Bool = false,
                value: @escaping @MainActor (Row) -> String) {
        self.id = id ?? title; self.title = title; self.width = width; self.alignment = alignment
        self.isSortable = sortable; self.monospacedDigits = monospacedDigits; self.isSecondary = secondary; self.value = value
    }
}

/// The sort the header shows (↑ ascending, ↓ descending). The app sorts its rows when it changes.
public struct TableSort: Equatable, Hashable, Sendable {
    public var column: String
    public var ascending: Bool
    public init(column: String, ascending: Bool = true) { self.column = column; self.ascending = ascending }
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
    let contentVersion: Int
    let onActivate: (@MainActor (Int) -> Void)?
    let onColumnResize: (@MainActor (String, Double) -> Void)?
    let onColumnMove: (@MainActor (String, Int) -> Void)?
    let menu: (@MainActor (Set<ID>) -> [MenuEntry])?

    @State private var offset = 0.0
    @State private var viewport = Size.zero
    @State private var anchor: Int? = nil
    @State private var cursor: Int? = nil
    @State private var hovered: Int? = nil
    @Environment(\.theme) private var theme

    /// - Parameters:
    ///   - contentVersion: bump it when row values change in place, so visible rows show the new text.
    ///   - onColumnResize / onColumnMove: header drag hooks; the app stores the new width or order.
    ///   - menu: right-click menu for the selection (a right-click on an unselected row selects it first).
    public init(rowCount: Int, row: @escaping @MainActor (Int) -> Row, id: @escaping @MainActor (Int) -> ID,
                columns: [TableColumn<Row>], selection: Binding<Set<ID>>, sort: Binding<TableSort?>,
                playingRow: Int? = nil, rowHeight: Double = 24, headerHeight: Double? = nil, headerFont: Font? = nil,
                striped: Bool = false, contentVersion: Int = 0, dragsRows: Bool = false,
                onActivate: (@MainActor (Int) -> Void)? = nil,
                onColumnResize: (@MainActor (String, Double) -> Void)? = nil,
                onColumnMove: (@MainActor (String, Int) -> Void)? = nil,
                menu: (@MainActor (Set<ID>) -> [MenuEntry])? = nil) {
        self.rowCount = rowCount; self.row = row; self.rowID = id; self.columns = columns
        self._selection = selection; self._sort = sort; self.playingRow = playingRow
        self.rowHeight = rowHeight; self.headerHeight = headerHeight ?? rowHeight; self.headerFont = headerFont
        self.dragsRows = dragsRows; self.striped = striped; self.contentVersion = contentVersion
        self.onActivate = onActivate; self.onColumnResize = onColumnResize; self.onColumnMove = onColumnMove
        self.menu = menu
    }

    private var bodyHeight: Double { max(0, viewport.height - headerHeight - 1) }
    /// Slots built: the rows that fit plus one for the partly shown row.
    private var slotCount: Int { min(rowCount, Int((bodyHeight / rowHeight).rounded(.up)) + 1) }
    private var maxOffset: Double { max(0, Double(rowCount) * rowHeight - bodyHeight) }

    public var body: some View {
        let widths = tableColumnWidths(columns, totalWidth: viewport.width)
        let first = Int(offset / rowHeight)
        let frac = offset - Double(first) * rowHeight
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
                                .offset(y: Double(index - first) * rowHeight - frac)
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
                TableHeaderCell(title: columns[i].title, width: widths[i], height: headerHeight,
                                alignment: columns[i].alignment,
                                indicator: sort?.column == columns[i].id ? (sort!.ascending ? "↑" : "↓") : nil,
                                onSort: columns[i].isSortable ? { toggleSort(columns[i].id) } : nil,
                                onResize: onColumnResize.map { hook in { w in hook(columns[i].id, w) } },
                                onMove: onColumnMove.map { hook in { dx in hook(columns[i].id, moveTarget(i, dx: dx, widths: widths)) } })
                    .accessibilityIdentifier("column-" + columns[i].id)
            }
        }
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
        if index < rowCount {
            let id = rowID(index)
            let item = row(index)
            TableRowView(index: index, version: contentVersion, widths: widths, height: rowHeight,
                         isSelected: selection.contains(id), isHovered: hovered == index, isPlaying: playingRow == index,
                         isStriped: striped && index % 2 == 1,
                         cells: TableCells(columns: columns, item: item))
                .onHover { inside in
                    if inside { hovered = index } else if hovered == index { hovered = nil }
                }
                .onClick { click in clickRow(index, click) }
                .tableRowDrag(dragsRows ? { selection.contains(id) ? Array(selection) : [id] } : nil)
                .accessibilityIdentifier("row-\(index)")
                .tableRowMenu(menu.map { build in
                    { () -> [MenuEntry] in
                        if !selection.contains(id) { selection = [id]; anchor = index; cursor = index }
                        return build(selection.contains(id) ? selection : [id])
                    }
                })
        }
    }

    private func clickRow(_ index: Int, _ click: PointerClick) {
        let id = rowID(index)
        if click.count >= 2 {
            selection = [id]; anchor = index; cursor = index
            onActivate?(index)
            return
        }
        if click.modifiers.contains(.shift), let a = anchor {
            selection = Set((min(a, index)...max(a, index)).map(rowID))
        } else if click.modifiers.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            anchor = index
        } else {
            selection = [id]; anchor = index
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
        let top = Double(index) * rowHeight
        if top < offset { offset = top }
        else if top + rowHeight > offset + bodyHeight { offset = min(maxOffset, top + rowHeight - bodyHeight) }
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
        default:
            if press.modifiers.contains(.command), press.characters.lowercased() == "a" {
                selection = Set((0..<rowCount).map(rowID))
                return .handled
            }
            return .ignored
        }
        target = min(max(0, target), rowCount - 1)
        if press.modifiers.contains(.shift), let a = anchor {
            selection = Set((min(a, target)...max(a, target)).map(rowID))
        } else {
            selection = [rowID(target)]; anchor = target
        }
        cursor = target
        reveal(target)
        return .handled
    }

    @ViewBuilder
    private var scrollBar: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            PolymerScrollBar(axis: .vertical, contentLength: Double(rowCount) * rowHeight,
                             viewportLength: bodyHeight, offset: offset)
        }
    }
}

/// A row's cells, compared by the row index and version instead of by their text (no strings are
/// made for a row whose slot did not change).
struct TableCells<Row> {
    let columns: [TableColumn<Row>]
    let item: Row
}

private struct TableRowView<Row>: View, Equatable {
    let index: Int
    let version: Int
    let widths: [Double]
    let height: Double
    let isSelected: Bool
    let isHovered: Bool
    let isPlaying: Bool
    let isStriped: Bool
    let cells: TableCells<Row>

    @Environment(\.theme) private var theme

    nonisolated static func == (a: TableRowView, b: TableRowView) -> Bool {
        a.index == b.index && a.version == b.version && a.widths == b.widths && a.height == b.height
            && a.isSelected == b.isSelected && a.isHovered == b.isHovered && a.isPlaying == b.isPlaying
            && a.isStriped == b.isStriped
    }

    var body: some View {
        let c = theme.colors
        let fill: Color = isSelected ? c.selection : isHovered ? c.hover : isStriped ? c.surface : .clear
        HStack(spacing: 0) {
            Rectangle().foregroundStyle(isPlaying ? c.accent : .clear).frame(width: 2, height: height)
            ForEach(0..<cells.columns.count) { i in
                let column = cells.columns[i]
                let text = Text(column.value(cells.item))
                (column.monospacedDigits ? text.monospacedDigit() : text)
                    .foregroundStyle(isSelected ? c.accentText : isPlaying ? c.accent : column.isSecondary ? c.textSecondary : c.textPrimary)
                    .lineLimit(1)
                    .multilineTextAlignment(cells.columns[i].alignment)
                    .padding(horizontal: 6)
                    .frame(width: max(0, widths[i] - (i == 0 ? 2 : 0)), height: height, alignment: frameAlignment(cells.columns[i].alignment))
            }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
        .background(ThemedSurfaceFill(color: fill, cornerRadius: 0))
        .contentShape(Rectangle())
    }

    private func frameAlignment(_ a: TextAlignment) -> Alignment {
        switch a { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
}

/// Compared without its hooks: they act on the same table and column whenever the title is the same.
private struct TableHeaderCell: View, Equatable {
    let title: String
    let width: Double
    let height: Double
    let alignment: TextAlignment
    let indicator: String?
    let onSort: (@MainActor () -> Void)?
    let onResize: (@MainActor (Double) -> Void)?
    let onMove: (@MainActor (Double) -> Void)?

    @Environment(\.theme) private var theme
    @State private var startWidth: Double? = nil

    nonisolated static func == (a: TableHeaderCell, b: TableHeaderCell) -> Bool {
        a.title == b.title && a.width == b.width && a.height == b.height && a.alignment == b.alignment && a.indicator == b.indicator
            && (a.onSort == nil) == (b.onSort == nil) && (a.onResize == nil) == (b.onResize == nil) && (a.onMove == nil) == (b.onMove == nil)
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
            if let indicator { Text(indicator).foregroundStyle(theme.colors.accent) }
        }
        .padding(horizontal: 6)
        .frame(width: max(0, width - 1), height: height, alignment: alignment == .trailing ? .trailing : .leading)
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
            Rectangle().foregroundStyle(theme.colors.hairline).frame(width: 1, height: height)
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
    fileprivate func tableFont(_ font: Font?) -> some View {
        if let font { self.font(font) } else { self }
    }
}
