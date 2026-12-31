// Bit-perfect output: a neutral graph leaves samples alone, the engine plays each track at its
// own rate (stopping for the app to reopen the device when the rate changes), and device
// encodings keep every bit of the source.
import PolymerBase
import PolymerAudio
import PolymerPlatform

@MainActor public let bitPerfectChecks: [Check] = [
    Check("audio.bit-perfect") { c in
        // Integer samples of `bits` bits as the decoders give them (n / 2^(bits-1)), deterministic.
        func source(frames: Int, bits: Int, seed: UInt64) -> [Double] {
            var x = seed, out = [Double](repeating: 0, count: frames * 2)
            let half = Int64(1) << (bits - 1)
            for i in out.indices {
                x = x &* 6364136223846793005 &+ 1442695040888963407
                let v = Int64(bitPattern: x >> 11) % half
                let n: Int64 = i % 97 != 0 ? v : (i % 2 == 0 ? half - 1 : -half)
                out[i] = Double(n) / Double(half)
            }
            return out
        }

        let freqs: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
        func bands(boostAt1k: Double) -> [BiquadType] {
            freqs.map { f -> BiquadType in .peaking(frequency: f, q: 1.41, gainDB: f == 1000 ? boostAt1k : 0) }
        }
        func int32(_ raw: [UInt8], _ i: Int) -> Int32 {
            let b0 = UInt32(raw[i * 4]), b1 = UInt32(raw[i * 4 + 1]) << 8
            let b2 = UInt32(raw[i * 4 + 2]) << 16, b3 = UInt32(raw[i * 4 + 3]) << 24
            return Int32(bitPattern: b0 | b1 | b2 | b3)
        }

        // 1. A graph of a flat equalizer, crossfeed off and unity gains is left out: bit for bit.
        let eq = ParametricEQ(bands: bands(boostAt1k: 0), sampleRate: 44_100, channelCount: 2)
        let preamp = GainNode(name: "Preamp"), blend = HeadphoneCrossfeed(preset: .off, sampleRate: 44_100)
        let graph = AudioGraph()
        graph.addNode(preamp); graph.addNode(eq); graph.addNode(blend)
        graph.prepare(maxFrames: 512, channelCount: 2, sampleRate: 44_100)
        c.expect(graph.isTransparent, "flat equalizer, crossfeed off and unity gains make a transparent graph")
        let input = AudioBufferStorage(frameCapacity: 512, channelCount: 2), output = AudioBufferStorage(frameCapacity: 512, channelCount: 2)
        let block = source(frames: 512, bits: 24, seed: 7)
        input.copyFrom(block)
        graph.render(source: input.view, destination: output.view, frameCount: 512)
        c.expectEqual(output.toArray(), block, "a transparent graph hands 24-bit samples on bit for bit")
        eq.setBandsLive(bands(boostAt1k: 3))
        c.expect(!graph.isTransparent, "a band at +3 dB is not transparent")
        graph.render(source: input.view, destination: output.view, frameCount: 512)
        c.expect(output.toArray() != block, "and changes the samples")
        eq.setBandsLive(bands(boostAt1k: 0))
        graph.render(source: input.view, destination: output.view, frameCount: 512)
        c.expectEqual(output.toArray(), block, "back to flat: bit for bit again")
        graph.masterGain = 0.81
        c.expect(!graph.isTransparent, "a volume below 100% is not transparent")
        graph.masterGain = 1

        // 2. Each track at its own rate: same-rate tracks join gaplessly, a new rate waits for the app.
        let a = source(frames: 3000, bits: 24, seed: 1), b = source(frames: 2000, bits: 16, seed: 2), d = source(frames: 2500, bits: 24, seed: 3)
        let f44 = AudioFormat(sampleRate: 44_100, channelCount: 2, bitDepth: 24)
        let f96 = AudioFormat(sampleRate: 96_000, channelCount: 2, bitDepth: 24)
        let engine = GaplessPlaybackEngine(outputFormat: f44, readAheadFrames: 4096, maxCallbackFrames: 256)
        engine.enableReplayGain = false
        engine.trackRates = { $0 }
        engine.audioGraph.addNode(GainNode(name: "Preamp"))
        engine.setQueue([AudioTrackSource(id: "a", format: f44, samples: a),
                         AudioTrackSource(id: "b", format: AudioFormat(sampleRate: 44_100, channelCount: 2, bitDepth: 16), samples: b),
                         AudioTrackSource(id: "d", format: f96, samples: d)])
        engine.play()
        let out = AudioBufferStorage(frameCapacity: 256, channelCount: 2)
        var heard: [Double] = []
        for _ in 0..<40 {
            engine.pumpReadAhead()
            engine.renderOutput(into: out.view, frameCount: 256)
            heard += out.toArray()
            if engine.outputRateNeeded != nil { break }
        }
        c.expectEqual(engine.outputRateNeeded, 96_000, "after the 44.1 kHz tracks the engine asks for 96 kHz")
        c.expectEqual(Array(heard.prefix(a.count + b.count)), a + b, "the 44.1 kHz tracks play bit for bit, with no gap between them")
        let after: ArraySlice<Double> = heard.dropFirst(a.count + b.count)
        c.expect(after.allSatisfy { $0 == 0 }, "then silence, nothing resampled")
        c.expectEqual(engine.snapshot().underrunCount, 0, "waiting for the device is not an underrun")
        c.expectEqual(engine.signal()?.isUntouched, true, "the 16-bit track was untouched")
        engine.setOutputRate(96_000)
        c.expect(engine.outputRateNeeded == nil && engine.outputFormat.sampleRate == 96_000, "the engine runs at 96 kHz")
        heard = []
        for _ in 0..<12 {
            engine.pumpReadAhead()
            engine.renderOutput(into: out.view, frameCount: 256)
            heard += out.toArray()
        }
        c.expectEqual(Array(heard.prefix(d.count)), d, "the 96 kHz track plays bit for bit from its first frame")
        let s = engine.snapshot()
        c.expect(s.trackIndex == 2 && s.trackChangeCount == 2, "the position moved to the third track (\(s.trackIndex), \(s.trackChangeCount) changes)")
        c.expectEqual(engine.signal()?.resampled, false, "not resampled")

        // A fixed output rate still resamples, and says so.
        let fixed = GaplessPlaybackEngine(outputFormat: AudioFormat(sampleRate: 48_000, channelCount: 2))
        fixed.setQueue([AudioTrackSource(id: "a", format: f44, samples: a)])
        c.expectEqual(fixed.signal()?.resampled, true, "a fixed 48 kHz output resamples 44.1 kHz")
        fixed.enableReplayGain = true
        var levelled = AudioTrackSource(id: "a", format: f44, samples: a, replayGainDB: -3)
        levelled.peak = 0.9
        fixed.setQueue([levelled])
        c.expectEqual(fixed.signal()?.gainApplied, true, "ReplayGain counts as a change")

        // 3. Device encodings keep every bit: 32-bit integers go straight from 64 bits.
        let lsb32 = 1.0 / 2_147_483_648
        let full: [Double] = [-1, Double(Int32.max) * lsb32, lsb32, -3 * lsb32, 0]
        var raw = [UInt8](repeating: 0, count: full.count * 4)
        full.withUnsafeBufferPointer { s in raw.withUnsafeMutableBytes { AudioSampleEncoding.int32(validBits: 32).encode(s.baseAddress!, count: full.count, into: $0.baseAddress!) } }
        let back: [Int32] = (0..<full.count).map { int32(raw, $0) }
        c.expectEqual(back, [Int32.min, Int32.max, 1, -3, 0], "32-bit samples reach an int32 device exactly")
        c.expectEqual(AudioSampleEncoding.exclusivePreference(sourceBits: 16).first, .int32(validBits: 32), "integer formats are tried first")
        c.expectEqual(AudioSampleEncoding.exclusivePreference(sourceBits: 32).prefix(1), [.int32(validBits: 32)], "a 32-bit source wants 32 valid bits")
        c.expect(AudioSampleEncoding.exclusivePreference(sourceBits: 32).firstIndex(of: .float32)! > 1, "and float32 only after every format that holds it")
        c.expect(AudioSampleEncoding.float32.holds(bits: 24) && !AudioSampleEncoding.float32.holds(bits: 32), "float32 holds 24 bits, not 32")
        let path = AudioOutputPath(deviceRate: 96_000, encoding: .int24, exclusive: true)
        c.expect(path.isBitPerfect(rate: 96_000, bits: 24), "exclusive, 96 kHz, 24-bit integer: bit-perfect for 24/96")
        c.expect(!path.isBitPerfect(rate: 44_100, bits: 16), "not for a 44.1 kHz source")
        c.expect(!AudioOutputPath(deviceRate: 96_000).isBitPerfect(rate: 96_000, bits: 24), "never through a shared mixer")
        let lone = AudioOutputPath(deviceRate: 96_000, encoding: .int32(validBits: 24), isAlone: true)
        c.expect(lone.isBitPerfect(rate: 96_000, bits: 24), "but alone on a device the OS hands samples on to unchanged")
        c.expect(!lone.isBitPerfect(rate: 48_000, bits: 24) && !lone.isBitPerfect(rate: 96_000, bits: 32), "at its rate and within its bits only")
    },
]
