// Ported from meimei macOS/Views/Downloads/SearchPage.swift (filters part): what a search's
// results show and in what order, applied here to what comes back; file and folder summaries.
import Polymer

/// What a search's results show and in what order. Read from the typed
/// search (see `SearchCommand`) and applied on this machine to what comes back.
struct SearchFilters: Equatable, Sendable, CustomStringConvertible {
    enum Quality: String, CaseIterable, Sendable {
        case any, lossless, hiRes, lossy
        var title: String {
            switch self {
            case .any: return "any quality"
            case .lossless: return "lossless"
            case .hiRes: return "hi-res"
            case .lossy: return "lossy"
            }
        }
    }

    enum Encoding: Sendable { case any, cbr, vbr }

    enum Sort: String, CaseIterable, Sendable {
        case best, speed, quality, size, files, length, year, user, name
        var title: String {
            switch self {
            case .best: return "Best match"
            case .speed: return "Fastest"
            case .quality: return "Highest quality"
            case .size: return "Largest"
            case .files: return "Most files"
            case .length: return "Longest"
            case .year: return "Newest"
            case .user: return "User"
            case .name: return "Folder name"
            }
        }
        var reversedTitle: String {
            switch self {
            case .best: return "Best match, reversed"
            case .speed: return "Slowest"
            case .quality: return "Lowest quality"
            case .size: return "Smallest"
            case .files: return "Fewest files"
            case .length: return "Shortest"
            case .year: return "Oldest"
            case .user: return "User, Z to A"
            case .name: return "Folder name, Z to A"
            }
        }
    }

    var quality: Quality = .any
    var notQuality: [Quality] = []
    var encoding: Encoding = .any
    /// File kinds to keep ("flac", "mp3"); empty keeps all.
    var formats: [String] = []
    var notFormats: [String] = []
    /// Lossy files only; lossless files are kept.
    var kbps = NumRange()
    var bits = NumRange()
    /// Hertz.
    var rate = NumRange()
    /// Bytes, per file.
    var size = NumRange()
    /// Seconds, per file.
    var length = NumRange()
    /// Matching files per folder.
    var files = NumRange()
    /// The year in the folder's path.
    var year = NumRange()
    /// Bytes per second.
    var speed = NumRange()
    var folderWords: [String] = []
    var notFolderWords: [String] = []
    var fileWords: [String] = []
    var notFileWords: [String] = []
    /// Lowercased words; matching files and folders are dropped.
    var exclude: [String] = []
    /// Lowercased phrases each kept file's path must contain, or must not.
    var phrases: [String] = []
    var notPhrases: [String] = []
    /// Users whose results this search hides.
    var hiddenUsers: [String] = []
    var sort: Sort = .best
    var reversed = false

    static let lossless: Set<String> = ["flac", "alac", "wav", "aiff", "ape", "wv", "dsf", "dff", "tta", "shn"]
    /// A folder with at least this many matching files counts as an album.
    static let albumFiles = 4

    var description: String { summary.joined(separator: ", ") + " · " + sortTitle }

    var sortTitle: String { reversed ? sort.reversedTitle : sort.title }

    /// Short descriptions of what is kept (the order is not one).
    var summary: [String] {
        var out: [String] = []
        if !formats.isEmpty { out.append(formats.joined(separator: " or ")) }
        if !notFormats.isEmpty { out.append("no " + notFormats.joined(separator: ", ")) }
        if quality != .any { out.append(quality.title) }
        out += notQuality.map { "not " + $0.title }
        if encoding == .cbr { out.append("constant bitrate") }
        if encoding == .vbr { out.append("variable bitrate") }
        if !kbps.isAny { out.append(kbps.describe { "\(Int($0))" } + " kbps") }
        if !bits.isAny { out.append(bits.describe { "\(Int($0))" } + "-bit") }
        if !rate.isAny { out.append(rate.describe { Self.khz($0) } + " kHz") }
        if !size.isAny { out.append("files " + size.describe { Format.bytes(UInt64($0)) }) }
        if !length.isAny { out.append("tracks " + length.describe(Self.clock)) }
        if !files.isAny {
            if files.min == Double(Self.albumFiles) && files.max == nil { out.append("albums") }
            else if files.max == Double(Self.albumFiles - 1) && files.min == nil { out.append("single files") }
            else { out.append(files.describe { "\(Int($0))" } + " files per folder") }
        }
        if !year.isAny { out.append("year " + year.describe { "\(Int($0))" }) }
        if !speed.isAny { out.append("users at " + speed.describe { Format.speed($0) }) }
        out += folderWords.map { "folder has \($0)" }
        out += notFolderWords.map { "folder without \($0)" }
        out += fileWords.map { "file has \($0)" }
        out += notFileWords.map { "file without \($0)" }
        out += phrases.map { "\u{201C}\($0)\u{201D}" }
        out += notPhrases.map { "without \u{201C}\($0)\u{201D}" }
        out += exclude.map { "without " + $0 }
        out += hiddenUsers.map { "not from " + $0 }
        return out
    }

    static func khz(_ hz: Double) -> String {
        let k = hz / 1000
        return k == k.rounded() ? "\(Int(k))" : Format.decimal(k, places: 1)
    }

    static func clock(_ s: Double) -> String { Format.clock(Int(s)) }

    func keeps(_ f: SlskFile) -> Bool {
        let lossless = f.isLossless
        switch quality {
        case .any: break
        case .lossless: guard lossless else { return false }
        case .hiRes: guard f.isHiRes else { return false }
        case .lossy: guard !lossless else { return false }
        }
        for q in notQuality {
            switch q {
            case .lossless: if lossless { return false }
            case .hiRes: if f.isHiRes { return false }
            case .lossy: if !lossless { return false }
            case .any: break
            }
        }
        if encoding != .any && !lossless && (encoding == .vbr) != f.vbr { return false }
        if !formats.isEmpty || !notFormats.isEmpty {
            let kind = f.kind
            if !formats.isEmpty, !formats.contains(kind) { return false }
            if notFormats.contains(kind) { return false }
        }
        if !kbps.isAny, !lossless {
            guard let b = f.bitrate, kbps.contains(Double(b)) else { return false }
        }
        if !bits.isAny { guard let d = f.bitDepth, bits.contains(Double(d)) else { return false } }
        if !rate.isAny { guard let r = f.sampleRate, rate.contains(Double(r)) else { return false } }
        if !size.isAny, !size.contains(Double(f.size)) { return false }
        if !length.isAny { guard let d = f.duration, length.contains(Double(d)) else { return false } }
        let name = f.lowerName
        if !fileWords.allSatisfy(name.has) { return false }
        if notFileWords.contains(where: name.has) { return false }
        if exclude.contains(where: name.has) { return false }
        if !phrases.isEmpty || !notPhrases.isEmpty {
            let path = f.path.lowercased()
            guard phrases.allSatisfy(path.has), !notPhrases.contains(where: path.has) else { return false }
        }
        return true
    }

    /// Any filter about the music itself (format, quality, size, length).
    var filtersAudio: Bool {
        quality != .any || !notQuality.isEmpty || encoding != .any || !formats.isEmpty || !notFormats.isEmpty
            || !kbps.isAny || !bits.isAny || !rate.isAny || !size.isAny || !length.isAny
    }

    /// Images, lyrics and other non-music files: only leave-out words apply.
    func keepsExtra(_ f: SlskFile) -> Bool {
        let name = f.lowerName
        if exclude.contains(where: name.has) || notFileWords.contains(where: name.has) { return false }
        if !notPhrases.isEmpty, notPhrases.contains(where: f.path.lowercased().has) { return false }
        return true
    }

    /// Filters and sorts; groups from `starred` users come first, in sort order.
    func apply(_ groups: [SoulseekStore.SearchGroup], hidden: Set<String>,
               starred: Set<String> = []) -> [SoulseekStore.SearchGroup] {
        ordered(filtered(groups, hidden: hidden), starred: starred)
    }

    /// The groups these filters keep, with only the files they keep.
    func filtered(_ groups: ArraySlice<SoulseekStore.SearchGroup>, hidden: Set<String>) -> [SoulseekStore.SearchGroup] {
        let hiddenHere = Set(hiddenUsers.map { $0.lowercased() })
        let audioFilter = filtersAudio
        let checksFolder = !exclude.isEmpty || !folderWords.isEmpty || !notFolderWords.isEmpty
        return groups.compactMap { g -> SoulseekStore.SearchGroup? in
            if hidden.contains(g.user) || (!hiddenHere.isEmpty && hiddenHere.contains(g.user.lowercased())) { return nil }
            if !speed.isAny && !speed.contains(Double(g.speed)) { return nil }
            if checksFolder {
                let folder = g.lowerFolder
                if exclude.contains(where: folder.has) { return nil }
                if !folderWords.allSatisfy(folder.has) || notFolderWords.contains(where: folder.has) { return nil }
            }
            if !year.isAny { guard let y = g.year, year.contains(Double(y)) else { return nil } }
            var g = g
            if g.summary.hasAudio {
                // Audio decides; covers, lyrics and other extras ride along
                // unless a leave-out word names them.
                let kept = g.files.filter { $0.isAudio ? keeps($0) : keepsExtra($0) }
                if kept.count != g.files.count { g.files = kept }
                guard g.summary.hasAudio else { return nil }
            } else {
                // A folder with no music in it: kept only while nothing asks about the music.
                guard !audioFilter else { return nil }
                let kept = g.files.filter { keepsExtra($0) && fileWords.allSatisfy($0.lowerName.has) }
                if kept.isEmpty { return nil }
                if kept.count != g.files.count { g.files = kept }
            }
            if !files.isAny && !files.contains(Double(g.audioCount)) { return nil }
            return g
        }
    }

    func filtered(_ groups: [SoulseekStore.SearchGroup], hidden: Set<String>) -> [SoulseekStore.SearchGroup] {
        filtered(groups[...], hidden: hidden)
    }

    /// In this search's order, starred users first.
    func ordered(_ groups: [SoulseekStore.SearchGroup], starred: Set<String> = []) -> [SoulseekStore.SearchGroup] {
        var out = groups
        switch sort {
        case .best:
            // Free slots first, then the shortest queue, then the fastest.
            out.sort { ($0.freeSlot ? 0 : 1, $0.queue, -$0.speed) < ($1.freeSlot ? 0 : 1, $1.queue, -$1.speed) }
        case .speed: out.sort { $0.speed > $1.speed }
        case .quality: out.sort { ($0.summary.qualityScore, $0.speed) > ($1.summary.qualityScore, $1.speed) }
        case .size: out.sort { $0.summary.size > $1.summary.size }
        case .files: out.sort { $0.summary.audioCount > $1.summary.audioCount }
        case .length: out.sort { $0.summary.duration > $1.summary.duration }
        case .year: out.sort { ($0.year ?? 0) > ($1.year ?? 0) }
        case .user, .name:
            // Keys worked out once, not in every comparison.
            let keys = out.map { (sort == .user ? $0.user : $0.folderName).lowercased() }
            out = keys.indices.sorted { keys[$0] < keys[$1] }.map { out[$0] }
        }
        if reversed { out.reverse() }
        guard !starred.isEmpty else { return out }
        return out.filter { starred.contains($0.user) } + out.filter { !starred.contains($0.user) }
    }
}

extension SlskFile {
    /// The file's format, from its extension: "flac", "mp3". `m4a` is ALAC
    /// when the file reports a bit depth, else AAC.
    var kind: String { isMPEG4 ? (bitDepth != nil ? "alac" : "aac") : baseKind }

    var isLossless: Bool { isMPEG4 ? bitDepth != nil : losslessKind }

    static let audioKinds = Set(SearchSyntax.formats.values.flatMap { $0 })
    static let imageKinds: Set<String> = ["jpg", "jpeg", "png", "gif", "bmp", "webp", "tif", "tiff", "heic"]

    var isImage: Bool { Self.imageKinds.contains(kind) }
    var isLyrics: Bool { baseKind == "lrc" || baseKind == "elrc" || (baseKind == "txt" && lowerName.contains("lyric")) }

    var isHiRes: Bool { isLossless && ((bitDepth ?? 0) >= 24 || (sampleRate ?? 0) > 48000) }

    /// "24/96" for lossless files that report it, "320" or "v245" for lossy ones.
    var qualityLabel: String {
        if isLossless {
            guard let d = bitDepth, let r = sampleRate else { return "" }
            return "\(d)/" + (r % 1000 == 0 ? "\(r / 1000)" : Format.decimal(Double(r) / 1000, places: 1))
        }
        guard let b = bitrate else { return "" }
        return (vbr ? "v" : "") + "\(b)"
    }

    var qualityScore: Int {
        if isLossless { return 100_000 + (bitDepth ?? 16) * 1000 + (sampleRate ?? 44100) / 100 }
        return bitrate ?? 0
    }

    var durationLabel: String {
        guard let d = duration else { return "" }
        return Format.clock(d)
    }
}

extension SoulseekStore.SearchGroup {
    /// The music formats in the folder, most common first; images, lyrics
    /// and other files aren't formats.
    var kinds: [String] { summary.kinds }
    var audioCount: Int { summary.audioCount }
    /// An image (usually the cover) is in the folder.
    var hasCover: Bool { summary.hasCover }
    /// Lyrics (.lrc, or a text file named for lyrics) are in the folder.
    var hasLyrics: Bool { summary.hasLyrics }
    var qualityScore: Int { summary.qualityScore }
    var qualityLabel: String { summary.qualityLabel }
    /// Total length of the files, in seconds.
    var duration: Int { summary.duration }
}

extension SoulseekStore.SearchScope {
    /// Who was asked, for headers: nil for everyone.
    var label: String? {
        switch self {
        case .everyone: return nil
        case .starred: return "starred users"
        case .users(let names): return names.joined(separator: ", ")
        }
    }
}

extension Format {
    /// meimei's `Format.bytes(UInt64)`: `ByteCountFormatter` with `.file` style.
    static func bytes(_ n: UInt64) -> String { bytes(Int64(clamping: n)) }

    /// Bytes a second ("4.8 MB/s"), or "–" when nothing moves.
    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "–" }
        return bytes(Int64(bytesPerSecond)) + "/s"
    }
}
