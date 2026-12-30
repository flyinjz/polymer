// Finding and reading song files: a recursive walk of the music folder, tags
// and covers read with AudioMetadataParser from only the bytes that hold them
// (never whole files), and the content-addressed cover store. Runs off the main
// actor; broken files are counted, never fatal. After meimei LibraryScanner/ArtworkStore.
import Polymer

/// What one scan of the music folder found.
struct MusicScanResult: Sendable {
    /// Every playable file under the folder, in walk order.
    var tracks: [MusicTrack] = []
    var added = 0
    /// Moved files that kept their track (found under the same name and size elsewhere).
    var relinked = 0
    /// Files whose size or modification time changed, read again.
    var updated = 0
    var removed = 0
    var unchanged = 0
    /// Audio files Polymer does not play, by kind ("aac", "ogg", ...).
    var skipped: [String: Int] = [:]
    /// Files with a playable extension that could not be read (broken, empty, cut off).
    var unreadable: [String] = []
}

enum MusicScanner {
    /// Extensions read as songs: WAV, AIFF, FLAC, ALAC in .m4a, MP3.
    static let playableExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "flac", "m4a", "mp3"]
    /// Audio Polymer cannot decode yet: counted in `skipped`, not read.
    static let otherAudioExtensions: Set<String> = ["aac", "ogg", "oga", "opus", "wma", "ape", "wv", "dsf", "dff",
                                                    "m4b", "m4p", "mpc", "caf", "mka", "mp2", "mp4", "alac", "tta"]
    /// Tag readers run this many files at a time.
    static let readWidth = 8

    static func fileExtension(_ path: String) -> String {
        let name = Path.fileName(path)
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return Collation.fold(String(name[name.index(after: dot)...]))
    }

    /// Reads the playable files among `entries` (from walks of `roots`, or the files a
    /// watch reported). A file whose size and modification time match its entry in `known`
    /// keeps that entry unread; a new file gets a fresh id and `added = now`; a changed one is
    /// read again but keeps its id, plays, likes and added date. `removed` is left to the caller.
    /// Reads one file at a time; `scanConcurrently` reads `readWidth` at a time.
    static func scan(_ entries: [FileEntry], roots: [String], known: [String: MusicTrack], files: any FileSystem,
                     artwork: ArtworkStore, now: Date) -> MusicScanResult {
        var job = Job(entries, roots: roots, known: known)
        for n in job.toRead.indices {
            let r = job.toRead[n]
            job.finish(n, read(path: r.path, info: r.info, files: files, artwork: artwork), now: now)
        }
        return job.result()
    }

    static func scanConcurrently(_ entries: [FileEntry], roots: [String], known: [String: MusicTrack], files: any FileSystem,
                                 artwork: ArtworkStore, now: Date, progress: (@Sendable (Int) -> Void)? = nil) async -> MusicScanResult {
        var job = Job(entries, roots: roots, known: known)
        let toRead = job.toRead
        var next = 0, done = 0
        progress?(job.partial.unchanged)
        await withTaskGroup(of: (Int, FileRead).self) { group in
            func start() {
                guard next < toRead.count else { return }
                let n = next, r = toRead[n]
                next += 1
                group.addTask { (n, read(path: r.path, info: r.info, files: files, artwork: artwork)) }
            }
            for _ in 0..<readWidth { start() }
            while let (n, outcome) = await group.next() {
                job.finish(n, outcome, now: now)
                done += 1
                if done % 32 == 0 || done == toRead.count { progress?(job.partial.unchanged + done) }
                start()
            }
        }
        return job.result()
    }

    /// One scan's bookkeeping: which files need reading and where their tracks go.
    struct Job {
        var partial = MusicScanResult()
        var slots: [MusicTrack?] = []
        var toRead: [(slot: Int, path: String, info: FileInfo, old: MusicTrack?)] = []

        init(_ entries: [FileEntry], roots: [String], known: [String: MusicTrack]) {
            for e in entries where !e.info.isDirectory {
                let root = roots.first { e.path.hasPrefix($0) } ?? ""
                let relative = e.path.hasPrefix(root) ? e.path.dropFirst(root.count) : Substring(e.path)
                if relative.contains("/.") { continue }                     // hidden files and folders (._ resource forks too)
                let ext = fileExtension(e.path)
                if otherAudioExtensions.contains(ext) { partial.skipped[ext, default: 0] += 1; continue }
                guard playableExtensions.contains(ext) else { continue }
                let old = known[e.path]
                if let old, old.size == e.info.size, old.modified == e.info.modified {
                    slots.append(old); partial.unchanged += 1
                } else {
                    toRead.append((slots.count, e.path, e.info, old)); slots.append(nil)
                }
            }
        }

        mutating func finish(_ n: Int, _ outcome: FileRead, now: Date) {
            let r = toRead[n]
            switch outcome {
            case .track(var t):
                if let old = r.old {
                    t.id = old.id; t.added = old.added; t.plays = old.plays; t.lastPlayed = old.lastPlayed; t.liked = old.liked
                    partial.updated += 1
                } else {
                    t.id = UUID(); t.added = now
                    partial.added += 1
                }
                slots[r.slot] = t
            case .skipped(let kind): partial.skipped[kind, default: 0] += 1
            case .unreadable: partial.unreadable.append(r.path)
            }
        }

        func result() -> MusicScanResult {
            var out = partial
            out.tracks = slots.compactMap { $0 }
            return out
        }
    }

    enum FileRead: Sendable {
        case track(MusicTrack)
        case skipped(String)
        case unreadable
    }

    /// Reads one file's tags and cover. The returned track has a placeholder id and dates.
    static func read(path: String, info: FileInfo, files: any FileSystem, artwork: ArtworkStore) -> FileRead {
        guard let r = try? files.openForReading(path) else { return .unreadable }
        defer { r.close() }
        guard r.size >= 12, let bytes = try? tagBytes(r) else { return .unreadable }
        var meta = AudioMetadataParser.parse(bytes)
        let format: String
        switch meta.format {
        case .flac: format = "FLAC"
        case .alac: format = "ALAC"
        case .wav: format = "WAV"
        case .aiff: format = "AIFF"
        case .mp3: format = "MP3"
        case .mp4: return .skipped("aac")
        case .unknown: return .unreadable
        }
        if meta.format == .mp3 { meta.durationSeconds = mp3Duration(bytes, fileSize: r.size) ?? meta.durationSeconds }
        guard let rate = meta.sampleRate, rate > 0, let channels = meta.channels, channels > 0,
              let duration = meta.durationSeconds, duration > 0, duration.isFinite else { return .unreadable }
        var frames = Int((duration * Double(rate)).rounded())
        if meta.format == .mp3 { frames += 2 * 1152 }                      // an estimate: the source ends where the frames do
        let coverKey = meta.artwork.flatMap { $0.isEmpty ? nil : artwork.store($0) }
            ?? folderCoverKey(beside: path, files: files, artwork: artwork)
        func clean(_ s: String?) -> String {
            var out = s ?? ""
            while let last = out.unicodeScalars.last, last == " " || last == "\0" { out.unicodeScalars.removeLast() }
            return out
        }
        let title = clean(meta.title)
        return .track(MusicTrack(
            id: UUID(bytes: [UInt8](repeating: 0, count: 16)), path: path,
            title: title.isEmpty ? Path.stem(path) : title,
            artist: clean(meta.artist), album: clean(meta.album), albumArtist: clean(meta.albumArtist),
            trackNumber: meta.trackNumber, discNumber: meta.discNumber, year: meta.year, genre: clean(meta.genre),
            duration: duration, format: format, bitDepth: meta.format == .mp3 ? 0 : (meta.bitDepth ?? 16),
            sampleRate: rate, channels: channels, frames: frames, size: info.size, modified: info.modified,
            added: Date(timeIntervalSinceReferenceDate: 0), plays: 0, lastPlayed: nil, liked: false, coverKey: coverKey,
            composer: meta.extraTags["COMPOSER"].map(clean),
            songGain: meta.replayGainTrackDB, albumGain: meta.replayGainAlbumDB,
            songPeak: meta.replayGainTrackPeak, albumPeak: meta.replayGainAlbumPeak))
    }

    /// Checks common cover-art filenames beside an audio file when it has no embedded picture.
    private static func folderCoverKey(beside audioPath: String, files: any FileSystem, artwork: ArtworkStore) -> String? {
        let dir = Path.parent(audioPath)
        guard !dir.isEmpty, let entries = try? files.list(dir) else { return nil }
        let names = ["cover.jpg", "cover.jpeg", "cover.png", "folder.jpg", "folder.jpeg", "folder.png",
                     "front.jpg", "front.jpeg", "front.png", "artwork.jpg", "artwork.png", "album.jpg", "album.png"]
        var lowerMap: [String: String] = [:]
        for e in entries { lowerMap[e.lowercased()] = e }
        for n in names {
            if let match = lowerMap[n],
               let bytes = try? files.read(Path.join(dir, match)),
               !bytes.isEmpty {
                return artwork.store(bytes)
            }
        }
        return nil
    }

    /// MP3 length from the bitrate and the whole file's size when there is no VBR header
    /// (the parser saw only the head). Nil when a Xing/Info/VBRI header gives it exactly.
    static func mp3Duration(_ head: [UInt8], fileSize: Int) -> Double? {
        let start = MP3Decoder.locateAudioBounds(in: head).start
        guard let hdr = MP3Decoder.firstFrameHeader(in: head), hdr.bitrateKbps > 0 else { return nil }
        let window = head[min(start, head.count)..<min(head.count, start + 200)]
        for tag in ["Xing", "Info", "VBRI"] where ByteIO.find(Array(tag.utf8), in: window) { return nil }
        let hasV1 = head.count >= 128 && head[head.count - 128] == 0x54 && head[head.count - 127] == 0x41 && head[head.count - 126] == 0x47
        let end = fileSize - (hasV1 ? 128 : 0)
        return Double(max(0, end - start)) * 8 / Double(hdr.bitrateKbps * 1000)
    }

    /// The parts of a file AudioMetadataParser needs, without the audio: FLAC metadata
    /// blocks; the ID3v2 tag and the first frames (plus an ID3v1 tail); MP4 `ftyp` + `moov`;
    /// WAV/AIFF chunks with the sound chunk's header moved last.
    static func tagBytes(_ r: any FileReader) throws(FileError) -> [UInt8] {
        let size = r.size
        let head = try r.read(at: 0, count: min(size, 64 * 1024))
        let cap = 64 << 20                                                  // no tag block is read past 64 MB
        switch AudioMetadataParser.detectFormat(head) {
        case .flac:
            var pos = 4
            while pos + 4 <= size {
                let h = try r.read(at: pos, count: 4)
                guard h.count == 4 else { break }
                pos += 4 + ByteIO.u24be(h, 1)
                if h[0] & 0x80 != 0 || pos > cap { break }
            }
            return try r.read(at: 0, count: min(size, pos, cap))
        case .mp3:
            var end = 0
            if head.count >= 10, head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 {
                end = 10 + (Int(head[6] & 0x7F) << 21 | Int(head[7] & 0x7F) << 14 | Int(head[8] & 0x7F) << 7 | Int(head[9] & 0x7F))
                if head[5] & 0x10 != 0 { end += 10 }
            }
            var out = try r.read(at: 0, count: min(size, end + 16 * 1024, cap))
            if size - out.count >= 128 {
                let tail = try r.read(at: size - 128, count: 128)
                if tail.count == 128, tail[0] == 0x54, tail[1] == 0x41, tail[2] == 0x47 { out += tail }
            }
            return out
        case .mp4, .alac:
            var out: [UInt8] = []
            for box in try ByteIO.boxes(r, in: 0..<size) where box.type == "ftyp" || box.type == "moov" {
                guard box.end - box.start <= cap else { continue }
                out += try r.read(at: box.start, count: box.end - box.start)
            }
            return out
        case .wav, .aiff:
            let isWAV = head.count >= 4 && head[0] == 0x52                  // "RIFF" (little-endian sizes), else "FORM"
            var chunks: [UInt8] = [], sound: [UInt8] = []
            var pos = 12
            while pos + 8 <= size {
                let h = try r.read(at: pos, count: 8)
                guard h.count == 8 else { break }
                let id = String(decoding: h[0..<4], as: UTF8.self)
                let len = isWAV ? ByteIO.u32le(h, 4) : ByteIO.u32be(h, 4)
                if id == "data" || id == "SSND" {
                    sound = h + (id == "SSND" ? try r.read(at: pos + 8, count: 8) : [])
                } else if len <= cap {
                    chunks += h + (try r.read(at: pos + 8, count: len))
                    if len & 1 == 1 { chunks.append(0) }
                }
                pos += 8 + len + (len & 1)
            }
            let body = Array(head[8..<12]) + chunks + sound
            let total = UInt32(truncatingIfNeeded: body.count)
            return Array(head[0..<4]) + (isWAV ? ByteIO.le32(total) : ByteIO.be32(total)) + body
        default:
            return head
        }
    }
}

/// Covers, stored once per distinct image under a key made from a hash of its bytes:
/// every track on a record shares one file. The original bytes are kept (PNG, JPEG or GIF).
struct ArtworkStore: Sendable {
    let folder: String
    let files: any FileSystem

    static func key(for bytes: [UInt8]) -> String { "cover_" + Hex.string(Array(SHA256.hash(bytes).prefix(12))) }

    func path(_ key: String) -> String { Path.join(folder, key) }

    /// Stores `bytes` (once) and returns its key; nil if it can't be written.
    func store(_ bytes: [UInt8]) -> String? {
        let key = Self.key(for: bytes)
        let p = path(key)
        if files.exists(p) { return key }
        do {
            try files.createDirectory(folder)
            try files.writeAtomically(bytes, to: p)
            return key
        } catch { return nil }
    }

    func load(_ key: String) -> [UInt8]? { try? files.read(path(key)) }

    /// Stores a service's cover under the key its songs carry.
    func keep(_ bytes: [UInt8], as key: String) {
        try? files.createDirectory(folder)
        try? files.writeAtomically(bytes, to: path(key))
    }

    /// Deletes stored covers no track uses any more.
    func prune(keeping used: Set<String>) {
        for name in (try? files.list(folder)) ?? [] where name.hasPrefix("cover_") && !used.contains(name) {
            try? files.remove(path(name))
        }
    }
}

/// Byte helpers for the container walks here and in AudioFileSource.
enum ByteIO {
    static func u16be(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
    static func u24be(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2]) }
    static func u32be(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
    static func u32le(_ b: [UInt8], _ i: Int) -> Int { Int(b[i + 3]) << 24 | Int(b[i + 2]) << 16 | Int(b[i + 1]) << 8 | Int(b[i]) }
    static func u64be(_ b: [UInt8], _ i: Int) -> Int { u32be(b, i) << 32 | u32be(b, i + 4) }
    static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }
    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    static func find(_ needle: [UInt8], in hay: ArraySlice<UInt8>) -> Bool {
        guard !needle.isEmpty, hay.count >= needle.count else { return false }
        var i = hay.startIndex
        while i + needle.count <= hay.endIndex {
            if hay[i] == needle[0] && hay[i..<i + needle.count].elementsEqual(needle) { return true }
            i += 1
        }
        return false
    }

    struct Box { var type: String; var start: Int; var payload: Int; var end: Int }

    /// ISO-BMFF boxes in `range` of the file, read header by header.
    static func boxes(_ r: any FileReader, in range: Range<Int>) throws(FileError) -> [Box] {
        var out: [Box] = []
        var pos = range.lowerBound
        while pos + 8 <= range.upperBound {
            let h = try r.read(at: pos, count: 16)
            guard h.count >= 8 else { break }
            var len = u32be(h, 0), header = 8
            if len == 1, h.count == 16 { len = u64be(h, 8); header = 16 } else if len == 0 { len = range.upperBound - pos }
            guard len >= header, pos + len <= range.upperBound else { break }
            out.append(Box(type: String(decoding: h[4..<8], as: UTF8.self), start: pos, payload: pos + header, end: pos + len))
            pos += len
        }
        return out
    }

    /// The same walk over bytes in memory.
    static func boxes(_ b: [UInt8], in range: Range<Int>) -> [Box] {
        var out: [Box] = []
        var pos = range.lowerBound
        while pos + 8 <= range.upperBound {
            var len = u32be(b, pos), header = 8
            if len == 1, pos + 16 <= range.upperBound { len = u64be(b, pos + 8); header = 16 } else if len == 0 { len = range.upperBound - pos }
            guard len >= header, pos + len <= range.upperBound else { break }
            out.append(Box(type: String(decoding: b[pos + 4..<pos + 8], as: UTF8.self), start: pos, payload: pos + header, end: pos + len))
            pos += len
        }
        return out
    }
}
