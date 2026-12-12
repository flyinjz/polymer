// The window present path, headless: what a window copies per frame (damage only, nothing
// when nothing changed, no allocation once warm) and, where the backend can read its
// offscreen present back (the Mac: IOSurface layer contents through CARenderer), that the
// picture shown is the frame, upright, in both host orientations.
import PolymerBase
import PolymerPlatform
import PolymerRender
import PolymerUI
import PolymerApp

/// A deterministic frame: a pattern that differs per pixel and per `seed`; `translucent`
/// makes a band of pixels partly transparent.
func presentTestFrame(_ w: Int, _ h: Int, seed: Int, changed: PixelRect? = nil, base: [UInt8]? = nil, translucent: Bool = false) -> [UInt8] {
    var px = base ?? [UInt8](repeating: 0, count: w * h * 4)
    let r = changed ?? PixelRect(x: 0, y: 0, width: w, height: h)
    for y in r.y..<(r.y + r.height) {
        for x in r.x..<(r.x + r.width) {
            let i = (y * w + x) * 4
            px[i] = UInt8(truncatingIfNeeded: x * 7 + seed * 31)
            px[i + 1] = UInt8(truncatingIfNeeded: y * 5 + seed * 17)
            px[i + 2] = UInt8(truncatingIfNeeded: (x ^ y) + seed * 3)
            px[i + 3] = translucent && y % 4 == 1 ? UInt8(truncatingIfNeeded: 40 + x * 3) : 255
        }
    }
    return px
}

@MainActor public let presentChecks: [Check] = [
    Check("platform.present-damage") { c in
        // A ring of three buffers, shown in turn: each copies only what it lacks and ends equal to the frame.
        let w = 50, h = 30, bounds = PixelRect(x: 0, y: 0, width: w, height: h)
        var tracker = PresentDamage(buffers: 3)
        var buffers = [[UInt8]](repeating: [UInt8](repeating: 0, count: w * h * 4), count: 3)
        var frame = presentTestFrame(w, h, seed: 0)
        tracker.invalidateAll(bounds)
        var copied = 0, damaged = 0
        for k in 0..<40 {
            var damage: [PixelRect] = []
            if k > 0 {
                for j in 0..<(k % 4) {
                    let r = PixelRect(x: (k * 7 + j * 11) % 45, y: (k * 3 + j * 5) % 26, width: 1 + (k + j) % 5, height: 1 + (k * j) % 4)
                    frame = presentTestFrame(w, h, seed: k, changed: r.clampedForCheck(bounds), base: frame)
                    damage.append(r)
                    damaged += r.clampedForCheck(bounds).width * r.clampedForCheck(bounds).height
                }
                tracker.add(damage, bounds: bounds)
            }
            // Skip a buffer now and then (the compositor still holds it).
            let b = (k % 7 == 6) ? (k + 1) % 3 : k % 3
            tracker.take(b) { rects in
                for r in rects {
                    copied += r.width * r.height
                    for y in r.y..<(r.y + r.height) {
                        let o = (y * w + r.x) * 4
                        buffers[b].replaceSubrange(o..<(o + r.width * 4), with: frame[o..<(o + r.width * 4)])
                    }
                }
            }
            c.expect(buffers[b] == frame, "frame \(k): buffer \(b) shows the frame after copying what it lacked")
            c.expect(tracker.missing[b].isEmpty, "frame \(k): the shown buffer lacks nothing")
            c.expect(tracker.missing.allSatisfy { $0.count <= PresentDamage.maxRects }, "frame \(k): at most \(PresentDamage.maxRects) rects per buffer")
        }
        // Three buffers warm up with whole copies; after that each damage pixel is copied about once per buffer.
        let warm = 3 * w * h
        c.expect(copied - warm <= 3 * damaged + 3 * w * h / 4, "copies stay near three times the damage (copied \(copied - warm) for \(damaged) damaged)")
        c.note("copied \(copied) px for \(damaged) damaged px over 40 frames (\(warm) to warm up)")
    },

    Check("platform.present") { c in
        // The backend's own present path, offscreen: picture, bytes copied, allocations.
        guard let runner = Platform.windowRunner else { c.note("no window backend installed"); return }
        let w = 64, h = 40
        var frames: [FrameBuffer] = []
        var px = presentTestFrame(w, h, seed: 1)
        frames.append(FrameBuffer(width: w, height: h, pixels: px, damage: nil))
        for k in 0..<6 {  // three warm the ring, then small changes
            let r = PixelRect(x: 3 + k * 5, y: 2 + k * 3, width: 6, height: 5)
            px = presentTestFrame(w, h, seed: 10 + k, changed: r, base: px)
            frames.append(FrameBuffer(width: w, height: h, pixels: px, damage: [r]))
        }
        frames.append(FrameBuffer(width: w, height: h, pixels: px, damage: []))  // nothing changed
        let band = PixelRect(x: 0, y: 8, width: w, height: 8)
        px = presentTestFrame(w, h, seed: 30, changed: band, base: px, translucent: true)
        frames.append(FrameBuffer(width: w, height: h, pixels: px, damage: [band]))
        // A live resize within the surfaces' spare room, then a bigger window.
        let w2 = 70, h2 = 44
        frames.append(FrameBuffer(width: w2, height: h2, pixels: presentTestFrame(w2, h2, seed: 40), damage: nil))
        frames.append(FrameBuffer(width: 300, height: 200, pixels: presentTestFrame(300, 200, seed: 41), damage: nil))

        for flipped in [false, true] {
            guard let report = runner.presentProbe(frames, flippedHost: flipped) else {
                c.note("\(type(of: runner)) has no offscreen present path"); return
            }
            let tag = flipped ? "flipped host" : "plain host"
            c.expectEqual(report.bytesCopied.count, frames.count, "\(tag): one report per frame")
            guard report.bytesCopied.count == frames.count else { return }
            let full = w * h * 4
            c.expectEqual(Array(report.bytesCopied[0..<3]), [full, full, full], "\(tag): the ring of three warms with whole frames")
            for k in 3..<7 {
                let limit = 3 * 6 * 5 * 4
                c.expect(report.bytesCopied[k] > 0 && report.bytesCopied[k] <= limit,
                         "\(tag): frame \(k) copies only recent damage (\(report.bytesCopied[k]) bytes, limit \(limit))")
            }
            c.expectEqual(report.bytesCopied[7], 0, "\(tag): an unchanged frame copies nothing")
            c.expectEqual(report.copyAllocations[3..<9].reduce(0, +), 0, "\(tag): copying a frame of the same size allocates nothing")
            c.expectEqual(report.buffersCreated, 6, "\(tag): resizing within spare room makes no surfaces; a bigger window makes one ring")
            for (k, fb) in frames.enumerated() where k < report.readback.count && !report.readback[k].isEmpty {
                let got = report.readback[k]
                guard got.count == fb.pixels.count else { c.fail("\(tag): frame \(k) read back \(got.count) bytes"); continue }
                var worst = 0, at = 0
                for i in 0..<got.count {
                    let a = Int(fb.pixels[i | 3])
                    // Translucent pixels go through premultiplication and back: allow rounding.
                    let tolerance = a == 255 ? 0 : (510 / max(a, 1) + 1)
                    let d = abs(Int(got[i]) - Int(fb.pixels[i]))
                    if d > tolerance, d > worst { worst = d; at = i }
                }
                if worst != 0 { let p = at / 4 * 4; c.note("got \(Array(got[p..<p+4])) want \(Array(fb.pixels[p..<p+4]))") }
                c.expect(worst == 0, "\(tag): frame \(k) shows the frame upright (worst \(worst) at pixel \(at / 4 % fb.width),\(at / 4 / fb.width))")
            }
            if report.readback.allSatisfy(\.isEmpty) { c.note("\(tag): no readback on this machine") }
            for n in report.notes { c.note("\(tag): \(n)") }
        }

        // Cost of a whole 2480 x 1560 frame (the i2s window at 2x) and of a typical hover change.
        let bw = 2480, bh = 1560
        let big = FrameBuffer(width: bw, height: bh, pixels: presentTestFrame(bw, bh, seed: 5), damage: nil)
        var hover = big
        hover.damage = [PixelRect(x: 400, y: 800, width: 1600, height: 42)]
        if let r = runner.presentProbe([big, big, big, hover, hover, hover], flippedHost: true),
           r.copyNanoseconds.count == 6 {
            c.note("2480x1560: whole frame copy \(r.copyNanoseconds[0] / 1000) us, \(r.bytesCopied[0] / 1024) KiB; hover row \(r.copyNanoseconds[5] / 1000) us, \(r.bytesCopied[5] / 1024) KiB")
        }
    },

    Check("render.kept-backdrop") { c in
        // A window over a scaled cover image and a dim: scrolling and hovering the list on it
        // copy the kept backdrop instead of drawing image and dim again, and every frame
        // equals a whole draw. A backdrop that changes every frame is never kept.
        let bg = Color(hex: 0x0A0A0B)
        let cover = Bitmap(width: 16, height: 12, pixels: presentTestFrame(16, 12, seed: 3))
        let list = try sampleList(root: c.root)
        struct Screen: View {
            let cover: Bitmap, list: SampleListView, dim: Double
            var body: some View {
                ZStack {
                    Image(cover).resizable()
                    Color(hex: 0x000000, opacity: dim)
                    list
                }
            }
        }
        var e = EnvironmentValues()
        e.displayScale = 2
        let tree = ViewTree(Screen(cover: cover, list: list, dim: 0.45), environment: e)
        tree.proposedSize = ProposedViewSize(Size(width: 320, height: 240))
        @MainActor func whole() -> Bitmap? {
            guard let l = tree.displayList else { return nil }
            var canvas = Canvas(width: l.width, height: l.height, scale: l.scale, background: bg)
            canvas.draw(l)
            return canvas.bitmap
        }
        _ = tree.render(background: bg)
        var kept = 0
        for (k, dy) in [21.0, 21, -13, 40, 7].enumerated() {
            _ = tree.scroll(at: Point(x: 120, y: 120), dy: dy)
            tree.pointerMoved(to: Point(x: 100, y: 60 + Double(k) * 20))
            let img = tree.render(background: bg)
            c.expect(img == whole(), "scroll \(k): the frame equals a whole draw")
            if tree.keptBackdropItemCount > 0 { kept += 1 }
        }
        c.expect(kept >= 4, "the backdrop is kept from the second frame on (\(kept) of 5)")
        // A crossfade-like change every frame: never kept, and still exact.
        var keptWhileChanging = 0
        for k in 0..<4 {
            tree.setRoot(Screen(cover: cover, list: list, dim: 0.3 + Double(k) * 0.05))
            _ = tree.scroll(at: Point(x: 120, y: 120), dy: 9)
            let img = tree.render(background: bg)
            c.expect(img == whole(), "changing dim \(k): the frame equals a whole draw")
            if tree.keptBackdropItemCount > 0 { keptWhileChanging += 1 }
        }
        c.expectEqual(keptWhileChanging, 0, "a backdrop that changes every frame is not kept")
    },

    Check("app.frame-damage-scroll") { c in
        // A window that copies only each frame's damage into what it showed before must show
        // every frame exactly, scroll blits included (they move pixels without drawing them).
        guard let tree = try sampleTree("list", root: c.root, scale: 2) else { c.fail("no list screen"); return }
        let host = WindowHost(tree: tree, windowConfig: WindowConfig(initialSize: Size(width: 320, height: 240)))
        var shown = host.renderFrame()
        var blits = 0
        for dy: Double in [40, 40, -25, 7, 300, -12] {
            host.handle(.scroll(at: Point(x: 120, y: 120), dx: 0, dy: dy))
            let fb = host.renderFrame()
            blits += tree.scrollBlits.count
            guard fb.width == shown.width, fb.height == shown.height, let damage = fb.damage else { shown = fb; continue }
            for r in damage {
                let r = r.clamped(to: PixelRect(x: 0, y: 0, width: fb.width, height: fb.height))
                for y in r.y..<(r.y + r.height) {
                    let o = (y * fb.width + r.x) * 4
                    shown.pixels.replaceSubrange(o..<(o + r.width * 4), with: fb.pixels[o..<(o + r.width * 4)])
                }
            }
            c.expect(shown.pixels == fb.pixels, "after scrolling \(dy), copying the frame's damage shows the frame")
            shown = fb
        }
        c.expect(blits > 0, "the scrolls used scroll blits (\(blits))")
    },
]

extension PixelRect {
    fileprivate func clampedForCheck(_ r: PixelRect) -> PixelRect { clamped(to: r) }
}
