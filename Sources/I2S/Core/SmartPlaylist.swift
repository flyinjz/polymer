// Ported from meimei Core/SmartPlaylist.swift: smart playlist rules, operators and orders over
// `MusicTrack`. Text compares fold case, accents and width (`Collation.fold`, Foundation's
// [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]); text order is Collation (Finder).
import Polymer

enum SmartField: String, Codable, CaseIterable, Identifiable, Sendable {
    case title, artist, albumArtist, album, genre, composer, format
    case year, playCount, duration, sampleRate, bitDepth
    case addedDaysAgo, playedDaysAgo
    case liked, hiRes, lossless

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .albumArtist: return "Album artist"
        case .album: return "Album"
        case .genre: return "Genre"
        case .composer: return "Composer"
        case .format: return "Format"
        case .year: return "Year"
        case .playCount: return "Play count"
        case .duration: return "Length (min)"
        case .sampleRate: return "Sample rate (kHz)"
        case .bitDepth: return "Bit depth"
        case .addedDaysAgo: return "Days since added"
        case .playedDaysAgo: return "Days since played"
        case .liked: return "Liked"
        case .hiRes: return "Hi-Res"
        case .lossless: return "Lossless"
        }
    }

    enum Kind { case text, number, flag }

    var kind: Kind {
        switch self {
        case .title, .artist, .albumArtist, .album, .genre, .composer, .format: return .text
        case .year, .playCount, .duration, .sampleRate, .bitDepth, .addedDaysAgo, .playedDaysAgo: return .number
        case .liked, .hiRes, .lossless: return .flag
        }
    }

    /// Plays and likes change whether a track matches (the library re-counts these on a play or like).
    var followsListening: Bool { self == .playCount || self == .playedDaysAgo || self == .liked }
}

enum SmartOp: String, Codable, CaseIterable, Identifiable, Sendable {
    case contains, equals, notContains, gte, lte, isTrue, isFalse
    var id: String { rawValue }

    var label: String {
        switch self {
        case .contains: return "contains"
        case .equals: return "is"
        case .notContains: return "does not contain"
        case .gte: return "at least"
        case .lte: return "at most"
        case .isTrue: return "is yes"
        case .isFalse: return "is no"
        }
    }

    static func ops(for field: SmartField) -> [SmartOp] {
        switch field.kind {
        case .flag: return [.isTrue, .isFalse]
        case .number: return [.equals, .gte, .lte]
        case .text: return [.contains, .equals, .notContains]
        }
    }
}

struct SmartRule: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var field: SmartField = .genre
    var op: SmartOp = .contains
    var value: String = ""

    init(id: UUID = UUID(), field: SmartField = .genre, op: SmartOp = .contains, value: String = "") {
        self.id = id; self.field = field; self.op = op; self.value = value
    }

    func matches(_ track: MusicTrack, now: Date) -> Bool {
        switch field {
        case .liked: return flag(track.liked)
        case .hiRes: return flag(track.isHiRes)
        case .lossless: return flag(track.isLossless)
        case .year: return track.year.map { number(Double($0)) } ?? false
        case .playCount: return number(Double(track.plays))
        case .duration: return number(track.duration / 60)
        case .sampleRate: return number(Double(track.sampleRate) / 1000)
        case .bitDepth: return number(Double(track.bitDepth))
        case .addedDaysAgo: return number(now.timeIntervalSince(track.added) / 86_400)
        case .playedDaysAgo:
            guard let played = track.lastPlayed else { return false }
            return number(now.timeIntervalSince(played) / 86_400)
        case .title: return text(track.title)
        case .artist: return text(track.artist)
        case .albumArtist: return text(track.albumArtist)
        case .album: return text(track.album)
        case .genre: return text(track.genre)
        case .composer: return text(track.composer ?? "")
        case .format: return text(track.format)
        }
    }

    private func flag(_ value: Bool) -> Bool {
        op == .isFalse ? !value : value
    }

    private func text(_ raw: String) -> Bool {
        let needle = Collation.fold(value.trimmingWhitespace)
        let folded = Collation.fold(raw)
        let found = needle.isEmpty || folded.contains(needle)
        switch op {
        case .contains: return found
        case .notContains: return !found || needle.isEmpty
        default: return folded == needle
        }
    }

    private func number(_ n: Double) -> Bool {
        guard let target = Double(value.trimmingWhitespace) else { return false }
        switch op {
        case .gte: return n >= target
        case .lte: return n <= target
        // Whole-number comparison so "length is 3" matches a 3:20 song.
        default: return n.rounded(.down) == target.rounded(.down)
        }
    }
}

enum SmartOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case library, recentlyAdded, mostPlayed, recentlyPlayed, title, random

    var id: String { rawValue }

    var label: String {
        switch self {
        case .library: return "Album order"
        case .recentlyAdded: return "Recently added"
        case .mostPlayed: return "Most played"
        case .recentlyPlayed: return "Recently played"
        case .title: return "Title"
        case .random: return "Random"
        }
    }

    /// Plays change the order (the library re-resolves these on a play).
    var followsListening: Bool { self == .mostPlayed || self == .recentlyPlayed }

    func sort(_ tracks: inout [MusicTrack], now: Date) {
        switch self {
        case .library:
            tracks.sort(by: MusicTrack.libraryOrder)
        case .recentlyAdded:
            tracks.sort { $0.added > $1.added }
        case .mostPlayed:
            tracks.sort { $0.plays != $1.plays ? $0.plays > $1.plays : MusicTrack.libraryOrder($0, $1) }
        case .recentlyPlayed:
            tracks.sort { ($0.lastPlayed?.timeIntervalSinceReferenceDate ?? -.infinity) > ($1.lastPlayed?.timeIntervalSinceReferenceDate ?? -.infinity) }
        case .title:
            tracks.sort { Collation.compare($0.title, $1.title) == .less }
        case .random:
            // Stable per day, so the list doesn't reshuffle on every redraw.
            let seed = UInt64(max(0, now.timeIntervalSince1970 / 86_400))
            tracks.sort { Self.mix($0.id, seed) < Self.mix($1.id, seed) }
        }
    }

    private static func mix(_ id: UUID, _ seed: UInt64) -> UInt64 {
        var x = seed
        for b in id.bytes { x = (x ^ UInt64(b)) &* 0x100000001B3 }
        return x
    }
}

extension MusicTrack {
    /// More than CD resolution in either sample rate or word length.
    var isHiRes: Bool { sampleRate > 44_100 || bitDepth > 16 }
}

extension String {
    /// Without leading and trailing spaces and tabs (Foundation's `.whitespaces`).
    var trimmingWhitespace: String {
        var s = Substring(self)
        while let f = s.first, f == " " || f == "\t" { s.removeFirst() }
        while let l = s.last, l == " " || l == "\t" { s.removeLast() }
        return String(s)
    }
}
