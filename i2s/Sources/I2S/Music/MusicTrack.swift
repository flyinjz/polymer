// One song file in the library, the groups derived from the tracks (albums,
// artists) and the column sorts. Text order is Collation.compare (Finder order,
// the same on every OS). Ported from meimei Core/Track.swift and LibraryRules.
import Polymer
import Synchronization

/// A song file and what the library knows about it. Tags come from the file;
/// `plays`, `lastPlayed`, `liked` and `added` are the library's own and survive rescans.
struct MusicTrack: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    /// Full path ('/' separators).
    var path: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var trackNumber: Int?
    var discNumber: Int?
    var year: Int?
    var genre: String
    /// Seconds.
    var duration: Double
    /// "FLAC", "ALAC", "WAV", "AIFF" or "MP3".
    var format: String
    /// Bits per sample; 0 for MP3.
    var bitDepth: Int
    var sampleRate: Int
    var channels: Int
    /// Sample frames in the file (exact for lossless, estimated for MP3).
    var frames: Int
    /// File size in bytes and modification time (seconds since 1970), to notice changes.
    var size: Int
    var modified: Double
    var added: Date
    var plays: Int
    var lastPlayed: Date?
    var liked: Bool
    /// Key of the embedded cover in the artwork store (`MusicLibrary.cover`), nil without one.
    var coverKey: String?
    /// The composer tag; nil until the tag reader reads it (smart playlist rule "Composer").
    var composer: String? = nil
    /// Volume tags (ReplayGain): the gain in dB that levels the song or its album, and the loudest
    /// sample of each (1 is full scale). Nil without the tags.
    var songGain: Double? = nil
    var albumGain: Double? = nil
    var songPeak: Double? = nil
    var albumPeak: Double? = nil
    /// The song's address at its streaming service ("spotify:track:…"); nil for a file.
    var uri: String? = nil

    /// The name the artist views file this track under.
    var displayArtist: String {
        let a = albumArtist.isEmpty ? artist : albumArtist
        return a.isEmpty ? "Unknown Artist" : a
    }

    var displayAlbum: String { album.isEmpty ? "Unknown Album" : album }

    /// Groups tracks into records: same (album) artist and album, ignoring case and accents.
    var albumKey: String { Collation.fold(displayArtist) + "::" + Collation.fold(album) }

    var isLossless: Bool { format != "MP3" && uri == nil }

    /// "44.1 kHz · 24-bit" for lossless, "44.1 kHz" for MP3.
    var qualitySummary: String {
        let khz = Double(sampleRate) / 1000
        let rate = khz.rounded() == khz ? "\(Int(khz)) kHz" : "\(Double(Int(khz * 10)) / 10) kHz"
        return isLossless && bitDepth > 0 ? "\(rate) · \(bitDepth)-bit" : rate
    }

    /// Disc, then track number, then title: the order a record plays in.
    static func albumOrder(_ a: MusicTrack, _ b: MusicTrack) -> Bool {
        let ad = a.discNumber ?? 0, bd = b.discNumber ?? 0
        if ad != bd { return ad < bd }
        let at = a.trackNumber ?? Int.max, bt = b.trackNumber ?? Int.max
        if at != bt { return at < bt }
        let t = Collation.compare(a.title, b.title)
        return t == .equal ? a.path < b.path : t == .less
    }

    /// Artist, album, then album order: the library's natural order.
    static func libraryOrder(_ a: MusicTrack, _ b: MusicTrack) -> Bool {
        let ar = SortNames.compare(a.displayArtist, b.displayArtist)
        if ar != .equal { return ar == .less }
        let al = SortNames.compare(a.album, b.album)
        if al != .equal { return al == .less }
        return albumOrder(a, b)
    }
}

/// How names sort: as written, or without a leading "The", "A" or "An" (Settings). Scans sort off the
/// main actor, so the choice is an atomic.
enum SortNames {
    private static let skipping = Atomic<Bool>(false)
    static var ignoresArticles: Bool {
        get { skipping.load(ordering: .relaxed) }
        set { skipping.store(newValue, ordering: .relaxed) }
    }

    /// The part of `name` that sorts.
    static func key(_ name: String) -> String {
        guard ignoresArticles, let space = name.firstIndex(of: " ") else { return name }
        let word = name[..<space].lowercased()
        guard word == "the" || word == "a" || word == "an" else { return name }
        let rest = name[name.index(after: space)...]
        return rest.isEmpty ? name : String(rest)
    }

    static func compare(_ a: String, _ b: String) -> Ordering { Collation.compare(key(a), key(b)) }
}

/// One record: tracks sharing an `albumKey`, in album order.
struct MusicAlbum: Hashable, Sendable, Identifiable {
    var id: String { key }
    let key: String
    let title: String
    let artist: String
    let year: Int?
    let coverKey: String?
    let trackIDs: [UUID]
    let duration: Double
}

/// One artist (album artist, else artist) with how many records and songs.
struct MusicArtist: Hashable, Sendable, Identifiable {
    var id: String { name }
    let name: String
    let albumCount: Int
    let trackCount: Int
    let coverKey: String?
}

/// Track table columns. Text columns use Collation; ties keep library order.
enum MusicSort: String, CaseIterable, Sendable {
    case title, artist, album, genre, format, track, year, time, plays, quality, added

    /// `tracks` sorted by this column (stable: equal keys keep their order in `tracks`).
    func sorted(_ tracks: [MusicTrack], ascending: Bool = true) -> [MusicTrack] {
        func by<T: Comparable>(_ key: (MusicTrack) -> T) -> [MusicTrack] {
            let keys = tracks.map(key)
            let order = keys.indices.sorted { i, j in
                keys[i] == keys[j] ? i < j : (ascending ? keys[i] < keys[j] : keys[i] > keys[j])
            }
            return order.map { tracks[$0] }
        }
        func text(names: Bool = false, _ key: (MusicTrack) -> String, grouped: ((MusicTrack, MusicTrack) -> Bool)? = nil) -> [MusicTrack] {
            let keys = names ? tracks.map { SortNames.key(key($0)) } : tracks.map(key)
            let order = keys.indices.sorted { i, j in
                let c = Collation.compare(keys[i], keys[j])
                if c == .equal {
                    if let grouped, grouped(tracks[i], tracks[j]) != grouped(tracks[j], tracks[i]) { return grouped(tracks[i], tracks[j]) }
                    return i < j
                }
                return ascending ? c == .less : c == .greater
            }
            return order.map { tracks[$0] }
        }
        switch self {
        case .title: return text(names: true, \.title)
        case .artist: return text(names: true, \.displayArtist, grouped: MusicTrack.libraryOrder)
        case .album: return text(names: true, \.album, grouped: MusicTrack.albumOrder)
        case .genre: return text(\.genre)
        case .format: return text(\.format)
        case .track: return by { $0.trackNumber ?? 0 }
        case .year: return by { $0.year ?? 0 }
        case .time: return by(\.duration)
        case .plays: return by(\.plays)
        case .quality: return by { $0.sampleRate * 100 + $0.bitDepth }
        case .added: return by(\.added)
        }
    }
}
