import Polymer

/// What the centre column shows: a library view, a collection, a smart playlist, or one album or artist.
enum LibrarySection: Hashable, Sendable {
    case all, albums, artists, liked, recentlyAdded, recentlyPlayed, mostPlayed
    case hiRes, addedThisMonth, unplayed
    case album(String)
    case artist(String)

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
        case .album, .artist: ""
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
    var grouped = false

    @ObservationIgnored private var cacheKey: Key?
    @ObservationIgnored private var cached: [MusicTrack] = []

    private struct Key: Equatable {
        let revision: Int, section: LibrarySection, filter: String, sort: MusicSort?, ascending: Bool
    }

    init(library: MusicLibrary) { self.library = library }

    /// A click on a column title: sorts by it, a second click reverses it, a third goes back to the section's order.
    func sortBy(_ column: MusicSort) {
        if sort != column { sort = column; ascending = true } else if ascending { ascending = false } else { sort = nil; ascending = true }
    }

    /// The songs shown, in table order.
    var rows: [MusicTrack] {
        let key = Key(revision: library.revision, section: section, filter: filter, sort: sort, ascending: ascending)
        if key != cacheKey {
            cached = compute(key)
            cacheKey = key
        }
        return cached
    }

    private func compute(_ key: Key) -> [MusicTrack] {
        if key.section.isGroupList { return [] }
        let now = MusicLibrary.now()
        var list: [MusicTrack]
        switch key.section {
        case .album(let k): list = library.tracks(inAlbum: k)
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
