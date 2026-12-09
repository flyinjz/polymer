import Polymer

/// What the centre column shows: a library view, a collection, a smart playlist, or one album or artist.
enum LibrarySection: Hashable, Sendable {
    case all, albums, artists, liked, recentlyAdded, recentlyPlayed, mostPlayed
    case hiRes, addedThisMonth, unplayed
    case album(String)
    case artist(String)
    case playlist(UUID)

    var title: String {
        switch self {
        case .all: "All Music"
        case .albums: "Albums"
        case .artists: "Artists"
        case .liked: "Liked Songs"
        case .recentlyAdded: "Recently Added"
        case .recentlyPlayed: "Recently Played"
        case .mostPlayed: "Most Played"
        case .hiRes: "Hi-Res"
        case .addedThisMonth: "Added This Month"
        case .unplayed: "Unplayed"
        case .album, .artist, .playlist: ""
        }
    }

    /// Albums and Artists list groups, not songs.
    var isGroupList: Bool { self == .albums || self == .artists }

    /// The smart playlists in the right column, in order.
    static let smart: [LibrarySection] = [.hiRes, .addedThisMonth, .unplayed]

    /// Whether `t` belongs to this smart playlist or collection (true for the plain views).
    func includes(_ t: MusicTrack, now: Date) -> Bool {
        switch self {
        case .liked: t.liked
        case .recentlyPlayed: t.lastPlayed != nil
        case .mostPlayed: t.plays > 0
        case .hiRes: t.bitDepth > 16 || t.sampleRate > 48_000
        case .addedThisMonth: now.timeIntervalSinceReferenceDate - t.added.timeIntervalSinceReferenceDate < 30 * 86_400
        case .unplayed: t.plays == 0
        case .artist(let name): Collation.fold(t.displayArtist) == Collation.fold(name)
        default: true
        }
    }
}

/// The centre column's state, shared with the sidebar (which view) and the status bar (how many
/// shown): section, filter, column sort and grouping. `rows` is the table in the order shown,
/// worked out again only when the library or one of these changes.
@MainActor
@Observable
final class Browser {
    let library: MusicLibrary
    var section = LibrarySection.all {
        didSet { if section != oldValue { filter = "" } }
    }
    var filter = ""
    /// The clicked column, nil for the section's own order.
    private(set) var sort: MusicSort?
    private(set) var ascending = true
    /// Rows of the same album together, in album order (the table has no group headings yet).
    var grouped = false
    /// Selected rows of the table, by track id (kept across sorting and filtering).
    var selection: Set<UUID> = []

    @ObservationIgnored private var cacheKey: Key?
    /// Changes each time `rows` is worked out again (the table redraws its visible rows then).
    @ObservationIgnored private(set) var rowsVersion = 0
    @ObservationIgnored private var cached: [MusicTrack] = []
    @ObservationIgnored private var indexKey: Key?
    @ObservationIgnored private var cachedIndex: [UUID: Int] = [:]

    private struct Key: Equatable {
        let revision: Int, section: LibrarySection, filter: String, sort: MusicSort?, ascending: Bool, grouped: Bool
    }

    init(library: MusicLibrary) { self.library = library }

    /// A click on a column title: sorts by it, a second click reverses it, a third goes back to the section's order.
    func sortBy(_ column: MusicSort) {
        if sort != column { sort = column; ascending = true } else if ascending { ascending = false } else { sort = nil; ascending = true }
    }

    /// The header's sort for the table; setting it acts like a click on that column's title.
    var tableSort: TableSort? {
        get { sort.map { TableSort(column: $0.rawValue, ascending: ascending) } }
        set {
            guard let column = newValue.flatMap({ MusicSort(rawValue: $0.column) }) else { sort = nil; ascending = true; return }
            sortBy(column)
        }
    }

    /// Where the track with `id` is in `rows`, nil when not shown.
    func row(of id: UUID) -> Int? {
        let shown = rows
        if indexKey != cacheKey {
            cachedIndex = [:]
            cachedIndex.reserveCapacity(shown.count)
            for (i, t) in shown.enumerated() { cachedIndex[t.id] = i }
            indexKey = cacheKey
        }
        return cachedIndex[id]
    }

    /// The selected tracks in table order.
    var selectedRows: [MusicTrack] { selection.isEmpty ? [] : rows.filter { selection.contains($0.id) } }

    /// The songs shown, in table order.
    var rows: [MusicTrack] {
        // Plays and likes change only the sections and the sort that show them; others keep their rows.
        let live = sort == .plays || {
            switch section { case .liked, .recentlyPlayed, .mostPlayed, .unplayed, .playlist: true; default: false }
        }()
        let key = Key(revision: live ? library.revision : library.tracksRevision, section: section, filter: filter, sort: sort,
                      ascending: ascending, grouped: grouped)
        if key != cacheKey {
            cached = compute(key)
            cacheKey = key
            rowsVersion &+= 1
        }
        return cached
    }

    private func compute(_ key: Key) -> [MusicTrack] {
        if key.section.isGroupList { return [] }
        let now = MusicLibrary.now()
        var list: [MusicTrack]
        switch key.section {
        case .album(let k): list = library.tracks(inAlbum: k)
        case .playlist(let id): list = library.tracks(inPlaylist: id)
        case .recentlyAdded: list = Array(MusicSort.added.sorted(library.tracks, ascending: false).prefix(500))
        case .recentlyPlayed:
            list = library.tracks.filter { $0.lastPlayed != nil }
                .sorted { ($0.lastPlayed?.timeIntervalSinceReferenceDate ?? 0) > ($1.lastPlayed?.timeIntervalSinceReferenceDate ?? 0) }
        case .mostPlayed: list = MusicSort.plays.sorted(library.tracks.filter { $0.plays > 0 }, ascending: false)
        default: list = library.tracks.filter { key.section.includes($0, now: now) }
        }
        let needle = Collation.fold(key.filter.trimmingSpaces)
        if !needle.isEmpty {
            list = list.filter { t in
                Collation.fold(t.title).contains(needle) || Collation.fold(t.artist).contains(needle)
                    || Collation.fold(t.album).contains(needle) || Collation.fold(t.genre).contains(needle)
            }
        }
        if let sort = key.sort { list = sort.sorted(list, ascending: key.ascending) }
        if key.grouped {
            var first: [String: Int] = [:]
            let group = list.indices.map { i in
                let k = list[i].albumKey
                if let f = first[k] { return f }
                first[k] = i
                return i
            }
            list = list.indices.sorted { i, j in group[i] == group[j] ? i < j : group[i] < group[j] }.map { list[$0] }
        }
        return list
    }

    /// Albums or artists for the group lists, filtered.
    var albums: [MusicAlbum] {
        let needle = Collation.fold(filter.trimmingSpaces)
        return needle.isEmpty ? library.albums
            : library.albums.filter { Collation.fold($0.title).contains(needle) || Collation.fold($0.artist).contains(needle) }
    }

    var artists: [MusicArtist] {
        let needle = Collation.fold(filter.trimmingSpaces)
        return needle.isEmpty ? library.artists : library.artists.filter { Collation.fold($0.name).contains(needle) }
    }

    /// How many items the section shows (songs, or albums / artists).
    var shownCount: Int {
        switch section {
        case .albums: albums.count
        case .artists: artists.count
        default: rows.count
        }
    }
}

extension String {
    /// Without leading and trailing spaces.
    var trimmingSpaces: String {
        var s = Substring(self)
        while s.first == " " { s.removeFirst() }
        while s.last == " " { s.removeLast() }
        return String(s)
    }
}
