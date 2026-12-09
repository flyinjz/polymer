// FFT against a direct DFT, sine bins and levels; ParametricEQ live band changes.
import PolymerBase
import PolymerAudio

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
