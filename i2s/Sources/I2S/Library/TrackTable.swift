import Polymer

/// The track table's column order and widths from header drags (the Title column takes what is
/// left). Saved with the Customize layout, so undo and workspaces include it. Which columns show
/// is the Settings choice (`visibleColumns`, Title always).
struct TableColumns: Codable, Equatable, Sendable {
    var order: [String] = TrackTable.defaultOrder
    var widths: [String: Double] = [:]
}

/// The songs of the centre column as a `PolymerTable` (meimei TrackTableView): click selects
/// (⇧ extends, ⌘ toggles), double-click plays from there, Return plays the cursor row, Delete / ⌫
/// removes from the open manual playlist or from the library (asks first), letters type-select
/// by the sorted column (else Title). A header click sorts, a second reverses; a new section
/// opens in its own order. Header edges resize and titles drag to reorder (saved), right-click
/// opens the track menu, rows drag onto Liked Songs, a playlist or (in a manual playlist)
/// onto a row to move them before it. Settings `groupBy` adds group headings.
struct TrackTable: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    var settings: AppSettingsData = AppSettingsData()
    /// The pane's width, which the columns fit into.
    var width = Double.infinity
    @Environment(\.customizeStore) private var store
    @Environment(\.appActions) private var actions
    @Environment(\.textLook) private var look
    @Environment(\.customizeScale) private var scale
    @Environment(\.skin) private var skin

    /// meimei's canonical order: #, Title, then the optional columns as Settings lists them.
    nonisolated static let defaultOrder = ["track", "title", "artist", "album", "year", "time", "genre", "plays", "format", "quality"]
    /// The words' room in a column, each side.
    static let cellPadding = 8.0
    static let defaultWidths: [String: Double] = ["track": 42, "artist": 110, "album": 126, "year": 46, "time": 54, "genre": 84,
                                                  "plays": 48, "format": 74, "quality": 72]
    /// The columns a narrow pane leaves out, first to last. Title, artist and time always stay.
    static let leftOut = ["quality", "plays", "format", "year", "genre", "album", "track"]
    /// How narrow a column of words gets before another is left out.
    static let minWidths: [String: Double] = ["artist": 78, "album": 84, "genre": 62]
    static let minTitle = 130.0
    /// A group heading's row id (headings are never selected).
    nonisolated static let headingID = UUID(bytes: [UInt8](repeating: 0, count: 16))

    var body: some View {
        let store = store, actions = actions, browser = browser, player = player
        let rows = browser.tableRows
        let shown = browser.rows
        let headings = browser.headingRows
        let layout = store?.tableColumns ?? TableColumns()
        let inset = max(0, skin.edge - Self.cellPadding)
        let chosen = Set(["title"] + settings.visibleColumns.map(\.rawValue)), size = settings.density.rowFontSize * look.textScale
        let visible = Self.fitting(layout, chosen, fontSize: size, width: width - 2 * inset)
        let icons = Font.icon(settings.density.rowFontSize)
        let columns = Self.columns(layout, visible: visible, fontSize: size, width: width - 2 * inset).map { Self.marked($0, icons: icons, hiResBadge: settings.showHiResBadge) }
        let playing = player.current.flatMap { browser.tableRow(of: $0.id) }
        let header = TextLook(style: store?.style(.tableHeaderText) ?? ElementStyle(), textScale: look.textScale, typeface: look.typeface, variant: look.variant)
        let typeColumn = browser.sort.flatMap { s in columns.first { $0.id == s.rawValue } } ?? columns.first { $0.id == "title" }
        let manual = browser.manualPlaylist
        PolymerTable(rowCount: rows.count, row: { rows[$0] },
                     id: { rows[$0].track?.id ?? Self.headingID }, columns: columns,
                     selection: Binding(get: { browser.selection }, set: { browser.selection = $0 }),
                     sort: Binding(get: { browser.tableSort }, set: { browser.tableSort = $0 }),
                     playingRow: playing, rowHeight: settings.density.rowHeight, headerHeight: 27.5,
                     headerFont: header.font(type.mono(10.5), scale: scale), striped: settings.tableAlternatingRows,
                     columnLines: settings.tableShowGridLines, activatesOnClick: settings.playOnSingleClick,
                     contentVersion: browser.rowsVersion, dragsRows: true,
                     onActivate: { i in if let t = rows[i].track { player.open(t, in: shown, as: settings.songClick) } },
                     onColumnResize: { id, width in
                         guard id != "title", let store else { return }
                         var c = store.tableColumns
                         c.widths[id] = width
                         store.setTableColumns(c, coalesce: "table-width-" + id)
                     },
                     onColumnMove: { id, to in
                         guard let store else { return }
                         var c = store.tableColumns
                         c.order = Self.order(c)
                         let shownIDs = c.order.filter { visible.contains($0) }
                         guard shownIDs.indices.contains(to), let from = c.order.firstIndex(of: id) else { return }
                         let target = c.order.firstIndex(of: shownIDs[to]) ?? from
                         guard from != target else { return }
                         c.order.remove(at: from)
                         c.order.insert(id, at: min(max(0, target), c.order.count))
                         store.setTableColumns(c)
                     },
                     menu: { ids in
                         let own = actions?.trackMenu(ids) ?? []
                         return own + (store.map { [.divider, $0.menuEntry(.tableText)] } ?? [])
                     },
                     headings: headings, headingFont: look.font(type.bold(settings.density.rowFontSize + 0.5), scale: scale),
                     heading: { i in
                         if case .header(let title, let detail) = rows[i] { return TableHeading(title, detail: detail) }
                         return TableHeading("")
                     },
                     typeSelect: typeColumn.map { column in { i in rows[i].track == nil ? "" : column.value(rows[i]) } },
                     onDelete: { ids in actions?.deleteTracks(ids) },
                     onMoveRows: manual.map { id in { ids, before in
                         // Table rows to playlist positions: the tracks above the drop point.
                         let position = rows[..<min(before, rows.count)].reduce(0) { $0 + ($1.track == nil ? 0 : 1) }
                         browser.library.move(ids, inPlaylist: id, to: position)
                     } },
                     // meimei's header: no column lines, labels muted unless sorted by.
                     headerLines: settings.tableShowGridLines, quietHeader: true,
                     // Labels stand over their columns, and the first and last on the pane's inset; no scroll bars in i2s.
                     cellPadding: Self.cellPadding, headerPadding: Self.cellPadding, sideInset: inset, showsScrollBar: false)
            .font(look.font(type.mono(settings.density.rowFontSize), scale: scale))
    }

    /// Saved order without unknown ids, with any column it lacks where meimei puts it.
    static func order(_ c: TableColumns) -> [String] {
        var known = c.order.filter { defaultOrder.contains($0) }
        for (i, id) in defaultOrder.enumerated() where !known.contains(id) {
            let before = defaultOrder[..<i].last { known.contains($0) }
            known.insert(id, at: before.flatMap { known.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        return known
    }

    /// A column's width: the user's, else the default, larger with larger text so a time or year is never cut off.
    private static func wanted(_ id: String, _ c: TableColumns, _ fontSize: Double) -> Double {
        if let set = c.widths[id] { return set }
        let width = defaultWidths[id] ?? 80, grow = max(1, fontSize / LayoutDensity.comfortable.rowFontSize)
        return ["track", "time", "year", "plays"].contains(id) ? (width * grow).rounded(.up) : width
    }

    /// The columns there is room for: a narrow pane leaves out the least important ones rather than cut them.
    static func fitting(_ c: TableColumns, _ chosen: Set<String>, fontSize: Double, width: Double) -> Set<String> {
        var shown = chosen
        func least() -> Double { shown.reduce(0) { $0 + ($1 == "title" ? minTitle : min(wanted($1, c, fontSize), minWidths[$1] ?? .infinity)) } }
        for id in leftOut where least() > width { shown.remove(id) }
        return shown
    }

    /// The columns for a pane `width` wide. Room to spare goes to the title, artist and album (not to one the user
    /// sized); where it is short, the columns of words narrow together.
    static func columns(_ c: TableColumns, visible: Set<String> = Set(defaultOrder), fontSize: Double = 0,
                        width: Double = .infinity) -> [TableColumn<LibraryRow>] {
        let ids = order(c).filter { visible.contains($0) && $0 != "title" }
        let full = ids.reduce(minTitle) { $0 + wanted($1, c, fontSize) }
        let give = ids.reduce(0) { $0 + max(0, wanted($1, c, fontSize) - (minWidths[$1] ?? .infinity)) }
        let short = give > 0 ? min(1, max(0, full - width) / give) : 0
        return order(c).filter { visible.contains($0) }.map { id in
            let w = wanted(id, c, fontSize), narrowed = (w - max(0, w - (minWidths[id] ?? .infinity)) * short).rounded(.down)
            let share = c.widths[id] == nil ? ["title": 1.0, "artist": 0.5, "album": 0.6][id] : nil
            return column(id, width: id == "title" ? .flexible(min: 100) : share.map { .flexible(min: narrowed, weight: $0) } ?? .fixed(narrowed))
        }
    }

    /// The cell texts, as meimei's TrackCell (plays blank at 0, quality "24/96" or "320k").
    private static func column(_ id: String, width: TableColumn<LibraryRow>.Width) -> TableColumn<LibraryRow> {
        func text(_ f: @escaping @MainActor (MusicTrack) -> String) -> @MainActor (LibraryRow) -> String { { $0.track.map(f) ?? "" } }
        switch id {
        case "track":
            return TableColumn("#", id: id, width: width, alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { $0.trackNumber.map(String.init) ?? "" })
        case "title": return TableColumn("Title", id: id, width: width, value: text { $0.title })
        case "artist":
            return TableColumn("Artist", id: id, width: width, secondary: true, value: text { $0.artist.isEmpty ? $0.displayArtist : $0.artist })
        case "album": return TableColumn("Album", id: id, width: width, secondary: true, value: text { $0.album })
        case "year":
            return TableColumn("Year", id: id, width: width, alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { $0.year.map(String.init) ?? "" })
        case "time":
            return TableColumn("Time", id: id, width: width, alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { Format.clock(Int($0.duration)) })
        case "genre": return TableColumn("Genre", id: id, width: width, secondary: true, value: text { $0.genre })
        case "plays":
            return TableColumn("Plays", id: id, width: width, alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { $0.plays > 0 ? "\($0.plays)" : "" })
        case "quality":
            return TableColumn("Quality", id: id, width: width, monospacedDigits: true, secondary: true, value: text(quality))
        default: return TableColumn("Format", id: id, width: width, secondary: true, value: text { $0.format })
        }
    }

    /// meimei's cell glyphs: the playing row's speaker in place of its number, and the quality
    /// badge after the format (hi-res in the accent, other lossless files quieter, at three quarters).
    static func marked(_ column: TableColumn<LibraryRow>, icons: Font, hiResBadge: Bool) -> TableColumn<LibraryRow> {
        switch column.id {
        case "track":
            return column.marker { _, playing in playing ? TableMarker(Glyph.role("speaker.wave.2.fill"), font: icons, accent: true, replacesValue: true) : nil }
        case "format" where hiResBadge:
            let small = Font(icons.face, size: icons.size * 0.75)
            return column.marker { row, _ in
                guard let t = row.track, t.isLossless else { return nil }
                return t.isHiRes ? TableMarker(Glyph.role("badge.hires"), font: small, accent: true, opacity: 0.7)
                    : TableMarker(Glyph.role("badge.lossless"), font: small, opacity: 0.55)
            }
        default: return column
        }
    }

    /// "24/96", "16/44.1" for lossless; the bitrate ("320k") or the rate for lossy files.
    static func quality(_ t: MusicTrack) -> String {
        let khz = Double(t.sampleRate) / 1000
        let rate = khz.rounded() == khz ? String(Int(khz)) : String(Double(Int(khz * 10)) / 10)
        guard !t.isLossless else { return "\(t.bitDepth)/\(rate)" }
        let kbps = t.duration > 0 ? Int(Double(t.size) * 8 / t.duration / 1000) : 0
        return kbps > 0 ? "\(kbps)k" : rate
    }
}
