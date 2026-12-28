// Library files as GaplessPlaybackEngine sources. `MusicPlayback.source(for:)`
// does no I/O: the file opens on the engine's pump task at the first read and
// is decoded there one block (about 16k frames) at a time, so the main actor
// never decodes. Every format streams from disk: FLAC, MP3 and ALAC find every
// frame or packet once (FLAC and MP3 by reading the file through a 1 MB window),
// keep only that index, and read and decode the block asked for, so a playing
// song holds about a block of samples, whatever the file's size, and a seek
// decodes one block. A source lets go of its
// file after serving the last block (the engine's queue keeps old sources).
// A block that fails to decode plays as silence; a file that can't be opened
// ends the track at once. Polymer's decoders do the decoding; this file only
// cuts the files into decodable pieces.
import Polymer

enum MusicPlayback {
    /// An engine source playing `track`'s file. Opens nothing until the engine reads it.
    static func source(for track: MusicTrack, files: any FileSystem = Platform.files) -> AudioTrackSource {
        let stream = AudioFileStream(path: track.path, channels: track.channels, files: files)
        return AudioTrackSource(
            id: track.id.uuidString,
            format: AudioFormat(sampleRate: Double(track.sampleRate), channelCount: track.channels,
                                bitDepth: track.bitDepth > 0 ? track.bitDepth : 32),
            totalFrames: track.frames
        ) { start, count in stream.read(start, count) }
    }
}

struct MusicDecodeError: Error, CustomStringConvertible {
    let description: String
}

/// The decoding state behind one source. Only the engine's pump reads it, one call at a time
/// (`GaplessPlaybackEngine` allows one pump at once), which is why it needs no lock.
final class AudioFileStream: @unchecked Sendable {
    let path: String
    let channels: Int
    private let files: any FileSystem
    private var decoder: (any BlockDecoder)?
    private var failed = false
    private var block: [Double] = []
    private var blockStart = 0
    /// How many times the file was opened and blocks decoded (checks).
    private(set) var opens = 0
    private(set) var blocksDecoded = 0

    init(path: String, channels: Int, files: any FileSystem) {
        self.path = path; self.channels = channels; self.files = files
    }

    /// Interleaved samples from `start`: up to `count` frames, fewer at a block's end, none past the file's end.
    func read(_ start: Int, _ count: Int) -> ArraySlice<Double> {
        guard !failed, count > 0, start >= 0, channels > 0 else { return [] }
        var frames = block.count / channels
        if start < blockStart || start >= blockStart + frames {
            if decoder == nil {
                do {
                    let d = try AudioFileDecoders.open(path, files: files)
                    guard d.channels == channels else { failed = true; return [] }
                    decoder = d; opens += 1
                } catch { failed = true; return [] }
            }
            guard let d = decoder else { return [] }
            let b = d.block(containing: start)
            block = b.samples; blockStart = b.start; blocksDecoded += 1
            frames = block.count / channels
            guard start >= blockStart, start < blockStart + frames else { return [] }
        }
        let n = min(count, blockStart + frames - start)
        let lo = (start - blockStart) * channels
        let out = block[lo..<lo + n * channels]
        if let d = decoder, start + n == blockStart + frames, blockStart + frames >= d.totalFrames { decoder = nil; block = [] }
        return out
    }
}

/// Decodes a file a block at a time.
protocol BlockDecoder: AnyObject {
    var channels: Int { get }
    var totalFrames: Int { get }
    /// The block holding `frame`: its first frame and interleaved samples (empty past the end).
    func block(containing frame: Int) -> (start: Int, samples: [Double])
}

enum AudioFileDecoders {
    static let blockFrames = 16384

    static func open(_ path: String, files: any FileSystem) throws -> any BlockDecoder {
        let r = try files.openForReading(path)
        let head = try r.read(at: 0, count: min(r.size, 64))
        let format = AudioMetadataParser.detectFormat(head)
        switch format {
        case .wav, .aiff: return try PCMBlockDecoder(r)
        case .flac: return try FLACBlockDecoder(r)
        case .mp3: return try MP3BlockDecoder(r)
        case .mp4, .alac: return try ALACBlockDecoder(r)
        default:
            r.close()
            throw MusicDecodeError(description: "\(path): not a WAV, AIFF, FLAC, ALAC or MP3 file")
        }
    }

    /// Index of the frame/packet holding `frame`, given each one's first frame (ascending).
    static func find(_ frame: Int, in firsts: [Int]) -> Int {
        var lo = 0, hi = firsts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if firsts[mid] <= frame { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}

/// WAV and AIFF: reads a block of sample bytes from disk and decodes it with
/// Polymer's decoder, behind a copy of the file's own format chunk.
final class PCMBlockDecoder: BlockDecoder {
    private let reader: any FileReader
    private let isWAV: Bool
    private let formType: [UInt8]
    private let formatChunk: [UInt8]
    private let dataStart: Int
    private let frameBytes: Int
    let channels: Int
    let totalFrames: Int

    init(_ r: any FileReader) throws {
        reader = r
        let head = try r.read(at: 0, count: 12)
        guard head.count == 12 else { throw MusicDecodeError(description: "file cut off") }
        isWAV = head[0] == 0x52
        formType = Array(head[8..<12])
        var fmt: [UInt8]?, data: (start: Int, length: Int)?
        var pos = 12
        while pos + 8 <= r.size {
            let h = try r.read(at: pos, count: 8)
            let id = String(decoding: h[0..<4], as: UTF8.self)
            let len = isWAV ? ByteIO.u32le(h, 4) : ByteIO.u32be(h, 4)
            if id == "fmt " || id == "COMM" { fmt = h + (try r.read(at: pos + 8, count: min(len, 256))) }
            if id == "data" { data = (pos + 8, len) }
            if id == "SSND" {
                let off = try r.read(at: pos + 8, count: 4)
                guard off.count == 4 else { break }
                data = (pos + 16 + ByteIO.u32be(off, 0), len - 8 - ByteIO.u32be(off, 0))
            }
            pos += 8 + len + (len & 1)
        }
        guard let fmt, let data, fmt.count >= 24 else { throw MusicDecodeError(description: "no format or sound chunk") }
        formatChunk = fmt
        let bits: Int
        if isWAV {
            channels = Int(fmt[10]) | Int(fmt[11]) << 8
            frameBytes = Int(fmt[20]) | Int(fmt[21]) << 8
            bits = 0
        } else {
            channels = ByteIO.u16be(fmt, 8)
            bits = ByteIO.u16be(fmt, 14)
            frameBytes = channels * ((bits + 7) / 8)
        }
        guard channels > 0, frameBytes > 0, bits >= 0 else { throw MusicDecodeError(description: "bad format chunk") }
        dataStart = data.start
        totalFrames = max(0, min(data.length, r.size - data.start)) / frameBytes
    }

    func block(containing frame: Int) -> (start: Int, samples: [Double]) {
        let start = frame - frame % AudioFileDecoders.blockFrames
        let want = min(AudioFileDecoders.blockFrames, totalFrames - start)
        guard want > 0, let bytes = try? reader.read(at: dataStart + start * frameBytes, count: want * frameBytes) else {
            return (totalFrames, [])
        }
        let n = bytes.count / frameBytes
        let sound = Array(bytes[0..<n * frameBytes])
        var file: [UInt8]
        if isWAV {
            let body = Array("WAVE".utf8) + formatChunk + Array("data".utf8) + ByteIO.le32(UInt32(sound.count)) + sound
            file = Array("RIFF".utf8) + ByteIO.le32(UInt32(body.count)) + body
        } else {
            var comm = formatChunk
            let f = ByteIO.be32(UInt32(n))
            comm.replaceSubrange(10..<14, with: f)                          // numSampleFrames
            let body = formType + comm + Array("SSND".utf8) + ByteIO.be32(UInt32(sound.count + 8)) + [UInt8](repeating: 0, count: 8) + sound
            file = Array("FORM".utf8) + ByteIO.be32(UInt32(body.count)) + body
        }
        let decoded = try? (isWAV ? WAVDecoder.decode(file) : AIFFDecoder.decode(file))
        return (start, decoded?.samples ?? [Double](repeating: 0, count: n * channels))
    }
}

/// A file read through a moving window, so frame headers can be found without holding the file.
final class FileWindow {
    let reader: any FileReader
    let size: Int
    private(set) var base = 0
    private(set) var bytes: [UInt8] = []
    /// Bytes read at once while scanning; `music-decode` makes it small to cross many window edges.
    nonisolated(unsafe) static var span = 1 << 20

    init(_ r: any FileReader) { reader = r; size = r.size }

    /// Makes the window hold `need` bytes from `pos` (fewer at the end of the file); `bytes[pos - base]` is then `pos`.
    @discardableResult
    func hold(_ pos: Int, _ need: Int) -> Bool {
        let n = min(need, size - pos)
        guard n > 0 else { return false }
        if pos >= base && pos + n <= base + bytes.count { return true }
        base = pos
        bytes = (try? reader.read(at: pos, count: max(Self.span, n))) ?? []
        return bytes.count >= n
    }

    /// Bytes `range` of the file, read now (empty when it cannot be read).
    func read(_ range: Range<Int>) -> [UInt8] { (try? reader.read(at: range.lowerBound, count: range.count)) ?? [] }

    /// Lets the window go once the scan is over.
    func drop() { bytes = []; base = 0 }
}

/// FLAC: finds every frame by its sync code, header CRC-8 and running frame or
/// sample number, then decodes runs of whole frames behind the file's STREAMINFO.
final class FLACBlockDecoder: BlockDecoder {
    private let file: FileWindow
    private let header: [UInt8]
    /// Byte offset and first frame of each FLAC frame; one extra entry for the end.
    private var offsets: [Int] = []
    private var firsts: [Int] = []
    let channels: Int
    let totalFrames: Int

    init(_ r: any FileReader) throws {
        let file = FileWindow(r), size = file.size
        self.file = file
        let magic = file.read(0..<4)
        guard size > 42, magic == [0x66, 0x4C, 0x61, 0x43] else { throw MusicDecodeError(description: "not FLAC") }
        // Metadata blocks, header by header: a large picture is stepped over, never read.
        var pos = 4, info: [UInt8]?
        while pos + 4 <= size {
            let h = file.read(pos..<pos + 4)
            guard h.count == 4 else { break }
            let last = h[0] & 0x80 != 0, type = h[0] & 0x7F, len = ByteIO.u24be(h, 1)
            if type == 0, len == 34, pos + 38 <= size { info = file.read(pos + 4..<pos + 38) }
            pos += 4 + len
            if last { break }
        }
        guard var si = info, si.count == 34, pos < size else { throw MusicDecodeError(description: "no STREAMINFO") }
        channels = Int((si[12] >> 1) & 7) + 1
        let minFrame = ByteIO.u24be(si, 4)
        si[13] &= 0xF0; si[14] = 0; si[15] = 0; si[16] = 0; si[17] = 0     // total samples unknown: decode whatever is given
        header = [0x66, 0x4C, 0x61, 0x43, 0x80, 0, 0, 34] + si
        var sample = 0, number = 0
        while pos + 6 <= size {
            // A frame header is at most 16 bytes; the window holds them (or the rest of the file).
            guard file.hold(pos, 32) else { break }
            let w = file.bytes, o = pos - file.base
            if w[o] == 0xFF, let f = Self.frameHeader(w, at: o), f.number == (f.variable ? sample : number) {
                offsets.append(pos); firsts.append(sample)
                sample += f.blockSize; number += 1
                pos += max(f.length + 2, minFrame)
            } else {
                pos += 1
            }
        }
        file.drop()
        guard !offsets.isEmpty else { throw MusicDecodeError(description: "no FLAC frames") }
        offsets.append(size); firsts.append(sample)
        totalFrames = sample
    }

    /// Block size, frame or sample number, blocking strategy and header length of a frame header at `p`.
    static func frameHeader(_ b: [UInt8], at p: Int) -> (blockSize: Int, number: Int, variable: Bool, length: Int)? {
        guard p + 6 <= b.count, b[p] == 0xFF, b[p + 1] & 0xFE == 0xF8 else { return nil }
        let bsCode = Int(b[p + 2] >> 4), srCode = b[p + 2] & 0x0F
        guard bsCode != 0, srCode != 15, b[p + 3] >> 4 < 11, (b[p + 3] >> 1) & 7 != 3, b[p + 3] & 1 == 0 else { return nil }
        var q = p + 4
        let first = b[q]
        var value: Int, extra: Int
        switch first {
        case 0x00...0x7F: value = Int(first); extra = 0
        case 0xC0...0xDF: value = Int(first & 0x1F); extra = 1
        case 0xE0...0xEF: value = Int(first & 0x0F); extra = 2
        case 0xF0...0xF7: value = Int(first & 0x07); extra = 3
        case 0xF8...0xFB: value = Int(first & 0x03); extra = 4
        case 0xFC...0xFD: value = Int(first & 0x01); extra = 5
        case 0xFE: value = 0; extra = 6
        default: return nil
        }
        q += 1
        guard q + extra + 3 < b.count else { return nil }
        for _ in 0..<extra {
            guard b[q] & 0xC0 == 0x80 else { return nil }
            value = value << 6 | Int(b[q] & 0x3F); q += 1
        }
        var size: Int
        switch bsCode {
        case 1: size = 192
        case 2...5: size = 576 << (bsCode - 2)
        case 6: size = Int(b[q]) + 1; q += 1
        case 7: size = ByteIO.u16be(b, q) + 1; q += 2
        default: size = 256 << (bsCode - 8)
        }
        if srCode == 12 { q += 1 } else if srCode == 13 || srCode == 14 { q += 2 }
        guard q < b.count else { return nil }
        var crc: UInt8 = 0
        for i in p..<q {
            crc ^= b[i]
            for _ in 0..<8 { crc = crc & 0x80 != 0 ? (crc << 1) ^ 0x07 : crc << 1 }
        }
        guard crc == b[q] else { return nil }
        return (size, value, b[p + 1] & 1 == 1, q + 1 - p)
    }

    func block(containing frame: Int) -> (start: Int, samples: [Double]) {
        guard frame < totalFrames else { return (totalFrames, []) }
        let i = AudioFileDecoders.find(frame, in: firsts)
        var j = i + 1
        while j < firsts.count - 1, firsts[j] - firsts[i] < AudioFileDecoders.blockFrames { j += 1 }
        let want = (firsts[j] - firsts[i]) * channels
        let decoded = try? FLACDecoder.decode(header + file.read(offsets[i]..<offsets[j]))
        guard let s = decoded?.samples, s.count == want else { return (firsts[i], [Double](repeating: 0, count: want)) }
        return (firsts[i], s)
    }
}

/// MP3: walks the frame headers as Polymer's decoder does, then decodes runs of
/// frames with ten frames of lead-in (bit reservoir and filter state) dropped.
final class MP3BlockDecoder: BlockDecoder {
    private let file: FileWindow
    private var offsets: [Int] = []
    private var firsts: [Int] = []
    let channels: Int
    let totalFrames: Int
    static let leadIn = 10

    init(_ r: any FileReader) throws {
        let file = FileWindow(r)
        self.file = file
        let (start, end) = Self.audioBounds(file)
        // A frame is under 3 kB, so the window always holds one and the next one's header.
        var pos = start
        var firstHeader: MP3FrameHeader?
        while pos + 4 <= end {
            guard file.hold(pos, 4096) else { break }
            let w = file.bytes, o = pos - file.base
            if let h = MP3FrameHeader.parse(from: w, at: o), pos + h.frameSizeBytes <= end {
                let next = pos + h.frameSizeBytes
                if next == end || end - next < 4 || MP3FrameHeader.parse(from: w, at: o + h.frameSizeBytes) != nil { firstHeader = h; break }
            }
            pos += 1
        }
        guard let firstHeader else { file.drop(); throw MusicDecodeError(description: "no MP3 frames") }
        channels = firstHeader.channelCount
        var sample = 0
        while pos + 4 <= end {
            guard file.hold(pos, 4096) else { break }
            guard let h = MP3FrameHeader.parse(from: file.bytes, at: pos - file.base) else { pos += 1; continue }
            guard pos + h.frameSizeBytes <= end else { break }
            offsets.append(pos); firsts.append(sample)
            sample += h.samplesPerFrame
            pos += h.frameSizeBytes
        }
        file.drop()
        offsets.append(pos); firsts.append(sample)
        totalFrames = sample
    }

    /// Where the frames are: past any ID3v2 tags, before an ID3v1 tag (as `MP3Decoder.locateAudioBounds`).
    static func audioBounds(_ file: FileWindow) -> (start: Int, end: Int) {
        var pos = 0, end = file.size
        while pos + 10 <= end {
            let h = file.read(pos..<pos + 10)
            guard h.count == 10, h[0] == 0x49, h[1] == 0x44, h[2] == 0x33,
                  h[6] & 0x80 == 0, h[7] & 0x80 == 0, h[8] & 0x80 == 0, h[9] & 0x80 == 0 else { break }
            let size = Int(h[6]) << 21 | Int(h[7]) << 14 | Int(h[8]) << 7 | Int(h[9])
            let next = pos + 10 + size + (h[5] & 0x10 != 0 ? 10 : 0)
            guard next <= end else { pos = end; break }
            pos = next
        }
        if end - pos >= 128, file.read(end - 128..<end - 125) == [0x54, 0x41, 0x47] { end -= 128 }
        return (pos, end)
    }

    func block(containing frame: Int) -> (start: Int, samples: [Double]) {
        guard frame < totalFrames else { return (totalFrames, []) }
        let i = AudioFileDecoders.find(frame, in: firsts)
        let from = max(0, i - Self.leadIn)
        var j = i + 1
        while j < firsts.count - 1, firsts[j] - firsts[i] < AudioFileDecoders.blockFrames { j += 1 }
        let drop = (firsts[i] - firsts[from]) * channels, want = (firsts[j] - firsts[i]) * channels
        let decoded = try? MP3Decoder.decode(file.read(offsets[from]..<offsets[j]))
        guard let s = decoded?.samples, s.count == drop + want else { return (firsts[i], [Double](repeating: 0, count: want)) }
        return (firsts[i], Array(s[drop...]))
    }
}

/// ALAC in MP4: reads the sample tables (`stsz`, `stco`/`co64`, `stsc`, `stts`)
/// and decodes a few packets at a time with `ALACDecoder.decodePacket`.
final class ALACBlockDecoder: BlockDecoder {
    private let file: FileWindow
    private let config: ALACConfig
    private var offsets: [Int] = []
    private var sizes: [Int] = []
    private var firsts: [Int] = []
    let channels: Int
    let totalFrames: Int

    init(_ r: any FileReader) throws {
        let file = FileWindow(r), fileSize = file.size
        self.file = file
        // Only the movie box is read (the sample tables); the sound stays on disk.
        guard let top = try? ByteIO.boxes(r, in: 0..<fileSize), let box = top.first(where: { $0.type == "moov" }) else {
            throw MusicDecodeError(description: "no moov box")
        }
        let b = file.read(box.start..<box.end)
        guard b.count == box.end - box.start else { throw MusicDecodeError(description: "moov box cut off") }
        func child(_ box: ByteIO.Box, _ type: String) -> ByteIO.Box? {
            ByteIO.boxes(b, in: box.payload..<box.end).first { $0.type == type }
        }
        guard let moov = ByteIO.boxes(b, in: 0..<b.count).first(where: { $0.type == "moov" }) else {
            throw MusicDecodeError(description: "no moov box")
        }
        var found: (ALACConfig, ByteIO.Box)?
        for trak in ByteIO.boxes(b, in: moov.payload..<moov.end) where trak.type == "trak" {
            guard let stbl = child(trak, "mdia").flatMap({ child($0, "minf") }).flatMap({ child($0, "stbl") }),
                  let stsd = child(stbl, "stsd"), stsd.payload + 16 <= stsd.end else { continue }
            let entries = ByteIO.boxes(b, in: stsd.payload + 8..<stsd.end)
            guard let entry = entries.first(where: { $0.type == "alac" }), entry.start + 36 <= entry.end,
                  let cookie = ByteIO.boxes(b, in: entry.start + 36..<entry.end).first(where: { $0.type == "alac" }),
                  let config = try? ALACConfig(magicCookie: Array(b[cookie.start..<cookie.end])) else { continue }
            found = (config, stbl)
            break
        }
        guard let (config, stbl) = found else { throw MusicDecodeError(description: "no ALAC track") }
        self.config = config
        channels = Int(config.numChannels)
        guard let stsz = child(stbl, "stsz"), let stsc = child(stbl, "stsc"),
              let stco = child(stbl, "stco") ?? child(stbl, "co64") else { throw MusicDecodeError(description: "no sample tables") }
        func u32(_ i: Int) -> Int { i + 4 <= b.count ? ByteIO.u32be(b, i) : 0 }
        let uniform = u32(stsz.payload + 4), count = u32(stsz.payload + 8)
        guard count < fileSize else { throw MusicDecodeError(description: "bad stsz") }
        let packetSizes = (0..<count).map { uniform != 0 ? uniform : u32(stsz.payload + 12 + 4 * $0) }
        let wide = stco.type == "co64", chunkCount = min(u32(stco.payload + 4), b.count)
        let chunkOffsets = (0..<chunkCount).map { wide ? ByteIO.u64be(b, stco.payload + 8 + 8 * $0) : u32(stco.payload + 8 + 4 * $0) }
        let stscCount = min(u32(stsc.payload + 4), b.count)
        let runs = (0..<stscCount).map { (first: u32(stsc.payload + 8 + 12 * $0), perChunk: u32(stsc.payload + 12 + 12 * $0)) }
        var k = 0, run = 0
        for (c, start) in chunkOffsets.enumerated() {
            while run + 1 < runs.count, runs[run + 1].first <= c + 1 { run += 1 }
            var o = start
            for _ in 0..<(runs.isEmpty ? 0 : runs[run].perChunk) where k < count {
                if o >= 0, o + packetSizes[k] <= fileSize { offsets.append(o); sizes.append(packetSizes[k]) }
                o += packetSizes[k]; k += 1
            }
        }
        // Frames per packet from stts; the frame length when it is missing.
        var deltas: [Int] = []
        if let stts = child(stbl, "stts") {
            for e in 0..<min(u32(stts.payload + 4), b.count) {
                let n = u32(stts.payload + 8 + 8 * e), d = u32(stts.payload + 12 + 8 * e)
                deltas += repeatElement(d, count: min(n, max(0, offsets.count - deltas.count)))
            }
        }
        var sample = 0
        for p in offsets.indices {
            firsts.append(sample)
            sample += p < deltas.count ? deltas[p] : Int(config.frameLength)
        }
        guard !offsets.isEmpty else { throw MusicDecodeError(description: "no ALAC packets") }
        firsts.append(sample)
        totalFrames = sample
    }

    func block(containing frame: Int) -> (start: Int, samples: [Double]) {
        guard frame < totalFrames else { return (totalFrames, []) }
        let i = AudioFileDecoders.find(frame, in: firsts)
        var j = i + 1
        while j < offsets.count, firsts[j] - firsts[i] < AudioFileDecoders.blockFrames { j += 1 }
        let scale = 1.0 / Double(Int64(1) << (Int(config.bitDepth) - 1))
        var out: [Double] = []
        out.reserveCapacity((firsts[j] - firsts[i]) * channels)
        for p in i..<j {
            let want = (firsts[p + 1] - firsts[p]) * channels
            if let ints = try? ALACDecoder.decodePacket(file.read(offsets[p]..<offsets[p] + sizes[p]), config: config) {
                for k in 0..<want { out.append(k < ints.count ? Double(ints[k]) * scale : 0) }
            } else {
                out += repeatElement(0, count: want)
            }
        }
        return (firsts[i], out)
    }
}
