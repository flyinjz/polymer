// Hostile-input checks: the file decoders must reject or tolerate damaged
// input without trapping. Mutations come from a fixed seed, so every run and
// every OS sees the same inputs.
import PolymerBase
import PolymerText
import PolymerRender
import PolymerAudio
import PolymerPlatform

/// xorshift64*: small, fast, deterministic.
struct FuzzRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state >> 12; state ^= state << 25; state ^= state >> 27
        return state &* 0x2545_F491_4F6C_DD1D
    }
    mutating func below(_ n: Int) -> Int { n <= 1 ? 0 : Int(next() % UInt64(n)) }
}

/// Damaged copies of `seed`: truncations, flipped bytes, and the integer
/// fields most likely to be sizes or counts set to extremes.
func fuzzVariants(of seed: [UInt8], count: Int, rng: inout FuzzRandom) -> [[UInt8]] {
    guard !seed.isEmpty else { return [] }
    var out: [[UInt8]] = []
    out.reserveCapacity(count + 8)
    for cut in [0, 1, 4, 8, 12, seed.count / 2, seed.count - 1] where cut >= 0 && cut < seed.count {
        out.append(Array(seed[0..<cut]))
    }
    let extremes: [UInt8] = [0x00, 0xFF, 0x7F, 0x80]
    for _ in 0..<count {
        var d = seed
        switch rng.below(4) {
        case 0:
            for _ in 0..<(1 + rng.below(4)) { d[rng.below(d.count)] = UInt8(truncatingIfNeeded: rng.next()) }
        case 1:
            let at = rng.below(d.count)
            let v = extremes[rng.below(extremes.count)]
            for k in at..<min(d.count, at + 4) { d[k] = v }
        case 2:
            d.removeSubrange(rng.below(d.count)..<d.count)
        default:
            let at = rng.below(d.count)
            d.insert(contentsOf: [UInt8](repeating: UInt8(truncatingIfNeeded: rng.next()), count: 1 + rng.below(16)), at: at)
        }
        out.append(d)
    }
    return out
}

@MainActor public let fuzzChecks: [Check] = [
    Check("fuzz.png") { c in
        var rng = FuzzRandom(seed: 0x5047_4E31)
        var bitmap = Bitmap(width: 7, height: 5)
        for i in 0..<bitmap.pixels.count { bitmap.pixels[i] = UInt8(truncatingIfNeeded: i &* 37) }
        let seeds = [PNG.encode(bitmap), PNG.encode(Bitmap(width: 3, height: 3, fill: (90, 90, 90, 255)))]
        var decoded = 0, rejected = 0
        for seed in seeds {
            for input in fuzzVariants(of: seed, count: 400, rng: &rng) {
                do {
                    let b = try PNG.decode(input)
                    c.expect(b.pixels.count == b.width * b.height * 4, "decoded bitmap has a consistent size")
                    decoded += 1
                } catch { rejected += 1 }
            }
        }
        c.expect(rejected > 0, "damaged PNGs are rejected")
        // A header asking for 2^31 x 2^31 must be refused before any allocation.
        var huge = seeds[0]
        for k in 16..<24 { huge[k] = k % 4 == 0 ? 0x7F : 0xFF }
        do { _ = try PNG.decode(huge); c.fail("an absurd image size was accepted") } catch {}
        _ = decoded
    },

    Check("fuzz.jpeg-gif") { c in
        // Seeds are the image fixtures: baseline, progressive, restart markers, animated GIF.
        var rng = FuzzRandom(seed: 0x4A50_4547)
        var rejected = 0
        for name in ["baseline-420.jpg", "progressive-420.jpg", "restart-420.jpg", "progressive-444-restart.jpg", "anim.gif"] {
            let seed = try Platform.files.read(Path.join(c.root, "Tests/Fixtures/Images", name))
            for input in fuzzVariants(of: seed, count: 250, rng: &rng) {
                do {
                    let b = try RenderImage.decodeImage(input)
                    c.expect(b.pixels.count == b.width * b.height * 4, "\(name): decoded bitmap has a consistent size")
                } catch { rejected += 1 }
            }
        }
        c.expect(rejected > 0, "damaged JPEG and GIF files are rejected")
    },

    Check("fuzz.zlib") { c in
        var rng = FuzzRandom(seed: 0x5A4C_4942)
        var text: [UInt8] = []
        for i in 0..<2000 { text.append(UInt8(97 + (i * 7 + i / 13) % 26)) }
        let seed = Zlib.compress(text)
        for input in fuzzVariants(of: seed, count: 600, rng: &rng) {
            _ = try? Zlib.decompress(input, limit: 4096)
        }
        // The limit stops expansion past what the caller expects.
        let zeros = Zlib.compress([UInt8](repeating: 0, count: 100_000))
        do { _ = try Zlib.decompress(zeros, limit: 1000); c.fail("output past the limit was accepted") } catch {}
        c.expectEqual((try? Zlib.decompress(seed, limit: text.count)) ?? [], text, "a stream exactly at the limit decodes")
    },

    Check("fuzz.color-emoji") { c in
        var rng = FuzzRandom(seed: 0x434F_4C52)
        let palettes: [[Color]] = [[Color(hex: 0xE63946), Color(hex: 0x219EBC)], [Color(hex: 0xFFB703), Color(hex: 0x2A9D8F)]]
        let tables = ColorGlyphTable.buildSyntheticTables(palettes: palettes, glyphs: [
            (10, [ColorGlyphLayer(glyphID: 11, paletteEntryIndex: 0), ColorGlyphLayer(glyphID: 12, paletteEntryIndex: 1)]),
            (20, [ColorGlyphLayer(glyphID: 21, paletteEntryIndex: CPALTable.foregroundEntryIndex)]),
        ])
        func exercise(_ colr: [UInt8], _ cpal: [UInt8]) {
            guard let t = ColorGlyphTable(colrData: colr, cpalData: cpal) else { return }
            for g: UInt16 in [0, 10, 11, 20, 21, 0xFFFF] {
                for p in [-1, 0, 1, 7] { _ = t.resolvedLayers(for: g, palette: p) }
            }
            for p in [-1, 0, 1, 200] { for e in [-1, 0, 1, 70_000] { _ = t.cpal.color(paletteIndex: p, entryIndex: e) } }
        }
        for colr in fuzzVariants(of: tables.colr, count: 400, rng: &rng) { exercise(colr, tables.cpal) }
        for cpal in fuzzVariants(of: tables.cpal, count: 400, rng: &rng) { exercise(tables.colr, cpal) }
        c.expect(ColorGlyphTable(colrData: tables.colr, cpalData: tables.cpal) != nil, "undamaged tables still parse")
    },

    Check("fuzz.audio-metadata") { c in
        var rng = FuzzRandom(seed: 0x4D45_5441)
        let art = PNG.encode(Bitmap(width: 2, height: 2, fill: (200, 10, 10, 255)))
        let seeds: [[UInt8]] = [
            AudioMetadataParser.makeFLACMetadata(comments: [("TITLE", "Song"), ("ARTIST", "Band")], artwork: art),
            AudioMetadataParser.makeID3v23(frames: [
                (id: "TIT2", body: AudioMetadataParser.makeID3TextBody("Song")),
                (id: "TXXX", body: AudioMetadataParser.makeID3TXXXBody(description: "k", value: "v")),
            ], trailingAudio: [0xFF, 0xFB, 0x90, 0x00]),
            AudioMetadataParser.makeID3v24(frames: [(id: "TPE1", body: AudioMetadataParser.makeID3TextBody("Band", encoding: 1))]),
            AudioMetadataParser.makeM4AMetadata(title: "Song", artist: "Band", trackNumber: 3, trackTotal: 9, artwork: art),
            AudioMetadataParser.makeWAVMetadata(frameCount: 64, info: [("INAM", "Song")]),
            AudioMetadataParser.makeAIFFMetadata(frameCount: 64, name: "Song", author: "Band"),
        ]
        for seed in seeds {
            let clean = AudioMetadataParser.parse(seed)
            c.expect(clean.format != .unknown, "undamaged \(clean.format) seed is recognised")
            for input in fuzzVariants(of: seed, count: 300, rng: &rng) {
                _ = AudioMetadataParser.parse(input).toJSON()
            }
        }
    },
]

@MainActor public let audioDecoderFuzzChecks: [Check] = [
    Check("fuzz.audio-decoders") { c in
        var rng = FuzzRandom(seed: 0x5043_4D31)
        let samples = (0..<256).map { Double(($0 * 37) % 200 - 100) / 128 }
        let ints = samples.map { Int32($0 * 30_000) }
        let wav = WAVEncoder.encodePCM16(samples: samples, sampleRate: 44_100, channels: 2)
        let aiff = AIFFEncoder.encodePCM16(samples: samples, sampleRate: 44_100, channels: 2)
        let flac = try FLACEncoder.encode(
            intSamples: ints, sampleRate: 44_100, channels: 2, bitDepth: 16,
            options: FLACEncoder.Options(blockSize: 64, subframeMode: .auto, allowMidSide: true))
        var decoded = 0
        for input in fuzzVariants(of: wav, count: 300, rng: &rng) { if (try? WAVDecoder.decode(input)) != nil { decoded += 1 } }
        for input in fuzzVariants(of: aiff, count: 300, rng: &rng) { if (try? AIFFDecoder.decode(input)) != nil { decoded += 1 } }
        for input in fuzzVariants(of: flac, count: 300, rng: &rng) { if (try? FLACDecoder.decode(input)) != nil { decoded += 1 } }
        c.expect((try? FLACDecoder.decode(flac))?.rawIntSamples == ints, "undamaged FLAC still decodes bit-exact")
        _ = decoded
    },
]
