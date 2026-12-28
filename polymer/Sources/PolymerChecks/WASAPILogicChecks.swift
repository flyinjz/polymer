// Headless check of the shared half of the WASAPI backend (PolymerPlatform/AudioEndpoint):
// a fake device with WASAPI's buffer-size/padding contract is driven through shared and
// exclusive event loops; output must be bit-exact, contract-clean and underrun-accounted.
import PolymerBase
import PolymerPlatform

/// A device that behaves like IAudioClient + IAudioRenderClient: a FIFO of `bufferFrames`,
/// GetBuffer refuses more than the free space, ReleaseBuffer must return what was acquired.
private final class FakeEndpoint: AudioEndpointBuffer {
    let bufferFrames: Int
    let bytesPerFrame: Int
    private let staging: UnsafeMutableRawPointer
    private var queue: [UInt8] = []
    private var acquired = 0
    var played: [UInt8] = []
    var violations: [String] = []
    var starvedPlays = 0
    var lost = false

    init(bufferFrames: Int, bytesPerFrame: Int) {
        self.bufferFrames = bufferFrames
        self.bytesPerFrame = bytesPerFrame
        staging = .allocate(byteCount: bufferFrames * bytesPerFrame, alignment: 16)
    }
    deinit { staging.deallocate() }

    var padding: Int { queue.count / bytesPerFrame }

    func currentPadding() -> Int? { lost ? nil : padding }

    func acquire(frames: Int) -> UnsafeMutableRawPointer? {
        if lost { return nil }
        if acquired != 0 { violations.append("GetBuffer twice without ReleaseBuffer") }
        if frames > bufferFrames - padding {
            violations.append("GetBuffer(\(frames)) with only \(bufferFrames - padding) free: AUDCLNT_E_BUFFER_TOO_LARGE")
            return nil
        }
        staging.initializeMemory(as: UInt8.self, repeating: 0xCD, count: frames * bytesPerFrame)
        acquired = frames
        return staging
    }

    func release(frames: Int) {
        if frames != acquired { violations.append("ReleaseBuffer(\(frames)) after GetBuffer(\(acquired))") }
        queue.append(contentsOf: UnsafeRawBufferPointer(start: staging, count: frames * bytesPerFrame))
        acquired = 0
    }

    /// The device plays `frames` frames (one period of its clock).
    func play(_ frames: Int) {
        let n = min(frames, padding) * bytesPerFrame
        played.append(contentsOf: queue[0..<n])
        queue.removeFirst(n)
        if n < frames * bytesPerFrame { starvedPlays += 1 }
    }
}

/// Deterministic source: frame f, channel c is an integer of `bits` bits over 2^(bits-1).
private final class CountingSource: @unchecked Sendable {
    var frame = 0
    let bits: Int
    init(bits: Int) { self.bits = bits }

    static func value(frame: Int, channel: Int, bits: Int) -> Int64 {
        let range = Int64(1) << bits
        return (Int64(frame) * 7919 + Int64(channel) * 104_729 + 12_345) % range - range / 2
    }

    var render: AudioRenderCallback {
        { [self] samples, frames, channels in
            let scale = Double(Int64(1) << (bits - 1))
            for f in 0..<frames {
                for c in 0..<channels {
                    samples[f * channels + c] = Double(Self.value(frame: frame + f, channel: c, bits: bits)) / scale
                }
            }
            frame += frames
        }
    }
}

/// Reads sample `i` of `bytes` in `encoding` back as the integer the source wrote
/// (float32 is scaled by 2^(sourceBits-1)); nil if it is not that exact value.
private func decode(_ bytes: [UInt8], _ i: Int, _ encoding: AudioSampleEncoding) -> Int64 {
    let o = i * encoding.bytesPerSample
    var u: UInt32 = 0
    for k in 0..<encoding.bytesPerSample { u |= UInt32(bytes[o + k]) << UInt32(8 * k) }
    switch encoding {
    case .float32: return Int64(Float(bitPattern: u) * 8_388_608)
    case .int16: return Int64(Int16(truncatingIfNeeded: u))
    case .int24: return Int64(Int32(bitPattern: u << 8) >> 8)
    case .int32(let bits): return Int64(Int32(bitPattern: u) >> Int32(32 - bits))
    }
}

@MainActor public let wasapiLogicChecks: [Check] = [
    Check("platform.wasapi-logic") { c in
        // 1. WAVEFORMATEXTENSIBLE bytes: layout and round trip for every encoding.
        let f48 = WaveFormat(sampleRate: 48_000, channelCount: 2, encoding: .float32)
        let b = f48.extensibleBytes
        c.expectEqual(b.count, 40, "WAVEFORMATEXTENSIBLE is 40 bytes")
        c.expectEqual(Array(b[0..<18]), [0xFE, 0xFF, 2, 0, 0x80, 0xBB, 0, 0, 0x00, 0xDC, 0x05, 0, 8, 0, 32, 0, 22, 0],
                      "WAVEFORMATEX header (tag, channels, rate, bytes/s, align, bits, cbSize)")
        c.expectEqual(Array(b[18..<40]), [32, 0, 3, 0, 0, 0, 3, 0, 0, 0, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71],
                      "extension (valid bits, channel mask, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT)")
        for enc in AudioSampleEncoding.exclusivePreference {
            for ch in [1, 2, 6, 8] {
                let w = WaveFormat(sampleRate: 96_000, channelCount: ch, encoding: enc)
                let back = w.extensibleBytes.withUnsafeBytes { WaveFormat.parse($0) }
                c.expectEqual(back, WaveFormat?(w), "\(enc) \(ch) ch round trip")
            }
        }
        // Plain WAVEFORMATEX: 16-bit PCM and 32-bit float mix formats.
        let pcm16: [UInt8] = [1, 0, 2, 0, 0x44, 0xAC, 0, 0, 0x10, 0xB1, 2, 0, 4, 0, 16, 0, 0, 0]
        c.expectEqual(pcm16.withUnsafeBytes { WaveFormat.parse($0) },
                      WaveFormat?(WaveFormat(sampleRate: 44_100, channelCount: 2, encoding: .int16)), "WAVE_FORMAT_PCM 16-bit")
        let float1: [UInt8] = [3, 0, 1, 0, 0x80, 0xBB, 0, 0, 0, 0xEE, 2, 0, 4, 0, 32, 0, 0, 0]
        c.expectEqual(float1.withUnsafeBytes { WaveFormat.parse($0) }?.encoding, .float32, "WAVE_FORMAT_IEEE_FLOAT")
        var mp3 = pcm16; mp3[0] = 0x55
        c.expect(mp3.withUnsafeBytes { WaveFormat.parse($0) } == nil, "compressed formats are refused")
        c.expectEqual(WaveFormat.defaultChannelMask(6), 0x3F, "5.1 mask")

        // 2. Period math (REFERENCE_TIME, 100 ns).
        c.expectEqual(AudioEndpointTiming.duration(frames: 480, sampleRate: 48_000), 100_000, "10 ms at 48 kHz")
        c.expectEqual(AudioEndpointTiming.duration(frames: 441, sampleRate: 44_100), 100_000, "10 ms at 44.1 kHz")
        c.expectEqual(AudioEndpointTiming.duration(frames: 1, sampleRate: 44_100), 227, "one frame rounds to nearest")
        for rate in [44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000] {
            for frames in [32, 64, 441, 448, 480, 512, 1056, 4096] {
                let d = AudioEndpointTiming.duration(frames: frames, sampleRate: rate)
                c.expectEqual(AudioEndpointTiming.frames(duration: d, sampleRate: rate), frames,
                              "aligned period \(frames) frames at \(rate) Hz survives the 100 ns round trip")
            }
        }
        c.expectEqual(AudioEndpointTiming.waitTimeoutMilliseconds(bufferFrames: 480, sampleRate: 48_000), 100, "short buffers wait 100 ms")
        c.expectEqual(AudioEndpointTiming.waitTimeoutMilliseconds(bufferFrames: 48_000, sampleRate: 48_000), 4000, "four buffers")

        // 3. Clamping and rounding.
        let edge: [Float] = [1.0, -1.0, 1.5, -1.5, .nan, 0.5, -0.5, 0]
        var out16 = [UInt8](repeating: 0, count: edge.count * 2)
        edge.withUnsafeBufferPointer { s in out16.withUnsafeMutableBytes { AudioSampleEncoding.int16.encode(s.baseAddress!, count: edge.count, into: $0.baseAddress!) } }
        c.expectEqual((0..<edge.count).map { decode(out16, $0, .int16) }, [32767, -32768, 32767, -32768, -32768, 16384, -16384, 0], "int16 clamps")
        var out24 = [UInt8](repeating: 0, count: edge.count * 3)
        edge.withUnsafeBufferPointer { s in out24.withUnsafeMutableBytes { AudioSampleEncoding.int24.encode(s.baseAddress!, count: edge.count, into: $0.baseAddress!) } }
        c.expectEqual((0..<edge.count).map { decode(out24, $0, .int24) }, [8_388_607, -8_388_608, 8_388_607, -8_388_608, -8_388_608, 4_194_304, -4_194_304, 0], "int24 clamps")

        // 4. Shared mode, float32: device buffer 1056 frames (WASAPI's 22 ms at 48 kHz),
        // device clock 480-frame periods with jitter, stream maxFrames 300 (chunked renders).
        do {
            let src = CountingSource(bits: 24)
            let fmt = WaveFormat(sampleRate: 48_000, channelCount: 2, encoding: .float32)
            let r = AudioEndpointRenderer(format: fmt, exclusive: false, maxFrames: 300, render: src.render)
            let dev = FakeEndpoint(bufferFrames: 1056, bytesPerFrame: fmt.blockAlign)
            c.expectEqual(r.service(dev, priming: true), .wrote(frames: 1056), "priming fills the whole buffer")
            let periods = [480, 470, 490, 480, 0, 960, 480, 480, 13, 480]
            for p in periods {
                dev.play(p)
                let s = r.service(dev)
                c.expectEqual(s, p == 0 ? .full : .wrote(frames: p), "event after the device played \(p) frames")
            }
            c.expectEqual(dev.violations, [], "WASAPI buffer contract kept")
            c.expectEqual(r.underrunCount, 0, "no underruns while the device never ran dry")
            c.expectEqual(dev.starvedPlays, 0, "device never starved")
            c.expectEqual(r.framesWritten, 1056 + periods.reduce(0, +), "frames written")
            let n = dev.played.count / 4
            var mismatches = 0
            for i in 0..<n where decode(dev.played, i, .float32) != CountingSource.value(frame: i / 2, channel: i % 2, bits: 24) {
                mismatches += 1
            }
            c.expectEqual(mismatches, 0, "float32 device samples are the source, in order, with no gap (\(n) samples)")

            // Starvation: the device plays more than was queued, the next event sees an empty buffer.
            dev.play(1056)
            dev.play(480)
            c.expectEqual(dev.starvedPlays, 1, "fake device ran dry")
            c.expectEqual(r.service(dev), .wrote(frames: 1056), "refill after starvation")
            c.expectEqual(r.underrunCount, 1, "the empty buffer is counted as one underrun")
            r.recordStall()
            c.expectEqual(r.underrunCount, 2, "a timed-out wait is counted")

            dev.lost = true
            c.expectEqual(r.service(dev), .deviceLost, "an invalidated device is reported")
        }

        // 5. Exclusive mode: every event refills the whole (one-period) buffer; integer encodings
        // are bit-perfect for sources that fit them; 6 channels, 441-frame buffer, maxFrames 128.
        for (enc, bits) in [(AudioSampleEncoding.int24, 24), (.int32(validBits: 24), 24), (.int32(validBits: 32), 24),
                            (.int16, 16), (.float32, 24)] {
            let src = CountingSource(bits: bits)
            let fmt = WaveFormat(sampleRate: 44_100, channelCount: 6, encoding: enc)
            let r = AudioEndpointRenderer(format: fmt, exclusive: true, maxFrames: 128, render: src.render)
            let dev = FakeEndpoint(bufferFrames: 441, bytesPerFrame: fmt.blockAlign)
            _ = r.service(dev, priming: true)
            for _ in 0..<7 {
                dev.play(441)
                _ = r.service(dev)
            }
            dev.play(441)
            c.expectEqual(dev.violations, [], "\(enc): buffer contract kept")
            c.expectEqual(dev.starvedPlays, 0, "\(enc): device never starved")
            let n = dev.played.count / enc.bytesPerSample
            c.expectEqual(n, 8 * 441 * 6, "\(enc): samples played")
            var mismatches = 0
            for i in 0..<n {
                var got = decode(dev.played, i, enc)
                if enc == .int32(validBits: 32) { got >>= 8 }  // 24-bit source left-aligned in 32 bits
                if enc.isFloat, bits != 24 { got >>= Int64(24 - bits) }
                if got != CountingSource.value(frame: i / 6, channel: i % 6, bits: bits) { mismatches += 1 }
            }
            c.expectEqual(mismatches, 0, "\(enc): bit-perfect \(bits)-bit output")
        }
        c.expectEqual(AudioSampleEncoding.exclusivePreference.first, .int32(validBits: 32), "the device's own integer formats are tried first")

        c.note("shared float32 and exclusive int16/int24/int32/float32 paths bit-exact against a fake WASAPI device")
    },
]
