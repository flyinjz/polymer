// Image decoding (JPEG, GIF, sniffing) and resizing. The JPEG reference PNGs are another
// decoder's output: ImageIO's (`sips`, on a Mac), and WIC's (Windows) for the files named
// in `render.image.jpeg`. The checks only read them, so they run on every OS.
import PolymerBase
import PolymerPlatform
import PolymerRender

/// Mean and largest absolute channel difference (RGB, and alpha) between two images.
private func difference(_ a: Bitmap, _ b: Bitmap) -> (mean: Double, max: Int) {
    var total = 0, worst = 0
    a.pixels.withUnsafeBufferPointer { pa in
        b.pixels.withUnsafeBufferPointer { pb in
            var i = 0
            while i < pa.count {
                let d = abs(Int(pa[i]) - Int(pb[i]))
                total += d; worst = max(worst, d)
                i += 1
            }
        }
    }
    return (Double(total) / Double(a.pixels.count), worst)
}

private func fixture(_ c: CheckContext, _ name: String) throws -> [UInt8] {
    try Platform.files.read(Path.join(c.root, "Tests/Fixtures/Images", name))
}

private func pixelHash(_ images: [Bitmap]) -> UInt64 {
    var h = StableHasher()
    for b in images { h.combine(UInt64(b.width)); h.combine(UInt64(b.height)); h.combine(b.pixels) }
    return h.value
}

private func decodeError(_ bytes: [UInt8]) -> String? {
    do { _ = try RenderImage.decodeImage(bytes); return nil } catch { return error.message }
}

@MainActor let imageChecks: [Check] = [
    Check("render.image.jpeg") { c in
        // Against an independent decoder: mean error under 0.6/255, no channel off by more than
        // 6/255. baseline-420, baseline-440, restart-420, progressive-420, sips and ycck are
        // compared with WIC, the rest with ImageIO: on those five RGB files ImageIO is up to
        // 72/255 from WIC, while ours is within 2/255 of it.
        let names = ["baseline-444", "baseline-422", "baseline-420", "baseline-440",
                     "restart-420", "progressive-420", "progressive-444-restart", "grey", "grey-progressive", "sips"]
        var decoded: [Bitmap] = []
        for n in names {
            let ours = try JPEG.decode(try fixture(c, n + ".jpg"))
            let ref = try PNG.decode(try fixture(c, n + ".png"))
            decoded.append(ours)
            guard ours.width == ref.width, ours.height == ref.height else {
                c.fail("\(n): size \(ours.width)x\(ours.height), reference \(ref.width)x\(ref.height)"); continue
            }
            let d = difference(ours, ref)
            c.note("\(n): mean \(Int(d.mean * 1000))/1000, max \(d.max)")
            c.expect(d.mean < 0.6 && d.max <= 6, "\(n): differs from the reference by mean \(d.mean), max \(d.max)")
        }
        // 4:1:1 is guarded by the hash alone: WIC repeats its chroma four times across,
        // ours interpolates it (with repetition ours equals WIC exactly).
        decoded.append(try JPEG.decode(try fixture(c, "baseline-411-restart.jpg")))
        // CMYK (Adobe, inverted) and YCCK against the naive formula on the reference's inks.
        let cmyk = try JPEG.decode(try fixture(c, "cmyk.jpg"))
        let d = difference(cmyk, try PNG.decode(try fixture(c, "cmyk.png")))
        c.note("cmyk: mean \(Int(d.mean * 1000))/1000, max \(d.max)")
        c.expect(d.mean < 0.6 && d.max <= 3, "cmyk: mean \(d.mean), max \(d.max)")
        let ycck = try JPEG.decode(try fixture(c, "ycck.jpg"))
        let dy = difference(ycck, try PNG.decode(try fixture(c, "ycck.png")))
        c.note("ycck: mean \(Int(dy.mean * 1000))/1000, max \(dy.max)")
        c.expect(dy.mean < 0.6 && dy.max <= 3, "ycck: mean \(dy.mean), max \(dy.max)")
        decoded += [cmyk, ycck]
        // Integer arithmetic only: the same bits on every OS. Update only for a deliberate change.
        let h = pixelHash(decoded)
        c.note("decode hash \(String(h, radix: 16))")
        c.expectEqual(String(h, radix: 16), "48009d95c31a7e0e", "decode hash (pinned)")
    },
    Check("render.image.orientation") { c in
        for o in 1...8 {
            let ours = try JPEG.decode(try fixture(c, "orient-\(o).jpg"))
            let ref = try PNG.decode(try fixture(c, "orient-\(o).png"))
            c.expectEqual("\(ours.width)x\(ours.height)", "\(ref.width)x\(ref.height)", "orientation \(o) size")
            guard ours.width == ref.width, ours.height == ref.height else { continue }
            let d = difference(ours, ref)
            c.expect(d.mean < 0.6 && d.max <= 6, "orientation \(o): mean \(d.mean), max \(d.max)")
        }
    },
    Check("render.image.gif") { c in
        let ours = try RenderImage.decodeImage(try fixture(c, "anim.gif"))
        let ref = try PNG.decode(try fixture(c, "anim.png"))
        c.expectEqual("\(ours.width)x\(ours.height)", "\(ref.width)x\(ref.height)", "size")
        guard ours.width == ref.width, ours.height == ref.height else { return }
        var wrong = 0, clear = 0
        for i in stride(from: 0, to: ours.pixels.count, by: 4) {
            let a = ours.pixels[i + 3]
            if a == 0 { clear += 1 }
            if a != ref.pixels[i + 3] || (a != 0 && ours.pixels[i..<i + 3] != ref.pixels[i..<i + 3]) { wrong += 1 }
        }
        c.expectEqual(wrong, 0, "pixels that differ from Pillow's first frame")
        c.expect(clear > 0, "the transparent index decodes to alpha 0")
    },
    Check("render.image.sniff") { c in
        let b = Bitmap(width: 3, height: 2, fill: (10, 20, 30, 40))
        c.expect(try RenderImage.decodeImage(PNG.encode(b)) == b, "PNG through decodeImage")
        c.expectEqual(try RenderImage.decodeImage(try fixture(c, "baseline-420.jpg")).width, 61, "JPEG through decodeImage")
        c.expectEqual(decodeError([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50]),
                      "WebP is not supported (PNG, JPEG and GIF are)", "WebP")
        c.expectEqual(decodeError([1, 2, 3]), "unknown image format (PNG, JPEG and GIF are supported)", "unknown")
        // A PNG header asking for 100000 x 100000 is refused before anything is allocated.
        var big = PNG.encode(b)
        for (o, v) in [(16, 100_000), (20, 100_000)] {
            big[o] = UInt8(v >> 24); big[o + 1] = UInt8((v >> 16) & 255); big[o + 2] = UInt8((v >> 8) & 255); big[o + 3] = UInt8(v & 255)
        }
        c.expect(decodeError(big)?.contains("larger than the limit") == true, "huge PNG refused: \(decodeError(big) ?? "decoded")")
    },
    Check("render.image.corrupt") { c in
        // Every truncation and many byte corruptions either decode or throw; none may crash.
        var thrown = 0, decoded = 0
        for n in ["baseline-420.jpg", "progressive-420.jpg", "restart-420.jpg", "progressive-444-restart.jpg", "anim.gif"] {
            let full = try fixture(c, n)
            var cut = 0
            while cut < full.count {
                if decodeError(Array(full[0..<cut])) == nil { decoded += 1 } else { thrown += 1 }
                cut += 13
            }
            var seed: UInt64 = 0x9E3779B97F4A7C15
            for _ in 0..<60 {
                var bad = full
                for _ in 0..<3 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let at = 2 + Int((seed >> 33) % UInt64(full.count - 2))
                    bad[at] ^= UInt8(truncatingIfNeeded: seed >> 13) | 1
                }
                if decodeError(bad) == nil { decoded += 1 } else { thrown += 1 }
            }
        }
        c.note("corrupt inputs: \(thrown) threw, \(decoded) decoded")
        let full = try fixture(c, "baseline-420.jpg")
        let half = decodeError(Array(full[0..<(full.count * 3 / 4)])) ?? "decoded"
        c.expect(half.contains("truncated"), "a file cut in its image data says it is truncated: \(half)")
        // Frame header fields: find SOF0 and patch.
        guard let sof = (0..<full.count - 1).first(where: { full[$0] == 0xFF && full[$0 + 1] == 0xC0 }) else { c.fail("no SOF0"); return }
        var huge = full
        huge[sof + 5] = 0xEA; huge[sof + 6] = 0x60; huge[sof + 7] = 0xEA; huge[sof + 8] = 0x60
        c.expect(decodeError(huge)?.contains("larger than the limit") == true, "60000x60000 refused: \(decodeError(huge) ?? "decoded")")
        var deep = full
        deep[sof + 4] = 12
        c.expectEqual(decodeError(deep), "JPEG: 12-bit samples are not supported (only 8-bit)", "12-bit")
        var arith = full
        arith[sof + 1] = 0xC9
        c.expectEqual(decodeError(arith), "JPEG: arithmetic-coded JPEG is not supported (only Huffman)", "arithmetic")
    },
    Check("render.image.resize") { c in
        func grey(_ w: Int, _ h: Int, _ v: [UInt8]) -> Bitmap {
            Bitmap(width: w, height: h, pixels: v.flatMap { [$0, $0, $0, 255] })
        }
        func reds(_ b: Bitmap) -> [UInt8] { stride(from: 0, to: b.pixels.count, by: 4).map { b.pixels[$0] } }
        // Constant images stay exactly constant, both filters, up and down.
        for filter in [ResizeFilter.area, .lanczos3] {
            let flat = Bitmap(width: 37, height: 23, fill: (200, 100, 50, 255))
            for (w, h) in [(5, 3), (18, 11), (36, 22), (80, 41), (1, 1)] {
                let r = flat.resized(width: w, height: h, filter: filter)
                c.expect(r == Bitmap(width: w, height: h, fill: (200, 100, 50, 255)), "\(filter) \(w)x\(h) keeps a flat colour")
            }
        }
        // Area: exact means (2x2 boxes; then thirds: 2/3 and 1/3 weights).
        c.expectEqual(reds(grey(4, 2, [10, 20, 30, 41, 50, 60, 70, 80]).resized(width: 2, height: 1, filter: .area)), [35, 55], "area 4x2 -> 2x1")
        c.expectEqual(reds(grey(3, 1, [0, 90, 180]).resized(width: 2, height: 1, filter: .area)), [30, 150], "area 3 -> 2")
        // Lanczos-3 against a plain floating-point evaluation of its definition (window
        // 3 x ratio around (i + 0.5) x ratio - 0.5, edge pixels repeated, weights normalised):
        // fixed point may differ by rounding only.
        let row: [UInt8] = (0..<29).map { UInt8(truncatingIfNeeded: ($0 * 97 + ($0 % 5) * 40) & 255) }
        for m in [7, 12, 29, 45] {
            let got = reds(grey(29, 1, row).resized(width: m, height: 1))
            let ratio = 29.0 / Double(m), fs = max(1, ratio)
            var worst = 0.0
            for i in 0..<m {
                let center = (Double(i) + 0.5) * ratio - 0.5
                var sum = 0.0, total = 0.0
                for j in Int((center - 3 * fs).rounded(.down))...Int((center + 3 * fs).rounded(.up)) {
                    let x = (Double(j) - center) / fs
                    let w = x == 0 ? 1 : (abs(x) >= 3 ? 0 : 3 * Math.sin(Double.pi * x) * Math.sin(Double.pi * x / 3) / (Double.pi * Double.pi * x * x))
                    sum += w * Double(row[min(max(j, 0), 28)]); total += w
                }
                worst = max(worst, abs(Double(got[i]) - min(255, max(0, sum / total))))
            }
            c.expect(worst <= 1, "lanczos 29 -> \(m) is \(worst) from the floating-point definition")
        }
        // Premultiplied: a fully transparent red pixel adds no red.
        let mixed = Bitmap(width: 2, height: 1, pixels: [255, 0, 0, 0, 0, 255, 0, 255])
        for filter in [ResizeFilter.area, .lanczos3] {
            let p = mixed.resized(width: 1, height: 1, filter: filter).pixels
            c.expectEqual(p, [0, 255, 0, 128], "\(filter): transparent red does not bleed")
        }
        // Thumbnails keep aspect and never enlarge.
        let t = Bitmap(width: 300, height: 200).thumbnail(maxPixel: 100)
        c.expectEqual("\(t.width)x\(t.height)", "100x67", "thumbnail landscape")
        let tp = Bitmap(width: 200, height: 300).thumbnail(maxPixel: 100)
        c.expectEqual("\(tp.width)x\(tp.height)", "67x100", "thumbnail portrait")
        c.expectEqual(Bitmap(width: 50, height: 40).thumbnail(maxPixel: 100).width, 50, "small images are left alone")
        // Integer arithmetic only: same bits on every OS.
        var pattern = Bitmap(width: 53, height: 37)
        for i in 0..<pattern.pixels.count { pattern.pixels[i] = UInt8(truncatingIfNeeded: (i &* 2654435761) >> 7) }
        let h = pixelHash([pattern.resized(width: 17, height: 12), pattern.resized(width: 17, height: 12, filter: .area),
                           pattern.resized(width: 90, height: 70), pattern.thumbnail(maxPixel: 9)])
        c.note("resize hash \(String(h, radix: 16))")
        c.expectEqual(String(h, radix: 16), "302a8512da8dd4b7", "resize hash (pinned)")
    },
]
