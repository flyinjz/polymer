import Polymer

struct LyricLine: Identifiable, Equatable, Sendable {
    let id: Int
    let time: Double
    let text: String
}

/// Reading lyrics (meimei `Core/Lyrics.swift`): synced `.lrc` or plain text, and which line is
/// being sung.
enum Lyrics {
    /// Synced lines when the text has LRC stamps, else the plain lines (trimmed, trailing blanks
    /// dropped) with no timing.
    static func read(_ raw: String) -> (lines: [LyricLine], synced: Bool) {
        let synced = parse(raw)
        if !synced.isEmpty { return (synced, true) }
        var lines = splitLines(raw).enumerated().map { LyricLine(id: $0.offset, time: 0, text: trimmed($0.element)) }
        while lines.last?.text.isEmpty == true { lines.removeLast() }
        return (lines, false)
    }

    /// Index of the line being sung at `time` (offset already applied), or nil before the first.
    static func currentIndex(in lines: [LyricLine], at time: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    /// LRC: `[mm:ss.xx]text`, several stamps on one line, and `[mm:ss:xx]`. Enhanced-LRC word
    /// stamps (`<mm:ss.xx>`) are stripped from the text. Lines without a stamp are skipped.
    static func parse(_ raw: String) -> [LyricLine] {
        var timed: [(Double, String)] = []
        for line in splitLines(raw) {
            let s = Array(line.unicodeScalars)
            var times: [Double] = []
            var text = String.UnicodeScalarView()
            var i = 0
            while i < s.count {
                if s[i] == "[", let (t, end) = stamp(s, i + 1, close: "]") {
                    times.append(t); i = end
                } else if s[i] == "<", stamp(s, i + 1, close: ">") != nil {
                    i = stamp(s, i + 1, close: ">")!.end
                } else {
                    text.append(s[i]); i += 1
                }
            }
            guard !times.isEmpty else { continue }
            let t = trimmed(String(text))
            for time in times { timed.append((time, t)) }
        }
        // Stable: lines with the same stamp keep their file order.
        let sorted = timed.enumerated().sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
        return sorted.enumerated().map { LyricLine(id: $0.offset, time: $0.element.element.0, text: $0.element.element.1) }
    }

    /// `d{1,3}:d{1,2}([.:]d{1,3})?` then `close`, starting at `i`; the time and the index past `close`.
    private static func stamp(_ s: [Unicode.Scalar], _ start: Int, close: Unicode.Scalar) -> (time: Double, end: Int)? {
        var i = start
        func digits(_ maxCount: Int) -> (Int, Int)? {
            var v = 0, n = 0
            while i < s.count, n < maxCount, let d = s[i].properties.numericType == .decimal ? Int(String(s[i])) : nil { v = v * 10 + d; n += 1; i += 1 }
            return n == 0 ? nil : (v, n)
        }
        guard let (m, _) = digits(3), i < s.count, s[i] == ":" else { return nil }
        i += 1
        guard let (sec, _) = digits(2) else { return nil }
        var frac = 0.0
        if i < s.count, s[i] == "." || s[i] == ":" {
            i += 1
            guard let (f, n) = digits(3) else { return nil }
            var p = 1.0
            for _ in 0..<n { p *= 10 }
            frac = Double(f) / p
        }
        guard i < s.count, s[i] == close else { return nil }
        return (Double(m) * 60 + Double(sec) + frac, i + 1)
    }

    static func splitLines(_ raw: String) -> [Substring] {
        raw.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
    }

    static func trimmed<S: StringProtocol>(_ s: S) -> String {
        var v = Substring(s)
        while let f = v.first, f == " " || f == "\t" { v.removeFirst() }
        while let l = v.last, l == " " || l == "\t" { v.removeLast() }
        return String(v)
    }

    /// Text in UTF-8, UTF-16 (with a byte-order mark) or, failing those, Windows-1252.
    static func decode(_ bytes: [UInt8]) -> String {
        if bytes.count >= 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF) {
            let le = bytes[0] == 0xFF
            var units: [UInt16] = []
            units.reserveCapacity(bytes.count / 2)
            var i = 2
            while i + 1 < bytes.count {
                units.append(le ? UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 : UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1]))
                i += 2
            }
            return String(decoding: units, as: UTF16.self)
        }
        let body = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? Array(bytes.dropFirst(3)) : bytes
        if let s = String(validating: body, as: UTF8.self) { return s }
        return String(String.UnicodeScalarView(body.map { cp1252($0) }))
    }

    private static let cp1252High: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    ]
    private static func cp1252(_ b: UInt8) -> Unicode.Scalar {
        (0x80..<0xA0).contains(b) ? Unicode.Scalar(cp1252High[Int(b) - 0x80])! : Unicode.Scalar(b)
    }

    /// "1:05" (meimei's menu time).
    static func time(_ t: Double) -> String {
        let s = Int(max(0, t))
        return "\(s / 60):\(s % 60 < 10 ? "0" : "")\(s % 60)"
    }
}

/// Lyrics for the playing track (meimei `LyricsStore`, local part of `LyricsFinder`): a `.lrc`
/// next to the audio file (`Song.flac` → `Song.lrc`), else lyrics in the file's tags (FLAC
/// `LYRICS`/`UNSYNCEDLYRICS`, ID3 `USLT`, MP4 `©lyr`). No online lookup. Every property is set
/// only when it changes, so a position tick that keeps the line costs no view.
@MainActor
@Observable
final class LyricsStore {
    private(set) var lines: [LyricLine] = []
    /// False for plain lyrics with no timestamps: shown, but not followed.
    private(set) var isSynced = false
    /// Where the lyrics came from ("Song.lrc", "in the file's tags"); empty when there are none.
    private(set) var sourceLabel = ""
    /// Whether a track is loaded (the empty state says "Nothing playing" without one).
    private(set) var hasTrack = false
    /// The line being sung (synced lyrics only).
    private(set) var current: Int?
    /// Seconds added to the playback time before matching lines ("Earlier" / "Later").
    var offset = 0.0 { didSet { sync(position: lastPosition) } }

    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private var loadedPath: String?
    /// The song these lyrics belong to.
    var path: String? { loadedPath }
    /// An online search for the song's lyrics.
    enum Search: Sendable { case none, searching, nothingFound }
    private(set) var search = Search.none
    func setSearch(_ s: Search, for path: String) { if loadedPath == path, search != s { search = s } }
    @ObservationIgnored private var lastPosition = 0.0
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(files: any FileSystem) { self.files = files }

    nonisolated static func lrcPath(for audioPath: String) -> String {
        Path.join(Path.parent(audioPath), Path.stem(audioPath) + ".lrc")
    }

    /// The `.lrc` is read off the main actor too, as a sleeping disk answers late (not in checks).
    @ObservationIgnored var readsLater = false

    /// Reads the track's lyrics: its `.lrc`, else its tags in the background.
    func load(_ track: (path: String, title: String)?) {
        guard track?.path != loadedPath else { return }
        loadedPath = track?.path
        reading?.cancel()
        set(lines: [], synced: false, label: "")
        if search != .none { search = .none }
        if hasTrack != (track != nil) { hasTrack = track != nil }
        guard let path = track?.path else { return }
        let lrc = Self.lrcPath(for: path), files = files
        if !readsLater, let bytes = try? files.read(lrc) {
            apply(Lyrics.decode(bytes), label: Path.fileName(lrc))
            return
        }
        let later = readsLater
        reading = Task { [weak self] in
            if later, let bytes = await Task.detached(priority: .userInitiated, operation: { try? files.read(lrc) }).value {
                guard let self, !Task.isCancelled, self.loadedPath == path else { return }
                self.apply(Lyrics.decode(bytes), label: Path.fileName(lrc))
                return
            }
            let text = await Task.detached(priority: .userInitiated) { Self.embedded(path, files: files) }.value
            guard let self, let text, !Task.isCancelled, self.loadedPath == path else { return }
            self.apply(text, label: "in the file's tags")
        }
    }

    /// Re-reads the current track's lyrics (after an `.lrc` was saved beside it).
    func reload() {
        let path = loadedPath
        loadedPath = nil
        load(path.map { ($0, "") })
    }

    func apply(_ raw: String, label: String) {
        let read = Lyrics.read(raw)
        set(lines: read.lines, synced: read.synced, label: read.lines.isEmpty ? "" : label)
        sync(position: lastPosition)
    }

    private func set(lines: [LyricLine], synced: Bool, label: String) {
        if self.lines != lines { self.lines = lines }
        if isSynced != synced { isSynced = synced }
        if sourceLabel != label { sourceLabel = label }
    }

    /// Moves `current` to the line sung at `position` (playback seconds).
    func sync(position: Double) {
        lastPosition = position
        let i = isSynced ? Lyrics.currentIndex(in: lines, at: position + offset) : nil
        if i != current { current = i }
    }

    /// The lyrics in the file's tags, if any.
    nonisolated static func embedded(_ path: String, files: any FileSystem) -> String? {
        guard let r = try? files.openForReading(path) else { return nil }
        defer { r.close() }
        guard let bytes = try? MusicScanner.tagBytes(r) else { return nil }
        let tags = AudioMetadataParser.parse(bytes).extraTags
        let text = tags["LYRICS"] ?? tags["UNSYNCEDLYRICS"]
        return text?.isEmpty == false ? text : nil
    }
}
