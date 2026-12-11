// Ported from meimei Core/Duplicates.swift (and Track.looseAlbumKey / duplicateSongKey): duplicate
// songs and albums. meimei's regexes ([\p{Punct}]+ and \s+ to one space) are a scalar walk here.
import Polymer

struct DuplicateGroup: Identifiable, Sendable {
    enum Kind: Sendable { case songs, albums }
    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    var tracks: [MusicTrack]
}

enum DuplicateIdentity {
    /// The ignored-duplicates list is keyed on this; changing it re-surfaces
    /// groups the user already dismissed.
    static func normalize(_ raw: String) -> String {
        var out = ""
        var pendingSpace = false
        for scalar in Collation.fold(raw).unicodeScalars {
            let blank: Bool
            switch scalar.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
                 .initialPunctuation, .finalPunctuation, .otherPunctuation, .spaceSeparator,
                 .lineSeparator, .paragraphSeparator: blank = true
            default: blank = scalar.properties.isWhitespace
            }
            if blank { pendingSpace = !out.isEmpty; continue }
            if pendingSpace { out.unicodeScalars.append(" "); pendingSpace = false }
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}

extension MusicTrack {
    /// Album identity loose enough to find the same record filed twice.
    var looseAlbumKey: String {
        DuplicateIdentity.normalize(albumArtist) + "::" + DuplicateIdentity.normalize(album)
    }

    /// Same song regardless of file: artist, title, and length to the nearest two seconds.
    var duplicateSongKey: String {
        let seconds = Int((duration / 2).rounded()) * 2
        return DuplicateIdentity.normalize(artist) + "|" + DuplicateIdentity.normalize(title) + "|\(seconds)"
    }
}

enum DuplicateFinder {
    static func groups(in tracks: [MusicTrack]) -> [DuplicateGroup] {
        var songBuckets: [String: [MusicTrack]] = [:]
        var albumBuckets: [String: [MusicTrack]] = [:]
        for track in tracks {
            songBuckets[track.duplicateSongKey, default: []].append(track)
            albumBuckets[track.looseAlbumKey, default: []].append(track)
        }

        var groups: [DuplicateGroup] = songBuckets.compactMap { key, members in
            guard members.count > 1, let sample = members.first,
                  !DuplicateIdentity.normalize(sample.title).isEmpty else { return nil }
            return DuplicateGroup(id: "song:" + key, kind: .songs, title: sample.title,
                                  subtitle: "\(sample.artist) · \(members.count) copies",
                                  tracks: MusicSort.added.sorted(members, ascending: false))
        }

        for (key, members) in albumBuckets {
            let albumKeys = Set(members.map(\.albumKey))
            guard albumKeys.count > 1, let sample = members.first,
                  !DuplicateIdentity.normalize(sample.album).isEmpty else { continue }
            groups.append(DuplicateGroup(id: "album:" + key, kind: .albums, title: sample.album,
                                         subtitle: "\(sample.albumArtist) · \(albumKeys.count) matching albums",
                                         tracks: members.sorted(by: MusicTrack.albumOrder)))
        }
        return groups.sorted {
            let c = Collation.compare($0.title, $1.title)
            return c == .equal ? $0.id < $1.id : c == .less
        }
    }
}
