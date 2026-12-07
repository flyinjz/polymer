// GaplessPlaybackEngine fixes found by i2s: unbounded read-ahead on resampled tracks,
// tracks appended after the read-ahead reached the end, and position units after a seek.
import PolymerBase
import PolymerAudio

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
