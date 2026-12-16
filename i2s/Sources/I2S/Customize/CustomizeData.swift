// What Customize stores, in the shape meimei's `customize.v2` uses (Core/CustomizeData.swift),
// so its files import unchanged: element ids are meimei's raw values, `ElementStyle` keeps its
// keys, tokens and the pane layout keep theirs. Polymer's `CustomizeState` holds it all as one
// document: styles as each element's payload, tokens and panes as named layouts. Hide, scale
// and move live in the engine's own per-element overrides (`ElementCustomization`).
import Polymer

/// Every customizable part of the main window, keyed by meimei's names.
enum CustomElement: String, CaseIterable, Sendable {
    case playerBar, nowPlayingPanel, browsePanel, libraryPanel, collectionRail, lyricsPanel, statusBar, tableHeader
    case playerTitle, playerSubtitle, playerTimes
    case nowPlayingTitle, nowPlayingArtist, nowPlayingDetails
    case libraryTitle, librarySummary, sectionLabels, sidebarRows, railRows, tableText, tableHeaderText, statusText, lyricsText
    case windowControls
    // Top bar items (i2s only).
    case sidebarToggle, searchField, toolbarButtons, transportButtons, playerSideButtons, libraryToolbar
    // Equalizer and Mini Player windows (meimei's eqGraph, eqPanels, eqLabels, miniTitle, miniArtist; the rest i2s only).
    case eqGraph, eqPanels, eqLabels, eqToolbar, miniTitle, miniArtist, miniTimes, miniCover, miniTransport
    // Player parts (i2s only): the now playing cover, the lyrics badge, the Up Next list.
    case nowPlayingCover, lyricsBadge, upNextList
    // Overlays and the Settings window (i2s only): the palette box and its rows, the section rail and the page.
    case commandPalette, paletteRows, settingsNav, settingsPage
    // The Library window and the metadata sheets (i2s only): section rail, page, editor, Get Info, duplicate review.
    case libraryNav, libraryPage, metadataEditor, getInfoSheet, duplicatesSheet
    // The Downloads window (i2s only): section rail, page, log panel.
    case downloadsNav, downloadsPage, downloadsLog
    // Page text (Albums, Artists, Profile; meimei's).
    case pageHeadings, pageTitles, pageArtists, pageDetails, pageTracks, pageFigures
    // Page sections (meimei's): each can be scaled, moved within its page, and hidden.
    case albumsLatest, albumsRecent, albumsList
    case artistsCards
    case profileHeader, profileTotals, profileTimeline
    case profileTopArtists, profileTopAlbums, profileTopTracks, profileRecent, profileDiscoveries, profileRecords
    case profileClock, profileWeekdays, profileGenres, profileDecades

    enum Kind { case panel, text, controls }

    var kind: Kind {
        switch self {
        case .playerBar, .nowPlayingPanel, .browsePanel, .libraryPanel, .collectionRail, .lyricsPanel, .statusBar, .tableHeader,
             .eqGraph, .eqPanels, .commandPalette, .settingsNav, .settingsPage,
             .libraryNav, .libraryPage, .metadataEditor, .getInfoSheet, .duplicatesSheet,
             .downloadsNav, .downloadsPage, .downloadsLog: .panel
        case .windowControls, .sidebarToggle, .searchField, .toolbarButtons, .transportButtons, .playerSideButtons, .libraryToolbar,
             .eqToolbar, .miniCover, .miniTransport, .nowPlayingCover, .upNextList: .controls
        default: page == nil ? .text : .controls
        }
    }

    /// Panels drawn by `PanelBox`, which lays their fill and gradient over the glass.
    var isGlassBox: Bool {
        switch self {
        case .playerBar, .nowPlayingPanel, .browsePanel, .libraryPanel, .collectionRail, .lyricsPanel, .statusBar, .eqGraph, .eqPanels: true
        default: false
        }
    }

    /// Parts whose position is fixed by the layout: the album cover, lyrics block, table/track
    /// list, sidebar/rail rows, shared section labels and the status/player readouts. Moving them
    /// would break the composition, so they can be restyled and scaled but never dragged; every
    /// other part can move, but snaps and stays inside its own pane (see `CustomizeSnap`).
    var isPositionPinned: Bool {
        switch self {
        case .nowPlayingCover, .miniCover, .upNextList, .lyricsText,
             .tableText, .tableHeaderText, .sidebarRows, .railRows, .sectionLabels, .eqLabels,
             .nowPlayingDetails, .playerTimes, .miniTimes, .librarySummary, .statusText:
            true
        default:
            false
        }
    }

    /// The page a section belongs to.
    var page: PageID? { PageID.allCases.first { $0.sections.contains(self) } }

    /// How a section sits in its page's flow.
    var span: SectionSpan {
        switch self {
        case .profileTopArtists, .profileTopAlbums, .profileTopTracks, .profileRecent, .profileDiscoveries, .profileRecords: .card
        case .profileClock, .profileWeekdays, .profileGenres, .profileDecades: .smallCard
        default: .full
        }
    }

    /// The `#id` it is addressed by (`--click-id`, the engine's target key).
    var key: String { "#" + rawValue }

    var label: String {
        switch self {
        case .playerBar: "player bar"
        case .nowPlayingPanel: "now playing"
        case .browsePanel: "browse"
        case .libraryPanel: "library"
        case .collectionRail: "playlists"
        case .lyricsPanel: "lyrics panel"
        case .statusBar: "status bar"
        case .tableHeader: "table header"
        case .playerTitle: "player title"
        case .playerSubtitle: "player artist"
        case .playerTimes: "player times"
        case .nowPlayingTitle: "track title"
        case .nowPlayingArtist: "track artist"
        case .nowPlayingDetails: "track details"
        case .libraryTitle: "library title"
        case .librarySummary: "library summary"
        case .sectionLabels: "section labels"
        case .sidebarRows: "browse rows"
        case .railRows: "playlist rows"
        case .tableText: "track list"
        case .tableHeaderText: "table header labels"
        case .statusText: "status text"
        case .lyricsText: "lyrics"
        case .windowControls: "window buttons"
        case .sidebarToggle: "sidebar toggle"
        case .searchField: "search field"
        case .toolbarButtons: "toolbar buttons"
        case .transportButtons: "transport"
        case .playerSideButtons: "player buttons"
        case .libraryToolbar: "library toolbar"
        case .eqGraph: "eq graph"
        case .eqPanels: "eq panels"
        case .eqLabels: "eq labels"
        case .eqToolbar: "eq toolbar"
        case .miniTitle: "mini title"
        case .miniArtist: "mini artist"
        case .miniTimes: "mini times"
        case .miniCover: "mini cover"
        case .miniTransport: "mini transport"
        case .nowPlayingCover: "cover"
        case .lyricsBadge: "lyrics badge"
        case .upNextList: "up next"
        case .commandPalette: "command palette"
        case .paletteRows: "palette results"
        case .settingsNav: "settings sections"
        case .settingsPage: "settings page"
        case .libraryNav: "library sections"
        case .libraryPage: "library page"
        case .metadataEditor: "metadata editor"
        case .getInfoSheet: "get info"
        case .duplicatesSheet: "duplicates"
        case .downloadsNav: "downloads sections"
        case .downloadsPage: "downloads page"
        case .downloadsLog: "downloads log"
        case .pageHeadings: "page headings"
        case .pageTitles: "page titles"
        case .pageArtists: "page artists"
        case .pageDetails: "page details"
        case .pageTracks: "page tracks"
        case .pageFigures: "page figures"
        case .albumsLatest: "latest addition"
        case .albumsRecent: "recently added"
        case .albumsList: "album list"
        case .artistsCards: "artist cards"
        case .profileHeader: "profile header"
        case .profileTotals: "totals"
        case .profileTimeline: "listening over time"
        case .profileTopArtists: "top artists"
        case .profileTopAlbums: "top albums"
        case .profileTopTracks: "top tracks"
        case .profileRecent: "recent listens"
        case .profileDiscoveries: "new artists"
        case .profileRecords: "records"
        case .profileClock: "time of day"
        case .profileWeekdays: "days of the week"
        case .profileGenres: "genres"
        case .profileDecades: "decades"
        }
    }

    /// Where the element lives, for the studio's element list.
    var group: String {
        if page != nil { return "page sections" }
        switch self {
        case .eqGraph, .eqPanels, .eqLabels, .eqToolbar: return "equalizer"
        case .miniTitle, .miniArtist, .miniTimes, .miniCover, .miniTransport: return "mini player"
        case .commandPalette, .paletteRows: return "command palette"
        case .settingsNav, .settingsPage: return "settings"
        case .libraryNav, .libraryPage, .metadataEditor, .getInfoSheet, .duplicatesSheet: return "library window"
        case .downloadsNav, .downloadsPage, .downloadsLog: return "downloads"
        default: break
        }
        switch kind {
        case .panel: return "panels"
        case .text: return "text"
        case .controls: return "controls"
        }
    }

    /// The panes' elements (the Elements tab lists them under their columns).
    static let panes = Set(PaneID.allCases.map(\.element))

    static let groups = ["panels", "text", "controls", "page sections", "equalizer", "mini player", "command palette",
                         "settings", "library window", "downloads"]

    /// Elements whose label or name contains `query` (case-insensitive), in the list's order.
    static func search(_ query: String) -> [CustomElement] {
        let q = query.trimmingSpaces.lowercased()
        guard !q.isEmpty else { return [] }
        return groups.flatMap { g in allCases.filter { $0.group == g } }
            .filter { $0.label.lowercased().contains(q) || $0.rawValue.lowercased().contains(q) || $0.group.contains(q) }
    }

    static func from(key: String) -> CustomElement? {
        CustomElement(rawValue: key.hasPrefix("#") ? String(key.dropFirst()) : key)
    }

    /// Text elements in the Layers tab's order.
    static let texts: [CustomElement] = [.playerTitle, .playerSubtitle, .playerTimes, .tableHeaderText, .nowPlayingTitle,
        .nowPlayingArtist, .nowPlayingDetails, .libraryTitle, .librarySummary, .sectionLabels, .sidebarRows, .railRows,
        .tableText, .statusText, .lyricsText, .pageHeadings, .pageTitles, .pageArtists, .pageDetails, .pageTracks, .pageFigures]
}

enum GradientAxis: String, Codable, CaseIterable, Sendable { case vertical, horizontal }

enum TextWeight: String, Codable, CaseIterable, Sendable { case light, regular, bold }
enum TextAlign: String, Codable, CaseIterable, Sendable { case leading, center, trailing }

/// Which sides of a panel get the custom border (meimei's OptionSet, stored as its Int).
struct BorderSides: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int
    static let top = BorderSides(rawValue: 1), bottom = BorderSides(rawValue: 2)
    static let leading = BorderSides(rawValue: 4), trailing = BorderSides(rawValue: 8)
    static let all: BorderSides = [.top, .bottom, .leading, .trailing]
}

/// One element's style; nil fields keep the design. Text fields apply to text elements, the rest to panels.
struct ElementStyle: Codable, Equatable, Sendable {
    var font: AppFontFamily?
    var sizeScale: Double?
    var weight: TextWeight?
    var color: UInt32?
    var opacity: Double?
    var tracking: Double?
    var align: TextAlign?
    var lines: Int?
    var shadow: Bool?
    var fill: UInt32?
    var fillOpacity: Double?
    var border: UInt32?
    var borderWidth: Double?
    var borderSides: BorderSides?
    var ticks: Bool?
    var padding: Double?
    var depth: Int?
    var height: Double?
    /// Studio additions (i2s only): a second fill colour the fill fades into, its direction,
    /// and the corner radius of the element.
    var gradient: UInt32?
    /// Where the gradient starts (a gradient replaces the flat `fill`, which the panel draws over it).
    var gradientFrom: UInt32?
    var gradientAxis: GradientAxis?
    var radius: Double?

    var isEmpty: Bool { self == ElementStyle() }

    /// Lenient: a field that does not decode is dropped, not the whole style.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        font = try? c.decodeIfPresent(AppFontFamily.self, forKey: .font)
        sizeScale = try? c.decodeIfPresent(Double.self, forKey: .sizeScale)
        weight = try? c.decodeIfPresent(TextWeight.self, forKey: .weight)
        color = try? c.decodeIfPresent(UInt32.self, forKey: .color)
        opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
        tracking = try? c.decodeIfPresent(Double.self, forKey: .tracking)
        align = try? c.decodeIfPresent(TextAlign.self, forKey: .align)
        lines = try? c.decodeIfPresent(Int.self, forKey: .lines)
        shadow = try? c.decodeIfPresent(Bool.self, forKey: .shadow)
        fill = try? c.decodeIfPresent(UInt32.self, forKey: .fill)
        fillOpacity = try? c.decodeIfPresent(Double.self, forKey: .fillOpacity)
        border = try? c.decodeIfPresent(UInt32.self, forKey: .border)
        borderWidth = try? c.decodeIfPresent(Double.self, forKey: .borderWidth)
        borderSides = try? c.decodeIfPresent(BorderSides.self, forKey: .borderSides)
        ticks = try? c.decodeIfPresent(Bool.self, forKey: .ticks)
        padding = try? c.decodeIfPresent(Double.self, forKey: .padding)
        depth = try? c.decodeIfPresent(Int.self, forKey: .depth)
        height = try? c.decodeIfPresent(Double.self, forKey: .height)
        gradient = try? c.decodeIfPresent(UInt32.self, forKey: .gradient)
        gradientFrom = try? c.decodeIfPresent(UInt32.self, forKey: .gradientFrom)
        gradientAxis = try? c.decodeIfPresent(GradientAxis.self, forKey: .gradientAxis)
        radius = try? c.decodeIfPresent(Double.self, forKey: .radius)
    }

    /// The fields of a studio section, for its reset.
    enum Section: CaseIterable, Sendable {
        case type, fill, border, depth
        var title: String {
            switch self {
            case .type: "Type"
            case .fill: "Fill"
            case .border: "Border"
            case .depth: "Depth and Spacing"
            }
        }
    }

    func has(_ section: Section) -> Bool {
        var cleared = self
        cleared.clear(section)
        return cleared != self
    }

    /// Fades the fill into `to` (nil: back to a flat fill of the start colour).
    mutating func setGradient(_ to: UInt32?) {
        if let to {
            if gradient == nil { gradientFrom = fill ?? 0x000000; fill = nil }
            gradient = to
        } else {
            fill = fill ?? gradientFrom
            gradient = nil; gradientFrom = nil; gradientAxis = nil
        }
    }

    mutating func clear(_ section: Section) {
        switch section {
        case .type: font = nil; sizeScale = nil; weight = nil; color = nil; opacity = nil; tracking = nil; align = nil; lines = nil; shadow = nil
        case .fill: fill = nil; fillOpacity = nil; gradient = nil; gradientFrom = nil; gradientAxis = nil; radius = nil
        case .border: border = nil; borderWidth = nil; borderSides = nil; ticks = nil
        case .depth: depth = nil; padding = nil; height = nil
        }
    }

    init() {}
}

/// The bundled type families (Resources/Fonts) and their light / regular / bold files.
enum AppFontFamily: String, Codable, CaseIterable, Sendable {
    case geistMono, jetBrainsMono, blexMono, iosevka, commitMono, monaspiceNeon
    case inter, geist, plexSans, spaceGrotesk

    var label: String {
        switch self {
        case .geistMono: "Geist Mono"
        case .jetBrainsMono: "JetBrains Mono"
        case .blexMono: "Blex Mono"
        case .iosevka: "Iosevka"
        case .commitMono: "Commit Mono"
        case .monaspiceNeon: "Monaspice Neon"
        case .inter: "Inter"
        case .geist: "Geist"
        case .plexSans: "IBM Plex Sans"
        case .spaceGrotesk: "Space Grotesk"
        }
    }

    var isMono: Bool { [.geistMono, .jetBrainsMono, .blexMono, .iosevka, .commitMono, .monaspiceNeon].contains(self) }

    /// File name in Resources/Fonts for `weight` (Commit Mono has no light face: regular).
    func file(_ weight: TextWeight) -> String {
        let (stem, ext): (String, String) = switch self {
        case .geistMono: ("GeistMono", "otf")
        case .jetBrainsMono: ("JetBrainsMono", "ttf")
        case .blexMono: ("BlexMono", "ttf")
        case .iosevka: ("Iosevka", "ttf")
        case .commitMono: ("CommitMono", "otf")
        case .monaspiceNeon: ("MonaspiceNe", "otf")
        case .inter: ("Inter", "otf")
        case .geist: ("Geist", "otf")
        case .plexSans: ("IBMPlexSans", "otf")
        case .spaceGrotesk: ("SpaceGrotesk", "otf")
        }
        let w = weight == .light && self == .commitMono ? TextWeight.regular : weight
        return "\(stem)-\(w == .light ? "Light" : w == .bold ? "Bold" : "Regular").\(ext)"
    }
}

enum GrayTone: String, Codable, CaseIterable, Sendable { case neutral, warm, cool }

/// Window-wide settings of the Global tab.
struct DesignTokens: Codable, Equatable, Sendable {
    var accent: UInt32?
    var tone: GrayTone = .neutral
    var textScale: Double = 1
    var gap: Double = 6
    var borderWidth: Double = 1
    /// Panel fill: black at this opacity (i2s's measured design is 0.55).
    var panelOpacity: Double = 0.55
    var cornerTicks = true
    var tickLength: Double = 6
    /// The family text uses unless an element picks another (nil: the design's).
    var typeface: AppFontFamily?

    static let gapRange: ClosedRange<Double> = 0...18
    static let textScaleRange: ClosedRange<Double> = 0.8...1.4

    init() {}

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DesignTokens()
        accent = try? c.decodeIfPresent(UInt32.self, forKey: .accent)
        tone = (try? c.decodeIfPresent(GrayTone.self, forKey: .tone)) ?? d.tone
        textScale = (try? c.decodeIfPresent(Double.self, forKey: .textScale)) ?? d.textScale
        gap = (try? c.decodeIfPresent(Double.self, forKey: .gap)) ?? d.gap
        borderWidth = (try? c.decodeIfPresent(Double.self, forKey: .borderWidth)) ?? d.borderWidth
        panelOpacity = (try? c.decodeIfPresent(Double.self, forKey: .panelOpacity)) ?? d.panelOpacity
        cornerTicks = (try? c.decodeIfPresent(Bool.self, forKey: .cornerTicks)) ?? d.cornerTicks
        tickLength = (try? c.decodeIfPresent(Double.self, forKey: .tickLength)) ?? d.tickLength
        typeface = try? c.decodeIfPresent(AppFontFamily.self, forKey: .typeface)
    }
}

/// The panes the columns hold.
enum PaneID: String, Codable, CaseIterable, Sendable {
    case nowPlaying, browse, library, lyrics, playlists

    var element: CustomElement {
        switch self {
        case .nowPlaying: .nowPlayingPanel
        case .browse: .browsePanel
        case .library: .libraryPanel
        case .lyrics: .lyricsPanel
        case .playlists: .collectionRail
        }
    }

    /// Takes its own height (the cover card) instead of a share of the column.
    var isIntrinsic: Bool { self == .nowPlaying }
}

/// One column: its panes top to bottom, a fixed width (nil: the default), and height weights.
struct PaneColumn: Codable, Equatable, Sendable {
    var id = UUID()
    var panes: [PaneID]
    var width: Double?
    var weights: [String: Double] = [:]

    init(panes: [PaneID], width: Double? = nil) { self.panes = panes; self.width = width }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        panes = ((try? c.decode([String].self, forKey: .panes)) ?? []).compactMap(PaneID.init(rawValue:))
        width = try? c.decodeIfPresent(Double.self, forKey: .width)
        weights = (try? c.decodeIfPresent([String: Double].self, forKey: .weights)) ?? [:]
    }

    func weight(_ pane: PaneID) -> Double { weights[pane.rawValue] ?? 1 }
}

/// Where a dragged pane lands.
enum DropTarget: Equatable { case stack(column: Int, index: Int), newColumn(index: Int) }

/// The columns of the main window.
struct PaneLayout: Codable, Equatable, Sendable {
    var columns: [PaneColumn]
    var hidden: Set<PaneID> = []

    /// i2s's design: now playing over browse, the library, the playlists; lyrics hidden until shown.
    static let standard = PaneLayout(columns: [
        PaneColumn(panes: [.nowPlaying, .browse]),
        PaneColumn(panes: [.library]),
        PaneColumn(panes: [.lyrics]),
        PaneColumn(panes: [.playlists]),
    ], hidden: [.lyrics])

    /// Default column widths (the column of the library stretches).
    static let defaultWidth = 307.0
    static func defaultWidth(of column: PaneColumn) -> Double {
        column.panes.contains(.playlists) ? 250 : defaultWidth
    }

    private enum CodingKeys: String, CodingKey { case columns, hidden }

    init(columns: [PaneColumn], hidden: Set<PaneID> = []) { self.columns = columns; self.hidden = hidden }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        columns = (try? c.decode([PaneColumn].self, forKey: .columns)) ?? Self.standard.columns
        hidden = Set(((try? c.decodeIfPresent([String].self, forKey: .hidden)) ?? []).compactMap(PaneID.init(rawValue:)))
        normalize()
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(columns, forKey: .columns)
        try c.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
    }

    func columnIndex(of pane: PaneID) -> Int? { columns.firstIndex { $0.panes.contains(pane) } }

    func isFlexible(_ column: Int) -> Bool { columns[column].panes.contains(.library) }

    mutating func move(_ pane: PaneID, to target: DropTarget) {
        guard let from = columnIndex(of: pane), let fromIndex = columns[from].panes.firstIndex(of: pane) else { return }
        let width = columns[from].panes.count == 1 ? columns[from].width : nil
        columns[from].panes.remove(at: fromIndex)
        columns[from].weights = [:]
        switch target {
        case .stack(let column, let index):
            guard columns.indices.contains(column) else { break }
            let i = (column == from && index > fromIndex) ? index - 1 : index
            columns[column].panes.insert(pane, at: min(max(0, i), columns[column].panes.count))
            columns[column].weights = [:]
        case .newColumn(let index):
            columns.insert(PaneColumn(panes: [pane], width: width), at: min(max(0, index), columns.count))
        }
        normalize()
    }

    /// Each pane once, no empty columns, every pane somewhere.
    mutating func normalize() {
        var seen = Set<PaneID>()
        for i in columns.indices { columns[i].panes = columns[i].panes.filter { seen.insert($0).inserted } }
        columns.removeAll { $0.panes.isEmpty }
        for pane in PaneID.allCases where !seen.contains(pane) { columns.append(PaneColumn(panes: [pane])) }
    }

    /// The visible panes of each column with any, in order.
    var visibleColumns: [(index: Int, panes: [PaneID])] {
        columns.indices.compactMap { i in
            let p = columns[i].panes.filter { !hidden.contains($0) }
            return p.isEmpty ? nil : (i, p)
        }
    }
}

// MARK: - Pages

/// The library pages whose sections the user can scale, move and hide (meimei PageID). Their
/// order and visibility live in Polymer's `CustomizeState` (`sectionOrder` / `visibleSections`).
enum PageID: String, CaseIterable, Sendable {
    case albums, artists, profile

    var title: String {
        switch self {
        case .albums: "Albums"
        case .artists: "Artists"
        case .profile: "Profile"
        }
    }

    /// The sections, in the design's order.
    var sections: [CustomElement] {
        switch self {
        case .albums: [.albumsLatest, .albumsRecent, .albumsList]
        case .artists: [.artistsCards]
        case .profile: [.profileHeader, .profileTotals, .profileTimeline,
                        .profileTopArtists, .profileTopAlbums, .profileTopTracks,
                        .profileRecent, .profileDiscoveries, .profileRecords,
                        .profileClock, .profileWeekdays, .profileGenres, .profileDecades]
        }
    }
}

/// How a section takes the page's width: the whole row, or a card in a grid. Neighbouring
/// cards of the same span share rows (`card`: up to three across, `smallCard`: up to four).
enum SectionSpan: Equatable, Sendable { case full, card, smallCard }
