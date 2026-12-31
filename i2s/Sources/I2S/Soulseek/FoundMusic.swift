// Answers to a search, turned into albums and songs: files of one folder are an album, the same files from several
// people are one album with several copies, and names are read out of file and folder names.
import Polymer

/// The names in a path somebody made up: "Artist - Album (1999) [FLAC]\CD1\03. Title.flac".
struct FoundName: Equatable, Sendable {
    var title: String
    var artist = ""
    var year: Int?

    /// A folder's.
    init(folder path: String) {
        var parts = SlskPath.plain(path).split(separator: "\\").map(String.init)
        while parts.count > 1, Self.isDisc(parts.last!) { parts.removeLast() }
        guard let last = parts.last else { title = "Files"; return }
        var (names, year) = Self.pieces(last)
        // "Artist\1999 - Album" has the artist one folder up.
        if names.count == 1, parts.count > 1 {
            let (above, _) = Self.pieces(parts[parts.count - 2])
            if above.count == 1, !Self.isPlace(above[0]) { names.insert(above[0], at: 0) }
        }
        if names.isEmpty { names = [last]; year = nil }
        title = names.count > 1 ? names.dropFirst().joined(separator: " - ") : names[0]
        artist = names.count > 1 ? names[0] : ""
        self.year = year
    }

    /// A song's, from its file name; the folder's artist when the file doesn't say.
    init(file: SlskFile) {
        var name = file.name
        if let dot = name.lastIndex(of: ".") { name = String(name[..<dot]) }
        var (names, _) = Self.pieces(name)
        // Track numbers: "03", "1-03", "A2" alone, or in front of a name.
        while names.count > 1, names[0].allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) { names.removeFirst() }
        if let first = names.first {
            let rest = first.drop { $0.isNumber }
            let after = rest.first.map { " .-_)".contains($0) } == true ? rest.drop { " .-_)".contains($0) } : rest[rest.endIndex...]
            if rest.count < first.count, first.count - rest.count <= 3, !after.isEmpty { names[0] = String(after) }
        }
        title = names.last ?? name
        artist = names.count > 1 ? names[0] : ""
        if artist.isEmpty { artist = FoundName(folder: file.path.folder).artist }
    }

    private init(title: String) { self.title = title }

    static func isDisc(_ s: String) -> Bool {
        let s = s.lowercased()
        for word in ["cd", "disc", "disk"] where s.hasPrefix(word) {
            let rest = s.dropFirst(word.count).drop { " -_.".contains($0) }
            if let c = rest.first, c.isNumber, rest.count < 4 || !rest.dropFirst().allSatisfy(\.isLetter) { return true }
        }
        return false
    }

    /// Folders that say where music is kept, not who made it.
    private static func isPlace(_ s: String) -> Bool {
        let s = s.lowercased()
        return s.count < 2 || s.hasPrefix("@@") || s.contains("soulseek") || s.contains("download")
            || ["music", "my music", "musik", "musique", "albums", "album", "flac", "mp3", "lossless", "shared", "share", "complete", "audio", "media", "library",
                "various", "various artists", "va", "users", "files", "new", "incoming", "itunes", "itunes media", "vinyl", "cds"].contains(s)
    }

    private static let formats: Set<String> = ["flac", "mp3", "web", "cd", "vinyl", "lp", "320", "320kbps", "v0", "v2", "24bit", "16bit", "24-bit", "16-bit",
                                               "lossless", "alac", "wav", "aac", "m4a", "cbr", "vbr", "kbps", "hi-res", "24", "16", "96khz", "44.1khz", "48khz",
                                               "192khz", "cdrip", "webrip", "web-dl", "log", "cue", "24-96", "24-44", "24-48", "24-192", "16-44", "44.1", "96", "192", "48", "44"]

    /// The parts between " - ", without format notes in brackets, and the year when one stands alone.
    private static func pieces(_ text: String) -> ([String], Int?) {
        var year: Int?
        func aYear(_ s: some StringProtocol) -> Int? { s.count == 4 ? Int(String(s)).flatMap { (1900...2100).contains($0) ? $0 : nil } : nil }
        var out = "", held = "", closing: Character?
        for c in text.contains(" ") ? text : text.split(separator: "_").joined(separator: " ") {
            if let end = closing {
                if c != end { held.append(c); continue }
                closing = nil
                let words = held.lowercased().split { " ,/_.".contains($0) && !(held.contains("44.1") && $0 == ".") }
                if let y = aYear(held.trimmingSpaces) { year = year ?? y }
                else if c == ")", !words.contains(where: { formats.contains(String($0)) }) { out += "(" + held + ")" }
                held = ""
            } else if let end = ["(": ")", "[": "]", "{": "}"][c] as Character? { closing = end } else { out.append(c) }
        }
        if closing != nil { out += held }
        var names: [String] = [], piece = ""
        func end() {
            let p = piece.trimmingSpaces
            piece = ""
            if p.isEmpty { return }
            if let y = aYear(p) { year = year ?? y } else if !p.lowercased().split(separator: " ").allSatisfy({ formats.contains(String($0)) }) { names.append(p) }
        }
        let words = out.split(separator: " ")
        for w in words { if w == "-" || w == "\u{2013}" || w == "\u{2014}" { end() } else { piece += (piece.isEmpty ? "" : " ") + w } }
        end()
        // "1999 Album" in front, "Album 1999" stays a name.
        if let first = names.first, let space = first.firstIndex(of: " "), let y = aYear(first[..<space]), names.count == 1, year == nil {
            year = y
            names[0] = String(first[first.index(after: space)...])
        }
        return (names, year)
    }
}

extension SlskFile {
    /// What i2s plays.
    static let music: Set<String> = ["mp3", "m4m", "m4b", "m4a", "aac", "flac", "wav", "aiff", "aif", "aifc", "caf", "alac"]
    /// What may come along with an album; nothing else is ever fetched.
    static let extras: Set<String> = ["jpg", "jpeg", "png", "lrc", "txt", "cue"]
    var isMusic: Bool { Self.music.contains(kind) }
    var isLossless: Bool { ["flac", "wav", "aiff", "aif", "aifc", "alac", "caf"].contains(kind) }
    var isHiRes: Bool { isLossless && ((bitDepth ?? 16) > 16 || (sampleRate ?? 0) > 48_000) }
    /// Kilobits a second: as told, else from the size and length.
    var kbps: Int { bitrate ?? (seconds.map { $0 > 0 ? Int(size * 8 / UInt64($0) / 1000) : 0 } ?? 0) }

    /// "FLAC 24/96", "MP3 320".
    var quality: String {
        let name = kind == "aif" || kind == "aifc" ? "AIFF" : kind.uppercased()
        if isLossless {
            guard let sampleRate, let bitDepth, sampleRate > 0, bitDepth > 0 else { return name }
            return "\(name) \(bitDepth)/" + (sampleRate % 1000 == 0 ? "\(sampleRate / 1000)" : Format.decimal(Double(sampleRate) / 1000, places: 1))
        }
        return kbps > 0 ? "\(name) \(kbps)" : name
    }

    /// Higher sounds better.
    var rank: Int { isLossless ? 10_000 + (bitDepth ?? 16) * 100 + (sampleRate ?? 44_100) / 1000 : min(kbps, 400) }
}

extension SlskFile {
    /// Whether what arrived is plainly something else than music, a picture or text: a program, a script, an archive, a web page.
    static func isDisguised(_ head: [UInt8]) -> Bool {
        let signs: [[UInt8]] = [[0x4D, 0x5A], [0x7F, 0x45, 0x4C, 0x46], [0xCF, 0xFA, 0xED, 0xFE], [0xCE, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE], [0x50, 0x4B, 3, 4],
                                Array("#!".utf8), Array("Rar!".utf8), Array("7z\u{BC}".unicodeScalars.map { UInt8($0.value) }), Array("%PDF".utf8), Array("<!DOCTYPE".utf8), Array("<html".utf8)]
        return signs.contains { head.starts(with: $0) }
    }
}

/// The same files from one person.
struct FoundCopy: Equatable, Sendable {
    var user: String
    var free: Bool
    var speed: Int
    var queue: Int
    var files: [SlskFile]

    /// How soon it would come: a free slot, then speed, then a short queue.
    var score: Double { (free ? 40 : 0) + min(30, Double(speed) / 100_000) - min(30, Double(queue) / 4) }
}

/// An album or a song somebody has.
struct FoundMusic: Equatable, Sendable, Identifiable {
    let id: String
    let name: FoundName
    /// Best first.
    var copies: [FoundCopy]
    var isAlbum: Bool

    var files: [SlskFile] { copies[0].files }
    var music: [SlskFile] { files.filter(\.isMusic) }
    var size: UInt64 { files.reduce(0) { $0 + $1.size } }
    var seconds: Int { files.reduce(0) { $0 + ($1.seconds ?? 0) } }
    var best: SlskFile { files.first(where: \.isMusic) ?? files[0] }
    var free: Bool { copies.contains(where: \.free) }

    var score: Double {
        let best = best
        return copies[0].score + min(20, Double(copies.count) * 2) + (best.isLossless ? 20 : min(12, Double(best.kbps) / 27)) + (isAlbum ? min(8, Double(files.count) / 2) : 0)
    }
}

enum FoundQuality: String, CaseIterable, Codable, Sendable {
    case any, lossless, hiRes, mp3
    var title: String { switch self { case .any: "Any quality"; case .lossless: "Lossless"; case .hiRes: "Hi-res"; case .mp3: "MP3" } }
    func takes(_ f: SlskFile) -> Bool { switch self { case .any: true; case .lossless: f.isLossless; case .hiRes: f.isHiRes; case .mp3: f.kind == "mp3" } }
}

enum FoundOrder: String, CaseIterable, Codable, Sendable {
    case best, speed, quality, copies
    var title: String { switch self { case .best: "Best match"; case .speed: "Fastest"; case .quality: "Best quality"; case .copies: "Most copies" } }
    func value(_ f: FoundMusic) -> Double {
        switch self {
        case .best: f.score
        case .speed: Double(f.copies.map(\.speed).max() ?? 0)
        case .quality: Double(f.best.rank)
        case .copies: Double(f.copies.count)
        }
    }
}

/// Collects answers as they come.
struct FoundIndex: Sendable {
    private(set) var all: [String: FoundMusic] = [:]
    private(set) var people: Set<String> = []

    mutating func add(_ reply: SlskReply) {
        guard !reply.files.isEmpty else { return }
        people.insert(reply.user)
        var folders: [String: (music: [SlskFile], extras: [SlskFile])] = [:]
        var place = (folder: "", album: "")
        for f in reply.files.prefix(5000) where f.size > 0 {
            let kind = f.kind, isMusic = SlskFile.music.contains(kind)
            guard isMusic || SlskFile.extras.contains(kind) else { continue }
            // Discs of one album belong together. Files of a folder come one after another.
            let folder = f.path.folder
            if folder != place.folder || place.album.isEmpty { place = (folder, FoundName.isDisc(SlskPath(folder).name) ? SlskPath(folder).folder : folder) }
            if isMusic { folders[place.album, default: ([], [])].music.append(f) } else { folders[place.album, default: ([], [])].extras.append(f) }
        }
        for (folder, files) in folders {
            let music = files.music.sorted { $0.path.text < $1.path.text }
            guard !music.isEmpty else { continue }
            let copy = FoundCopy(user: reply.user, free: reply.free, speed: reply.speed, queue: reply.queue,
                                 files: music.count == 1 ? music : music + files.extras.sorted { $0.path.text < $1.path.text })
            // The same sizes to the byte are the same files, whatever they are called.
            let id = music.map(\.size).sorted().map(String.init).joined(separator: ",")
            if all[id] == nil {
                guard all.count < 4000 else { continue }
                all[id] = FoundMusic(id: id, name: music.count == 1 ? FoundName(file: music[0]) : FoundName(folder: folder), copies: [copy], isAlbum: music.count > 1)
            } else if !all[id]!.copies.contains(where: { $0.user == reply.user }) {
                all[id]!.copies.append(copy)
                all[id]!.copies.sort { $0.score > $1.score }
            }
        }
    }

    /// Takes one person's answers out again.
    mutating func remove(_ user: String) {
        guard people.remove(user) != nil else { return }
        for (id, f) in all where f.copies.contains(where: { $0.user == user }) {
            all[id]!.copies.removeAll { $0.user == user }
            if all[id]!.copies.isEmpty { all[id] = nil }
        }
    }

    func list(_ quality: FoundQuality, freeOnly: Bool, _ order: FoundOrder) -> [FoundMusic] {
        all.values.filter { quality.takes($0.best) && (!freeOnly || $0.free) }
            .map { ($0, order.value($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }.map(\.0)
    }
}
