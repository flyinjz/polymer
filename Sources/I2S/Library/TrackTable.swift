import Polymer

/// The track table's column order and widths from header drags (the Title column takes what is
/// left). Saved with the Customize layout, so undo and workspaces include it.
struct TableColumns: Codable, Equatable, Sendable {
    var order: [String] = TrackTable.defaultOrder
    var widths: [String: Double] = [:]
}

/// The songs of the centre column as a `PolymerTable`: click selects (⇧ extends, ⌘ toggles),
/// double-click or Return plays from there, a header click sorts (third click: section order),
/// header edges resize and titles drag to reorder (saved), right-click opens the track menu,
/// rows drag onto Liked Songs or a playlist.
struct TrackTable: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.customizeStore) private var store
    @Environment(\.appActions) private var actions
    @Environment(\.textLook) private var look
    @Environment(\.customizeScale) private var scale

    nonisolated static let defaultOrder = ["track", "title", "artist", "album", "time", "genre", "format"]
    /// From the reference layout (Tests/Reference/main-default.png): text starts where it does there.
    static let defaultWidths: [String: Double] = ["track": 58, "artist": 106, "album": 134, "time": 52, "genre": 86, "format": 82]

    var body: some View {
        let store = store, actions = actions, browser = browser, player = player
        let rows = browser.rows
        let layout = store?.tableColumns ?? TableColumns()
        let playing = player.current.flatMap { browser.row(of: $0.id) }
        let header = TextLook(style: store?.style(.tableHeaderText) ?? ElementStyle(), textScale: look.textScale, typeface: look.typeface)
        PolymerTable(rowCount: rows.count, row: { rows[$0] }, id: { rows[$0].id }, columns: Self.columns(layout),
                     selection: Binding(get: { browser.selection }, set: { browser.selection = $0 }),
                     sort: Binding(get: { browser.tableSort }, set: { browser.tableSort = $0 }),
                     playingRow: playing, rowHeight: 21, headerHeight: 24, headerFont: header.font(type.mono(10.5), scale: scale), striped: true,
                     contentVersion: browser.rowsVersion, dragsRows: true,
                     onActivate: { i in player.play(rows[i], in: rows) },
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
                         guard let from = c.order.firstIndex(of: id), from != to else { return }
                         c.order.remove(at: from)
                         c.order.insert(id, at: min(max(0, to), c.order.count))
                         store.setTableColumns(c)
                     },
                     menu: { ids in
                         let own = actions?.trackMenu(ids) ?? []
                         return own + (store.map { [.divider, $0.menuEntry(.tableText)] } ?? [])
                     })
            .font(look.font(type.mono(11.5), scale: scale))
    }

    /// Saved order without unknown ids, with any column it lacks at the end.
    static func order(_ c: TableColumns) -> [String] {
        let known = c.order.filter { defaultOrder.contains($0) }
        return known + defaultOrder.filter { !known.contains($0) }
    }

    static func columns(_ c: TableColumns) -> [TableColumn<MusicTrack>] {
        order(c).map { id in column(id, width: c.widths[id] ?? defaultWidths[id] ?? 80) }
    }

    private static func column(_ id: String, width: Double) -> TableColumn<MusicTrack> {
        switch id {
        case "track":
            TableColumn("#", id: id, width: .fixed(width), alignment: .trailing, monospacedDigits: true, secondary: true) {
                $0.trackNumber.map(String.init) ?? ""
            }
        case "title": TableColumn("Title", id: id, width: .flexible(min: 120)) { $0.title }
        case "artist": TableColumn("Artist", id: id, width: .fixed(width), secondary: true) { $0.artist.isEmpty ? $0.displayArtist : $0.artist }
        case "album": TableColumn("Album", id: id, width: .fixed(width), secondary: true) { $0.displayAlbum }
        case "time":
            TableColumn("Time", id: id, width: .fixed(width), alignment: .trailing, monospacedDigits: true, secondary: true) {
                Format.clock(Int($0.duration))
            }
        case "genre": TableColumn("Genre", id: id, width: .fixed(width), secondary: true) { $0.genre }
        default: TableColumn("Format", id: id, width: .fixed(width), secondary: true) { $0.format }
        }
    }
}
