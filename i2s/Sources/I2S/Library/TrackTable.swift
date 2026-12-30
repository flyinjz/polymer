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
    @Environment(\.customizeStore) private var store
    @Environment(\.appActions) private var actions
    @Environment(\.textLook) private var look
    @Environment(\.customizeScale) private var scale

    /// meimei's canonical order: #, Title, then the optional columns as Settings lists them.
    nonisolated static let defaultOrder = ["track", "title", "artist", "album", "year", "time", "genre", "plays", "format", "quality"]
    /// From the reference layout (Tests/Reference/main-default.png): text starts where it does there.
    /// Year, Plays and Quality: meimei's widths.
    static let defaultWidths: [String: Double] = ["track": 58, "artist": 106, "album": 134, "year": 48, "time": 52, "genre": 86,
                                                  "plays": 48, "format": 87, "quality": 74]
    /// A group heading's row id (headings are never selected).
    nonisolated static let headingID = UUID(bytes: [UInt8](repeating: 0, count: 16))

    var body: some View {
        let store = store, actions = actions, browser = browser, player = player
        let rows = browser.tableRows
        let shown = browser.rows
        let headings = browser.headingRows
        let layout = store?.tableColumns ?? TableColumns()
        let visible = Set(["title"] + settings.visibleColumns.map(\.rawValue))
        let icons = Font.icon(settings.density.rowFontSize)
        let columns = Self.columns(layout, visible: visible, fontSize: settings.density.rowFontSize * look.textScale).map { Self.marked($0, icons: icons, hiResBadge: settings.showHiResBadge) }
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
                     // meimei: header labels 7 pt in from the column edge, cell text 12 (6 in the
                     // cell view, 4 of intercell space, 2 of text field); no scroll bars in i2s.
                     cellPadding: 12, headerPadding: 7, showsScrollBar: false)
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

    /// Columns of figures have no slack in their default width: larger row text widens them, so a
    /// time or year is never cut off. A width the user set is kept.
    static func columns(_ c: TableColumns, visible: Set<String> = Set(defaultOrder), fontSize: Double = 0) -> [TableColumn<LibraryRow>] {
        let grow = max(1, fontSize / LayoutDensity.comfortable.rowFontSize)
        return order(c).filter { visible.contains($0) }.map { id in
            let width = defaultWidths[id] ?? 80
            let figures = id == "time" || id == "year" || id == "plays"
            return column(id, width: c.widths[id] ?? (figures ? (width * grow).rounded(.up) : width))
        }
    }

    /// The cell texts, as meimei's TrackCell (plays blank at 0, quality "24/96" or "320k").
    private static func column(_ id: String, width: Double) -> TableColumn<LibraryRow> {
        func text(_ f: @escaping @MainActor (MusicTrack) -> String) -> @MainActor (LibraryRow) -> String { { $0.track.map(f) ?? "" } }
        switch id {
        case "track":
            return TableColumn("#", id: id, width: .fixed(width), alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { $0.trackNumber.map(String.init) ?? "" })
        case "title": return TableColumn("Title", id: id, width: .flexible(min: 100), value: text { $0.title })
        case "artist":
            return TableColumn("Artist", id: id, width: .fixed(width), secondary: true, value: text { $0.artist.isEmpty ? $0.displayArtist : $0.artist })
        case "album": return TableColumn("Album", id: id, width: .fixed(width), secondary: true, value: text { $0.album })
        case "year":
            return TableColumn("Year", id: id, width: .fixed(width), alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { $0.year.map(String.init) ?? "" })
        case "time":
            return TableColumn("Time", id: id, width: .fixed(width), alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { Format.clock(Int($0.duration)) })
        case "genre": return TableColumn("Genre", id: id, width: .fixed(width), secondary: true, value: text { $0.genre })
        case "plays":
            return TableColumn("Plays", id: id, width: .fixed(width), alignment: .trailing, monospacedDigits: true, secondary: true,
                               value: text { $0.plays > 0 ? "\($0.plays)" : "" })
        case "quality":
            return TableColumn("Quality", id: id, width: .fixed(width), monospacedDigits: true, secondary: true, value: text(quality))
        default: return TableColumn("Format", id: id, width: .fixed(width), secondary: true, value: text { $0.format })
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
        if t.uri != nil { return "" }                       // the service decides, song by song
        let kbps = t.duration > 0 ? Int(Double(t.size) * 8 / t.duration / 1000) : 0
        return kbps > 0 ? "\(kbps)k" : rate
    }
}
