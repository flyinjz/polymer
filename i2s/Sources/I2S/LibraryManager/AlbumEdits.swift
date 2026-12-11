// The album editor's edits on a draft of an album's tracks (meimei MetadataPage AlbumEditor:
// shared fields, Case, Clean Up, Numbers, Artist), as plain functions the view and the
// checks share.
import Polymer

enum AlbumEdits {
    /// The value every track shares, or "" when they differ (shown as "Multiple values").
    static func shared(_ key: KeyPath<MusicTrack, String>, _ draft: [MusicTrack]) -> String {
        Set(draft.map { $0[keyPath: key] }).count == 1 ? draft.first?[keyPath: key] ?? "" : ""
    }

    static func mixed(_ key: KeyPath<MusicTrack, String>, _ draft: [MusicTrack]) -> Bool { Set(draft.map { $0[keyPath: key] }).count > 1 }

    /// Sets a field on every track.
    static func set(_ key: WritableKeyPath<MusicTrack, String>, _ value: String, in draft: inout [MusicTrack]) {
        for i in draft.indices { draft[i][keyPath: key] = value }
    }

    static func caseTitles(_ draft: inout [MusicTrack], _ style: CaseStyle) {
        for i in draft.indices {
            draft[i].title = TitleCaser.apply(draft[i].title, style: style)
            draft[i].album = TitleCaser.apply(draft[i].album, style: style)
        }
    }

    /// The rules from Clean Up on this album.
    static func cleanUp(_ draft: inout [MusicTrack], _ rules: CleanupRules) {
        for i in draft.indices {
            draft[i].title = MetadataCleanup.title(draft[i].title, rules)
            draft[i].album = MetadataCleanup.title(draft[i].album, rules)
            draft[i].artist = MetadataCleanup.name(draft[i].artist, rules)
            draft[i].albumArtist = MetadataCleanup.name(draft[i].albumArtist, rules)
        }
    }

    /// Numbers the tracks in order, from 1 on each disc.
    static func renumber(_ draft: inout [MusicTrack]) {
        var counters: [Int: Int] = [:]
        for i in draft.indices {
            let disc = draft[i].discNumber ?? 1
            counters[disc, default: 0] += 1
            draft[i].trackNumber = counters[disc]
        }
    }

    /// Digits only, at most four: the year field.
    static func year(_ text: String) -> Int? { Int(String(text.filter(\.isNumber).prefix(4))) }
    static func number(_ text: String) -> Int? { Int(text.filter(\.isNumber)) }
}
