// The Artists page (every artist as a cover and a name, in rows that fill the pane) and one artist's page: who, the
// songs played most, the records, and where else they appear. "All songs" is the track table.
import Polymer

/// Tiles across a page: as many as fit at about `size`, widened so each row ends on the page's edge.
struct TileFit: Equatable {
    var columns: Int
    var side: Double
    static let spacing = 16.0

    init(width: Double, size: Double) {
        let n = max(2, Int((width + Self.spacing) / (size + Self.spacing)))
        columns = n
        side = max(40, ((width - Double(n - 1) * Self.spacing) / Double(n)).rounded(.down))
    }

    var grid: [GridItem] { Array(repeating: GridItem(.fixed(side), spacing: Self.spacing, alignment: .topLeading), count: columns) }
}

enum ArtistSort: String, CaseIterable, Sendable {
    case name = "Name", plays = "Most played", added = "Recently added", songs = "Most songs"

    @MainActor func sorted(_ artists: [LibraryPagesModel.Artist], library: MusicLibrary) -> [LibraryPagesModel.Artist] {
        func by(_ value: (LibraryPagesModel.Artist) -> Double) -> [LibraryPagesModel.Artist] {
            artists.enumerated().map { ($0.offset, $0.element, value($0.element)) }
                .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.map(\.1)
        }
        switch self {
        case .name: return artists
        case .plays: return by { a in Double(a.allTracks.reduce(0) { $0 + (library.track(id: $1.id)?.plays ?? 0) }) }
        case .added: return by { a in a.allTracks.map(\.added.timeIntervalSinceReferenceDate).max() ?? 0 }
        case .songs: return by { Double($0.trackCount) }
        }
    }
}

struct ArtistsPage: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    @State private var sort: ArtistSort = .name
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin
    @Environment(\.appSettings) private var settings

    var body: some View {
        let artists = sort.sorted(filtered(LibraryPagesModel.of(browser.library).artists), library: browser.library)
        let sections = store?.sections(.artists) ?? PageID.artists.sections
        let size = settings?.data.albumGridTileSize ?? 140
        return GeometryReader { geo in
            let width = max(0, geo.size.width - 2 * skin.edge)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sortMenu
                    ForEach(sections, id: \.self) { section in
                        WithPageScale { scale in
                            let fit = TileFit(width: width, size: size * scale)
                            LazyVGrid(columns: fit.grid, alignment: .leading, spacing: 20) {
                                ForEach(artists) { a in ArtistTile(artist: a, side: fit.side, player: player, browser: browser, type: type) }
                            }
                            .frame(width: width, alignment: .topLeading)
                        }
                        .pageSection(section)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .pageBackgroundMenu { [.header("Artists")] + sortEntries + (store.map { [.divider, $0.customizeEntry(.artists)] } ?? []) }
            }
        }
        .accessibilityIdentifier("artists-page")
    }

    private var sortEntries: [MenuEntry] {
        ArtistSort.allCases.map { s in .action(s.rawValue, checked: sort == s) { sort = s } }
    }

    private var sortMenu: some View {
        SortLabel(value: sort.rawValue, type: type)
            .popupMenu { PolymerMenuPanel(sortEntries, width: 180) }
            .environment(\.drawsMenuSurface, false)
            .help("Sort artists")
            .accessibilityIdentifier("artists-sort")
    }

    /// The header's filter words narrow the page (the browser's artist list).
    private func filtered(_ all: [LibraryPagesModel.Artist]) -> [LibraryPagesModel.Artist] {
        guard !browser.filter.isEmpty else { return all }
        let names = Set(browser.artists.map(\.name))
        return all.filter { names.contains($0.name) }
    }
}

/// An artist: their newest cover, their name and how much of them there is.
private struct ArtistTile: View, Equatable {
    let artist: LibraryPagesModel.Artist
    let side: Double
    let player: Player
    let browser: Browser
    let type: PanelType
    @State private var hovering = false
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    nonisolated static func == (a: ArtistTile, b: ArtistTile) -> Bool { a.artist == b.artist && a.side == b.side && a.browser === b.browser }

    var body: some View {
        let artist = artist, player = player, browser = browser, actions = actions
        return VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .bottomTrailing) {
                ArtistAvatar(library: browser.library, name: artist.name, key: artist.cover, size: side, type: type)
                if hovering, side >= 80 {
                    Button { if let f = artist.allTracks.first { player.play(f, in: artist.allTracks) } } label: {
                        Text(PanelGlyph.play).font(type.icon(11)).foregroundStyle(skin.textOnAccent).frame(width: 28, height: 28).box(skin.accent)
                    }
                    .buttonStyle(.plain)
                    .help("Play \(artist.name)")
                    .padding(8)
                }
            }
            PageText(artist.name, .pageTitles, size: 13, color: skin.textPrimary).lineLimit(1)
                .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
            PageText(facts, .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
        }
        .frame(width: side, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { browser.open(.artist(artist.name)) }
        .polymerContextMenu { actions?.artistMenu(artist.name) ?? [] }
        .accessibilityIdentifier("artist-card-" + artist.name)
    }

    private var facts: String {
        let n = artist.albums.count
        return n == 0 ? count(artist.trackCount, "song") : count(n, "album")
    }
}

private func count(_ n: Int, _ one: String) -> String { "\(Format.grouped(n)) \(one)\(n == 1 ? "" : "s")" }

/// One artist.
struct ArtistPage: View {
    let name: String
    let player: Player
    let browser: Browser
    let type: PanelType
    let data: AppSettingsData
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    static let topCount = 5

    var body: some View {
        let library = browser.library, artist = LibraryPagesModel.of(library).artist(name)
        let sections = store?.sections(.artist) ?? PageID.artist.sections
        return GeometryReader { geo in
            let width = max(0, geo.size.width - 2 * skin.edge)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let artist {
                        ForEach(sections, id: \.self) { section in
                            WithPageScale { scale in part(section, artist, width: width, scale: scale) }.pageSection(section)
                        }
                    }
                }
                .padding(skin.edge)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .pageBackgroundMenu { (actions?.artistMenu(name) ?? []) + (store.map { [.divider, $0.customizeEntry(.artist)] } ?? []) }
            }
        }
        .accessibilityIdentifier("artist-page")
    }

    @ViewBuilder
    private func part(_ section: CustomElement, _ artist: LibraryPagesModel.Artist, width: Double, scale: Double) -> some View {
        switch section {
        case .artistHeader: header(artist, width: width, scale: scale)
        case .artistTop: top(artist, width: width)
        case .artistAlbums: covers("Albums", artist.albums, width: width, scale: scale, byArtist: false, id: "artist-albums")
        case .artistAppears:
            covers("Appears on", LibraryPagesModel.of(browser.library).appearances(of: name), width: width, scale: scale, byArtist: true, id: "artist-appears")
        default: EmptyView()
        }
    }

    private func header(_ artist: LibraryPagesModel.Artist, width: Double, scale: Double) -> some View {
        let side = min((width >= 520 ? 168 : 112) * scale, width * 0.45), player = player, browser = browser, all = artist.allTracks
        let words = width - side - 20 >= 290
        return HStack(alignment: .bottom, spacing: 20) {
            ArtistAvatar(library: browser.library, name: name, key: artist.cover, size: side, type: type)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).styledFont(type.heading(data)).foregroundStyle(skin.textPrimary).lineLimit(2).element(.libraryTitle)
                PageText(facts(artist), .pageDetails, size: 11.5, color: skin.textTertiary).lineLimit(2)
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 14, trailing: 0))
                HStack(spacing: 8) {
                    PagePill(title: words ? "Play" : nil, glyph: PanelGlyph.play, prominent: true, type: type) {
                        if let f = all.first { player.play(f, in: all) }
                    }
                    .help("Play")
                    PagePill(title: words ? "Shuffle" : nil, glyph: PanelGlyph.shuffle, type: type) { player.playShuffled(all) }.help("Shuffle")
                    PagePill(title: words ? "All songs" : nil, glyph: PanelGlyph.playlist, type: type) { browser.artistSongs = name }
                        .help("Every song in a table")
                        .accessibilityIdentifier("artist-all-songs")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func facts(_ a: LibraryPagesModel.Artist) -> String {
        let years = a.albums.compactMap(\.group.year)
        var parts = [a.genre, years.min().map { lo in years.max()! == lo ? "\(lo)" : "\(lo)–\(years.max()!)" } ?? ""]
        if !a.albums.isEmpty { parts.append(count(a.albums.count, "album")) }
        parts += [count(a.trackCount, "song"), LibraryPagesModel.runtime(a.duration)]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The songs played most, or the first ones while nothing has been played.
    @ViewBuilder
    private func top(_ artist: LibraryPagesModel.Artist, width: Double) -> some View {
        let now = artist.allTracks.map { browser.library.track(id: $0.id) ?? $0 }
        let ranked = now.enumerated().sorted { $0.element.plays != $1.element.plays ? $0.element.plays > $1.element.plays : $0.offset < $1.offset }.map(\.element)
        let list = Array(ranked.prefix(Self.topCount)), played = (list.first?.plays ?? 0) > 0
        VStack(alignment: .leading, spacing: 8) {
            PageText(played ? "Most played" : "Songs", .pageHeadings, size: 15, color: skin.textPrimary)
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                    ArtistSong(track: t, rank: i + 1, list: ranked, showsAlbum: width >= 440, player: player, library: browser.library, type: type)
                }
            }
            // The rows' highlight stands outside the words, as in the lists.
            .padding(horizontal: -Skin.rowInset)
        }
        .accessibilityIdentifier("artist-top")
    }

    @ViewBuilder
    private func covers(_ title: String, _ albums: [LibraryPagesModel.Album], width: Double, scale: Double, byArtist: Bool, id: String) -> some View {
        if !albums.isEmpty {
            let fit = TileFit(width: width, size: data.albumGridTileSize * scale), browser = browser, player = player, actions = actions
            VStack(alignment: .leading, spacing: 10) {
                PageText(title, .pageHeadings, size: 15, color: skin.textPrimary)
                LazyVGrid(columns: fit.grid, alignment: .leading, spacing: 18) {
                    ForEach(albums) { a in
                        let key = a.group.key
                        VStack(alignment: .leading, spacing: 2) {
                            PageCover(library: browser.library, album: key, key: a.group.coverKey, size: fit.side, type: type,
                                      onOpen: { browser.open(.album(key)) }, onPlay: { if let f = a.tracks.first { player.play(f, in: a.tracks) } })
                            PageText(a.group.title, .pageTitles, size: 12.5, color: skin.textPrimary).lineLimit(1)
                                .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                            PageText(byArtist ? a.group.artist : [a.group.year.map { "\($0)" }, count(a.tracks.count, "song")].compactMap { $0 }.joined(separator: " · "),
                                     .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                        }
                        .frame(width: fit.side, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { browser.open(.album(key)) }
                        .polymerContextMenu { actions?.albumMenu(key) ?? [] }
                    }
                }
            }
            .accessibilityIdentifier(id)
        }
    }
}

/// A song of the artist's: rank, cover, title, album, plays, length. Double-click plays on from it.
private struct ArtistSong: View {
    let track: MusicTrack
    let rank: Int
    let list: [MusicTrack]
    let showsAlbum: Bool
    let player: Player
    let library: MusicLibrary
    let type: PanelType
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let playing = player.current?.id == track.id, track = track, list = list, player = player, actions = actions
        return HStack(spacing: 12 * scale) {
            Group {
                if playing { Text(PanelGlyph.speaker).font(type.icon(11 * scale)).foregroundStyle(skin.accent) }
                else { PageText("\(rank)", .pageDetails, size: 11, color: skin.textTertiary) }
            }
            .frame(width: 14 * scale, alignment: .leading)
            CoverView(library: library, key: track.coverKey, size: 30 * scale, type: type)
            PageText(track.title, .pageTracks, size: 12.5, color: playing ? skin.accent : skin.textPrimary).lineLimit(1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            if showsAlbum {
                PageText(track.album, .pageDetails, size: 11.5, color: skin.textSecondary).lineLimit(1)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            PageText(track.plays > 0 ? count(track.plays, "play") : "", .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                .frame(width: 62 * scale, alignment: .trailing)
            PageText(Format.clock(Int(track.duration)), .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                .frame(width: 40 * scale, alignment: .trailing)
        }
        .padding(horizontal: Skin.rowInset)
        .frame(height: 40 * scale)
        .box(skin.textPrimary.opacity(hovering ? 0.05 : 0))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onClick { c in if c.count == 2 { player.play(track, in: list) } }
        .polymerContextMenu { actions?.trackMenu([track.id], within: list) ?? [] }
        .accessibilityIdentifier("artist-song-\(rank)")
    }
}
