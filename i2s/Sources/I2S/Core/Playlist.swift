// Ported from meimei Core/Playlist.swift: a manual or smart playlist. Read leniently: files
// written before smart playlists (id, name, trackIDs) and unknown orders still read.
import Polymer

struct MusicPlaylist: Codable, Hashable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    /// Manual playlists: the tracks, in play order. Unused for smart playlists.
    var trackIDs: [UUID]
    var isSmart: Bool = false
    var matchAll: Bool = true
    var rules: [SmartRule] = []
    /// The starter smart playlists (Hi-Res, Recently Added, Unplayed).
    var isBuiltIn: Bool = false
    /// Smart playlists only: how matches are ordered, and how many to keep.
    var smartOrder: SmartOrder = .library
    var smartLimit: Int? = nil

    init(id: UUID = UUID(), name: String, trackIDs: [UUID] = [], isSmart: Bool = false, matchAll: Bool = true,
         rules: [SmartRule] = [], isBuiltIn: Bool = false, smartOrder: SmartOrder = .library, smartLimit: Int? = nil) {
        self.id = id; self.name = name; self.trackIDs = trackIDs; self.isSmart = isSmart; self.matchAll = matchAll
        self.rules = rules; self.isBuiltIn = isBuiltIn; self.smartOrder = smartOrder; self.smartLimit = smartLimit
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, trackIDs, isSmart, matchAll, rules, isBuiltIn, smartOrder, smartLimit
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        trackIDs = try c.decodeIfPresent([UUID].self, forKey: .trackIDs) ?? []
        isSmart = try c.decodeIfPresent(Bool.self, forKey: .isSmart) ?? false
        matchAll = try c.decodeIfPresent(Bool.self, forKey: .matchAll) ?? true
        rules = (try? c.decodeIfPresent([SmartRule].self, forKey: .rules)) ?? []
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        smartOrder = (try? c.decodeIfPresent(SmartOrder.self, forKey: .smartOrder)) ?? .library
        smartLimit = try c.decodeIfPresent(Int.self, forKey: .smartLimit)
    }

    func matches(_ track: MusicTrack, now: Date) -> Bool {
        guard isSmart, !rules.isEmpty else { return false }
        return matchAll
            ? rules.allSatisfy { $0.matches(track, now: now) }
            : rules.contains { $0.matches(track, now: now) }
    }

    /// Smart playlist contents: matching tracks, ordered and capped.
    func resolveSmart(from tracks: [MusicTrack], now: Date) -> [MusicTrack] {
        var result = tracks.filter { matches($0, now: now) }
        smartOrder.sort(&result, now: now)
        if let smartLimit, smartLimit > 0, result.count > smartLimit {
            result = Array(result.prefix(smartLimit))
        }
        return result
    }

    /// Whether a play or a like can change what this playlist holds or its order.
    var followsListening: Bool { isSmart && (smartOrder.followsListening || rules.contains { $0.field.followsListening }) }

    /// meimei's starter smart playlists, added once to a new library.
    static func starters() -> [MusicPlaylist] {
        [("Hi-Res", [SmartRule(field: .hiRes, op: .isTrue)], SmartOrder.library),
         ("Recently Added", [SmartRule(field: .addedDaysAgo, op: .lte, value: "30")], .recentlyAdded),
         ("Unplayed", [SmartRule(field: .playCount, op: .equals, value: "0")], .library)]
            .map { MusicPlaylist(name: $0.0, isSmart: true, rules: $0.1, isBuiltIn: true, smartOrder: $0.2) }
    }
}

/// A node in the genre browse list.
struct GenreNode: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let count: Int
}
