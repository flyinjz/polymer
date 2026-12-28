import PolymerBase
import PolymerPlatform
import PolymerRender

@MainActor let renderChecks: [Check] = [
    Check("render.png") { c in
        var b = Bitmap(width: 37, height: 11)
        for i in 0..<b.pixels.count { b.pixels[i] = UInt8(truncatingIfNeeded: i &* 31 &+ i / 7) }
        c.expectEqual(try PNG.decode(PNG.encode(b)), b, "RGBA round trip")
        let grey = Bitmap(width: 5, height: 3, fill: (40, 40, 40, 255))
        c.expectEqual(try PNG.decode(PNG.encode(grey)), grey, "grey round trip")
        // A PNG written by CoreGraphics (zlib with dynamic Huffman codes).
        let ref = try PNG.decode(try Platform.files.read(Path.join(c.root, "Tests/Reference/Text/Inter-Regular-10pt-1x-dark.png")))
        c.expectEqual(ref.width, 308, "reference width (manifest)")
        c.expectEqual(Int(ref[0, 0].r), 16, "reference background (0.063 * 255)")
    },
    Check("render.coverage") { c in
        var canvas = Canvas(width: 4, height: 2, scale: 1, background: .black)
        canvas.fill(Rect(x: 0.5, y: 0, width: 2, height: 1), .white)
        let p = canvas.bitmap
        c.expectEqual([p[0, 0].r, p[1, 0].r, p[2, 0].r, p[3, 0].r, p[0, 1].r], [128, 255, 128, 0, 0], "half-covered edge pixels")
        var path = Path()
        path.move(to: Point(x: 0, y: 0)); path.line(to: Point(x: 4, y: 0)); path.line(to: Point(x: 0, y: 2)); path.close()
        var tri = Canvas(width: 4, height: 2, scale: 1, background: .black)
        tri.fill(path, .white)
        var total = 0.0
        for v in tri.pixels.enumerated() where v.offset % 4 == 0 { total += Double(v.element) }
        c.expectClose(total, 4, tolerance: 1e-4, "triangle area 4 exactly")
    },
    Check("render.fill-runs") { c in
        // Rect fills take a four-lane path for whole pixels; every pixel must equal the
        // one-pixel source-over (`blend`) at its own coverage, on a non-uniform backdrop.
        let rects: [(Rect, Color)] = [
            (Rect(x: 0.3, y: 0.6, width: 20.2, height: 5.7), Color(red: 0.2, green: 0.5, blue: 0.9, opacity: 0.37)),
            (Rect(x: 3, y: 2, width: 9, height: 4), Color(red: 0.9, green: 0.1, blue: 0.3)),
            (Rect(x: 1.75, y: 0, width: 0.5, height: 8), Color(red: 1, green: 1, blue: 1, opacity: 0.8)),
            (Rect(x: -2.5, y: 3.25, width: 40, height: 1.5), Color(red: 0, green: 0.7, blue: 0.2, opacity: 0.6)),
        ]
        for scale in [1.0, 2.0] {
            let w = Int(24 * scale), h = Int(9 * scale)
            var canvas = Canvas(width: w, height: h, scale: scale, background: Color(red: 0.1, green: 0.1, blue: 0.1))
            var ref = [Float](repeating: 0, count: w * h * 4)
            for y in 0..<h { for x in 0..<w {
                let v = Float((x * 7 + y * 13) % 17) / 17
                canvas.fill(Rect(x: Double(x) / scale, y: Double(y) / scale, width: 1 / scale, height: 1 / scale), Color(red: Double(v), green: 0.3, blue: Double(1 - v), opacity: 0.5))
            } }
            ref = canvas.pixels
            for (r, col) in rects {
                canvas.fill(r, col)
                let x0 = r.minX * scale, y0 = r.minY * scale, x1 = r.maxX * scale, y1 = r.maxY * scale
                for y in 0..<h { for x in 0..<w {
                    let cy = min(y1, Double(y + 1)) - max(y0, Double(y)), cx = min(x1, Double(x + 1)) - max(x0, Double(x))
                    guard cx > 0, cy > 0 else { continue }
                    let a = Float(col.opacity) * Float(cx * cy), k = 1 - a, i = (y * w + x) * 4
                    guard a > 0 else { continue }
                    ref[i] = Float(col.red) * a + ref[i] * k
                    ref[i + 1] = Float(col.green) * a + ref[i + 1] * k
                    ref[i + 2] = Float(col.blue) * a + ref[i + 2] * k
                    ref[i + 3] = a + ref[i + 3] * k
                } }
            }
            c.expect(canvas.pixels == ref, "rect fills equal per-pixel blending at scale \(scale)")
        }
    },
    Check("render.transparent") { c in
        // On a clear canvas, partly covered pixels keep the drawn colour and carry coverage in alpha only.
        let face = try TextReference.font(root: c.root, "Inter-Regular.otf")
        var canvas = Canvas(width: 60, height: 24, scale: 1)
        canvas.drawText("Hg", font: face, size: 18, at: Point(x: 2, y: 18), color: .white)
        let b = canvas.bitmap
        var partial = 0, wrong = 0
        for y in 0..<b.height {
            for x in 0..<b.width {
                let p = b[x, y]
                if p.a > 0 && p.a < 255 { partial += 1 }
                if p.a > 0 && (p.r != 255 || p.g != 255 || p.b != 255) { wrong += 1 }
            }
        }
        c.expect(partial > 20, "text has anti-aliased edges (\(partial) partly covered pixels)")
        c.expectEqual(wrong, 0, "white text on a clear canvas stays white at its edges")
        // Clipping limits drawing to a rectangle.
        var clip = Canvas(width: 8, height: 8, scale: 1, background: .black)
        clip.clipped(to: Rect(x: 2, y: 2, width: 3, height: 3)) { $0.fill(Rect(x: 0, y: 0, width: 8, height: 8), .white) }
        let k = clip.bitmap
        var lit = 0
        for y in 0..<8 { for x in 0..<8 where k[x, y].r == 255 { lit += 1 } }
        c.expectEqual(lit, 9, "only the clipped 3x3 area is filled")
    },
    Check("render.display-list") { c in
        let red = Color(red: 1, green: 0, blue: 0), blue = Color(red: 0, green: 0, blue: 1)
        func list(_ body: (inout DisplayList) -> Void) -> DisplayList {
            var l = DisplayList(width: 100, height: 100, scale: 2)
            body(&l)
            return l
        }
        let a = list { l in
            l.fill(Rect(x: 0, y: 0, width: 10, height: 10), red)
            l.fill(Rect(x: 20, y: 20, width: 10, height: 10), blue)
            l.fill(Rect(x: 40, y: 0, width: 5, height: 5), .white)
        }
        c.expectEqual(a.damage(since: a), [], "the same list: no damage")
        // Recording mirrors the canvas: clipping and moving are folded into each item.
        let clipped = list { l in
            l.translated(by: Point(x: 5, y: 0)) { l in
                l.clipped(to: Rect(x: 0, y: 0, width: 4, height: 4)) { l in l.fill(Rect(x: 0, y: 0, width: 10, height: 10), red) }
            }
            l.fill(Rect(x: 60, y: 60, width: 10, height: 10), .clear)
            l.fill(Rect(x: 200, y: 0, width: 10, height: 10), red)
        }
        c.expectEqual(clipped.items.count, 1, "invisible and off-canvas fills are left out")
        c.expectEqual(clipped.items.first?.bounds, PixelRect(x: 10, y: 0, width: 8, height: 8), "bounds in pixels, inside the clip")

        // One item changed: its old and new pixels, nothing else.
        let b = list { l in
            l.fill(Rect(x: 0, y: 0, width: 10, height: 10), red)
            l.fill(Rect(x: 20, y: 20, width: 10, height: 10), red)
            l.fill(Rect(x: 40, y: 0, width: 5, height: 5), .white)
        }
        c.expectEqual(b.damage(since: a), [PixelRect(x: 40, y: 40, width: 20, height: 20)], "a recoloured square")
        // Two separate changes stay two rectangles.
        let d = list { l in
            l.fill(Rect(x: 0, y: 0, width: 10, height: 11), red)
            l.fill(Rect(x: 20, y: 20, width: 10, height: 10), blue)
            l.fill(Rect(x: 40, y: 0, width: 5, height: 5), red)
        }
        c.expectEqual(d.damage(since: a), [PixelRect(x: 0, y: 0, width: 20, height: 22), PixelRect(x: 80, y: 0, width: 10, height: 10)],
                      "two changes far apart")
        // Order matters where items overlap: swapping two damages both.
        let over = list { l in
            l.fill(Rect(x: 0, y: 0, width: 10, height: 10), red)
            l.fill(Rect(x: 5, y: 5, width: 10, height: 10), blue)
        }
        let swapped = list { l in
            l.fill(Rect(x: 5, y: 5, width: 10, height: 10), blue)
            l.fill(Rect(x: 0, y: 0, width: 10, height: 10), red)
        }
        c.expectEqual(swapped.damage(since: over), [PixelRect(x: 10, y: 10, width: 20, height: 20)], "reordered overlapping items: the one now out of order")
        // An item added in the middle damages only itself.
        let inserted = list { l in
            l.fill(Rect(x: 0, y: 0, width: 10, height: 10), red)
            l.fill(Rect(x: 30, y: 40, width: 5, height: 5), red)
            l.fill(Rect(x: 20, y: 20, width: 10, height: 10), blue)
            l.fill(Rect(x: 40, y: 0, width: 5, height: 5), .white)
        }
        c.expectEqual(inserted.damage(since: a), [PixelRect(x: 60, y: 80, width: 10, height: 10)], "an inserted item")
        c.expectEqual(DisplayList(width: 50, height: 100, scale: 2).damage(since: a), [PixelRect(x: 0, y: 0, width: 50, height: 100)],
                      "another size: everything")

        // Drawing only the damage gives the pixels of drawing everything.
        var canvas = Canvas(width: 100, height: 100, scale: 2, background: .black)
        canvas.draw(a)
        for r in d.damage(since: a) { canvas.clear(r, to: .black); canvas.draw(d, in: r) }
        var full = Canvas(width: 100, height: 100, scale: 2, background: .black)
        full.draw(d)
        c.expect(canvas.bitmap == full.bitmap, "partial redraw equals a full draw")
    },
    Check("render.image-upscale") { c in
        // A small image over many pixels takes a four-lane path; drawn row by row (few pixels
        // per draw) it takes the per-channel one. Both must give the same pixels.
        var bmp = Bitmap(width: 6, height: 4)   // 96 texel lanes: more than a row of either canvas
        for i in 0..<bmp.pixels.count { bmp.pixels[i] = UInt8(truncatingIfNeeded: i &* 53 &+ 17) }
        let image = RenderImage(bmp)
        let rect = Rect(x: 1.3, y: -0.6, width: 37.4, height: 21.9)
        for (scale, opacity) in [(1.0, 1.0), (2.0, 0.6)] {
            let w = Int(40 * scale), h = Int(22 * scale)
            var whole = Canvas(width: w, height: h, scale: scale, background: Color(red: 0.2, green: 0.1, blue: 0.3))
            var rows = whole
            whole.drawImage(image, in: rect, opacity: opacity)
            for y in 0..<h {
                rows.clipped(to: Rect(x: 0, y: Double(y) / scale, width: 40, height: 1 / scale)) { $0.drawImage(image, in: rect, opacity: opacity) }
            }
            c.expect(whole.pixels == rows.pixels, "upscaled image equals the per-channel path at scale \(scale)")
        }
    },
    Check("render.image") { c in
        // 2x2 image: red, green / blue, translucent white.
        var bmp = Bitmap(width: 2, height: 2)
        bmp.pixels = [
            255, 0, 0, 255,     0, 255, 0, 255,
            0, 0, 255, 255,     255, 255, 255, 128,
        ]
        let img = RenderImage(bmp)
        // Nearest-neighbour 2x enlargement matches every quadrant cleanly.
        var near = Canvas(width: 4, height: 4, scale: 1, background: .black)
        near.drawImage(img, in: Rect(x: 0, y: 0, width: 4, height: 4), filter: .nearest)
        let np = near.bitmap
        c.expectEqual([np[0, 0].r, np[1, 1].r, np[2, 0].g, np[0, 2].b], [255, 255, 255, 255], "nearest quadrants")
        c.expectEqual(np[3, 3].r, 128, "translucent white over black")

        // Bilinear 2x enlargement blends across the seam between red and green.
        var lin = Canvas(width: 4, height: 4, scale: 1, background: .black)
        lin.drawImage(img, in: Rect(x: 0, y: 0, width: 4, height: 4), filter: .bilinear)
        let lp = lin.bitmap
        c.expect(lp[1, 0].r > lp[2, 0].r && lp[1, 0].g > 0 && lp[2, 0].r > 0, "bilinear interpolates smoothly between red and green")

        // DisplayList recording and partial redraw equal a full draw.
        var l1 = DisplayList(width: 40, height: 40, scale: 2)
        l1.fill(Rect(x: 0, y: 0, width: 20, height: 20), Color(white: 0.1))
        l1.drawImage(img, in: Rect(x: 2, y: 3, width: 8, height: 8), opacity: 0.75)
        var l2 = DisplayList(width: 40, height: 40, scale: 2)
        l2.fill(Rect(x: 0, y: 0, width: 20, height: 20), Color(white: 0.1))
        l2.drawImage(img, in: Rect(x: 6, y: 3, width: 8, height: 8), opacity: 0.75)
        var partial = Canvas(width: 40, height: 40, scale: 2, background: .black)
        partial.draw(l1)
        for r in l2.damage(since: l1) { partial.clear(r, to: .black); partial.draw(l2, in: r) }
        var whole = Canvas(width: 40, height: 40, scale: 2, background: .black)
        whole.draw(l2)
        c.expect(partial.bitmap == whole.bitmap, "image partial redraw equals full draw")
    },
    Check("render.blur") { c in
        // Sharp white stripe on black, blurred inside a dark glass panel.
        var l1 = DisplayList(width: 64, height: 64, scale: 1)
        l1.fill(Rect(x: 0, y: 0, width: 64, height: 64), .black)
        l1.fill(Rect(x: 28, y: 0, width: 8, height: 64), .white)
        l1.backdropBlur(Rect(x: 10, y: 10, width: 44, height: 44), radius: 4)
        l1.fill(Rect(x: 10, y: 10, width: 44, height: 44), Color(white: 0.06, opacity: 0.5))

        var full1 = Canvas(width: 64, height: 64, scale: 1, background: .black)
        full1.draw(l1)
        let b1 = full1.bitmap
        // Inside the blurred panel the sharp edge softens outward; outside it stays crisp.
        c.expect(b1[24, 32].r > 20 && b1[32, 32].r < 220, "blur softens the stripe inside the glass panel")
        c.expectEqual([b1[24, 2].r, b1[32, 2].r], [0, 255], "outside the panel stays crisp")

        // Moving the stripe behind the blur expands damage to the whole blur panel, so partial equals full.
        var l2 = DisplayList(width: 64, height: 64, scale: 1)
        l2.fill(Rect(x: 0, y: 0, width: 64, height: 64), .black)
        l2.fill(Rect(x: 30, y: 0, width: 8, height: 64), .white)
        l2.backdropBlur(Rect(x: 10, y: 10, width: 44, height: 44), radius: 4)
        l2.fill(Rect(x: 10, y: 10, width: 44, height: 44), Color(white: 0.06, opacity: 0.5))
        let dmg = l2.damage(since: l1)
        for r in dmg { full1.clear(r, to: .black); full1.draw(l2, in: r) }
        var full2 = Canvas(width: 64, height: 64, scale: 1, background: .black)
        full2.draw(l2)
        c.expect(full1.bitmap == full2.bitmap, "backdropBlur partial redraw equals full draw")
    },
    Check("render.blur-kept") { c in
        // A window-wide blur behind everything (art behind glass): a label changing on top of it
        // redraws only the label, copying the kept blur; a change under it redraws the blur.
        func frame(stripe: Double, label: Double) -> DisplayList {
            var l = DisplayList(width: 128, height: 128, scale: 2)
            l.fill(Rect(x: 0, y: 0, width: 64, height: 64), .black)
            l.fill(Rect(x: stripe, y: 0, width: 8, height: 64), .white)
            l.backdropBlur(Rect(x: 0, y: 0, width: 64, height: 64), radius: 6)
            l.fill(Rect(x: 8, y: 8, width: 48, height: 48), Color(white: 0.06, opacity: 0.5))
            l.fill(Rect(x: 12, y: 40, width: label, height: 4), Color(white: 0.9))
            return l
        }
        let a = frame(stripe: 20, label: 10), b = frame(stripe: 20, label: 14), d = frame(stripe: 26, label: 14)
        var kept = Canvas(width: 128, height: 128, scale: 2, background: .black)
        kept.keepsBlurs = true
        kept.draw(a)
        var out = kept.bitmap
        let dmg = b.damage(since: a)
        c.expect(!dmg.isEmpty && dmg.reduce(0) { $0 + $1.width * $1.height } <= 28 * 8, "a change on top of the blur damages only itself: \(dmg)")
        for r in dmg { kept.clear(r, to: .black); kept.draw(b, in: r); kept.copy(r, into: &out) }
        var whole = Canvas(width: 128, height: 128, scale: 2, background: .black)
        whole.draw(b)
        c.expect(kept.bitmap == whole.bitmap, "the kept blur's partial redraw equals a full draw")
        c.expect(out == whole.bitmap, "converting only the damage gives the same bytes as converting everything")
        let under = d.damage(since: b)
        c.expect(under.contains { $0.x <= 0 && $0.y <= 0 && $0.width >= 128 && $0.height >= 128 }, "a change under the blur redraws all of it: \(under)")
        for r in under { kept.clear(r, to: .black); kept.draw(d, in: r) }
        whole = Canvas(width: 128, height: 128, scale: 2, background: .black)
        whole.draw(d)
        c.expect(kept.bitmap == whole.bitmap, "after a change under the blur, partial equals full")
        // The 8-bit copy scrolls like the canvas.
        var scrolled = whole.bitmap, canvas = whole
        canvas.scroll(PixelRect(x: 10, y: 20, width: 60, height: 70), dx: 3, dy: -9)
        scrolled.scroll(PixelRect(x: 10, y: 20, width: 60, height: 70), dx: 3, dy: -9)
        c.expect(scrolled == canvas.bitmap, "Bitmap.scroll moves pixels as Canvas.scroll does")
    },
    Check("render.scroll-blit") { c in
        func frame(offsetY: Double, highlightRow: Int = -1) -> DisplayList {
            var l = DisplayList(width: 100, height: 100, scale: 2)
            l.fill(Rect(x: 0, y: 0, width: 50, height: 50), Color(white: 0.063))
            l.fill(Rect(x: 0, y: 0, width: 50, height: 10), Color(white: 0.15))
            l.scrolled(in: Rect(x: 0, y: 10, width: 50, height: 40), offset: Point(x: 0, y: offsetY)) { c in
                for i in 0..<20 {
                    let col = i == highlightRow ? Color(red: 0.8, green: 0.2, blue: 0.2) : Color(white: Double(i % 5 + 2) / 10)
                    c.fill(Rect(x: 4, y: Double(i) * 10 + 1, width: 42, height: 8), col)
                }
            }
            return l
        }
        let a = frame(offsetY: 0)
        let b = frame(offsetY: 12)
        let plan = b.damagePlan(since: a)
        c.expectEqual(plan.blits, [ScrollBlit(rect: PixelRect(x: 0, y: 20, width: 100, height: 80), dx: 0, dy: -24)], "vertical scroll blits viewport")
        c.expectEqual(plan.damage, [PixelRect(x: 0, y: 76, width: 100, height: 24)], "only newly exposed bottom strip is damaged")
        var canvas = Canvas(width: 100, height: 100, scale: 2, background: .black)
        canvas.draw(a)
        for blit in plan.blits { canvas.scroll(blit.rect, dx: blit.dx, dy: blit.dy) }
        for r in plan.damage { canvas.clear(r, to: .black); canvas.draw(b, in: r) }
        var whole = Canvas(width: 100, height: 100, scale: 2, background: .black)
        whole.draw(b)
        c.expect(canvas.bitmap == whole.bitmap, "scroll blit + strip redraw equals full draw")

        // Simultaneous scroll + item change inside overlap still matches full draw.
        let cFrame = frame(offsetY: 18, highlightRow: 3)
        let plan2 = cFrame.damagePlan(since: b)
        c.expect(!plan2.blits.isEmpty, "simultaneous change still uses scroll blit")
        for blit in plan2.blits { canvas.scroll(blit.rect, dx: blit.dx, dy: blit.dy) }
        for r in plan2.damage { canvas.clear(r, to: .black); canvas.draw(cFrame, in: r) }
        var whole2 = Canvas(width: 100, height: 100, scale: 2, background: .black)
        whole2.draw(cFrame)
        c.expect(canvas.bitmap == whole2.bitmap, "simultaneous scroll + row highlight equals full draw")
    },
]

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
