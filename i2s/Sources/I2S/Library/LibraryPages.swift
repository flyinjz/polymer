// STATUS (wave 4, 2026-12-10): DONE Albums / Artists pages, album header, artist avatar + strip,
// profile (Profile/ProfilePage), listen history + tracker + stats, back/forward slide, page sections
// in Customize order, self-tests history listen-tracker profile pages pages-5k, screens main-albums*,
// main-artists*, main-artist, main-profile*. GAPS: no tooltip per chart bar, no cover shadows, a single
// click on an artist card's top track does not open the artist (double-click plays). NEXT: compare screens to refs.
import Polymer

// Ported from meimei macOS/Views/Library/LibraryPages.swift: the Albums and Artists pages of
// the library pane. Differences forced by Polymer: covers cast no shadow (Polymer shadows are
// text only), the artist's fanned records are offset rather than rotated, titles brighten
// instead of underlining under the pointer, and "labels when they fit" is decided from the
// width (no ViewThatFits). The album list and the artist grid are lazy: only what scrolls into
// view is built (self-test `pages-5k`).

// MARK: - Derived data

/// What the Albums and Artists pages show, worked out once per change of the library.
@MainActor
final class LibraryPagesModel {
    struct Album: Identifiable, Equatable {
        var id: String { group.key }
        let group: MusicAlbum
        let tracks: [MusicTrack]
        let genre: String
        let added: Date
        let plays: Int
        /// "FLAC 24/96", "MP3 320".
        let quality: String

        nonisolated static func == (a: Album, b: Album) -> Bool { a.group == b.group && a.plays == b.plays && a.tracks == b.tracks }
    }

    struct Artist: Identifiable, Equatable {
        var id: String { name }
        let name: String
        /// Newest first.
        let albums: [Album]
        let trackCount: Int
        let duration: Double
        let genre: String
        let topTracks: [MusicTrack]
        let allTracks: [MusicTrack]
    }

    private static var cache: (library: ObjectIdentifier, revision: Int, model: LibraryPagesModel)?

    /// The model for `library` as it is now (built again only after it changed).
    static func of(_ library: MusicLibrary) -> LibraryPagesModel {
        let id = ObjectIdentifier(library)
        if let c = cache, c.library == id, c.revision == library.revision { return c.model }
        let m = LibraryPagesModel(library)
        cache = (id, library.revision, m)
        return m
    }

    let albums: [Album]
    let artists: [Artist]
    private var sortedCache: [AlbumSort: [Album]] = [:]

    private init(_ library: MusicLibrary) {
        var albums: [Album] = []
        albums.reserveCapacity(library.albums.count)
        for g in library.albums {
            let tracks = g.trackIDs.compactMap { library.track(id: $0) }
            var best: MusicTrack?
            var added = Date(timeIntervalSinceReferenceDate: -.greatestFiniteMagnitude)
            var plays = 0
            for t in tracks {
                if best.map({ Self.rank($0) < Self.rank(t) }) ?? true { best = t }
                if added < t.added { added = t.added }
                plays += t.plays
            }
            let genre = tracks.first?.genre ?? ""
            albums.append(Album(group: g, tracks: tracks, genre: genre == "Unknown" ? "" : genre, added: added, plays: plays,
                                quality: best.map(Self.quality) ?? ""))
        }
        self.albums = albums
        var byArtist: [String: [Album]] = [:]
        for a in albums { byArtist[Collation.fold(a.group.artist), default: []].append(a) }
        var tracksByArtist: [String: [MusicTrack]] = [:]
        for t in library.tracks { tracksByArtist[Collation.fold(t.displayArtist), default: []].append(t) }
        artists = library.artists.map { a in
            let key = Collation.fold(a.name)
            let list = (byArtist[key] ?? []).sorted { ($0.group.year ?? 0) > ($1.group.year ?? 0) }
            let tracks = tracksByArtist[key] ?? list.flatMap(\.tracks)
            var genres: [String: Int] = [:]
            for t in tracks where t.genre != "Unknown" && !t.genre.isEmpty { genres[t.genre, default: 0] += 1 }
            let genre = genres.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? ""
            return Artist(name: a.name, albums: list, trackCount: tracks.count, duration: tracks.reduce(0) { $0 + $1.duration }, genre: genre,
                          topTracks: Array(tracks.enumerated().sorted { $0.element.plays != $1.element.plays ? $0.element.plays > $1.element.plays : $0.offset < $1.offset }
                                            .prefix(3).map(\.element)),
                          allTracks: tracks)
        }
    }

    /// The albums in `sort`'s order (kept until the library changes).
    func sorted(_ sort: AlbumSort) -> [Album] {
        if let s = sortedCache[sort] { return s }
        let s = sort.sorted(albums)
        sortedCache[sort] = s
        return s
    }

    private static func rank(_ t: MusicTrack) -> (Int, Int, Int, Int) { (t.isLossless ? 1 : 0, t.bitDepth, t.sampleRate, kbps(t)) }

    /// The bit rate of a compressed file from its size and length (0 when unknown).
    static func kbps(_ t: MusicTrack) -> Int { t.duration > 0 && t.size > 0 ? Int((Double(t.size) * 8 / t.duration / 1000).rounded()) : 0 }

    static func quality(_ t: MusicTrack) -> String {
        if t.isLossless { return "\(t.format) \(t.bitDepth)/\(khz(Double(t.sampleRate)))" }
        let k = kbps(t)
        return k > 0 ? "\(t.format) \(k)" : t.format
    }

    static func khz(_ rate: Double) -> String {
        let k = rate / 1000
        return k == k.rounded() ? "\(Int(k))" : Format.decimal(k, places: 1)
    }

    static func runtime(_ s: Double) -> String {
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60) hr \(m % 60) min" : "\(m) min"
    }
}

enum AlbumSort: String, CaseIterable, Sendable {
    case added = "Recently added", year = "Year", artist = "Artist", title = "Title", length = "Length"

    @MainActor func sorted(_ albums: [LibraryPagesModel.Album]) -> [LibraryPagesModel.Album] {
        let indexed = Array(albums.enumerated())
        func stable(_ before: (LibraryPagesModel.Album, LibraryPagesModel.Album) -> Bool?) -> [LibraryPagesModel.Album] {
            indexed.sorted { before($0.element, $1.element) ?? ($0.offset < $1.offset) }.map(\.element)
        }
        switch self {
        case .added: return stable { $0.added == $1.added ? nil : $0.added > $1.added }
        case .year: return stable { ($0.group.year ?? 0) == ($1.group.year ?? 0) ? nil : ($0.group.year ?? 0) > ($1.group.year ?? 0) }
        case .artist: return stable {
            let c = SortNames.compare($0.group.artist, $1.group.artist)
            if c != .equal { return c == .less }
            return ($0.group.year ?? 0) == ($1.group.year ?? 0) ? nil : ($0.group.year ?? 0) < ($1.group.year ?? 0)
        }
        case .title: return stable { let c = SortNames.compare($0.group.title, $1.group.title); return c == .equal ? nil : c == .less }
        case .length: return stable { $0.group.duration == $1.group.duration ? nil : $0.group.duration > $1.group.duration }
        }
    }
}

/// Icons the pages use beyond the panels'.
@MainActor
enum PageGlyph {
    static var chevronUp: String { IconTheme.shared.glyph("chevron.up", 0xF0143) }
    static var chevronLeft: String { IconTheme.shared.glyph("chevron.left", 0xF0141) }
    static var pencil: String { IconTheme.shared.glyph("pencil", 0xF03EB) }
    static var shieldCheck: String { IconTheme.shared.glyph("shield.check", 0xF0565) }
    static var shieldAlert: String { IconTheme.shared.glyph("shield.alert", 0xF0ECC) }
    static var disc: String { IconTheme.shared.glyph("opticaldisc", 0xF0025) }
    static var person: String { IconTheme.shared.glyph("person.fill", 0xF0004) }
}

// MARK: - Albums

/// The latest addition as a spread, a shelf of what's new, then every album as a row with its
/// tracklist showing, sorted from a menu; clicking a row folds its tracklist away (and back).
/// Each of the three is a section the user can scale, move and hide in Customize.
struct AlbumsPage: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    var striped = true
    @State private var sort: AlbumSort = .added
    /// Albums whose tracklist is folded away; every other one shows its tracks.
    @State private var closed: Set<String> = []
    @Environment(\.customizeStore) private var store

    var body: some View {
        let model = LibraryPagesModel.of(browser.library)
        let byAdded = model.sorted(.added)
        let sections = store?.sections(.albums) ?? PageID.albums.sections
        return GeometryReader { geo in
            // The pane can be narrow or wide; sections lay themselves out for the room there is.
            let width = max(0, geo.size.width - 44)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(sections, id: \.self) { section in
                        sectionView(section, model: model, byAdded: byAdded, width: width).pageSection(section)
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .pageBackgroundMenu { pageMenu(model.albums) }
            }
        }
        .accessibilityIdentifier("albums-page")
    }

    @ViewBuilder
    private func sectionView(_ section: CustomElement, model: LibraryPagesModel, byAdded: [LibraryPagesModel.Album], width: Double) -> some View {
        switch section {
        case .albumsLatest:
            if let latest = byAdded.first { LatestAddition(album: latest, width: width, player: player, browser: browser, type: type, striped: striped) }
        case .albumsRecent:
            AlbumShelf(title: "Recently added", albums: Array(byAdded.dropFirst().prefix(16)), player: player, browser: browser, type: type)
        case .albumsList:
            AlbumListSection(albums: model.sorted(sort), sort: $sort, closed: $closed, width: width, compact: width < 640, striped: striped,
                             player: player, browser: browser, type: type)
        default:
            EmptyView()
        }
    }

    /// The page's own menu: sort, fold or open every tracklist, customize.
    private func pageMenu(_ albums: [LibraryPagesModel.Album]) -> [MenuEntry] {
        var out: [MenuEntry] = [.header("Albums"),
            .submenu("Sort", AlbumSort.allCases.map { s in .action(s.rawValue, checked: sort == s) { sort = s } }),
            .action("Open All Tracklists", enabled: !closed.isEmpty) { closed = [] },
            .action("Fold All Tracklists", enabled: closed.count < albums.count) { closed = Set(albums.map(\.id)) }]
        if let store { out += [.divider, store.customizeEntry(.albums)] }
        return out
    }
}

/// Every album, laid out like the shelf above it: a heading with the sort under it, then the rows.
private struct AlbumListSection: View {
    let albums: [LibraryPagesModel.Album]
    @Binding var sort: AlbumSort
    @Binding var closed: Set<String>
    /// The page's width: the lazy rows are laid out at it.
    let width: Double
    let compact: Bool
    let striped: Bool
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin

    var body: some View {
        let closed = closed
        return VStack(alignment: .leading, spacing: (10 - AlbumRow.verticalPadding) * scale) {
            VStack(alignment: .leading, spacing: 4 * scale) {
                HStack(alignment: .bottom, spacing: 10 * scale) {
                    PageText("Albums", .pageHeadings, size: 15, color: skin.textPrimary)
                    PageText("\(albums.count) album\(albums.count == 1 ? "" : "s") · \(LibraryPagesModel.runtime(albums.reduce(0) { $0 + $1.group.duration }))",
                             .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                }
                sortMenu
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(albums) { a in
                    AlbumRow(album: a, open: !closed.contains(a.id), compact: compact, striped: striped, player: player, browser: browser, type: type) {
                        if self.closed.contains(a.id) { self.closed.remove(a.id) } else { self.closed.insert(a.id) }
                    }
                }
            }
            .frame(width: width)
        }
    }

    /// The sort menu as a line of small text under the heading.
    private var sortMenu: some View {
        let sort = sort
        return SortLabel(value: sort.rawValue, type: type)
            .popupMenu {
                PolymerMenuPanel(AlbumSort.allCases.map { s in MenuEntry.action(s.rawValue, checked: sort == s) { self.sort = s } }, width: 180)
            }
            .environment(\.drawsMenuSurface, false)
            .help("Sort albums")
            .accessibilityIdentifier("albums-sort")
    }
}

/// "Sort  Recently added ⌄", brightening under the pointer.
private struct SortLabel: View {
    let value: String
    let type: PanelType
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 5 * scale) {
            PageText("Sort", .pageDetails, size: 11, color: skin.textTertiary)
            PageText(value, .pageDetails, size: 11, color: hovering ? skin.textPrimary : skin.textSecondary)
            Text(PanelGlyph.chevronDown).font(type.icon(9 * scale)).foregroundStyle(hovering ? skin.textSecondary : skin.textTertiary)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// The most recently added album, laid out like a record sleeve's back: cover, what it is, how
/// to play it, and its first tracks as striped lines, with a link to the whole album.
private struct LatestAddition: View {
    let album: LibraryPagesModel.Album
    /// The room the page has.
    let width: Double
    let player: Player
    let browser: Browser
    let type: PanelType
    let striped: Bool
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    /// Wide: cover, details, tracklist side by side. Otherwise the tracklist goes under, and in a
    /// narrow pane the cover shrinks.
    private var sideTracks: Bool { width >= 860 }
    private var cover: Double { (width >= 560 ? 200 : 132) * scale }

    var body: some View {
        let key = album.group.key, actions = actions
        let gap = (width >= 560 ? 24 : 16) * scale
        let tracks = sideTracks ? min(360 * scale, width * 0.34) : 0
        // Full labels when they fit beside the cover, icons alone when they don't.
        let labels = width - cover - gap - (sideTracks ? tracks + gap : 0) >= 300
        return VStack(alignment: .leading, spacing: 18 * scale) {
            HStack(alignment: .top, spacing: gap) {
                PageCover(library: browser.library, album: key, key: album.group.coverKey, size: cover, type: type,
                          onOpen: { browser.open(.album(key)) }, onPlay: { play(album.tracks) })
                    .polymerContextMenu { actions?.albumMenu(key) ?? [] }
                info(labels: labels)
                    .frame(minHeight: cover, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .polymerContextMenu { actions?.albumMenu(key) ?? [] }
                if sideTracks { tracklist.frame(width: tracks) }
            }
            if !sideTracks { tracklist }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func play(_ tracks: [MusicTrack]) { if let f = tracks.first { player.play(f, in: tracks) } }

    private func info(labels: Bool) -> some View {
        let g = album.group, browser = browser, player = player, album = album
        return VStack(alignment: .leading, spacing: 0) {
            PageText("Latest addition · " + DateFormat.mediumDate.string(from: album.added, in: .local), .pageDetails, size: 11, color: skin.textTertiary)
                .lineLimit(1)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 6 * scale, trailing: 0))
            PageText(g.title, .pageTitles, size: width >= 560 ? 28 : 20, color: skin.textPrimary)
                .lineLimit(2)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 4 * scale, trailing: 0))
            Button { browser.open(.artist(g.artist)) } label: {
                PageText(g.artist, .pageArtists, size: 14, color: skin.textSecondary).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Show \(g.artist)")
            PageText(details, .pageDetails, size: 11.5, color: skin.textTertiary)
                .padding(EdgeInsets(top: 6 * scale, leading: 0, bottom: 0, trailing: 0))
            Spacer(minLength: 14 * scale)
            HStack(spacing: 8) {
                PagePill(title: labels ? "Play" : nil, glyph: PanelGlyph.play, prominent: true, type: type) { play(album.tracks) }
                    .help("Play")
                PagePill(title: labels ? "Shuffle" : nil, glyph: PanelGlyph.shuffle, type: type) {
                    let s = album.tracks.shuffled()
                    if let f = s.first { player.play(f, in: s) }
                }
                .help("Shuffle")
                PagePill(title: labels ? "Open Album" : nil, glyph: PanelGlyph.chevronRight, type: type) { browser.open(.album(g.key)) }
                    .help("Open the album")
            }
            .lineLimit(1)
        }
    }

    private var details: String {
        let g = album.group
        var parts: [String] = []
        if let year = g.year { parts.append(String(year)) }
        if !album.genre.isEmpty { parts.append(album.genre) }
        parts.append("\(g.trackIDs.count) track\(g.trackIDs.count == 1 ? "" : "s"), \(LibraryPagesModel.runtime(g.duration))")
        if !album.quality.isEmpty { parts.append(album.quality) }
        return parts.joined(separator: " · ")
    }

    /// Beside the cover: as many lines as the cover is tall (eight), the last one the link when
    /// the album is longer. Under it: eight tracks, in two columns where there's room, then the link.
    private var tracklist: some View {
        let count = album.tracks.count, browser = browser, key = album.group.key
        let limit = sideTracks ? (count > 8 ? 7 : 8) : 8
        return StripedTracklist(tracks: album.tracks, columns: sideTracks || width < 640 ? 1 : 2, limit: limit, striped: striped,
                                player: player, type: type) { browser.open(.album(key)) }
    }
}

/// A row of album covers that scrolls sideways.
private struct AlbumShelf: View {
    let title: String
    let albums: [LibraryPagesModel.Album]
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions
    @Environment(\.appSettings) private var settings

    var body: some View {
        let size = (settings?.data.albumGridTileSize ?? 140) * scale, browser = browser, player = player, actions = actions
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 10 * scale) {
                PageText(title, .pageHeadings, size: 15, color: skin.textPrimary)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16 * scale) {
                        ForEach(albums) { a in
                            let key = a.group.key
                            VStack(alignment: .leading, spacing: 4 * scale) {
                                PageCover(library: browser.library, album: key, key: a.group.coverKey, size: size, type: type,
                                          onOpen: { browser.open(.album(key)) },
                                          onPlay: { if let f = a.tracks.first { player.play(f, in: a.tracks) } })
                                ShelfLink(text: a.group.title, role: .pageTitles, size: 12, color: skin.textPrimary, help: "Open \(a.group.title)") {
                                    browser.open(.album(key))
                                }
                                ShelfLink(text: a.group.artist, role: .pageArtists, size: 10.5, color: skin.textSecondary, help: "Show \(a.group.artist)") {
                                    browser.open(.artist(a.group.artist))
                                }
                            }
                            .frame(width: size, alignment: .leading)
                            .polymerContextMenu { actions?.albumMenu(key) ?? [] }
                        }
                    }
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                }
            }
        }
    }
}

/// A shelf card's title or artist: a click anywhere along its line follows it, and it
/// brightens under the pointer.
private struct ShelfLink: View {
    let text: String
    let role: CustomElement
    let size: Double
    let color: Color
    let help: String
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        PageText(text, role, size: size, color: hovering ? skin.textPrimary : color)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(vertical: 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .help(help)
    }
}

/// One album in the list: its tracklist, which lines up with the cover, shows under it unless
/// folded away.
private struct AlbumRow: View, Equatable {
    let album: LibraryPagesModel.Album
    let open: Bool
    /// A narrow pane: the details go under the title instead of in columns.
    let compact: Bool
    /// Alternate tracklist lines shaded, as in the track table.
    let striped: Bool
    let player: Player
    let browser: Browser
    let type: PanelType
    let onToggle: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    /// Above and below the row's cover (before the section's scale).
    static let verticalPadding = 9.0

    nonisolated static func == (a: AlbumRow, b: AlbumRow) -> Bool {
        a.album == b.album && a.open == b.open && a.compact == b.compact && a.striped == b.striped && a.browser === b.browser
    }

    var body: some View {
        let g = album.group, browser = browser, player = player, album = album, actions = actions
        let length = "\(g.trackIDs.count) track\(g.trackIDs.count == 1 ? "" : "s") · \(LibraryPagesModel.runtime(g.duration))"
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16 * scale) {
                PageCover(library: browser.library, album: g.key, key: g.coverKey, size: 56 * scale, type: type,
                          onOpen: { browser.open(.album(g.key)) }, onPlay: { if let f = album.tracks.first { player.play(f, in: album.tracks) } })
                VStack(alignment: .leading, spacing: 3 * scale) {
                    HStack(alignment: .bottom, spacing: 8 * scale) {
                        PageText(g.title, .pageTitles, size: 14.5, color: skin.textPrimary).lineLimit(1)
                        if let year = g.year { PageText(String(year), .pageDetails, size: 11.5, color: skin.textTertiary) }
                    }
                    PageText([g.artist, album.genre.isEmpty ? nil : album.genre].compactMap { $0 }.joined(separator: " · "),
                             .pageArtists, size: 12, color: skin.textSecondary).lineLimit(1)
                    if compact {
                        PageText([album.quality, length].filter { !$0.isEmpty }.joined(separator: " · "), .pageDetails, size: 11, color: skin.textTertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !compact {
                    PageText(album.quality, .pageDetails, size: 11.5, color: skin.textTertiary).frame(width: 100 * scale, alignment: .trailing)
                    PageText(length, .pageDetails, size: 11.5, color: skin.textTertiary).frame(width: 130 * scale, alignment: .trailing)
                }
                Text(open ? PageGlyph.chevronUp : PanelGlyph.chevronDown).font(type.icon(11 * scale))
                    .foregroundStyle(hovering || open ? skin.textSecondary : skin.textTertiary)
            }
            .padding(vertical: Self.verticalPadding * scale)
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggle)
            .onHover { hovering = $0 }
            .polymerContextMenu { actions?.albumMenu(g.key) ?? [] }
            .accessibilityIdentifier("album-row-" + g.key)
            if open {
                StripedTracklist(tracks: album.tracks, columns: compact ? 1 : 2, limit: nil, striped: striped, player: player, type: type, onMore: nil)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 12 * scale, trailing: 0))
            }
            skin.textPrimary.opacity(0.07).frame(height: 1)
        }
    }
}

/// Tracks in one or two columns, read across. Each line is a table row: every other one shaded
/// with the alternating-row colour, as in the track table. With a limit, the first tracks show
/// and a last line links to the whole album.
private struct StripedTracklist: View {
    let tracks: [MusicTrack]
    let columns: Int
    let limit: Int?
    let striped: Bool
    let player: Player
    let type: PanelType
    let onMore: (@MainActor () -> Void)?
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin

    var body: some View {
        let all = tracks, player = player
        let shown = limit.map { all.count > $0 ? Array(all.prefix($0)) : all } ?? all
        let lines = (shown.count + columns - 1) / columns
        return VStack(spacing: 0) {
            ForEach(0..<lines) { line in
                HStack(spacing: 28 * scale) {
                    ForEach(0..<columns) { c in
                        let i = line * columns + c
                        if i < shown.count {
                            let t = shown[i]
                            TrackLine(track: t, number: t.trackNumber ?? i + 1, list: all, player: player, type: type)
                                .frame(minWidth: 0, maxWidth: .infinity)
                        } else {
                            Color(white: 0, opacity: 0).frame(minWidth: 0, maxWidth: .infinity).frame(height: 24 * scale)
                        }
                    }
                }
                .background(striped && line % 2 == 1 ? skin.bgRowAlt : Color(white: 0, opacity: 0))
            }
            if shown.count < all.count, let onMore {
                MoreTracksLine(count: all.count, type: type, action: onMore)
            }
        }
    }
}

/// "All 21 tracks ›", lined up with the track titles; opens the album.
private struct MoreTracksLine: View {
    let count: Int
    let type: PanelType
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 6 * scale) {
            PageText("All \(count) tracks", .pageDetails, size: 11.5, color: hovering ? skin.textPrimary : skin.textSecondary)
            Text(PanelGlyph.chevronRight).font(type.icon(10 * scale)).foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
        }
        .padding(EdgeInsets(top: 0, leading: 36 * scale, bottom: 0, trailing: 0))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 24 * scale)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .help("Open the album")
        .accessibilityIdentifier("more-tracks")
    }
}

/// A track as a line: number, title, length. Double-click plays it.
private struct TrackLine: View {
    let track: MusicTrack
    let number: Int
    /// What plays on from it.
    let list: [MusicTrack]
    let player: Player
    let type: PanelType
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let playing = player.current?.id == track.id
        let track = track, list = list, player = player, actions = actions
        return HStack(spacing: 10 * scale) {
            Group {
                if playing { Text(PanelGlyph.speaker).font(type.icon(11 * scale)).foregroundStyle(skin.accent) }
                else { PageText("\(number)", .pageDetails, size: 11, color: skin.textTertiary) }
            }
            .frame(width: 20 * scale, alignment: .trailing)
            PageText(track.title, .pageTracks, size: 12, color: playing ? skin.accent : skin.textPrimary).lineLimit(1)
            Spacer(minLength: 6)
            PageText(Format.clock(Int(track.duration)), .pageDetails, size: 11, color: skin.textTertiary)
        }
        .padding(horizontal: 6 * scale)
        .frame(height: 24 * scale)
        .box(skin.textPrimary.opacity(hovering ? 0.05 : 0))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onClick { c in if c.count == 2 { player.play(track, in: list) } }
        .polymerContextMenu { actions?.trackMenu([track.id], within: list) ?? [] }
        .accessibilityIdentifier("line-" + track.id.uuidString)
    }
}

// MARK: - Artists

/// Every artist as a card: their records fanned out, what they're about, and their three most
/// played tracks to start from. Click a card for the artist's page. The grid is a section the
/// user can scale or hide.
struct ArtistsPage: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.customizeStore) private var store

    var body: some View {
        let model = LibraryPagesModel.of(browser.library)
        let artists = filtered(model.artists)
        let sections = store?.sections(.artists) ?? PageID.artists.sections
        return GeometryReader { geo in
            let width = max(0, geo.size.width - 36)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.self) { section in
                        if section == .artistsCards {
                            ArtistGrid(artists: artists, player: player, browser: browser, type: type).frame(width: width).pageSection(section)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .pageBackgroundMenu { [.header("Artists")] + (store.map { [$0.customizeEntry(.artists)] } ?? []) }
            }
        }
        .accessibilityIdentifier("artists-page")
    }

    /// The header's filter words narrow the cards (the browser's artist list).
    private func filtered(_ all: [LibraryPagesModel.Artist]) -> [LibraryPagesModel.Artist] {
        guard !browser.filter.isEmpty else { return all }
        let names = Set(browser.artists.map(\.name))
        return all.filter { names.contains($0.name) }
    }
}

private struct ArtistGrid: View {
    let artists: [LibraryPagesModel.Artist]
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.pageScale) private var scale

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 360 * scale, maximum: 520 * scale), spacing: 14 * scale)],
                  alignment: .leading, spacing: 14 * scale) {
            ForEach(artists) { a in ArtistCard(artist: a, player: player, browser: browser, type: type) }
        }
    }
}

private struct ArtistCard: View, Equatable {
    let artist: LibraryPagesModel.Artist
    let player: Player
    let browser: Browser
    let type: PanelType
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    nonisolated static func == (a: ArtistCard, b: ArtistCard) -> Bool { a.artist == b.artist && a.browser === b.browser }

    var body: some View {
        let artist = artist, player = player, browser = browser, actions = actions
        return HStack(alignment: .top, spacing: 18 * scale) {
            ZStack(alignment: .bottomLeading) {
                CoverStack(library: browser.library, keys: artist.albums.map(\.group.coverKey), size: 104 * scale, type: type)
                if hovering {
                    Button { if let f = artist.allTracks.first { player.play(f, in: artist.allTracks) } } label: {
                        Text(PanelGlyph.play).font(type.icon(11)).foregroundStyle(skin.textOnAccent)
                            .frame(width: 28, height: 28).box(skin.accent)
                    }
                    .buttonStyle(.plain)
                    .help("Play \(artist.name)")
                    .padding(6)
                }
            }
            .frame(width: 118 * scale, height: 112 * scale, alignment: .bottomLeading)
            .accessibilityIdentifier("open-" + artist.name)
            VStack(alignment: .leading, spacing: 5 * scale) {
                PageText(artist.name, .pageTitles, size: 17, color: skin.textPrimary).lineLimit(1)
                PageText(facts, .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                if !artist.genre.isEmpty {
                    PageText(artist.genre, .pageDetails, size: 10.5, color: skin.textSecondary)
                        .padding(horizontal: 6 * scale).frame(height: 18 * scale)
                        .ring(skin.textPrimary.opacity(0.14))
                }
                VStack(alignment: .leading, spacing: 2 * scale) {
                    ForEach(Array(artist.topTracks.enumerated()), id: \.element.id) { i, t in
                        HStack(spacing: 8 * scale) {
                            PageText("\(i + 1)", .pageDetails, size: 10.5, color: skin.textTertiary).frame(width: 10 * scale, alignment: .trailing)
                            PageText(t.title, .pageTracks, size: 12, color: skin.textPrimary).lineLimit(1)
                            Spacer(minLength: 6)
                            if t.plays > 0 {
                                PageText("\(t.plays) play\(t.plays == 1 ? "" : "s")", .pageDetails, size: 10.5, color: skin.textTertiary)
                            }
                        }
                        .frame(height: 20 * scale)
                        .contentShape(Rectangle())
                        .onClick { c in if c.count == 2 { player.play(t, in: artist.topTracks) } }
                        .polymerContextMenu { actions?.trackMenu([t.id], within: artist.topTracks) ?? [] }
                    }
                }
                .padding(EdgeInsets(top: 4 * scale, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .padding(16 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .box(skin.textPrimary.opacity(hovering ? 0.05 : 0.025), line: skin.textPrimary.opacity(hovering ? 0.16 : 0.08))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { browser.open(.artist(artist.name)) }
        .help("Show \(artist.name)")
        .polymerContextMenu { actions?.artistMenu(artist.name) ?? [] }
        .accessibilityIdentifier("artist-card-" + artist.name)
    }

    private var facts: String {
        let n = artist.albums.count
        return "\(n) album\(n == 1 ? "" : "s") · \(artist.trackCount) track\(artist.trackCount == 1 ? "" : "s") · \(LibraryPagesModel.runtime(artist.duration))"
    }
}

// MARK: - Pieces

/// A cover: click opens it, the play mark under the pointer plays it.
struct PageCover: View {
    let library: MusicLibrary
    /// The album's key (`open-<key>` addresses the cover).
    let album: String
    let key: String?
    let size: Double
    let type: PanelType
    let onOpen: @MainActor () -> Void
    let onPlay: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            CoverView(library: library, key: key, size: size, type: type)
                .frame(width: size, height: size)
                .clipped()
                .coverRing(skin.textPrimary.opacity(hovering ? 0.32 : 0.1), size: size)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
                .accessibilityIdentifier("open-" + album)
            if hovering && size >= 80 {
                Button(action: onPlay) {
                    Text(PanelGlyph.play).font(type.icon(11)).foregroundStyle(skin.textOnAccent)
                        .frame(width: 28, height: 28).box(skin.accent)
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
        .frame(width: size, height: size)
        .onHover { hovering = $0 }
    }
}

/// Up to three records fanned out, newest on top (offset, where meimei also tilts them).
private struct CoverStack: View {
    let library: MusicLibrary
    let keys: [String?]
    let type: PanelType
    let size: Double
    /// How far the records fan out (1 is a wide fan).
    var spread = 0.45
    @Environment(\.skin) private var skin

    init(library: MusicLibrary, keys: [String?], size: Double, type: PanelType) {
        self.library = library; self.keys = Array(keys.prefix(3)); self.size = size; self.type = type
    }

    var body: some View {
        let shown = keys.isEmpty ? [nil] : keys
        return ZStack(alignment: .bottomLeading) {
            ForEach(Array(shown.indices.reversed()), id: \.self) { i in
                CoverView(library: library, key: shown[i], size: size, type: type)
                    .frame(width: size, height: size)
                    .clipped()
                    .coverRing(skin.lift(0.14), size: size)
                    .offset(x: Double(i) * size * 0.12 * spread, y: Double(i) * -size * 0.04 * spread)
            }
        }
    }
}

/// A page button (meimei PillButtonStyle): glyph and label, or the glyph alone where labels
/// don't fit; the prominent one is filled with the accent.
struct PagePill: View {
    let title: String?
    let glyph: String
    var prominent = false
    let type: PanelType
    let action: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        PillHover(action: action) { hovering in
            let quiet = pillLook(hovering, primary: skin.textPrimary, rest: skin.textSecondary, restFill: Color(white: 0, opacity: 0), restBorder: skin.hairline)
            HStack(spacing: 6) {
                Text(glyph).font(type.icon(12))
                if let title { Text(title).font(type.mono(12)) }
            }
            .foregroundStyle(prominent ? skin.textOnAccent : quiet.fg)
            .padding(horizontal: title == nil ? 9 : 11)
            .frame(height: 25)
            .box(prominent ? skin.accent : quiet.fill, line: prominent ? skin.accent : quiet.border)
        }
    }
}
