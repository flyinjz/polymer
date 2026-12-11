import PolymerBase
import PolymerRender

/// Test content, premultiplied RGBA: random colour blocks of `cell` pixels with hard edges and
/// varied alpha (`cell` 1 is per-pixel noise), or with `photo` smooth gradients and soft shapes
/// with a little noise, like album art.
private func blurInput(_ w: Int, _ h: Int, cell: Int, photo: Bool = false) -> [Float] {
    var seed: UInt32 = 12345
    func next() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(seed >> 8) / Float(1 << 24) }
    let cw = (w + cell - 1) / cell, ch = (h + cell - 1) / cell
    var colours = [Float](repeating: 0, count: cw * ch * 4)
    for i in 0..<(cw * ch) {
        let a = next() < 0.2 ? next() : 1
        colours[i * 4] = next() * a; colours[i * 4 + 1] = next() * a; colours[i * 4 + 2] = next() * a; colours[i * 4 + 3] = a
    }
    var p = [Float](repeating: 0, count: w * h * 4)
    for y in 0..<h {
        for x in 0..<w {
            let o = (y * w + x) * 4
            if photo {
                let u = Float(x) / Float(w), v = Float(y) / Float(h)
                let dx = u - 0.35, dy = v - 0.6, disc: Float = dx * dx + dy * dy < 0.04 ? 1 : 0
                let n = (next() - 0.5) * 0.06
                p[o] = min(1, max(0, 0.2 + 0.6 * u * v + 0.5 * disc + n))
                p[o + 1] = min(1, max(0, 0.1 + 0.5 * (1 - u) + n))
                p[o + 2] = min(1, max(0, 0.3 + 0.4 * v - 0.2 * disc + n)); p[o + 3] = 1
            } else {
                let c = ((y / cell) * cw + x / cell) * 4
                for k in 0..<4 { p[o + k] = colours[c + k] }
            }
        }
    }
    return p
}

@MainActor let blurChecks: [Check] = [
    Check("render.blur-downscale") { c in
        // Large blurs run at reduced resolution; the result matches the full-resolution blur
        // (0-255 units, every channel) within these, on hard-edged blocks, per-pixel noise and
        // photo-like content, sizes not multiples of the factor. Required: max 2, mean 0.3;
        // measured: max 0.17, mean 0.03 or less, so these catch a regression long before that.
        let maxTolerance = 0.5, meanTolerance = 0.05
        let cases: [(Double, Int, Int, Int, Bool)] = [
            (16, 321, 243, 6, false), (40, 403, 301, 12, false), (40, 403, 301, 1, false), (100, 517, 362, 24, false),
            (100, 517, 362, 0, true), (240, 641, 421, 40, false), (240, 701, 463, 0, true), (160, 701, 463, 3, false),
            (240, 133, 97, 7, false), (60, 900, 41, 5, false),
        ]
        for (sigma, w, h, cell, photo) in cases {
            let f = Canvas.blurDownscale(sigma: sigma, width: w, height: h)
            c.expect(f > 1, "sigma \(sigma) is blurred at reduced resolution (factor \(f))")
            let src = blurInput(w, h, cell: max(cell, 1), photo: photo)
            let full = Canvas.blurred(src, width: w, height: h, sigma: sigma, downscale: 1)
            let low = Canvas.blurred(src, width: w, height: h, sigma: sigma, downscale: f)
            var maxErr = 0.0, sum = 0.0, at = 0
            for i in 0..<full.count {
                let e = Double(abs(full[i] - low[i])) * 255
                if e > maxErr { maxErr = e; at = i }
                sum += e
            }
            let mean = sum / Double(full.count), what = photo ? "photo" : "blocks \(cell)"
            c.note("sigma \(sigma) px, \(w)x\(h) \(what), factor \(f): max \(maxErr) at \((at / 4) % w),\(at / 4 / w), mean \(mean)")
            c.expect(maxErr <= maxTolerance && mean <= meanTolerance,
                     "sigma \(sigma) \(what) factor \(f): max \(maxErr) mean \(mean) exceeds \(maxTolerance)/\(meanTolerance)")
        }
        // Small blurs stay at full resolution (bit-identical to before).
        c.expectEqual(Canvas.blurDownscale(sigma: 15, width: 2000, height: 2000), 1, "sigma 15 px stays full resolution")
        // The canvas blur is the reduced one, and blurring again (reused buffers) gives the same pixels.
        var l = DisplayList(width: 320, height: 200, scale: 2)
        l.fill(Rect(x: 0, y: 0, width: 160, height: 100), .black)
        l.fill(Rect(x: 40, y: 20, width: 30, height: 60), Color(red: 0.9, green: 0.3, blue: 0.1))
        l.backdropBlur(Rect(x: 0, y: 0, width: 160, height: 100), radius: 30)
        var a = Canvas(width: 320, height: 200, scale: 2, background: .black)
        var plain = Canvas(width: 320, height: 200, scale: 2, background: .black)
        plain.fill(Rect(x: 0, y: 0, width: 160, height: 100), .black)
        plain.fill(Rect(x: 40, y: 20, width: 30, height: 60), Color(red: 0.9, green: 0.3, blue: 0.1))
        let expected = Canvas.blurred(plain.pixels, width: 320, height: 200, sigma: 60,
                                      downscale: Canvas.blurDownscale(sigma: 60, width: 320, height: 200))
        a.draw(l)
        c.expect(a.pixels == expected, "the canvas blur equals the reduced blur")
        a.draw(l)
        c.expect(a.pixels == expected, "a second draw with reused buffers gives the same pixels")
        // Cost at the i2s window size (1240x780 pt @2x, 120 pt radius), best of 3.
        var big = Canvas(width: 2480, height: 1560, scale: 2, background: .black)
        big.fill(Rect(x: 100, y: 100, width: 600, height: 500), Color(red: 0.2, green: 0.5, blue: 0.8))
        let clock = ContinuousClock()
        var best = Duration.seconds(100)
        for _ in 0..<3 {
            let t = clock.now
            big.backdropBlur(Rect(x: 0, y: 0, width: 1240, height: 780), radius: 120)
            best = min(best, clock.now - t)
        }
        c.note("window-wide 120 pt blur at 2480x1560: \(Double(best.components.attoseconds) / 1e15 + Double(best.components.seconds) * 1000) ms")
    },
]
