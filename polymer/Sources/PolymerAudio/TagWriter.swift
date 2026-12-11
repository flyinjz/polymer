// Writes tags back into audio file bytes (FLAC Vorbis comments, ID3v2.4, MP4 ilst).
// Only the edited fields are replaced; every other frame, comment, block and atom
// already in the file (lyrics, ReplayGain, other taggers' data) is carried over,
// and the audio bytes are copied unchanged. Pure bytes in, bytes out: the caller
// reads and writes the file (atomically). Ported from meimei MetadataWriter; MP4 is
// rewritten in place of AVFoundation's passthrough export (chunk offsets shifted).
import PolymerBase

/// The editable fields, as they should end up in the file. Empty text removes a field.
public struct TagFields: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var genre: String
    public var composer: String
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    /// nil leaves the file's lyrics alone; "" removes them.
    public var lyrics: String?

    public init(title: String = "", artist: String = "", album: String = "", albumArtist: String = "",
                genre: String = "", composer: String = "", year: Int? = nil, trackNumber: Int? = nil,
                discNumber: Int? = nil, lyrics: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.composer = composer
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.lyrics = lyrics
    }

    var genreToWrite: String { genre == "Unknown" ? "" : genre }
}

public enum TagWriteError: Error, Equatable, Sendable, CustomStringConvertible {
    case unsupported(String)
    case malformed(String)

    public var description: String {
        switch self {
        case .unsupported(let format): return "\(format) files can't be tagged in place; the change was saved to the library only."
        case .malformed(let detail): return "The file's existing tags couldn't be read safely (\(detail)); it was left untouched."
        }
    }
}

public enum TagWriter {
    /// File extensions (lowercased, no dot) whose tags can be written.
    public static let writableExtensions: Set<String> = ["mp3", "flac", "m4a", "m4b", "aac", "alac"]

    public static func canWrite(extension ext: String) -> Bool { writableExtensions.contains(ext.lowercased()) }

    /// `file` with `fields` written, and `artwork` (JPEG or PNG) as the front cover when
    /// given (nil keeps whatever cover the file has). The format comes from the bytes.
    public static func write(_ fields: TagFields, artwork: [UInt8]?, to file: [UInt8]) throws(TagWriteError) -> [UInt8] {
        switch AudioMetadataParser.detectFormat(file) {
        case .mp3: return try ID3TagWriter.write(fields, artwork: artwork, to: file)
        case .flac: return try FLACTagWriter.write(fields, artwork: artwork, to: file)
        case .mp4, .alac: return try MP4TagWriter.write(fields, artwork: artwork, to: file)
        case .wav: throw .unsupported("WAV")
        case .aiff: throw .unsupported("AIFF")
        case .unknown: throw .unsupported("These")
        }
    }

    static func imageMIME(_ b: [UInt8]) -> String {
        b.count >= 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 ? "image/png" : "image/jpeg"
    }

    /// Pixel size from a PNG IHDR or a JPEG SOF marker; (0, 0) when unknown.
    static func imageSize(_ b: [UInt8]) -> (Int, Int) {
        if imageMIME(b) == "image/png" {
            guard b.count >= 24 else { return (0, 0) }
            return (Int(b.u32(at: 16)), Int(b.u32(at: 20)))
        }
        var i = 2
        while i + 9 < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let marker = b[i + 1]
            if marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) || marker == 0xFF { i += marker == 0xFF ? 1 : 2; continue }
            let length = Int(b.u16(at: i + 2))
            if (0xC0...0xCF).contains(marker), marker != 0xC4, marker != 0xC8, marker != 0xCC {
                return (Int(b.u16(at: i + 7)), Int(b.u16(at: i + 5)))
            }
            i += 2 + length
        }
        return (0, 0)
    }
}

// MARK: - ID3v2.4 (MP3)

/// Rewrites the ID3v2 tag at the head of an MP3 as v2.4 with UTF-8 text.
enum ID3TagWriter {
    static let owned: Set<String> = ["TIT2", "TPE1", "TALB", "TPE2", "TCON", "TCOM", "TDRC", "TYER", "TDAT", "TRCK", "TPOS"]

    static func write(_ f: TagFields, artwork: [UInt8]?, to file: [UInt8]) throws(TagWriteError) -> [UInt8] {
        let (existing, audioStart) = try parse(file)
        var frames: [(id: String, body: [UInt8])] = []
        func text(_ id: String, _ value: String) {
            guard !value.isEmpty else { return }
            frames.append((id, [0x03] + Array(value.utf8)))
        }
        text("TIT2", f.title)
        text("TPE1", f.artist)
        text("TALB", f.album)
        text("TPE2", f.albumArtist)
        text("TCON", f.genreToWrite)
        text("TCOM", f.composer)
        if let y = f.year { text("TDRC", String(y)) }
        if let n = f.trackNumber { text("TRCK", String(n)) }
        if let n = f.discNumber { text("TPOS", String(n)) }
        if let artwork {
            frames.append(("APIC", [0x00] + Array(TagWriter.imageMIME(artwork).utf8) + [0x00, 0x03, 0x00] + artwork))
        }
        // USLT: UTF-8, language "eng", empty description, then the text.
        if let lyrics = f.lyrics, !lyrics.isEmpty {
            frames.append(("USLT", [0x03] + Array("eng".utf8) + [0x00] + Array(lyrics.utf8)))
        }
        for frame in existing where !owned.contains(frame.id) && !(artwork != nil && frame.id == "APIC")
            && !(f.lyrics != nil && frame.id == "USLT") {
            frames.append(frame)
        }
        var tagBody: [UInt8] = []
        for frame in frames {
            tagBody += Array(frame.id.utf8)
            tagBody += synchsafe(frame.body.count)
            tagBody += [0x00, 0x00]
            tagBody += frame.body
        }
        tagBody += [UInt8](repeating: 0, count: 1024) // padding, so later edits by other taggers can be in place
        var out: [UInt8] = Array("ID3".utf8) + [0x04, 0x00, 0x00] + synchsafe(tagBody.count)
        out.reserveCapacity(out.count + tagBody.count + file.count - audioStart)
        out += tagBody
        out += file[audioStart...]
        return out
    }

    /// Existing frames (as v2.4-compatible bodies) and where the audio begins.
    static func parse(_ d: [UInt8]) throws(TagWriteError) -> (frames: [(id: String, body: [UInt8])], audioStart: Int) {
        guard d.count >= 10, d[0] == 0x49, d[1] == 0x44, d[2] == 0x33 else { return ([], 0) }
        let version = d[3]
        let flags = d[5]
        let tagSize = readSynchsafe(d, 6)
        let end = min(d.count, 10 + tagSize + ((flags & 0x10) != 0 ? 10 : 0))
        // v2.2 frames are a different format; replace the tag entirely.
        guard version == 3 || version == 4 else { return ([], end) }
        guard flags & 0x80 == 0 else { throw .malformed("unsynchronised ID3 tag") }
        var pos = 10
        if flags & 0x40 != 0, d.count >= 14 {
            pos += version == 4 ? readSynchsafe(d, 10) : Int(d.u32(at: 10)) + 4
        }
        var frames: [(String, [UInt8])] = []
        while pos + 10 <= 10 + tagSize, pos + 10 <= d.count {
            let idBytes = d[pos..<(pos + 4)]
            guard idBytes.allSatisfy({ ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x30 && $0 <= 0x39) }) else { break }
            let id = String(decoding: idBytes, as: UTF8.self)
            let size = version == 4 ? readSynchsafe(d, pos + 4) : Int(d.u32(at: pos + 4))
            let frameFlags = d[pos + 9]
            let bodyStart = pos + 10
            guard size > 0, bodyStart + size <= d.count else { break }
            // Compressed, encrypted, or per-frame unsynchronised frames can't be carried over byte-for-byte; drop just those.
            let unsafeFlags: UInt8 = version == 4 ? 0x0F : 0xE0
            if frameFlags & unsafeFlags == 0 { frames.append((id, Array(d[bodyStart..<(bodyStart + size)]))) }
            pos = bodyStart + size
        }
        return (frames, end)
    }

    static func synchsafe(_ n: Int) -> [UInt8] {
        [UInt8((n >> 21) & 0x7F), UInt8((n >> 14) & 0x7F), UInt8((n >> 7) & 0x7F), UInt8(n & 0x7F)]
    }

    static func readSynchsafe(_ d: [UInt8], _ i: Int) -> Int {
        Int(d[i]) << 21 | Int(d[i + 1]) << 14 | Int(d[i + 2]) << 7 | Int(d[i + 3])
    }
}

// MARK: - FLAC

/// Replaces a FLAC file's Vorbis comment (and picture, when the cover changed),
/// keeping every other metadata block and comment.
enum FLACTagWriter {
    static let owned: Set<String> = ["TITLE", "ARTIST", "ALBUM", "ALBUMARTIST", "ALBUM ARTIST", "GENRE", "COMPOSER",
                                     "DATE", "YEAR", "TRACKNUMBER", "DISCNUMBER"]

    static func write(_ f: TagFields, artwork: [UInt8]?, to file: [UInt8]) throws(TagWriteError) -> [UInt8] {
        let (blocks, audioStart) = try parse(file)
        guard blocks.first?.type == 0 else { throw .malformed("missing STREAMINFO") }
        var vendor = "i2s"
        var kept: [String] = []
        if let comment = blocks.first(where: { $0.type == 4 }) {
            (vendor, kept) = try parseComments(comment.body)
            kept.removeAll { comment in
                let key = comment.split(separator: "=", maxSplits: 1).first.map { String($0).uppercased() } ?? ""
                return owned.contains(key) || (f.lyrics != nil && (key == "LYRICS" || key == "UNSYNCEDLYRICS"))
            }
        }
        var comments: [String] = []
        func add(_ key: String, _ value: String) { if !value.isEmpty { comments.append("\(key)=\(value)") } }
        add("TITLE", f.title)
        add("ARTIST", f.artist)
        add("ALBUM", f.album)
        add("ALBUMARTIST", f.albumArtist)
        add("GENRE", f.genreToWrite)
        add("COMPOSER", f.composer)
        if let y = f.year { add("DATE", String(y)) }
        if let n = f.trackNumber { add("TRACKNUMBER", String(n)) }
        if let n = f.discNumber { add("DISCNUMBER", String(n)) }
        if let lyrics = f.lyrics { add("LYRICS", lyrics) }
        comments += kept

        var out: [(type: UInt8, body: [UInt8])] = []
        for block in blocks {
            switch block.type {
            case 1, 4: continue                      // padding, old comments
            case 6 where artwork != nil: continue    // old cover, being replaced
            default: out.append(block)
            }
        }
        out.insert((4, encodeComments(vendor: vendor, comments: comments)), at: 1)
        if let artwork { out.insert((6, pictureBlock(artwork)), at: 2) }
        out.append((1, [UInt8](repeating: 0, count: 4096)))

        var output: [UInt8] = Array("fLaC".utf8)
        for (i, block) in out.enumerated() {
            guard block.body.count < 1 << 24 else { throw .malformed("metadata block too large") }
            let last: UInt8 = i == out.count - 1 ? 0x80 : 0
            let n = block.body.count
            output += [last | block.type, UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
            output += block.body
        }
        output += file[audioStart...]
        return output
    }

    static func parse(_ d: [UInt8]) throws(TagWriteError) -> (blocks: [(type: UInt8, body: [UInt8])], audioStart: Int) {
        guard d.count >= 8, d[0] == 0x66, d[1] == 0x4C, d[2] == 0x61, d[3] == 0x43 else { throw .malformed("not a native FLAC stream") }
        var pos = 4
        var blocks: [(type: UInt8, body: [UInt8])] = []
        while true {
            guard pos + 4 <= d.count else { throw .malformed("truncated metadata") }
            let header = d[pos]
            let length = Int(d[pos + 1]) << 16 | Int(d[pos + 2]) << 8 | Int(d[pos + 3])
            let start = pos + 4
            guard start + length <= d.count else { throw .malformed("truncated block") }
            blocks.append((header & 0x7F, Array(d[start..<(start + length)])))
            pos = start + length
            if header & 0x80 != 0 { break }
        }
        return (blocks, pos)
    }

    static func parseComments(_ body: [UInt8]) throws(TagWriteError) -> (vendor: String, comments: [String]) {
        var pos = 0
        func u32() throws(TagWriteError) -> Int {
            guard pos + 4 <= body.count else { throw .malformed("bad Vorbis comment") }
            defer { pos += 4 }
            return Int(body.u32le(at: pos))
        }
        func string(_ n: Int) throws(TagWriteError) -> String {
            guard n >= 0, pos + n <= body.count else { throw .malformed("bad Vorbis comment") }
            defer { pos += n }
            return String(decoding: body[pos..<(pos + n)], as: UTF8.self)
        }
        let vendor = try string(try u32())
        let count = try u32()
        var comments: [String] = []
        for _ in 0..<count { comments.append(try string(try u32())) }
        return (vendor, comments)
    }

    static func encodeComments(vendor: String, comments: [String]) -> [UInt8] {
        var d: [UInt8] = []
        func u32(_ n: Int) { d += [UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 24 & 0xFF)] }
        let v = Array(vendor.utf8)
        u32(v.count)
        d += v
        u32(comments.count)
        for c in comments {
            let bytes = Array(c.utf8)
            u32(bytes.count)
            d += bytes
        }
        return d
    }

    static func pictureBlock(_ image: [UInt8]) -> [UInt8] {
        let (width, height) = TagWriter.imageSize(image)
        var d: [UInt8] = []
        func u32(_ n: Int) { d += [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] }
        let mime = Array(TagWriter.imageMIME(image).utf8)
        u32(3)                // front cover
        u32(mime.count); d += mime
        u32(0)                // empty description
        u32(width); u32(height)
        u32(24)               // color depth
        u32(0)                // not indexed
        u32(image.count); d += image
        return d
    }
}

// MARK: - MP4 (AAC / ALAC)

/// Rebuilds moov/udta/meta/ilst with the edited items, keeping every other atom.
/// When moov grows or shrinks ahead of the media data, chunk offsets (stco/co64)
/// pointing past it are shifted so the audio still plays.
enum MP4TagWriter {
    struct Atom {
        var type: String
        var start: Int       // header start
        var payload: Int     // payload start
        var end: Int
    }

    static let ownedItems: Set<String> = ["©nam", "©ART", "©alb", "aART", "©gen", "gnre", "©wrt", "©day", "trkn", "disk"]

    static func write(_ f: TagFields, artwork: [UInt8]?, to file: [UInt8]) throws(TagWriteError) -> [UInt8] {
        let top = atoms(file, 0..<file.count)
        guard let moov = top.first(where: { $0.type == "moov" }) else { throw .malformed("no moov atom") }
        guard top.allSatisfy({ $0.end - $0.start >= 8 }) else { throw .malformed("bad atom size") }

        // Existing ilst items, from moov/udta/meta/ilst.
        let moovKids = atoms(file, moov.payload..<moov.end)
        let udta = moovKids.first { $0.type == "udta" }
        let udtaKids = udta.map { atoms(file, $0.payload..<$0.end) } ?? []
        let meta = udtaKids.first { $0.type == "meta" }
        let metaKids = meta.map { atoms(file, ($0.payload + 4)..<$0.end) } ?? []
        let ilst = metaKids.first { $0.type == "ilst" }
        let items = ilst.map { atoms(file, $0.payload..<$0.end) } ?? []

        var owned = ownedItems
        if artwork != nil { owned.insert("covr") }
        if f.lyrics != nil { owned.insert("©lyr") }
        var newItems: [UInt8] = []
        func text(_ key: String, _ value: String) {
            guard !value.isEmpty else { return }
            newItems += item(key, type: 1, Array(value.utf8))
        }
        text("©nam", f.title)
        text("©ART", f.artist)
        text("©alb", f.album)
        text("aART", f.albumArtist)
        text("©gen", f.genreToWrite)
        text("©wrt", f.composer)
        if let y = f.year { text("©day", String(y)) }
        if let n = f.trackNumber { newItems += item("trkn", type: 0, [0, 0, UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF), 0, 0, 0, 0]) }
        if let n = f.discNumber { newItems += item("disk", type: 0, [0, 0, UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF), 0, 0]) }
        if let artwork { newItems += item("covr", type: TagWriter.imageMIME(artwork) == "image/png" ? 14 : 13, artwork) }
        if let lyrics = f.lyrics, !lyrics.isEmpty { text("©lyr", lyrics) }
        for it in items where !owned.contains(it.type) { newItems += file[it.start..<it.end] }

        // Rebuild ilst -> meta -> udta -> moov, keeping siblings in place.
        let newIlst = box("ilst", newItems)
        let newMeta: [UInt8]
        if let meta {
            var payload = Array(file[meta.payload..<(meta.payload + 4)])
            var replaced = false
            for kid in metaKids {
                if kid.type == "ilst" { payload += newIlst; replaced = true } else { payload += file[kid.start..<kid.end] }
            }
            if !replaced { payload += newIlst }
            newMeta = box("meta", payload)
        } else {
            let hdlr = box("hdlr", [0, 0, 0, 0] + [0, 0, 0, 0] + Array("mdir".utf8) + Array("appl".utf8) + [UInt8](repeating: 0, count: 9))
            newMeta = box("meta", [0, 0, 0, 0] + hdlr + newIlst)
        }
        let newUdta: [UInt8]
        if let udta {
            var payload: [UInt8] = []
            var replaced = false
            for kid in udtaKids {
                if kid.type == "meta" { payload += newMeta; replaced = true } else { payload += file[kid.start..<kid.end] }
            }
            if !replaced { payload += newMeta }
            newUdta = box("udta", payload)
        } else {
            newUdta = box("udta", newMeta)
        }
        var moovPayload: [UInt8] = []
        var placed = false
        for kid in moovKids {
            if kid.type == "udta" { moovPayload += newUdta; placed = true } else { moovPayload += file[kid.start..<kid.end] }
        }
        if !placed { moovPayload += newUdta }
        var newMoov = box("moov", moovPayload)

        // Chunk offsets that point past the old moov move by the size change.
        let delta = newMoov.count - (moov.end - moov.start)
        if delta != 0 { try shiftChunkOffsets(&newMoov, after: moov.end, by: delta) }

        var out: [UInt8] = []
        out.reserveCapacity(file.count + max(0, delta))
        for a in top {
            if a.start == moov.start { out += newMoov } else { out += file[a.start..<a.end] }
        }
        if let last = top.last, last.end < file.count { out += file[last.end...] }
        return out
    }

    static func item(_ key: String, type: UInt32, _ value: [UInt8]) -> [UInt8] {
        var data: [UInt8] = [UInt8(type >> 24 & 0xFF), UInt8(type >> 16 & 0xFF), UInt8(type >> 8 & 0xFF), UInt8(type & 0xFF), 0, 0, 0, 0]
        data += value
        return box(key, box("data", data))
    }

    static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let n = payload.count + 8
        var out: [UInt8] = [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
        out += fourCC(type)
        out += payload
        return out
    }

    /// The four bytes of an atom type ("©" is 0xA9, as MP4 writes it).
    static func fourCC(_ s: String) -> [UInt8] { s.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } }

    static func typeName(_ b: [UInt8], _ i: Int) -> String {
        String(String.UnicodeScalarView(b[i..<(i + 4)].map { Unicode.Scalar($0) }))
    }

    static func atoms(_ b: [UInt8], _ range: Range<Int>) -> [Atom] {
        var out: [Atom] = []
        var pos = range.lowerBound
        while pos + 8 <= range.upperBound {
            let size32 = Int(b.u32(at: pos))
            var header = 8
            var end: Int
            if size32 == 0 {
                end = range.upperBound
            } else if size32 == 1 {
                guard pos + 16 <= range.upperBound else { break }
                let big = Int(b.u32(at: pos + 8)) << 32 | Int(b.u32(at: pos + 12))
                header = 16
                end = pos + big
            } else {
                end = pos + size32
            }
            guard end >= pos + header, end <= range.upperBound else { break }
            out.append(Atom(type: typeName(b, pos + 4), start: pos, payload: pos + header, end: end))
            pos = end
        }
        return out
    }

    /// Adds `delta` to every stco/co64 entry at or past `boundary` inside a moov atom.
    static func shiftChunkOffsets(_ moov: inout [UInt8], after boundary: Int, by delta: Int) throws(TagWriteError) {
        func visit(_ range: Range<Int>) throws(TagWriteError) {
            for a in atoms(moov, range) {
                switch a.type {
                case "trak", "mdia", "minf", "stbl": try visit(a.payload..<a.end)
                case "stco", "co64":
                    let wide = a.type == "co64"
                    guard a.payload + 8 <= a.end else { throw .malformed("bad chunk offset table") }
                    let count = Int(moov.u32(at: a.payload + 4))
                    let width = wide ? 8 : 4
                    guard a.payload + 8 + count * width <= a.end else { throw .malformed("bad chunk offset table") }
                    for k in 0..<count {
                        let at = a.payload + 8 + k * width
                        var v = wide ? Int(moov.u32(at: at)) << 32 | Int(moov.u32(at: at + 4)) : Int(moov.u32(at: at))
                        guard v >= boundary else { continue }
                        v += delta
                        if !wide && (v < 0 || v > Int(UInt32.max)) { throw .malformed("chunk offset out of range") }
                        if wide {
                            for j in 0..<8 { moov[at + j] = UInt8(v >> (56 - 8 * j) & 0xFF) }
                        } else {
                            for j in 0..<4 { moov[at + j] = UInt8(v >> (24 - 8 * j) & 0xFF) }
                        }
                    }
                default: continue
                }
            }
        }
        let kids = atoms(moov, 0..<moov.count)
        guard let m = kids.first else { return }
        try visit(m.payload..<m.end)
    }
}
