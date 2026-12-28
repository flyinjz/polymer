// Ported from meimei Core/ListenLog.swift without the crypto seal (phase 2): the history is an
// unsealed append-only `listens.jsonl` (one JSON listen per line) beside `identity.json` (account,
// device, when it began). Every listen is checked against `ListenRules` when it is recorded and
// again each time the file is read back, so a hand-edited line that cannot have happened is
// left out (`Report.implausible`), as are lines that do not read or repeat another (`rejected`).
import Polymer

// MARK: - Listens

/// One listen: what played, when, and how long it was actually heard.
/// Play counts, last-played dates and every statistic are worked out from
/// these; no count is ever stored where it could be edited.
struct Listen: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var trackID: UUID
    /// Identity that survives the file being moved, renamed or re-imported.
    var trackKey: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var trackDuration: Double
    var startedAt: Date
    var endedAt: Date
    /// Seconds the track was audible (playing, volume above zero), timed by
    /// the system's monotonic clock, so changing the date doesn't add any.
    var heardSeconds: Double
    /// The installation that heard it.
    var device: UUID

    static func key(for track: MusicTrack) -> String {
        [track.displayArtist, track.title, track.album].map { $0.lowercased() }.joined(separator: "\u{1F}")
    }
}

/// What counts as a listen, and what can't be real. Checked when a listen is
/// recorded and again every time the history is read back.
enum ListenRules {
    /// Tracks shorter than this never count (as on last.fm).
    static let minimumTrackLength: Double = 30
    /// Slack for crossfades, timer granularity and file-system dates.
    static let tolerance: Double = 15

    /// Half the track or four minutes, whichever comes first.
    static func required(for duration: Double) -> Double { min(duration / 2, 240) }

    static func counts(heard: Double, duration: Double) -> Bool {
        duration >= minimumTrackLength && heard >= required(for: duration)
    }

    /// Why `listen` can't have happened, or nil. `previousEnd` is when the
    /// same device's previous listen ended: one device plays one thing at a time.
    static func problem(_ listen: Listen, previousEnd: Date?, accountCreated: Date, now: Date) -> String? {
        let span = listen.endedAt.timeIntervalSince(listen.startedAt)
        if !listen.heardSeconds.isFinite || !listen.trackDuration.isFinite || !span.isFinite { return "not a number" }
        if listen.trackDuration < minimumTrackLength { return "track too short" }
        if listen.heardSeconds < required(for: listen.trackDuration) - 1 { return "not heard long enough" }
        if span < -1 { return "ends before it starts" }
        if listen.heardSeconds > span + tolerance { return "heard longer than it lasted" }
        if listen.startedAt.timeIntervalSince(accountCreated) < -tolerance { return "before the account existed" }
        if listen.endedAt.timeIntervalSince(now) > tolerance { return "in the future" }
        if let previousEnd, listen.startedAt.timeIntervalSince(previousEnd) < -tolerance { return "overlaps the previous listen" }
        return nil
    }
}

// MARK: - The log

/// The listening history on disk: `listens.jsonl` (append-only) and `identity.json` in one folder.
/// Used from one task at a time (`ListenHistory` serialises every call).
final class ListenLog: @unchecked Sendable {
    struct Identity: Codable, Equatable {
        var account: UUID
        var device: UUID
        var created: Date
    }

    /// What reading the history found.
    struct Report: Equatable, Sendable {
        var accepted = 0
        /// Lines that do not read as a listen, or that copy another listen.
        var rejected = 0
        /// Listens that read fine but can't have happened.
        var implausible = 0
        /// A last line cut off part way (a crash while writing).
        var gaps = 0

        var isClean: Bool { rejected == 0 && implausible == 0 && gaps == 0 }
    }

    enum Failure: Error, Equatable { case implausible(String), clockMovedBack, write }

    static let fileName = "listens.jsonl"
    static let identityName = "identity.json"

    let file: String
    let identity: Identity
    private let files: any FileSystem
    private(set) var listens: [Listen] = []
    private(set) var report = Report()
    private var lastEnd: Date?
    private var lastEndByDevice: [UUID: Date] = [:]
    /// The file ends without a newline (a cut-off line): the next append starts a fresh line.
    private var needsNewline = false

    /// Opens (or starts) the history in `dir`. A history file without its identity can't be
    /// checked against it; it's moved aside, never deleted, and a new one begins.
    init(dir: String, files: any FileSystem, now: Date) throws(FileError) {
        self.files = files
        try files.createDirectory(dir)
        file = Path.join(dir, Self.fileName)
        let idPath = Path.join(dir, Self.identityName)
        if let bytes = try? files.read(idPath), let id = try? JSONDecoder().decode(Identity.self, from: bytes) {
            identity = id
        } else {
            if files.exists(file) {
                try? files.move(file, to: Path.join(dir, "listens-unverifiable-\(Int(now.timeIntervalSince1970)).jsonl"))
            }
            let id = Identity(account: UUID(), device: UUID(), created: now)
            identity = id
            if let bytes = try? JSONEncoder().encode(id) { try files.writeAtomically(bytes, to: idPath) }
        }
        verify(now: now)
    }

    /// Reads the whole file and keeps the listens that pass every check.
    func verify(now: Date) {
        var report = Report()
        let data = (try? files.read(file)) ?? []
        var accepted: [Listen] = []
        var seen = Set<UUID>()
        var byDevice: [UUID: Date] = [:]
        let decoder = JSONDecoder()
        var start = 0
        while start < data.count {
            var end = start
            while end < data.count, data[end] != 0x0A { end += 1 }
            let complete = end < data.count
            defer { start = end + 1 }
            guard end > start else { continue }
            guard let listen = try? decoder.decode(Listen.self, from: Array(data[start..<end])) else {
                if complete { report.rejected += 1 } else { report.gaps += 1 }
                continue
            }
            guard seen.insert(listen.id).inserted else { report.rejected += 1; continue }
            if ListenRules.problem(listen, previousEnd: byDevice[listen.device], accountCreated: identity.created, now: now) != nil {
                report.implausible += 1
                continue
            }
            byDevice[listen.device] = max(byDevice[listen.device] ?? listen.endedAt, listen.endedAt)
            accepted.append(listen)
        }
        report.accepted = accepted.count
        listens = accepted
        self.report = report
        lastEndByDevice = byDevice
        lastEnd = accepted.lazy.map(\.endedAt).max()
        needsNewline = data.last.map { $0 != 0x0A } ?? false
    }

    /// Removes every listen from the file. The account stays.
    func clear() {
        try? files.writeAtomically([], to: file)
        verify(now: identity.created)
    }

    /// Appends one listen. Refuses listens that can't be real, and any listen at all while the
    /// clock reads earlier than the latest one.
    @discardableResult
    func append(_ listen: Listen, now: Date) throws(Failure) -> Listen {
        if let lastEnd, now.timeIntervalSince(lastEnd) < -ListenRules.tolerance { throw .clockMovedBack }
        if let problem = ListenRules.problem(listen, previousEnd: lastEndByDevice[listen.device], accountCreated: identity.created, now: now) {
            throw .implausible(problem)
        }
        guard var line = try? JSONEncoder().encode(listen) else { throw .write }
        line.append(0x0A)
        if needsNewline { line.insert(0x0A, at: 0) }
        do { try files.append(line, to: file) } catch { throw .write }
        needsNewline = false
        lastEnd = max(lastEnd ?? listen.endedAt, listen.endedAt)
        lastEndByDevice[listen.device] = max(lastEndByDevice[listen.device] ?? listen.endedAt, listen.endedAt)
        listens.append(listen)
        report.accepted += 1
        return listen
    }
}

// MARK: - Statistics

/// Counts worked out from the checked listens.
struct ListenStats {
    struct Entry { var count: Int; var last: Date }
    var byTrack: [UUID: Entry] = [:]
    var byKey: [String: Entry] = [:]

    init(_ listens: [Listen]) {
        for l in listens {
            byTrack[l.trackID, default: Entry(count: 0, last: l.endedAt)].count += 1
            byTrack[l.trackID]!.last = max(byTrack[l.trackID]!.last, l.endedAt)
            byKey[l.trackKey, default: Entry(count: 0, last: l.endedAt)].count += 1
            byKey[l.trackKey]!.last = max(byKey[l.trackKey]!.last, l.endedAt)
        }
    }

    /// A track's listens: by its own id, or (moved or re-imported files) by what it is.
    func entry(for track: MusicTrack) -> Entry? {
        if let e = byTrack[track.id] { return e }
        return byKey[Listen.key(for: track)]
    }
}

// MARK: - Seeding (screens and self-tests only)

/// A believable past for a scratch library, so the profile has something to show: about 400
/// days back, evenings and weekends busier, a few artists played far more than the rest,
/// albums played in order, never overlapping (meimei ListenSeeder, deterministic).
enum ListenSeeder {
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
        mutating func pick(_ weights: [Double]) -> Int {
            var r = unit() * weights.reduce(0, +)
            for (i, w) in weights.enumerated() { r -= w; if r <= 0 { return i } }
            return weights.count - 1
        }
    }

    /// About `count` listens of `tracks` ending before `now`, for the device `device`.
    static func listens(tracks: [MusicTrack], count: Int, now: Date, calendar cal: Calendar, device: UUID) -> [Listen] {
        let pool = tracks.filter { $0.duration >= ListenRules.minimumTrackLength }
        guard !pool.isEmpty, count > 0 else { return [] }
        let created = cal.startOfDay(for: now.addingTimeInterval(-400 * 86_400))
        var rng = Random(state: 42)
        var albums: [String: [MusicTrack]] = [:]
        for t in pool { albums[t.albumKey, default: []].append(t) }
        var albumsByArtist: [String: [[MusicTrack]]] = [:]
        for key in albums.keys.sorted() {
            let ordered = albums[key]!.sorted(by: MusicTrack.albumOrder)
            albumsByArtist[ordered[0].displayArtist, default: []].append(ordered)
        }
        var artists = albumsByArtist.keys.sorted()
        for i in artists.indices.reversed() { artists.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
        let artistWeights = artists.indices.map { 1 / (Double($0) + 1) }
        let hourWeights: [Double] = [2, 1, 0.5, 0.2, 0.1, 0.1, 0.3, 1, 2, 2, 2, 2, 3, 3, 2, 2, 2, 3, 4, 6, 8, 8, 6, 4]
        let perDay = Double(count) / 399
        var out: [Listen] = []
        var t = created.addingTimeInterval(3_600)
        var day = cal.date(byAdding: .day, value: 1, to: created)
        func album() -> [MusicTrack] {
            let list = albumsByArtist[artists[rng.pick(artistWeights)]]!
            return list[Int(rng.next() % UInt64(list.count))]
        }
        while out.count < count, day < now {
            let index = Double(cal.count(.day, from: created, to: day))
            let weekend = cal.isDateInWeekend(day) ? 1.4 : 1
            let trend = 0.6 + 0.8 * index / 400
            var today = rng.unit() < 0.12 ? 0 : Int(perDay * weekend * trend * (0.3 + 1.4 * rng.unit()))
            while today > 0, out.count < count {
                let hour = rng.pick(hourWeights)
                var start = day.addingTimeInterval(Double(hour) * 3_600 + rng.unit() * 3_000)
                if start < t { start = t.addingTimeInterval(60 + rng.unit() * 600) }
                var record = album()
                var position = Int(rng.next() % UInt64(record.count))
                let length = min(today, 4 + Int(rng.next() % 11))
                for _ in 0..<length {
                    if rng.unit() < 0.18 {
                        record = album()
                        position = Int(rng.next() % UInt64(record.count))
                    }
                    let track = record[position % record.count]
                    position += 1
                    let heard = track.duration * (0.55 + 0.45 * rng.unit())
                    let end = start.addingTimeInterval(heard + 1)
                    guard end < now.addingTimeInterval(-60) else { break }
                    out.append(Listen(id: UUID(using: &rng), trackID: track.id, trackKey: Listen.key(for: track),
                                      title: track.title, artist: track.displayArtist, album: track.album, albumArtist: track.albumArtist,
                                      trackDuration: track.duration, startedAt: start, endedAt: end, heardSeconds: heard, device: device))
                    start = end.addingTimeInterval(2)
                    t = start
                }
                today -= length
            }
            day = cal.date(byAdding: .day, value: 1, to: day)
        }
        return out
    }
}
