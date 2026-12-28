// Headless deterministic checks for ALAC, MP3, and real-time gapless playback.
import PolymerBase
import Synchronization
import PolymerAudio
import PolymerPlatform

@MainActor public let audioEngineChecks: [Check] = [
    Check("audio.alac") { c in
        let sr = 48_000.0
        let frames = 2048

        // Generate deterministic multi-tone stereo & mono 16-bit and 24-bit integer signals,
        // including an embedded silent zero-run to exercise ALAC's adaptive zero-run coding.
        var stereo16Ints = [Int32](repeating: 0, count: frames * 2)
        var stereo24Ints = [Int32](repeating: 0, count: frames * 2)
        var mono24Ints = [Int32](repeating: 0, count: frames)

        for i in 0..<frames {
            let inSilence = (i >= 700 && i < 820)
            let t = Double(i) / sr
            let l = inSilence ? 0.0 : (0.62 * Math.sin(2.0 * Double.pi * 440.0 * t) + 0.21 * Math.cos(2.0 * Double.pi * 1320.0 * t))
            let r = inSilence ? 0.0 : (0.58 * Math.sin(2.0 * Double.pi * 440.0 * t + 0.25) - 0.17 * Math.sin(2.0 * Double.pi * 880.0 * t))
            stereo16Ints[i * 2] = Int32((l * 32767.0).rounded())
            stereo16Ints[i * 2 + 1] = Int32((r * 32767.0).rounded())
            stereo24Ints[i * 2] = Int32((l * 8_388_607.0).rounded())
            stereo24Ints[i * 2 + 1] = Int32((r * 8_388_607.0).rounded())
            mono24Ints[i] = Int32((l * 8_388_607.0).rounded())
        }

        let stereo16Doubles = stereo16Ints.map { Double($0) / 32768.0 }
        let stereo24Doubles = stereo24Ints.map { Double($0) / 8_388_608.0 }
        let mono24Doubles = mono24Ints.map { Double($0) / 8_388_608.0 }

        // 1. ALACConfig magic cookie round-trip.
        let cfg = ALACConfig(frameLength: 4096, bitDepth: 24, numChannels: 2, sampleRate: 96_000)
        let parsedCfg = try ALACConfig(magicCookie: cfg.toBytes())
        c.expectEqual(parsedCfg, cfg, "ALACConfig 24-byte magic cookie round-trip")

        // 2. 16-bit stereo compressed M4A (adaptive Rice + dynamic FIR LPC + stereo decorrelation).
        let m4aStereo16Comp = try ALACEncoder.encodeM4A(
            samples: stereo16Doubles,
            sampleRate: sr,
            channelCount: 2,
            bitDepth: 16,
            compressed: true
        )
        let decStereo16 = try ALACDecoder.decodeM4A(m4aStereo16Comp)
        c.expectEqual(decStereo16.format, AudioFormat(sampleRate: sr, channelCount: 2, bitDepth: 16), "ALAC 16-bit stereo format")
        c.expectEqual(decStereo16.frames, frames, "ALAC 16-bit stereo frame count")
        c.expectEqual(decStereo16.rawIntSamples, stereo16Ints, "ALAC 16-bit stereo compressed exact integer match")
        let null16 = AudioMetrics.nullDifferenceDB(a: decStereo16.samples, b: stereo16Doubles)
        c.expect(null16 < -140.0, "ALAC 16-bit stereo compressed null (\(null16) dB) < -140 dB")
        c.expect(m4aStereo16Comp.count < frames * 2 * 2, "ALAC 16-bit stereo compresses smaller than raw PCM")

        // 3. 24-bit mono verbatim M4A.
        let m4aMono24Verb = try ALACEncoder.encodeM4A(
            samples: mono24Doubles,
            sampleRate: 96_000.0,
            channelCount: 1,
            bitDepth: 24,
            compressed: false
        )
        let decMono24Verb = try ALACDecoder.decodeM4A(m4aMono24Verb)
        c.expectEqual(decMono24Verb.format, AudioFormat(sampleRate: 96_000.0, channelCount: 1, bitDepth: 24), "ALAC 24-bit mono verbatim format")
        c.expectEqual(decMono24Verb.rawIntSamples, mono24Ints, "ALAC 24-bit mono verbatim exact integer match")
        let nullMonoVerb = AudioMetrics.nullDifferenceDB(a: decMono24Verb.samples, b: mono24Doubles)
        c.expect(nullMonoVerb < -140.0, "ALAC 24-bit mono verbatim null (\(nullMonoVerb) dB) < -140 dB")

        // 4. 24-bit mono compressed M4A (extraBits LSB shifting + dynamic LPC + Rice).
        let m4aMono24Comp = try ALACEncoder.encodeM4A(
            samples: mono24Doubles,
            sampleRate: 96_000.0,
            channelCount: 1,
            bitDepth: 24,
            compressed: true
        )
        let decMono24Comp = try ALACDecoder.decodeM4A(m4aMono24Comp)
        c.expectEqual(decMono24Comp.rawIntSamples, mono24Ints, "ALAC 24-bit mono compressed exact integer match")
        let nullMonoComp = AudioMetrics.nullDifferenceDB(a: decMono24Comp.samples, b: mono24Doubles)
        c.expect(nullMonoComp < -140.0, "ALAC 24-bit mono compressed null (\(nullMonoComp) dB) < -140 dB")

        // 5. 24-bit stereo verbatim + compressed M4A (exercises stereo decorrelation + extraBits).
        let m4aStereo24Verb = try ALACEncoder.encodeM4A(
            samples: stereo24Doubles,
            sampleRate: 44_100.0,
            channelCount: 2,
            bitDepth: 24,
            compressed: false
        )
        let decStereo24Verb = try ALACDecoder.decodeM4A(m4aStereo24Verb)
        c.expectEqual(decStereo24Verb.rawIntSamples, stereo24Ints, "ALAC 24-bit stereo verbatim exact integer match")

        let m4aStereo24Comp = try ALACEncoder.encodeM4A(
            samples: stereo24Doubles,
            sampleRate: 44_100.0,
            channelCount: 2,
            bitDepth: 24,
            compressed: true
        )
        let decStereo24Comp = try ALACDecoder.decodeM4A(m4aStereo24Comp)
        c.expectEqual(decStereo24Comp.format, AudioFormat(sampleRate: 44_100.0, channelCount: 2, bitDepth: 24), "ALAC 24-bit stereo compressed format")
        c.expectEqual(decStereo24Comp.rawIntSamples, stereo24Ints, "ALAC 24-bit stereo compressed exact integer match")
        let nullStereo24 = AudioMetrics.nullDifferenceDB(a: decStereo24Comp.samples, b: stereo24Doubles)
        c.expect(nullStereo24 < -140.0, "ALAC 24-bit stereo compressed null (\(nullStereo24) dB) < -140 dB")
        c.expect(m4aStereo24Comp.count < m4aStereo24Verb.count, "ALAC 24-bit stereo compressed is smaller than verbatim")

        // 6. Auto-detection via AudioTrackSource.decode.
        let track = try AudioTrackSource.decode(fromBytes: m4aStereo16Comp, id: "alac-auto")
        c.expectEqual(track.totalFrames, frames, "AudioTrackSource auto-detects ALAC M4A")
        c.expect(AudioMetrics.nullDifferenceDB(a: track.samples, b: stereo16Doubles) < -140.0, "AudioTrackSource ALAC null < -140 dB")

        c.note("ALAC16-comp=\(m4aStereo16Comp.count)B (raw=\(frames * 4)B), ALAC24-comp=\(m4aStereo24Comp.count)B (verb=\(m4aStereo24Verb.count)B)")
    },

    Check("audio.mp3") { c in
        // 1. Build a valid MPEG-1 Layer III stereo stream with ID3v2, ID3v1, and bit reservoir lookback.
        let sr = 44_100
        let targetHz = 1000.0
        let frameCount = 10
        let (_, _, expectedHz) = MP3TestFrameBuilder.nearestMDCTBin(frequencyHz: targetHz, sampleRate: sr)

        let mp3Bytes = MP3TestFrameBuilder.buildStream(MP3TestFrameBuilder.Spec(
            sampleRate: sr,
            bitrateKbps: 128,
            channelMode: .stereo,
            msStereo: false,
            frequencyHz: targetHz,
            frameCount: frameCount,
            includeID3v2: true,
            includeID3v1: true,
            useBitReservoir: true
        ))

        // Verify ID3v2 skip and MPEG-1 Layer III header parsing.
        let bounds = MP3Decoder.locateAudioBounds(in: mp3Bytes)
        c.expect(bounds.start > 10, "skipped leading ID3v2 tag (audio starts at byte \(bounds.start))")
        c.expectEqual(bounds.end, mp3Bytes.count - 128, "trimmed trailing 128-byte ID3v1 tag")

        let header = MP3Decoder.firstFrameHeader(in: mp3Bytes)
        c.expectEqual(header?.version, .mpeg1, "parsed MPEG-1 version")
        c.expectEqual(header?.layer, 3, "parsed Layer III")
        c.expectEqual(header?.bitrateKbps, 128, "parsed 128 kbps bitrate")
        c.expectEqual(header?.sampleRate, sr, "parsed 44100 Hz sample rate")
        c.expectEqual(header?.channelMode, .stereo, "parsed stereo channel mode")
        c.expectEqual(header?.samplesPerFrame, 1152, "MPEG-1 Layer III has 1152 samples/frame")
        c.expectEqual(header?.frameSizeBytes, 417, "44100 Hz 128 kbps frame size is 417 bytes")

        // Decode full stream through bit reservoir -> Huffman -> requant -> IMDCT -> 32-band synthesis.
        let decoded = try MP3Decoder.decode(mp3Bytes)
        c.expectEqual(decoded.format, AudioFormat(sampleRate: Double(sr), channelCount: 2, bitDepth: 64), "decoded MP3 format")
        c.expectEqual(decoded.frames, frameCount * 1152, "decoded exact 1152 frames per MPEG-1 frame")
        c.expectEqual(decoded.samples.count, frameCount * 1152 * 2, "interleaved stereo sample count")

        // Verify zero NaNs / infinities and clean finite PCM energy.
        var nonFinite = 0
        var peak = 0.0
        for s in decoded.samples {
            if !s.isFinite { nonFinite += 1 }
            let a = abs(s)
            if a > peak { peak = a }
        }
        c.expectEqual(nonFinite, 0, "zero NaN or infinite MP3 samples")
        c.expect(peak > 0.05 && peak < 2.0, "decoded MP3 peak (\(peak)) is non-zero and well-scaled")

        // Measure steady-state left channel fundamental frequency and tonal purity (skip filterbank warmup).
        let leftChannel = (0..<decoded.frames).map { decoded.samples[$0 * 2] }
        let thdn = AudioMetrics.measureTHDN(
            signal: leftChannel,
            sampleRate: Double(sr),
            fundamentalHz: expectedHz,
            skipEdgeSamples: 2048
        )
        let offFreqMag = AudioMetrics.toneMagnitude(
            signal: leftChannel,
            sampleRate: Double(sr),
            frequencyHz: expectedHz * 2.37,
            skipEdgeSamples: 2048
        )
        c.expect(thdn.fundamentalAmplitude > 0.05, "strong tonal amplitude at \(expectedHz) Hz (\(thdn.fundamentalAmplitude))")
        c.expect(thdn.fundamentalAmplitude > offFreqMag * 20.0, "fundamental dominates off-frequency energy")
        c.expect(thdn.thdnDB < -30.0, "synthesized MP3 tone is spectrally clean (THD+N = \(thdn.thdnDB) dB)")

        // 2. Verify Joint Stereo (MS stereo) decoding produces identical L & R when Side == 0.
        let msBytes = MP3TestFrameBuilder.buildStream(MP3TestFrameBuilder.Spec(
            sampleRate: 48_000,
            bitrateKbps: 192,
            channelMode: .jointStereo,
            msStereo: true,
            frequencyHz: 1500.0,
            frameCount: 6,
            includeID3v2: false,
            includeID3v1: false,
            useBitReservoir: true
        ))
        let msHdr = MP3Decoder.firstFrameHeader(in: msBytes)
        c.expectEqual(msHdr?.channelMode, .jointStereo, "parsed jointStereo mode")
        c.expectEqual(msHdr?.msStereo, true, "parsed msStereo flag")
        let msDec = try MP3Decoder.decode(msBytes)
        let msL = (0..<msDec.frames).map { msDec.samples[$0 * 2] }
        let msR = (0..<msDec.frames).map { msDec.samples[$0 * 2 + 1] }
        c.expect(AudioMetrics.nullDifferenceDB(a: msL, b: msR) < -140.0, "MS stereo with zero side yields identical L and R")

        // 3. Invalid-stream error handling.
        var threwTruncated = false
        do { _ = try MP3Decoder.decode([0xFF, 0xFB]) } catch { threwTruncated = true }
        c.expect(threwTruncated, "truncated MP3 throws error")

        var threwGarbage = false
        do { _ = try MP3Decoder.decode([UInt8](repeating: 0x33, count: 256)) } catch { threwGarbage = true }
        c.expect(threwGarbage, "garbage bytes without MPEG sync throw error")

        // 4. Auto-detection via AudioTrackSource.decode.
        let mp3Track = try AudioTrackSource.decode(fromBytes: mp3Bytes, id: "mp3-auto")
        c.expectEqual(mp3Track.totalFrames, frameCount * 1152, "AudioTrackSource auto-detects MP3 with ID3v2")

        c.note("MP3 decoded \(decoded.frames) frames at \(expectedHz) Hz: amp=\(thdn.fundamentalAmplitude), THD+N=\(thdn.thdnDB) dB")
    },

    Check("audio.playback-gapless") { c in
        let sr = 48_000.0
        let format = AudioFormat(sampleRate: sr, channelCount: 2, bitDepth: 64)
        let totalFrames = 4096
        // Split mid-cycle at an odd sample index so any 1-sample gap or glitch would be huge!
        let splitFrame = 1777

        var fullSine = [Double](repeating: 0.0, count: totalFrames * 2)
        for i in 0..<totalFrames {
            let phase = 2.0 * Double.pi * 1000.0 * Double(i) / sr
            fullSine[i * 2] = 0.8 * Math.sin(phase)
            fullSine[i * 2 + 1] = 0.8 * Math.cos(phase)
        }

        let partA = Array(fullSine[0..<(splitFrame * 2)])
        let partB = Array(fullSine[(splitFrame * 2)..<(totalFrames * 2)])
        let trackA = AudioTrackSource(id: "sine-part-a", format: format, samples: partA, replayGainDB: -6.0)
        let trackB = AudioTrackSource(id: "sine-part-b", format: format, samples: partB, replayGainDB: -6.0)

        // 1. Bit-exact gapless playback across the mid-cycle split in 256-frame callbacks.
        let engine = GaplessPlaybackEngine(outputFormat: format, readAheadFrames: 2048, maxCallbackFrames: 256)
        engine.enableReplayGain = false
        engine.crossfadeSeconds = 0.0
        engine.setQueue([trackA, trackB])
        engine.play()

        let cbFrames = 256
        let outStorage = AudioBufferStorage(frameCapacity: cbFrames, channelCount: 2)
        var captured: [Double] = []
        captured.reserveCapacity(totalFrames * 2)

        for _ in 0..<(totalFrames / cbFrames) {
            engine.pumpReadAhead()
            engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
            captured.append(contentsOf: outStorage.toArray(frameCount: cbFrames))
        }

        let gaplessNull = AudioMetrics.nullDifferenceDB(a: captured, b: fullSine)
        c.expect(gaplessNull < -140.0, "gapless track boundary null (\(gaplessNull) dB) < -140 dB (zero discontinuity)")
        let snapAfter = engine.snapshot()
        c.expectEqual(snapAfter.trackIndex, 1, "telemetry advanced to track 1 across boundary")
        c.expectEqual(snapAfter.trackChangeCount, 1, "recorded exactly 1 gapless track change")
        c.expectEqual(snapAfter.underrunCount, 0, "zero buffer underruns during gapless playback")
        c.expect(snapAfter.peakL > 0.75 && snapAfter.rmsL > 0.5, "lock-free stereo meters track live signal")

        // One more callback drains EOS and transitions cleanly to `.ended`.
        engine.pumpReadAhead()
        engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
        c.expectEqual(engine.snapshot().state, .ended, "engine transitions to .ended after final track")

        // 2. Pause / Resume preserves exact sample position without skipping or duplicating frames.
        engine.setQueue([trackA, trackB])
        engine.play()
        engine.pumpReadAhead()

        var resumeCaptured: [Double] = []
        engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
        resumeCaptured.append(contentsOf: outStorage.toArray(frameCount: cbFrames))

        engine.pause()
        c.expectEqual(engine.snapshot().state, .paused, "state is .paused")
        engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
        let pausedOut = outStorage.toArray(frameCount: cbFrames)
        let pausedPeak = pausedOut.reduce(0.0) { max($0, abs($1)) }
        c.expectEqual(pausedPeak, 0.0, "paused renderOutput emits pure silence")

        engine.play()
        engine.pumpReadAhead()
        engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
        resumeCaptured.append(contentsOf: outStorage.toArray(frameCount: cbFrames))

        let expected512 = Array(fullSine[0..<(512 * 2)])
        let resumeNull = AudioMetrics.nullDifferenceDB(a: resumeCaptured, b: expected512)
        c.expect(resumeNull < -140.0, "pause/resume is bit-exact continuous (\(resumeNull) dB)")

        // 3. Seek jumps immediately to target frame with zero stale samples.
        let seekFrame = 1000
        engine.seek(toFrame: seekFrame, trackIndex: 0)
        engine.pumpReadAhead()
        engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
        let seekOut = outStorage.toArray(frameCount: cbFrames)
        let expectedSeek = Array(fullSine[(seekFrame * 2)..<((seekFrame + cbFrames) * 2)])
        let seekNull = AudioMetrics.nullDifferenceDB(a: seekOut, b: expectedSeek)
        c.expect(seekNull < -140.0, "seek(toFrame: 1000) is bit-exact (\(seekNull) dB)")
        c.expectEqual(engine.snapshot().framePosition, seekFrame + cbFrames, "telemetry framePosition tracks post-seek cursor")

        // 4. ReplayGain attenuation (-6.0 dB -> ~0.5012x linear gain).
        engine.enableReplayGain = true
        engine.setQueue([trackA])
        engine.play()
        engine.pumpReadAhead()
        engine.renderOutput(into: outStorage.view, frameCount: cbFrames)
        let rgOut = outStorage.toArray(frameCount: cbFrames)
        let rgFactor = AudioMath.dbToLinear(-6.0)
        let expectedRG = Array(fullSine[0..<(cbFrames * 2)]).map { $0 * rgFactor }
        let rgNull = AudioMetrics.nullDifferenceDB(a: rgOut, b: expectedRG)
        c.expect(rgNull < -140.0, "ReplayGain -6 dB attenuation matches exact linear factor (\(rgNull) dB)")

        // 5. Smooth equal-power crossfade mode between two constant DC tracks (verify energy & monotonicity).
        let fadeEngine = GaplessPlaybackEngine(outputFormat: format, readAheadFrames: 4096, maxCallbackFrames: 256)
        fadeEngine.enableReplayGain = false
        fadeEngine.crossfadeSeconds = 0.01 // 480 frames at 48 kHz
        fadeEngine.crossfadeCurve = .equalPower

        let xfLen = 1280
        // Track 1: +1.0 on L, 0.0 on R; Track 2: 0.0 on L, +1.0 on R -> during equal-power crossfade, L^2 + R^2 == 1.0!
        var dcA = [Double](repeating: 0.0, count: xfLen * 2)
        var dcB = [Double](repeating: 0.0, count: xfLen * 2)
        for i in 0..<xfLen {
            dcA[i * 2] = 1.0
            dcB[i * 2 + 1] = 1.0
        }
        fadeEngine.setQueue([
            AudioTrackSource(id: "xf-a", format: format, samples: dcA),
            AudioTrackSource(id: "xf-b", format: format, samples: dcB),
        ])
        fadeEngine.play()

        var xfOut: [Double] = []
        let expectedXFOutputFrames = xfLen + xfLen - 480
        while xfOut.count / 2 < expectedXFOutputFrames {
            fadeEngine.pumpReadAhead()
            fadeEngine.renderOutput(into: outStorage.view, frameCount: cbFrames)
            xfOut.append(contentsOf: outStorage.toArray(frameCount: cbFrames))
        }

        // Verify before fade (L=1, R=0), throughout equal-power crossfade (L^2+R^2==1, L falls, R rises), and after fade (L=0, R=1).
        c.expectClose(xfOut[100 * 2], 1.0, tolerance: 1e-12, "pre-crossfade L == 1")
        c.expectClose(xfOut[100 * 2 + 1], 0.0, tolerance: 1e-12, "pre-crossfade R == 0")

        let fadeStart = xfLen - 480
        var maxEnergyErr = 0.0
        var prevL = 1.0
        var prevR = 0.0
        var monotonic = true
        for f in fadeStart..<xfLen {
            let l = xfOut[f * 2]
            let r = xfOut[f * 2 + 1]
            maxEnergyErr = max(maxEnergyErr, abs(l * l + r * r - 1.0))
            if l > prevL + 1e-12 || r < prevR - 1e-12 { monotonic = false }
            prevL = l
            prevR = r
        }
        c.expect(maxEnergyErr < 1e-12, "equal-power crossfade preserves L^2 + R^2 == 1 (err=\(maxEnergyErr))")
        c.expect(monotonic, "equal-power crossfade ramps L down and R up monotonically")
        c.expectClose(xfOut[(xfLen + 100) * 2], 0.0, tolerance: 1e-12, "post-crossfade L == 0")
        c.expectClose(xfOut[(xfLen + 100) * 2 + 1], 1.0, tolerance: 1e-12, "post-crossfade R == 1")

        // 6. On-the-fly SincResampler conversion (44.1 kHz track into 48 kHz output engine).
        let srcSR = 44_100.0
        let srcFrames = 4410
        var sine44 = [Double](repeating: 0.0, count: srcFrames * 2)
        for i in 0..<srcFrames {
            let v = 0.7 * Math.sin(2.0 * Double.pi * 1000.0 * Double(i) / srcSR)
            sine44[i * 2] = v
            sine44[i * 2 + 1] = v
        }
        let track44 = AudioTrackSource(
            id: "resample-44k",
            format: AudioFormat(sampleRate: srcSR, channelCount: 2, bitDepth: 64),
            samples: sine44
        )
        let rsEngine = GaplessPlaybackEngine(outputFormat: format, readAheadFrames: 8192, maxCallbackFrames: 256)
        rsEngine.setQueue([track44])
        rsEngine.play()
        var rsOut: [Double] = []
        for _ in 0..<18 {
            rsEngine.pumpReadAhead()
            rsEngine.renderOutput(into: outStorage.view, frameCount: cbFrames)
            rsOut.append(contentsOf: outStorage.toArray(frameCount: cbFrames))
        }
        let rsLeft = (0..<(rsOut.count / 2)).map { rsOut[$0 * 2] }
        let rsTHDN = AudioMetrics.measureTHDN(signal: rsLeft, sampleRate: sr, fundamentalHz: 1000.0, skipEdgeSamples: 256)
        c.expect(rsTHDN.thdnDB < -90.0, "engine SincResampler 44.1->48k THD+N (\(rsTHDN.thdnDB) dB) < -90 dB")

        c.note("gaplessNull=\(gaplessNull)dB, resumeNull=\(resumeNull)dB, seekNull=\(seekNull)dB, xfEnergyErr=\(maxEnergyErr), rsTHDN=\(rsTHDN.thdnDB)dB")
    },

    Check("platform.audio-output") { c in
        // 1. Device enumeration on the installed backend (CoreAudio on the Mac). No stream is opened.
        let backend = Platform.audioOutput
        let devices = backend.listDevices()
        c.expect(devices.filter(\.isDefault).count <= 1, "at most one default output device")
        for d in devices {
            c.expect(!d.id.isEmpty && !d.name.isEmpty, "device \(d.id) has an id and a name")
            c.expect(d.channelCount >= 1, "\(d.name): channelCount \(d.channelCount)")
            c.expect(!d.sampleRates.isEmpty && d.sampleRates == d.sampleRates.sorted(), "\(d.name): sample rates listed in order")
        }
        if let first = devices.first {
            c.expectEqual(backend.defaultDevice()?.id, (devices.first(where: \.isDefault) ?? first).id, "defaultDevice agrees with listDevices")
        }

        // 2. Render path against a fake sink: engine.outputRenderer -> AudioRenderBridge -> float device buffer.
        // Device callbacks (471 frames) are larger than the stream's maxFrames (300), which is larger
        // than the engine's maxCallbackFrames (256), so both chunking loops run.
        let sr = 48_000.0
        let format = AudioFormat(sampleRate: sr, channelCount: 2, bitDepth: 64)
        let total = 4096
        var sine = [Double](repeating: 0.0, count: total * 2)
        for i in 0..<total {
            let phase = 2.0 * Double.pi * 997.0 * Double(i) / sr
            sine[i * 2] = 0.7 * Math.sin(phase)
            sine[i * 2 + 1] = -0.5 * Math.sin(phase)
        }
        let engine = GaplessPlaybackEngine(outputFormat: format, readAheadFrames: 8192, maxCallbackFrames: 256)
        engine.setQueue([AudioTrackSource(id: "sine", format: format, samples: sine)])
        engine.play()

        let headless = HeadlessAudioOutputBackend()
        let streamFormat = AudioStreamFormat(sampleRate: sr, channelCount: 2, maxFrames: 300)
        let stream = try headless.openStream(device: nil, format: streamFormat, render: engine.outputRenderer)
        guard let sink = stream as? HeadlessAudioOutputStream else {
            c.expect(false, "headless backend opens a HeadlessAudioOutputStream")
            return
        }
        let deviceFrames = 471, callbacks = 8
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: deviceFrames * 2)
        defer { buffer.deallocate() }

        sink.pull(into: buffer, frameCount: deviceFrames)
        var stoppedPeak: Float = 0
        for i in 0..<(deviceFrames * 2) { stoppedPeak = max(stoppedPeak, abs(buffer[i])) }
        c.expectEqual(stoppedPeak, 0, "a stream that is not started emits silence")

        try sink.start()
        var maxError: Float = 0
        for k in 0..<callbacks {
            engine.pumpReadAhead()
            sink.pull(into: buffer, frameCount: deviceFrames)
            for i in 0..<(deviceFrames * 2) {
                maxError = max(maxError, abs(buffer[i] - Float(sine[k * deviceFrames * 2 + i])))
            }
        }
        sink.stop()
        c.expect(maxError <= 1e-7, "float device buffer matches the track (max error \(maxError))")
        c.expectEqual(engine.snapshot().underrunCount, 0, "no underruns through the output bridge")

        // 3. Errors say how to fix them.
        var badRate = ""
        do { _ = try headless.openStream(device: nil, format: AudioStreamFormat(sampleRate: 0), render: engine.outputRenderer) }
        catch { badRate = "\(error)" }
        c.expect(badRate.contains("sample rate"), "a zero sample rate is refused: \(badRate)")
        var badDevice = ""
        let missing = AudioDeviceInfo(id: "nope", name: "Missing")
        do { _ = try headless.openStream(device: missing, format: streamFormat, render: engine.outputRenderer) }
        catch { badDevice = "\(error)" }
        c.expect(badDevice.contains("listDevices"), "an unknown device is refused: \(badDevice)")

        c.note("\(devices.count) output devices: \(devices.map { "\($0.name)\($0.isDefault ? " (default)" : "")" }.joined(separator: ", ")); bridge max error \(maxError)")
    },
]

// FFT against a direct DFT, sine bins and levels; ParametricEQ live band changes.

@MainActor public let fftChecks: [Check] = [
    Check("audio.fft") { c in
        // Direct DFT of a fixed pseudo-random signal.
        let n = 64
        var seed: UInt64 = 0x1234_5678
        var x = [Double](repeating: 0, count: n)
        for i in 0..<n { seed = seed &* 6364136223846793005 &+ 1442695040888963407; x[i] = Double(Int64(bitPattern: seed >> 11) % 1000) / 1000 }
        var re = x, im = [Double](repeating: 0, count: n)
        let fft = FFT(size: n)
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.forward(real: r, imag: i) } }
        var worst = 0.0
        for k in 0..<n {
            var sr = 0.0, si = 0.0
            for t in 0..<n {
                let a = -2 * Double.pi * Double(k * t) / Double(n)
                sr += x[t] * Math.cos(a); si += x[t] * Math.sin(a)
            }
            worst = max(worst, abs(sr - re[k]), abs(si - im[k]))
        }
        c.expect(worst < 1e-9, "FFT equals the direct DFT (worst error \(worst))")

        // A full-scale sine centred on bin 37 reads 1 there and little two bins away.
        let size = 1024, f = FFT(size: size)
        let sine = (0..<size).map { Math.sin(2 * Double.pi * 37 * Double($0) / Double(size)) }
        var mags = [Double](repeating: 0, count: size / 2)
        sine.withUnsafeBufferPointer { s in mags.withUnsafeMutableBufferPointer { f.magnitudes(of: s, into: $0) } }
        let peak = mags.indices.max { mags[$0] < mags[$1] } ?? -1
        c.expectEqual(peak, 37, "sine peaks at its bin")
        c.expectClose(mags[37], 1, tolerance: 1e-9, "full-scale sine reads 1 at its bin")
        c.expect(mags[40] < 1e-9, "Hann leakage three bins away is negligible (\(mags[40]))")
        // Shorter input is zero-padded at the front.
        let short = Array(sine.prefix(100))
        short.withUnsafeBufferPointer { s in mags.withUnsafeMutableBufferPointer { f.magnitudes(of: s, into: $0) } }
        c.expect(mags.allSatisfy { $0.isFinite }, "short input gives finite bins")
    },
    Check("audio.eq-live") { c in
        let eq = ParametricEQ(bands: [.peaking(frequency: 1000, q: 1.41, gainDB: 0), .peaking(frequency: 4000, q: 1.41, gainDB: 0)])
        let frames = 4800
        let storageIn = AudioBufferStorage(frameCapacity: frames, channelCount: 2)
        let storageOut = AudioBufferStorage(frameCapacity: frames, channelCount: 2)
        var sine = [Double](repeating: 0, count: frames * 2)
        for i in 0..<frames { let v = 0.1 * Math.sin(2 * Double.pi * 1000 * Double(i) / 48_000); sine[i * 2] = v; sine[i * 2 + 1] = v }
        storageIn.copyFrom(sine)
        func peak() -> Double {
            eq.process(input: storageIn.view, output: storageOut.view, frameCount: frames, sampleRate: 48_000)
            return storageOut.toArray().suffix(frames).map(abs).max() ?? 0
        }
        let flat = peak()
        eq.setBandsLive([.peaking(frequency: 1000, q: 1.41, gainDB: 12), .peaking(frequency: 4000, q: 1.41, gainDB: 0)])
        _ = peak()
        let boosted = peak()
        c.expectClose(flat, 0.1, tolerance: 0.002, "flat EQ passes the sine")
        c.expectClose(boosted / flat, AudioMath.dbToLinear(12), tolerance: 0.1, "a live +12 dB band at the sine's frequency boosts it")
    },
]

// Three threads at once, as in an app: a control thread seeks and changes the queue, a pump
// thread decodes and resamples, an audio thread renders. A seek during a pump used to crash.

@MainActor public let playbackEngineThreadChecks: [Check] = [
    Check("audio.engine-threads") { c in
        final class Flags: Sendable {
            let done = Atomic<Bool>(false), running = Atomic<Int>(2), rendered = Atomic<Int>(0), broken = Atomic<Int>(0)
        }
        let out = AudioFormat(sampleRate: 48_000, channelCount: 2, bitDepth: 64)
        func track(_ id: Int, rate: Double, frames: Int) -> AudioTrackSource {
            AudioTrackSource(id: "\(id)", format: AudioFormat(sampleRate: rate, channelCount: 2, bitDepth: 64),
                             samples: [Double](repeating: 0.25, count: frames * 2))
        }
        let tracks = [track(0, rate: 44_100, frames: 60_000), track(1, rate: 48_000, frames: 40_000), track(2, rate: 96_000, frames: 90_000),
                      track(3, rate: 44_100, frames: 700), track(4, rate: 44_100, frames: 30_000), track(5, rate: 48_000, frames: 0)]
        let engine = GaplessPlaybackEngine(outputFormat: out, readAheadFrames: 4096, maxCallbackFrames: 512)
        let eq = ParametricEQ(bands: [.peaking(frequency: 1000, q: 1, gainDB: 0)])
        engine.audioGraph.addNode(eq)
        engine.setQueue(tracks)
        engine.play()
        let flags = Flags()
        Task.detached { [engine] in
            while !flags.done.load(ordering: .acquiring) { engine.pumpReadAhead() }
            flags.running.wrappingSubtract(1, ordering: .acquiringAndReleasing)
        }
        Task.detached { [engine] in
            let storage = AudioBufferStorage(frameCapacity: 512, channelCount: 2)
            while !flags.done.load(ordering: .acquiring) {
                engine.renderOutput(into: storage.view, frameCount: 512)
                let ok = storage.view.samples.allSatisfy { $0.isFinite && abs($0) < 4 }
                if !ok { flags.broken.wrappingAdd(1, ordering: .relaxed) }
                flags.rendered.wrappingAdd(1, ordering: .relaxed)
            }
            flags.running.wrappingSubtract(1, ordering: .acquiringAndReleasing)
        }
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        let clock = ContinuousClock(), end = clock.now + .milliseconds(1500)
        var steps = 0
        while clock.now < end {
            switch random(12) {
            case 0: engine.setQueue(Array(tracks.shuffled().prefix(1 + random(6))), startIndex: random(6)); engine.play()
            case 1: engine.enqueue(tracks[random(6)])
            case 2: engine.stop(); engine.play()
            case 3: engine.pause(); engine.play()
            case 4: engine.nextTrack()
            case 5: engine.previousTrack()
            case 6: eq.setBandsLive([.peaking(frequency: 1000, q: 1, gainDB: Double(random(12)))])
            default: engine.seek(toFrame: random(90_000), trackIndex: random(6))
            }
            let s = engine.snapshot()
            c.expect(s.framePosition >= 0 && s.framePosition <= 90_000 && s.trackIndex >= 0, "snapshot in range: \(s)")
            steps += 1
        }
        flags.done.store(true, ordering: .releasing)
        while flags.running.load(ordering: .acquiring) > 0 {}
        c.expectEqual(flags.broken.load(ordering: .relaxed), 0, "no broken samples while seeking")
        c.expect(flags.rendered.load(ordering: .relaxed) > 10, "the audio thread kept rendering")

        // What was asked for last is what plays: the position after a seek is never an older one.
        engine.setQueue([tracks[0]]); engine.play(); engine.seek(toFrame: 30_000)
        let storage = AudioBufferStorage(frameCapacity: 512, channelCount: 2)
        engine.pumpReadAhead(); engine.renderOutput(into: storage.view, frameCount: 512)
        let s = engine.snapshot()
        c.expectEqual(s.trackIndex, 0, "the last queue's track plays")
        c.expect(s.framePosition >= 30_000 && s.framePosition < 31_000, "from the last seek (\(s.framePosition))")
        c.note("\(steps) control steps, \(flags.rendered.load(ordering: .relaxed)) callbacks")
    },
]

// GaplessPlaybackEngine fixes found by i2s: unbounded read-ahead on resampled tracks,
// tracks appended after the read-ahead reached the end, and position units after a seek.

@MainActor public let playbackEngineFixChecks: [Check] = [
    Check("audio.engine-fixes") { c in
        let out = AudioFormat(sampleRate: 48_000.0, channelCount: 2, bitDepth: 64)
        let f44 = AudioFormat(sampleRate: 44_100.0, channelCount: 2, bitDepth: 64)
        let cb = 256
        let storage = AudioBufferStorage(frameCapacity: cb, channelCount: 2)
        func sine(_ frames: Int, rate: Double, hz: Double, phase: Int = 0) -> [Double] {
            var s = [Double](repeating: 0, count: frames * 2)
            for i in 0..<frames {
                let v = 0.5 * Math.sin(2.0 * Double.pi * hz * Double(i + phase) / rate)
                s[i * 2] = v; s[i * 2 + 1] = v
            }
            return s
        }

        // 1. Default pumpReadAhead() on a resampled track: pending resampler output must not overflow.
        let rs = GaplessPlaybackEngine(outputFormat: out, readAheadFrames: 2048, maxCallbackFrames: cb)
        rs.setQueue([AudioTrackSource(id: "r44", format: f44, samples: sine(44_100, rate: 44_100, hz: 1000))])
        rs.play()
        var pumped = 0
        for _ in 0..<40 {
            pumped += rs.pumpReadAhead()
            rs.renderOutput(into: storage.view, frameCount: cb)
        }
        c.expect(pumped >= 40 * cb, "default pumpReadAhead() keeps a resampled track fed (\(pumped) frames)")
        c.expectEqual(rs.snapshot().underrunCount, 0, "no underruns with the default read-ahead on a resampled track")

        // 2. A track enqueued after read-ahead passed the end of the queue starts, gaplessly.
        let full = sine(3000, rate: 48_000, hz: 997)
        let a = AudioTrackSource(id: "a", format: out, samples: Array(full[0..<(1000 * 2)]))
        let b = AudioTrackSource(id: "b", format: out, samples: Array(full[(1000 * 2)...]))
        let ap = GaplessPlaybackEngine(outputFormat: out, readAheadFrames: 4096, maxCallbackFrames: cb)
        ap.setQueue([a])
        ap.play()
        ap.pumpReadAhead()  // reads all of A and reaches the end of the queue
        ap.renderOutput(into: storage.view, frameCount: cb)
        var captured = storage.toArray(frameCount: cb)
        ap.enqueue(b)
        for _ in 1..<(3000 / cb) {
            ap.pumpReadAhead()
            ap.renderOutput(into: storage.view, frameCount: cb)
            captured.append(contentsOf: storage.toArray(frameCount: cb))
        }
        let s = ap.snapshot()
        c.expectEqual(s.trackIndex, 1, "appended track becomes the current track")
        c.expectEqual(s.trackChangeCount, 1, "one track change into the appended track")
        c.expectEqual(s.totalFrames, 2000, "appended track's total frames reported")
        c.expectEqual(s.underrunCount, 0, "no underruns across the appended boundary")
        let null = AudioMetrics.nullDifferenceDB(a: captured, b: Array(full[0..<captured.count]))
        c.expect(null < -140.0, "append boundary is gapless (null \(null) dB)")

        // 2b. Appending after the stream ended continues with the appended track, not track 0.
        for _ in 0..<20 { ap.pumpReadAhead(); ap.renderOutput(into: storage.view, frameCount: cb) }
        c.expectEqual(ap.state, .ended, "stream ends after the last queued track")
        ap.enqueue(AudioTrackSource(id: "c", format: out, samples: sine(2000, rate: 48_000, hz: 440)))
        ap.play()
        ap.pumpReadAhead()
        ap.renderOutput(into: storage.view, frameCount: cb)
        c.expectEqual(ap.snapshot().trackIndex, 2, "after the end, play continues into the appended track")
        c.expectEqual(ap.snapshot().framePosition, cb, "appended track plays from its start")

        // 2c. A 44.1 kHz album cut mid-wave sounds the same as the uncut file.
        let album = sine(8000, rate: 44_100, hz: 997)
        func play(_ queue: [AudioTrackSource]) -> [Double] {
            let e = GaplessPlaybackEngine(outputFormat: out, readAheadFrames: 4096, maxCallbackFrames: cb)
            e.setQueue(queue); e.play()
            var got: [Double] = []
            for _ in 0..<30 { e.pumpReadAhead(); e.renderOutput(into: storage.view, frameCount: cb); got += storage.toArray(frameCount: cb) }
            return got
        }
        let whole = play([AudioTrackSource(id: "w", format: f44, samples: album)])
        let cut = play([AudioTrackSource(id: "1", format: f44, samples: Array(album[..<(3001 * 2)])),
                        AudioTrackSource(id: "2", format: f44, samples: Array(album[(3001 * 2)...]))])
        c.expect(whole == cut, "a resampled album is gapless, sample for sample")

        // 3. Position is in file frames and monotonic for a 44.1 kHz track in a 48 kHz engine.
        let ps = GaplessPlaybackEngine(outputFormat: out, readAheadFrames: 4096, maxCallbackFrames: cb)
        ps.setQueue([AudioTrackSource(id: "p44", format: f44, samples: sine(88_200, rate: 44_100, hz: 500))])
        c.expectEqual(ps.snapshot().totalFrames, 88_200, "totalFrames is in file frames")
        ps.play()
        let seekAt = 44_100
        ps.seek(toFrame: seekAt)
        c.expectEqual(ps.snapshot().framePosition, seekAt, "position right after the seek")
        var last = seekAt
        var monotonic = true
        let callbacks = 60
        for _ in 0..<callbacks {
            ps.pumpReadAhead(maxFrames: 1024)
            ps.renderOutput(into: storage.view, frameCount: cb)
            let p = ps.snapshot().framePosition
            if p < last { monotonic = false }
            last = p
        }
        c.expect(monotonic, "position never goes backwards after a seek")
        let expected = Double(seekAt) + Double(callbacks * cb) * 44_100.0 / 48_000.0
        c.expectClose(Double(last), expected, tolerance: 1.0, "file-frame position after seeking mid-way and playing")
    },
]

// Crossfades at any sample rate, joined tracks, fading pauses and pausing at the end of a track.

@MainActor public let playbackFadeChecks: [Check] = [
    Check("audio.engine-fades") { c in
        let out = AudioFormat(sampleRate: 48_000, channelCount: 2, bitDepth: 64)
        let cb = 256
        let storage = AudioBufferStorage(frameCapacity: cb, channelCount: 2)
        /// A constant level on one channel, so each track's share of the mix can be read off.
        func level(_ id: String, rate: Double, seconds: Double, left: Bool, joins: Bool = false) -> AudioTrackSource {
            let n = Int(rate * seconds)
            var s = [Double](repeating: 0, count: n * 2)
            for i in 0..<n { s[i * 2 + (left ? 0 : 1)] = 0.5 }
            var t = AudioTrackSource(id: id, format: AudioFormat(sampleRate: rate, channelCount: 2, bitDepth: 64), samples: s)
            t.joinsPrevious = joins
            return t
        }
        func make(_ queue: [AudioTrackSource], fade: Double) -> GaplessPlaybackEngine {
            let e = GaplessPlaybackEngine(outputFormat: out, readAheadFrames: 4096, maxCallbackFrames: cb)
            e.crossfadeSeconds = fade
            e.setQueue(queue)
            e.play()
            return e
        }
        func pull(_ e: GaplessPlaybackEngine, _ callbacks: Int) -> [Double] {
            var got: [Double] = []
            for _ in 0..<callbacks {
                e.pumpReadAhead()
                e.renderOutput(into: storage.view, frameCount: cb)
                got += storage.toArray(frameCount: cb)
            }
            return got
        }

        // 1. Every pair of rates crossfades: constant power, no gap, and the right total length.
        for (ra, rb) in [(44_100.0, 44_100.0), (44_100, 48_000), (48_000, 44_100), (96_000, 44_100), (44_100, 96_000)] {
            let e = make([level("a", rate: ra, seconds: 0.5, left: true), level("b", rate: rb, seconds: 0.5, left: false)], fade: 0.1)
            let got = pull(e, 165), name = "\(Int(ra)) to \(Int(rb))"          // 0.88 of 0.9 s
            var worst = 0.0, falls = true, last = 1.0
            for f in 19_400..<23_800 {
                let l = got[f * 2] * 2, r = got[f * 2 + 1] * 2
                worst = max(worst, abs(l * l + r * r - 1))
                if l > last + 1e-6 { falls = false }
                last = l
            }
            c.expect(worst < 0.02, "\(name): the power stays even (off by \(worst))")
            c.expect(falls, "\(name): the old track only gets quieter")
            c.expectClose(got[19_000 * 2] * 2, 1, tolerance: 1e-3, "\(name): the old track is whole before the fade")
            c.expectClose(got[24_600 * 2 + 1] * 2, 1, tolerance: 1e-3, "\(name): the new track is whole after it")
            c.expectClose(got[21_600 * 2] * 2, 0.7071, tolerance: 0.02, "\(name): both are equal in the middle")
            let s = e.snapshot()
            c.expectEqual(s.trackIndex, 1, "\(name): the new track is the current one")
            c.expectEqual(s.underrunCount, 0, "\(name): no underruns")
            let place = 165.0 * Double(cb) / 48_000 - 0.4
            c.expectClose(Double(s.framePosition) / rb, place, tolerance: 0.001, "\(name): the new track's position counts from its start")
            _ = pull(e, 6)
            c.expectEqual(e.state, .ended, "\(name): ends after 0.9 s")
        }

        // 2. Tracks that belong together stay gapless, unless asked.
        let whole = [level("a", rate: 44_100, seconds: 0.3, left: true), level("b", rate: 44_100, seconds: 0.3, left: true, joins: true)]
        let joined = pull(make(whole, fade: 0.1), 100)
        let steady = (1000..<25_000).allSatisfy { abs(joined[$0 * 2] - 0.5) < 1e-3 }
        c.expect(steady, "joined tracks play through at one level")
        let faded = make(whole, fade: 0.1)
        faded.fadesJoinedTracks = true
        _ = pull(faded, 98)
        c.expectEqual(faded.state, .ended, "fadesJoinedTracks shortens the pair by the fade")

        // 3. Three short tracks with a fade longer than they are: half of the shorter one.
        let short = make([level("a", rate: 44_100, seconds: 0.1, left: true), level("b", rate: 44_100, seconds: 0.1, left: false),
                          level("c", rate: 48_000, seconds: 0.1, left: true)], fade: 12)
        let peak = pull(short, 60).reduce(0) { max($0, abs($1)) }
        c.expect(peak <= 0.75 && peak > 0.45, "short tracks: level in range (\(peak))")
        c.expectEqual(short.trackChangeCount, 2, "short tracks: both changes seen")
        c.expectEqual(short.state, .ended, "short tracks: the queue ends")

        // 4. A fading pause: down to nothing, paused there, and up again from the same place.
        let p = make([level("a", rate: 48_000, seconds: 2, left: true)], fade: 0)
        _ = pull(p, 10)
        p.pause(fadingOver: 0.05)                                                  // 2400 frames
        c.expectEqual(p.state, .playing, "still playing while it fades")
        let down = pull(p, 10)
        c.expectEqual(p.state, .paused, "paused when the fade is over")
        c.expect(zip(stride(from: 0, to: 2300, by: 100), stride(from: 100, to: 2400, by: 100)).allSatisfy { down[$0 * 2] > down[$1 * 2] }, "the level falls all the way")
        c.expectEqual(down[2500 * 2], 0, "silent after the fade")
        let place = p.snapshot().framePosition
        _ = pull(p, 5)
        c.expectEqual(p.snapshot().framePosition, place, "the position stays while paused")
        p.play(fadingOver: 0.05)
        let up = pull(p, 12)
        c.expect(up[0] < 0.01 && abs(up[2500 * 2] - 0.5) < 1e-12, "comes up to the exact level")
        p.pause(fadingOver: 0.05); _ = pull(p, 3); p.play(fadingOver: 0.01)
        let back = pull(p, 20)
        c.expect(p.state == .playing && abs(back[back.count - 2] - 0.5) < 1e-12, "play during a fade-out turns it around")

        // 5. Pausing at the end of a track: every frame of it, none of the next.
        let e = make([level("a", rate: 48_000, seconds: 0.1, left: true), level("b", rate: 48_000, seconds: 0.5, left: false)], fade: 0.05)
        e.pausesAtTrackEnd = true
        let ended = pull(e, 40)
        c.expectEqual(ended.indices.filter { $0 % 2 == 0 && ended[$0] == 0.5 }.count, 4800, "the whole track, without a fade")
        c.expect(!ended.indices.contains { $0 % 2 == 1 && ended[$0] != 0 }, "nothing of the next track")
        c.expect(e.state == .paused && !e.pausesAtTrackEnd, "paused, and the request is used up")
        let s = e.snapshot()
        c.expect(s.trackIndex == 1 && s.framePosition == 0 && s.underrunCount == 0, "the next track stands at its start (\(s))")
        e.play()
        c.expectEqual(pull(e, 1)[1], 0.5, "and plays from its first frame")

        // 6. Asked for while the crossfade runs: the fade finishes and the new track fades out.
        let late = make([level("a", rate: 44_100, seconds: 1, left: true), level("b", rate: 44_100, seconds: 6, left: false)], fade: 0.4)
        _ = pull(late, 130)
        late.pausesAtTrackEnd = true
        _ = pull(late, 500)
        c.expect(late.state == .paused && late.currentTrackIndex == 1, "paused in the new track")
    },
]
