import Polymer

/// M3U and M3U8 playlists, as other players and portable players read and write them: one song
/// per line, `#` lines are comments or `#EXTINF` details. Reading takes absolute and relative
/// paths, Windows separators and `file://` addresses; writing gives UTF-8 with each song's length,
/// artist and title, and absolute paths.
enum PlaylistFile {
    static let extensions: Set<String> = ["m3u", "m3u8"]

    static func isPlaylist(_ path: String) -> Bool {
        let name = Path.fileName(path)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return extensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// The song paths in `text` in order, made absolute against `folder` (where the playlist is).
    static func paths(in text: String, folder: String) -> [String] {
        var out: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = Self.trimmed(raw)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.lowercased().hasPrefix("file://") {
                line = percentDecoded(String(line.dropFirst(7)))
                // file:///C:/Music → C:/Music; file:///Users/... → /Users/...
                if line.count > 3, line.hasPrefix("/"), Array(line)[2] == ":" { line.removeFirst() }
            } else if line.contains("://") {
                continue   // a stream address: not a file
            }
            line = line.replacing("\\", with: "/")
            out.append(normalized(isAbsolute(line) ? line : Path.join(folder, line)))
        }
        return out
    }

    /// An `#EXTM3U` playlist of `tracks`.
    static func text(_ tracks: [MusicTrack]) -> String {
        var out = "#EXTM3U\n"
        for t in tracks {
            let name = [t.artist, t.title].filter { !$0.isEmpty }.joined(separator: " - ")
            out += "#EXTINF:\(Int(t.duration.rounded())),\(name.replacing("\n", with: " "))\n\(t.path)\n"
        }
        return out
    }

    /// The library's tracks for `paths`, in order: the exact path, else the same path in any case
    /// (Windows and macOS disks ignore case). Paths with no track are returned apart.
    static func match(_ paths: [String], in tracks: [MusicTrack]) -> (found: [MusicTrack], missing: [String]) {
        let exact = MusicLibrary.byPath(tracks)
        var folded: [String: MusicTrack] = [:]
        for t in tracks where folded[t.path.lowercased()] == nil { folded[t.path.lowercased()] = t }
        var found: [MusicTrack] = [], missing: [String] = []
        for p in paths {
            if let t = exact[p] ?? folded[p.lowercased()] { found.append(t) } else { missing.append(p) }
        }
        return (found, missing)
    }

    private static func trimmed(_ s: Substring) -> String {
        var s = s
        while let f = s.first, f == " " || f == "\t" || f == "\u{FEFF}" { s.removeFirst() }
        while let l = s.last, l == " " || l == "\t" { s.removeLast() }
        return String(s)
    }

    static func isAbsolute(_ path: String) -> Bool {
        if path.hasPrefix("/") { return true }
        let c = Array(path.prefix(3))
        return c.count >= 2 && c[1] == ":" && c[0].isLetter   // C:/ or C:
    }

    /// Takes out `.` and `..` parts.
    static func normalized(_ path: String) -> String {
        let absolute = path.hasPrefix("/")
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == "..", let last = parts.last, last != "..", !(last.count == 2 && last.hasSuffix(":")) { parts.removeLast(); continue }
            parts.append(part)
        }
        return (absolute ? "/" : "") + parts.joined(separator: "/")
    }

    /// `%20` and the like back to their characters (UTF-8); a bad escape is kept as written.
    static func percentDecoded(_ s: String) -> String {
        guard s.contains("%") else { return s }
        let bytes = Array(s.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: b - 48
            case 65...70: b - 55
            case 97...102: b - 87
            default: nil
            }
        }
        while i < bytes.count {
            if bytes[i] == 37, i + 2 < bytes.count, let h = hex(bytes[i + 1]), let l = hex(bytes[i + 2]) {
                out.append(h << 4 | l); i += 3
            } else {
                out.append(bytes[i]); i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
