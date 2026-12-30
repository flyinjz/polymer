// The Artists page (the one played most, who was played lately, then everyone with their songs, or as covers alone) and an
// artist's profile: who, the listener's numbers with them, the songs played most, the records, where else they appear and
// who is like them. "All songs" is the track table.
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

extension LibraryPagesModel.Artist {
    /// Plays of all their songs, as the library counts them now.
    @MainActor func plays(_ library: MusicLibrary) -> Int { allTracks.reduce(0) { $0 + (library.track(id: $1.id)?.plays ?? 0) } }

    /// Their songs, the most played first; album order among equals.
    @MainActor func ranked(_ library: MusicLibrary) -> [MusicTrack] {
        let now = allTracks.map { library.track(id: $0.id) ?? $0 }
        return now.enumerated().sorted { $0.element.plays != $1.element.plays ? $0.element.plays > $1.element.plays : $0.offset < $1.offset }.map(\.element)
    }

    /// "Folk · 1974–1981 · 4 albums · 31 songs"
    var facts: String {
        let years = albums.compactMap(\.group.year)
        var parts = [genre, years.min().map { lo in years.max()! == lo ? "\(lo)" : "\(lo)–\(years.max()!)" } ?? ""]
        if !albums.isEmpty { parts.append(count(albums.count, "album")) }
        parts.append(count(trackCount, "song"))
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Every artist by plays, or by songs while nothing has been played.
@MainActor
struct ArtistRanking {
    let artists: [(artist: LibraryPagesModel.Artist, value: Int)]
    let byPlays: Bool

    init(_ all: [LibraryPagesModel.Artist], _ library: MusicLibrary) {
        var list = all.map { ($0, $0.plays(library)) }
        byPlays = list.contains { $0.1 > 0 }
        if !byPlays { list = all.map { ($0, $0.trackCount) } }
        artists = list.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map { (artist: $0.element.0, value: $0.element.1) }
    }

    func label(_ value: Int) -> String { count(value, byPlays ? "play" : "song") }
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
        let all = LibraryPagesModel.of(browser.library).artists
        // The header's filter words narrow the page to the artists that match.
        let filtering = !browser.filter.isEmpty
        let recent = filtering ? [] : recent(all)
        // A section with nothing to show leaves no gap.
        let sections = (store?.sections(.artists) ?? PageID.artists.sections).filter {
            $0 == .artistsCards || !filtering && ($0 == .artistsRecent ? !recent.isEmpty : all.count > 1)
        }
        return GeometryReader { geo in
            let width = max(0, geo.size.width - 2 * skin.edge)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(sections, id: \.self) { section in
                        WithPageScale { scale in part(section, all, recent, width: width, scale: scale) }.pageSection(section)
                    }
                }
                .padding(EdgeInsets(top: 4, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .pageBackgroundMenu { [.header("Artists")] + sortEntries + viewEntries + (store.map { [.divider, $0.customizeEntry(.artists)] } ?? []) }
            }
        }
        .accessibilityIdentifier("artists-page")
    }

    @ViewBuilder
    private func part(_ section: CustomElement, _ all: [LibraryPagesModel.Artist], _ recent: [ArtistShelf.Item], width: Double, scale: Double) -> some View {
        switch section {
        case .artistsTop:
            if all.count > 1 { TopArtist(ranking: ArtistRanking(all, browser.library), width: width, player: player, browser: browser, type: type) }
        case .artistsRecent:
            ArtistShelf(title: "Recently played", items: recent, player: player, browser: browser, type: type)
        case .artistsCards: everyone(all, width: width, scale: scale)
        default: EmptyView()
        }
    }

    private func everyone(_ all: [LibraryPagesModel.Artist], width: Double, scale: Double) -> some View {
        let artists = sort.sorted(filtered(all), library: browser.library), covers = settings?.data.artistCovers ?? false
        let fit = TileFit(width: width, size: (settings?.data.albumGridTileSize ?? 140) * scale)
        return VStack(alignment: .leading, spacing: 10 * scale) {
            VStack(alignment: .leading, spacing: 4 * scale) {
                PageText("All artists", .pageHeadings, size: 15, color: skin.textPrimary)
                SortLabel(value: sort.rawValue, type: type)
                    .popupMenu { PolymerMenuPanel(sortEntries + viewEntries, width: 180) }
                    .environment(\.drawsMenuSurface, false)
                    .help("Sort artists, or show their covers alone")
                    .accessibilityIdentifier("artists-sort")
            }
            if covers {
                LazyVGrid(columns: fit.grid, alignment: .leading, spacing: 20) {
                    ForEach(artists) { a in ArtistTile(artist: a, side: fit.side, player: player, browser: browser, type: type) }
                }
                .frame(width: width, alignment: .topLeading)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(artists) { a in ArtistRow(artist: a, width: width, player: player, browser: browser, type: type) }
                }
                .frame(width: width)
            }
        }
    }

    private var sortEntries: [MenuEntry] {
        ArtistSort.allCases.map { s in .action(s.rawValue, checked: sort == s) { sort = s } }
    }

    private var viewEntries: [MenuEntry] {
        guard let settings else { return [] }
        let covers = settings.data.artistCovers
        return [.divider, .action("With Songs", checked: !covers) { settings.data.artistCovers = false },
                .action("Covers Only", checked: covers) { settings.data.artistCovers = true }]
    }

    /// Who was heard last, from the listening history (the songs' own dates without one).
    private func recent(_ all: [LibraryPagesModel.Artist]) -> [ArtistShelf.Item] {
        let byName = Dictionary(all.map { (Collation.fold($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        let now = MusicLibrary.now()
        var seen = Set<String>(), out: [ArtistShelf.Item] = []
        func add(_ name: String, _ date: Date) {
            let key = Collation.fold(name)
            guard let a = byName[key], seen.insert(key).inserted else { return }
            out.append(ArtistShelf.Item(artist: a, detail: Fmt.ago(date, now: now, calendar: .local).capitalizedFirst))
        }
        if let listens = browser.history?.listens, !listens.isEmpty {
            for l in listens.suffix(2_000).sorted(by: { $0.endedAt > $1.endedAt }) where out.count < 16 { add(l.artist, l.endedAt) }
        } else {
            for t in browser.library.tracks.filter({ $0.lastPlayed != nil }).sorted(by: { $0.lastPlayed! > $1.lastPlayed! }) where out.count < 16 {
                add(t.displayArtist, t.lastPlayed!)
            }
        }
        return out
    }

    private func filtered(_ all: [LibraryPagesModel.Artist]) -> [LibraryPagesModel.Artist] {
        guard !browser.filter.isEmpty else { return all }
        let names = Set(browser.artists.map(\.name))
        return all.filter { names.contains($0.name) }
    }
}

/// The artist played most, large, with the runners-up beside or under them.
private struct TopArtist: View {
    let ranking: ArtistRanking
    let width: Double
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let (artist, value) = ranking.artists[0], actions = actions, browser = browser
        let beside = width >= 700, rest = Array(ranking.artists.dropFirst().prefix(beside ? 5 : 4))
        let side = (width >= 560 ? 212 : 132) * scale, gap = (width >= 560 ? 24 : 16) * scale
        let ranks = min(340 * scale, width * 0.36), labels = width - side - gap - (beside ? ranks + gap : 0) >= 210
        return VStack(alignment: .leading, spacing: 18 * scale) {
            HStack(alignment: .top, spacing: gap) {
                ArtistMosaic(artist: artist, library: browser.library, size: side, type: type)
                    .contentShape(Rectangle())
                    .onTapGesture { browser.open(.artist(artist.name)) }
                    .polymerContextMenu { actions?.artistMenu(artist.name) ?? [] }
                info(artist, value, labels: labels)
                    .frame(minHeight: side, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if beside { list(Array(rest.enumerated()), top: value).frame(width: ranks) }
            }
            if !beside, !rest.isEmpty {
                // Two across, read down.
                let ranked = Array(rest.enumerated()), half = width >= 480 ? (ranked.count + 1) / 2 : ranked.count
                HStack(alignment: .top, spacing: 20 * scale) {
                    list(Array(ranked.prefix(half)), top: value)
                    if half < ranked.count { list(Array(ranked.dropFirst(half)), top: value) }
                }
            }
        }
        .accessibilityIdentifier("artists-top")
    }

    private func info(_ a: LibraryPagesModel.Artist, _ value: Int, labels: Bool) -> some View {
        let browser = browser, player = player, songs = Array(a.ranked(browser.library).prefix(3)), all = a.allTracks
        return VStack(alignment: .leading, spacing: 0) {
            PageText(ranking.byPlays ? "Your most played artist" : "Most songs in your library", .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
            PageText(a.name, .pageTitles, size: width >= 560 ? 30 : 20, color: skin.textPrimary).lineLimit(2)
                .padding(EdgeInsets(top: 6 * scale, leading: 0, bottom: 4 * scale, trailing: 0))
                .contentShape(Rectangle())
                .onTapGesture { browser.open(.artist(a.name)) }
                .help("Show \(a.name)")
            PageText(ranking.byPlays ? ranking.label(value) + " · " + a.facts : a.facts, .pageDetails, size: 11.5, color: skin.textSecondary).lineLimit(2)
            if width >= 560 {
                VStack(spacing: 0) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                        TrackLine(track: t, number: i + 1, list: songs, player: player, type: type)
                    }
                }
                .padding(EdgeInsets(top: 10 * scale, leading: -10 * scale, bottom: 0, trailing: 0))
            }
            Spacer(minLength: 12 * scale)
            HStack(spacing: 8) {
                PagePill(title: labels ? "Play" : nil, glyph: PanelGlyph.play, prominent: true, type: type) { if let f = all.first { player.play(f, in: all) } }
                    .help("Play")
                PagePill(title: labels ? "Shuffle" : nil, glyph: PanelGlyph.shuffle, type: type) { player.playShuffled(all) }.help("Shuffle")
            }
        }
    }

    private func list(_ rest: [(offset: Int, element: (artist: LibraryPagesModel.Artist, value: Int))], top: Int) -> some View {
        let browser = browser, actions = actions
        return VStack(spacing: 2 * scale) {
            ForEach(rest, id: \.element.artist.id) { i, r in
                let a = r.artist
                RankRow(rank: ProfileStats.Rank(id: "artist-" + a.name, title: a.name, subtitle: a.genre.isEmpty ? count(a.trackCount, "song") : a.genre,
                                                count: r.value, seconds: a.duration, cover: browser.library.artistPicture(a.name) ?? a.cover, target: a.name),
                        number: i + 2, share: Double(r.value) / Double(max(1, top)), library: browser.library, type: type,
                        help: ranking.label(r.value), menu: { actions?.artistMenu(a.name) ?? [] }) { browser.open(.artist(a.name)) }
            }
        }
    }
}

/// Artists side by side in a row that scrolls.
struct ArtistShelf: View {
    struct Item { let artist: LibraryPagesModel.Artist, detail: String }
    let title: String
    let items: [Item]
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let browser = browser, actions = actions, side = 96 * scale
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10 * scale) {
                PageText(title, .pageHeadings, size: 15, color: skin.textPrimary)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14 * scale) {
                        ForEach(items, id: \.artist.id) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                ArtistAvatar(library: browser.library, name: item.artist.name, key: item.artist.cover, size: side, type: type)
                                PageText(item.artist.name, .pageTitles, size: 12, color: skin.textPrimary).lineLimit(1)
                                    .padding(EdgeInsets(top: 5, leading: 0, bottom: 0, trailing: 0))
                                PageText(item.detail, .pageDetails, size: 10.5, color: skin.textTertiary).lineLimit(1)
                            }
                            .frame(width: side, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { browser.open(.artist(item.artist.name)) }
                            .polymerContextMenu { actions?.artistMenu(item.artist.name) ?? [] }
                            .help("Show \(item.artist.name)")
                        }
                    }
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                }
            }
        }
    }
}

/// An artist's picture; without one, four of their covers in a square, or the one there is.
struct ArtistMosaic: View {
    let artist: LibraryPagesModel.Artist
    let library: MusicLibrary
    let size: Double
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        let covers = library.artistPicture(artist.name) == nil ? Array(artist.albums.compactMap(\.group.coverKey).prefix(4)) : []
        if covers.count == 4 {
            let half = (size - 2) / 2
            VStack(spacing: 2) {
                ForEach(0..<2) { r in
                    HStack(spacing: 2) { ForEach(0..<2) { c in CoverView(library: library, key: covers[r * 2 + c], size: half, type: type) } }
                }
            }
            .frame(width: size, height: size)
        } else {
            ArtistAvatar(library: library, name: artist.name, key: artist.cover, size: size, type: type)
        }
    }
}

/// An artist with what there is to play: portrait, name and facts, and the songs played most. A click opens their profile.
private struct ArtistRow: View, Equatable {
    let artist: LibraryPagesModel.Artist
    let width: Double
    let player: Player
    let browser: Browser
    let type: PanelType
    @State private var hovering = false
    @Environment(\.pageScale) private var scale
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    nonisolated static func == (a: ArtistRow, b: ArtistRow) -> Bool { a.artist == b.artist && a.width == b.width && a.browser === b.browser }

    var body: some View {
        let artist = artist, player = player, browser = browser, actions = actions, library = browser.library
        let wide = width >= 520, side = (wide ? 104 : 64) * scale, ranked = artist.ranked(library), songs = Array(ranked.prefix(4))
        let plays = ranked.reduce(0) { $0 + $1.plays }
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16 * scale) {
                ArtistMosaic(artist: artist, library: library, size: side, type: type)
                VStack(alignment: .leading, spacing: 3 * scale) {
                    PageText(artist.name, .pageTitles, size: wide ? 18 : 14.5, color: skin.textPrimary).lineLimit(wide ? 2 : 1)
                    PageText(artist.facts, .pageDetails, size: 11, color: skin.textSecondary).lineLimit(2)
                    if plays > 0 { PageText(count(plays, "play"), .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1) }
                }
                .frame(width: wide ? max(150, width * 0.27) : nil, alignment: .leading)
                .frame(maxWidth: wide ? nil : .infinity, alignment: .leading)
                if wide {
                    VStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                            TrackLine(track: t, number: i + 1, list: ranked, player: player, type: type)
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                }
                PagePill(title: nil, glyph: PanelGlyph.play, prominent: hovering, type: type) { if let f = artist.allTracks.first { player.play(f, in: artist.allTracks) } }
                    .help("Play \(artist.name)")
            }
            .padding(vertical: 14 * scale)
            skin.textPrimary.opacity(0.07).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { browser.open(.artist(artist.name)) }
        .polymerContextMenu { actions?.artistMenu(artist.name) ?? [] }
        .accessibilityIdentifier("artist-card-" + artist.name)
    }
}

/// An artist: their covers, their name and how much of them there is.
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
                ArtistMosaic(artist: artist, library: browser.library, size: side, type: type)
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

/// An artist's profile.
struct ArtistPage: View {
    let name: String
    let player: Player
    let browser: Browser
    let type: PanelType
    let data: AppSettingsData
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    static let topCount = 10

    var body: some View {
        let library = browser.library, artist = LibraryPagesModel.of(library).artist(name)
        let sections = (store?.sections(.artist) ?? PageID.artist.sections).filter { artist.map(shows($0)) ?? false }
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
        case .artistStats: stats(artist, width: width)
        case .artistListening: listening(scale: scale)
        case .artistTop: top(artist, width: width)
        case .artistAlbums: covers("Albums", artist.albums, width: width, scale: scale, byArtist: false, id: "artist-albums")
        case .artistAppears:
            covers("Appears on", LibraryPagesModel.of(browser.library).appearances(of: name), width: width, scale: scale, byArtist: true, id: "artist-appears")
        case .artistRelated:
            ArtistShelf(title: "More " + artist.genre.lowercased(), items: related(artist), player: player, browser: browser, type: type)
        default: EmptyView()
        }
    }

    /// Whether a section has anything to show (one that has not leaves no gap).
    private func shows(_ section: CustomElement) -> (LibraryPagesModel.Artist) -> Bool {
        { artist in
            switch section {
            case .artistListening: Self.months(listens, now: MusicLibrary.now(), calendar: .local).contains { $0.count > 0 }
            case .artistAlbums: !artist.albums.isEmpty
            case .artistAppears: !LibraryPagesModel.of(browser.library).appearances(of: name).isEmpty
            case .artistRelated: !related(artist).isEmpty
            default: true
            }
        }
    }

    /// The listens of this artist, oldest first.
    private var listens: [Listen] {
        let key = Collation.fold(name), exact = name
        return (browser.history?.listens ?? []).filter { $0.artist == exact || Collation.fold($0.artist) == key }.sorted { $0.endedAt < $1.endedAt }
    }

    private func header(_ artist: LibraryPagesModel.Artist, width: Double, scale: Double) -> some View {
        let side = max(40, min((width >= 520 ? 212 : 120) * scale, width * 0.45)), player = player, browser = browser, all = artist.allTracks
        // Not where the picture beside it is that very cover.
        let latest = width >= 760 && (artist.albums.count >= 4 || artist.albums.count > 0 && browser.library.artistPicture(name) != nil) ? artist.albums.first : nil
        let words = width - side - 24 - (latest == nil ? 0 : 184) >= 290, name = name, library = browser.library
        return HStack(alignment: .bottom, spacing: 24) {
            ArtistMosaic(artist: artist, library: library, size: side, type: type)
                .contentShape(Rectangle())
                .onTapGesture { AppActions.choosePicture(for: name, in: library) }
                .help("Choose a picture")
                .accessibilityIdentifier("artist-picture")
            VStack(alignment: .leading, spacing: 0) {
                PageText("Artist", .pageDetails, size: 11, color: skin.textTertiary)
                PageText(name, .pageTitles, size: width >= 520 ? 36 : 22, color: skin.textPrimary).lineLimit(2)
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
                PageText(artist.facts + " · " + LibraryPagesModel.runtime(artist.duration), .pageDetails, size: 11.5, color: skin.textSecondary).lineLimit(2)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 16, trailing: 0))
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
            if let latest { newest(latest, scale: scale) }
        }
    }

    /// Their newest record, at the header's end.
    private func newest(_ a: LibraryPagesModel.Album, scale: Double) -> some View {
        let browser = browser, player = player, actions = actions, key = a.group.key
        return VStack(alignment: .leading, spacing: 2) {
            PageText("Latest release", .pageDetails, size: 11, color: skin.textTertiary).padding(EdgeInsets(top: 0, leading: 0, bottom: 5, trailing: 0))
            PageCover(library: browser.library, album: key, key: a.group.coverKey, size: 120 * scale, type: type,
                      onOpen: { browser.open(.album(key)) }, onPlay: { if let f = a.tracks.first { player.play(f, in: a.tracks) } })
                .polymerContextMenu { actions?.albumMenu(key) ?? [] }
            PageText(a.group.title, .pageTitles, size: 12, color: skin.textPrimary).lineLimit(1).padding(EdgeInsets(top: 5, leading: 0, bottom: 0, trailing: 0))
            PageText(a.group.year.map { "\($0)" } ?? count(a.tracks.count, "song"), .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
        }
        .frame(width: 120 * scale, alignment: .leading)
    }

    /// The listener and this artist in figures.
    private func stats(_ artist: LibraryPagesModel.Artist, width: Double) -> some View {
        let library = browser.library, ranking = ArtistRanking(LibraryPagesModel.of(library).artists, library), listens = listens
        let plays = artist.plays(library), all = ranking.byPlays ? ranking.artists.reduce(0) { $0 + $1.value } : 0
        let place = (ranking.artists.firstIndex { $0.artist.name == name } ?? 0) + 1
        let tracks = artist.allTracks.map { library.track(id: $0.id) ?? $0 }, liked = tracks.reduce(0) { $0 + ($1.liked ? 1 : 0) }
        let last = [listens.last?.endedAt, tracks.compactMap(\.lastPlayed).max()].compactMap { $0 }.max()
        let added = tracks.map(\.added).min().map { ProfileStats.shortDate.string(from: $0, in: .local) } ?? ""
        func share(_ part: Int) -> String {
            let p = Double(part) / Double(max(1, all)) * 100
            return p > 0 && p < 1 ? "Under 1% of all plays" : "\(Int(p.rounded()))% of all plays"
        }
        let cells: [(String, String, String)] = [
            ("Plays", Fmt.count(plays), plays > 0 ? share(plays) : "Not played yet"),
            ("Your ranking", plays > 0 ? "#\(place)" : "–", "Of \(count(ranking.artists.count, "artist"))"),
            ("Listening time", Fmt.duration(listens.reduce(0) { $0 + ProfileStats.heard($1) }), count(listens.count, "listen")),
            ("Last played", last.map { Fmt.ago($0, now: MusicLibrary.now(), calendar: .local).capitalizedFirst } ?? "–", "Added \(added)"),
            ("First heard", listens.first.map { ProfileStats.shortDate.string(from: $0.startedAt, in: .local) } ?? "–", listens.first?.title ?? " "),
            ("Liked", Fmt.count(liked), "Of \(count(artist.trackCount, "song"))"),
        ]
        return StatCells(cells: cells, columns: width >= 900 ? 6 : width >= 420 ? 3 : 2).accessibilityIdentifier("artist-stats")
    }

    /// Listens a month over the last twelve.
    @ViewBuilder
    private func listening(scale: Double) -> some View {
        let months = Self.months(listens, now: MusicLibrary.now(), calendar: .local)
        if let peak = months.map(\.count).max(), peak > 0 {
            VStack(alignment: .leading, spacing: 8 * scale) {
                HStack(alignment: .bottom, spacing: 8 * scale) {
                    PageText("Your listening", .pageHeadings, size: 15, color: skin.textPrimary)
                    PageText("Per month, at most \(peak)", .pageDetails, size: 11, color: skin.textTertiary)
                }
                Bars(values: months.map(\.count), peak: peak, height: 84 * scale, gap: 4, highlight: 11, color: skin.textPrimary, accent: skin.accent)
                HStack(spacing: 4) {
                    ForEach(Array(months.enumerated()), id: \.offset) { _, m in
                        PageText(m.label, .pageDetails, size: 10, color: skin.textTertiary).lineLimit(1).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .accessibilityIdentifier("artist-listening")
        }
    }

    /// Listens in each of the twelve months up to `now`, this month last.
    static func months(_ listens: [Listen], now: Date, calendar cal: Calendar) -> [(label: String, count: Int)] {
        func index(_ d: Date) -> Int { let k = cal.dateComponents(from: d); return (k.year ?? 0) * 12 + (k.month ?? 1) - 1 }
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], first = index(now) - 11
        var counts = [Int](repeating: 0, count: 12)
        for l in listens { let i = index(l.startedAt) - first; if counts.indices.contains(i) { counts[i] += 1 } }
        return counts.enumerated().map { (label: names[(first + $0.offset) % 12], count: $0.element) }
    }

    /// Others in the same genre, the most played first.
    private func related(_ artist: LibraryPagesModel.Artist) -> [ArtistShelf.Item] {
        guard !artist.genre.isEmpty else { return [] }
        let ranking = ArtistRanking(LibraryPagesModel.of(browser.library).artists.filter { $0.genre == artist.genre && $0.name != name }, browser.library)
        return ranking.artists.prefix(16).map { ArtistShelf.Item(artist: $0.artist, detail: ranking.label($0.value)) }
    }

    /// The songs played most, or the first ones while nothing has been played: ten, in two columns where there is room.
    private func top(_ artist: LibraryPagesModel.Artist, width: Double) -> some View {
        let ranked = artist.ranked(browser.library), list = Array(ranked.prefix(Self.topCount)), played = (list.first?.plays ?? 0) > 0
        let columns = width >= 760 && list.count > 4 ? 2 : 1, rows = (list.count + columns - 1) / columns
        return VStack(alignment: .leading, spacing: 8) {
            PageText(played ? "Most played" : "Songs", .pageHeadings, size: 15, color: skin.textPrimary)
            HStack(alignment: .top, spacing: 20) {
                ForEach(0..<columns) { c in
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated().dropFirst(c * rows).prefix(rows)), id: \.element.id) { i, t in
                            ArtistSong(track: t, rank: i + 1, list: ranked, showsAlbum: columns == 1 && width >= 440, player: player, library: browser.library, type: type)
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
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
