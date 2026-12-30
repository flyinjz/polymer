// Ported from meimei Core/LibraryRules.swift: what the library shows (`LibrarySection`, meimei's
// `LibrarySource` plus `.album`, which meimei kept beside the source as `albumKey`), its stable
// keys, the base list of each section and the filter. Text folds with `Collation.fold` (case,
// accents and width ignored, as meimei's [.caseInsensitive, .diacriticInsensitive]).
// Column sorts are `MusicSort` (Music/MusicTrack.swift), the port of meimei's `TrackSort`.
import Polymer

/// What the centre column shows. The pages wave adds the album and profile pages on `.album` and
/// `.profile`; `Browser.open(_:)` / `goBack()` / `goForward()` are the navigation hooks.
enum LibrarySection: Hashable, Sendable {
    case all
    /// The cover grid; plays like `.all`.
    case albums
    /// The artist grid; plays like `.all`.
    case artists
    case artist(String)
    case genre(String)
    case liked
    case recentlyAdded
    case recentlyPlayed
    case mostPlayed
    case playlist(UUID)
    /// The listener's profile: stats from the listening history.
    case profile
    /// One album (`MusicTrack.albumKey`) open over the page.
    case album(String)
    /// Searching what others share (Soulseek/).
    case findMusic

    /// A stable string for per-view state such as the table's scroll.
    var key: String {
        switch self {
        case .all: "all"
        case .albums: "albums"
        case .artists: "artists"
        case .artist(let a): "artist:" + a
        case .genre(let g): "genre:" + g
        case .liked: "liked"
        case .recentlyAdded: "recentlyAdded"
        case .recentlyPlayed: "recentlyPlayed"
        case .mostPlayed: "mostPlayed"
        case .playlist(let id): "playlist:" + id.uuidString
        case .profile: "profile"
        case .album(let k): "album:" + k
        case .findMusic: "findMusic"
        }
    }

    /// The section a `key` names ("all", "artist:Name", "playlist:UUID", ...), or nil.
    init?(key: String) {
        func rest(_ prefix: String) -> String? { key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : nil }
        switch key {
        case "all": self = .all
        case "albums": self = .albums
        case "artists": self = .artists
        case "liked": self = .liked
        case "recentlyAdded": self = .recentlyAdded
        case "recentlyPlayed": self = .recentlyPlayed
        case "mostPlayed": self = .mostPlayed
        case "profile": self = .profile
        case "findMusic": self = .findMusic
        default:
            if let a = rest("artist:") { self = .artist(a) }
            else if let g = rest("genre:") { self = .genre(g) }
            else if let k = rest("album:") { self = .album(k) }
            else if let p = rest("playlist:"), let id = UUID(uuidString: p) { self = .playlist(id) }
            else { return nil }
        }
    }

    /// Views whose content is a grid rather than a track list.
    var isGrid: Bool { self == .albums || self == .artists }

    /// The fixed titles (meimei `LibraryStore.sourceTitle`); artist and genre are their names.
    /// Album and playlist titles come from the library (`Browser.title`).
    var title: String {
        switch self {
        case .all: "All Music"
        case .albums: "Albums"
        case .artists: "Artists"
        case .artist(let a): a
        case .genre(let g): g
        case .liked: "Liked Songs"
        case .recentlyAdded: "Recently Added"
        case .recentlyPlayed: "Recently Played"
        case .mostPlayed: "Most Played"
        case .playlist: "Playlist"
        case .profile: "Profile"
        case .album: "Album"
        case .findMusic: "Find Music"
        }
    }

    /// Whether plays or likes can change what this section lists.
    var followsListening: Bool {
        switch self {
        case .liked, .recentlyPlayed, .mostPlayed, .playlist: true
        default: false
        }
    }
}

/// What the library shows and how it is filtered: one set of rules for every platform.
enum LibraryRules {
    /// The tracks a section shows before the filter, in the section's order.
    static func base(for section: LibrarySection, tracks: [MusicTrack], now: Date,
                     playlist: (UUID) -> MusicPlaylist?, contents: (MusicPlaylist) -> [MusicTrack],
                     album: (String) -> [MusicTrack]) -> [MusicTrack] {
        switch section {
        case .all, .albums, .artists, .profile:
            return tracks
        case .findMusic:
            return []
        case .album(let k):
            return album(k)
        case .artist(let a):
            return tracks.filter { $0.displayArtist == a || $0.artist == a }
        case .genre(let g):
            return tracks.filter { $0.genre == g }
        case .liked:
            return tracks.filter(\.liked)
        case .recentlyAdded:
            let cutoff = now.timeIntervalSinceReferenceDate - 60 * 86_400
            let newest = { (list: [MusicTrack]) in MusicSort.added.sorted(list, ascending: false) }
            let list = newest(tracks.filter { $0.added.timeIntervalSinceReferenceDate > cutoff })
            return list.count < 25 ? Array(newest(tracks).prefix(100)) : list
        case .recentlyPlayed:
            let played = tracks.filter { $0.lastPlayed != nil }
            let keys = played.map { $0.lastPlayed!.timeIntervalSinceReferenceDate }
            let order = keys.indices.sorted { keys[$0] == keys[$1] ? $0 < $1 : keys[$0] > keys[$1] }
            return Array(order.prefix(200).map { played[$0] })
        case .mostPlayed:
            return Array(MusicSort.plays.sorted(tracks.filter { $0.plays > 0 }, ascending: false).prefix(100))
        case .playlist(let id):
            return playlist(id).map(contents) ?? []
        }
    }

    /// The filter's words, folded (case and accents ignored).
    static func searchWords(_ text: String) -> [String] {
        text.split(separator: " ").map { Collation.fold(String($0)) }
    }

    /// What a filter searches in a track, folded the same way.
    static func searchHaystack(_ t: MusicTrack) -> String {
        Collation.fold([t.title, t.artist, t.album, t.albumArtist, t.genre, t.composer ?? ""].joined(separator: " "))
    }

    /// Tracks whose text holds every word. `searchText` gives a track's text (the browser keeps them while a filter is typed).
    static func filter(_ list: [MusicTrack], by text: String,
                       searchText: (MusicTrack) -> SearchText = { SearchText(searchHaystack($0)) }) -> [MusicTrack] {
        let words = searchWords(text)
        guard !words.isEmpty else { return list }
        return list.filter { t in
            let hay = searchText(t)
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// "3 hr 5 min", "42 min" (meimei `LibraryHeaderView.longDuration`).
    static func longDuration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
    }
}

/// Folded text a filter searches. Plain ASCII is searched by its bytes, which finds what `String.contains`
/// finds many times faster; anything else (or a carriage return, one character with a line feed) by characters.
struct SearchText: Sendable {
    let text: String
    private let plain: Bool

    init(_ text: String) {
        self.text = text
        plain = Self.isPlain(text)
    }

    private static func isPlain(_ s: String) -> Bool { s.utf8.allSatisfy { $0 < 0x80 && $0 != 0x0D } }

    func contains(_ word: String) -> Bool {
        guard plain, !word.isEmpty, Self.isPlain(word) else { return text.contains(word) }
        let found = text.utf8.withContiguousStorageIfAvailable { t in
            word.utf8.withContiguousStorageIfAvailable { w -> Bool in
                guard w.count <= t.count else { return false }
                for i in 0...(t.count - w.count) where t[i] == w[0] {
                    var k = 1
                    while k < w.count, t[i + k] == w[k] { k += 1 }
                    if k == w.count { return true }
                }
                return false
            }
        }
        return (found ?? nil) ?? text.contains(word)
    }
}

// Ported from meimei Core/LibraryRow.swift: the library table's rows, group headings and tracks.
// `TableGroupMode` lives with the settings (Theme/SettingsData.swift), as stored there.

/// One row of the library table: a group header or a track.
enum LibraryRow: Equatable, Sendable {
    case header(title: String, detail: String)
    case track(MusicTrack, stripe: Bool)

    var track: MusicTrack? {
        if case .track(let t, _) = self { return t }
        return nil
    }

    var isHeader: Bool {
        if case .header = self { return true }
        return false
    }

    /// Tracks keep their incoming order within each group; groups are sorted
    /// by title (years newest first). `stripe` alternates per track and restarts in each group.
    static func build(from tracks: [MusicTrack], groupBy: TableGroupMode) -> [LibraryRow] {
        guard groupBy != .none else {
            return tracks.enumerated().map { .track($1, stripe: $0 % 2 == 1) }
        }

        func key(_ t: MusicTrack) -> String {
            switch groupBy {
            case .none: return ""
            case .album: return t.album.isEmpty ? "Unknown Album" : t.album
            case .albumArtist: return t.albumArtist.isEmpty ? "Unknown Artist" : t.albumArtist
            case .genre: return t.genre.isEmpty ? "Unknown" : t.genre
            case .year: return t.year.map(String.init) ?? "Unknown Year"
            }
        }

        var order: [String] = []
        var groups: [String: [MusicTrack]] = [:]
        for track in tracks {
            let k = key(track)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(track)
        }
        if groupBy == .year {
            order.sort { Collation.compare($0, $1) == .greater }
        } else {
            order.sort { Collation.compare($0, $1) == .less }
        }

        var rows: [LibraryRow] = []
        rows.reserveCapacity(tracks.count + order.count)
        for k in order {
            let members = groups[k] ?? []
            let total = members.reduce(0) { $0 + $1.duration }
            let count = members.count == 1 ? "1 track" : "\(members.count) tracks"
            rows.append(.header(title: k, detail: "\(count) · \(Format.clock(Int(total)))"))
            rows.append(contentsOf: members.enumerated().map { .track($1, stripe: $0 % 2 == 1) })
        }
        return rows
    }
}
