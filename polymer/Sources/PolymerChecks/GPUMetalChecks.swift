// Metal backend parity: a display list rendered offscreen through PolymerGPUMetal
// must match the CPU Canvas within the software rasterizer's tolerance.
// Passes with a note where no Metal device exists.
import PolymerBase
import PolymerText
import PolymerRender
import PolymerGPU
import PolymerGPUMetal
import PolymerGPUD3D12

/// A scene for GPU parity: stripes under an unclipped backdrop blur, and a rounded-rect
/// clip path holding a blur, a rect, a path, an image, text and a nested ellipse clip.
/// 240 x 160 points (480 x 320 pixels); every rect edge falls on a whole pixel.
func gpuClipBlurScene(font: FontFace) -> DisplayList {
    var list = DisplayList(width: 480, height: 320, scale: 2)
    list.fill(Rect(x: 0, y: 0, width: 240, height: 160), Color(hex: 0x20222A))
    for i in 0..<28 {
        let colour = i % 3 == 0 ? Color(hex: 0x3A82F6) : (i % 3 == 1 ? Color(hex: 0xE2C255) : Color(hex: 0xF4F4F6, opacity: 0.8))
        list.fill(Rect(x: 10 + Double(i) * 8, y: 10, width: 4, height: 140), colour)
    }
    list.backdropBlur(Rect(x: 10, y: 10, width: 100, height: 60), radius: 4)
    list.clipped(to: Path(roundedRect: Rect(x: 120, y: 10, width: 110, height: 140), cornerRadius: 12)) { l in
        l.backdropBlur(Rect(x: 120, y: 10, width: 110, height: 60), radius: 3)
        l.fill(Rect(x: 116, y: 80, width: 120, height: 30), Color(hex: 0xE25555, opacity: 0.7))
        l.fill(Path(ellipseIn: Rect(x: 200, y: 60, width: 40, height: 40)), Color(hex: 0x55B87A))
        let glyphs = TextLayout.line("Glass", font: font, pixelSize: 14)
        l.drawGlyphs(glyphs, font: font, size: 14, at: Point(x: 126, y: 130), color: .white)
        l.clipped(to: Path(ellipseIn: Rect(x: 180, y: 112, width: 40, height: 30))) { n in
            n.fill(Rect(x: 170, y: 100, width: 70, height: 60), Color(hex: 0x8A55E2))
        }
    }
    return list
}

/// Per-region differences between a GPU result and the CPU Canvas for `gpuClipBlurScene`.
func gpuSceneDifferences(_ gpu: Bitmap, _ cpu: Bitmap) -> (probes: [(String, Int)], blurMax: Int, maskedBlurMax: Int, mean: Double) {
    func diff(_ x: Int, _ y: Int) -> Int {
        let g = gpu[x, y], k = cpu[x, y]
        return max(abs(Int(g.r) - Int(k.r)), abs(Int(g.g) - Int(k.g)), abs(Int(g.b) - Int(k.b)), abs(Int(g.a) - Int(k.a)))
    }
    func regionMax(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Int {
        var m = 0
        for y in y0..<y1 { for x in x0..<x1 { m = max(m, diff(x, y)) } }
        return m
    }
    guard gpu.width == cpu.width, gpu.height == cpu.height, gpu.pixels.count == cpu.pixels.count else {
        return ([("bitmap size", 255)], 255, 255, 255)
    }
    let probes: [(String, Int)] = [
        ("outside the clip corner (stripes, unblurred)", diff(241, 21)),
        ("clipped translucent rect", diff(300, 190)),
        ("clipped path", diff(430, 160)),
        ("nested ellipse clip", diff(400, 254)),
        ("outside the nested clip", diff(362, 226)),
        ("right of the clip (stripes)", diff(470, 190)),
    ]
    var sum = 0.0
    for i in 0..<gpu.pixels.count { sum += abs(Double(gpu.pixels[i]) - Double(cpu.pixels[i])) }
    return (probes, regionMax(20, 20, 220, 140), regionMax(240, 20, 460, 140), sum / Double(gpu.pixels.count))
}


@MainActor public let gpuMetalChecks: [Check] = [
    Check("gpu.metal") { c in
        let inter = try TextReference.font(root: c.root, "Inter-Regular.otf")
        let bg = Color(hex: 0x101012)
        var list = DisplayList(width: 240, height: 140, scale: 2)
        list.fill(Rect(x: 6, y: 6, width: 108, height: 58), Color(hex: 0x20222A))
        list.fill(Rect(x: 10, y: 10, width: 44, height: 22), Color(hex: 0x3A82F6))
        list.fill(Rect(x: 30, y: 16, width: 44, height: 22), Color(hex: 0xE25555, opacity: 0.5))
        var imgBmp = Bitmap(width: 4, height: 4)
        for y in 0..<4 {
            for x in 0..<4 {
                let o = (y * 4 + x) * 4
                imgBmp.pixels[o] = UInt8(60 + x * 55)
                imgBmp.pixels[o + 1] = UInt8(80 + y * 45)
                imgBmp.pixels[o + 2] = 210
                imgBmp.pixels[o + 3] = 255
            }
        }
        list.drawImage(RenderImage(imgBmp), in: Rect(x: 82, y: 10, width: 24, height: 24), opacity: 0.9, filter: .bilinear)
        list.fill(Path(roundedRect: Rect(x: 82, y: 38, width: 26, height: 18), cornerRadius: 4), Color(hex: 0x55B87A))
        list.clipped(to: Rect(x: 10, y: 38, width: 66, height: 22)) { l in
            l.fill(Rect(x: 0, y: 34, width: 120, height: 34), Color(hex: 0x18181E))
            let glyphs = TextLayout.line("Polymer", font: inter, pixelSize: 12)
            l.drawGlyphs(glyphs, font: inter, size: 12, at: Point(x: 14, y: 54), color: .white)
        }

        guard let gpu = MetalOffscreen.render(list, background: bg) else {
            c.note("skipped: no Metal device on this machine")
            return
        }
        var canvas = Canvas(width: list.width, height: list.height, scale: list.scale, background: bg)
        canvas.draw(list)
        let cpu = canvas.bitmap
        c.expectEqual(gpu.width, cpu.width, "bitmap width matches")
        c.expectEqual(gpu.height, cpu.height, "bitmap height matches")
        guard gpu.pixels.count == cpu.pixels.count else { return }

        for (px, py, label) in [(28, 28, "opaque blue rect"), (76, 48, "alpha-blended overlap"), (2, 2, "background"), (40, 130, "below the clip")] {
            let g = gpu[px, py], k = cpu[px, py]
            let d = max(abs(Int(g.r) - Int(k.r)), abs(Int(g.g) - Int(k.g)), abs(Int(g.b) - Int(k.b)), abs(Int(g.a) - Int(k.a)))
            c.expect(d <= 1, "\(label) matches the CPU Canvas (max channel difference \(d))")
        }

        var sumErr = 0.0
        for i in 0..<gpu.pixels.count { sumErr += abs(Double(gpu.pixels[i]) - Double(cpu.pixels[i])) }
        let meanAbsErr = sumErr / Double(max(1, gpu.pixels.count))
        c.expect(meanAbsErr < 1.5, "full-frame Metal mean channel error (\(meanAbsErr)) < 1.5/255")

        var cpuInk = 0.0, gpuInk = 0.0
        for y in 76..<120 {
            for x in 20..<152 {
                cpuInk += max(0, Double(cpu[x, y].r) - 0x18)
                gpuInk += max(0, Double(gpu[x, y].r) - 0x18)
            }
        }
        let inkRatio = cpuInk > 0 ? gpuInk / cpuInk : 0
        c.expect(cpuInk > 1000, "glyph region contains substantial ink (\(cpuInk))")
        c.expectClose(inkRatio, 1.0, tolerance: 0.08, "Metal glyph ink ratio matches CPU Canvas")
        c.note("meanAbsErr=\(meanAbsErr)/255, glyphInkRatio=\(inkRatio)")

        // Backdrop blur (plain and under a clip path) and clip-path masks on Metal.
        let scene = gpuClipBlurScene(font: inter)
        guard let gpuScene = MetalOffscreen.render(scene, background: bg) else { return }
        var sceneCanvas = Canvas(width: scene.width, height: scene.height, scale: scene.scale, background: bg)
        sceneCanvas.draw(scene)
        let stats = gpuSceneDifferences(gpuScene, sceneCanvas.bitmap)
        for (label, d) in stats.probes {
            c.expect(d <= 2, "Metal: \(label) matches the CPU Canvas (max channel difference \(d))")
        }
        c.expect(stats.blurMax <= 2, "Metal backdrop blur matches the CPU Canvas (max \(stats.blurMax))")
        c.expect(stats.maskedBlurMax <= 3, "Metal clip-path backdrop blur matches the CPU Canvas (max \(stats.maskedBlurMax))")
        c.expect(stats.mean < 0.75, "Metal clip/blur scene mean channel error (\(stats.mean)) < 0.75/255")
        c.note("clip/blur scene: mean=\(stats.mean)/255, blurMax=\(stats.blurMax), maskedBlurMax=\(stats.maskedBlurMax)")

        // Frames in flight: eight frames submitted back to back without waiting, each
        // rewriting the path atlas with a different shape. Each must show its own shape.
        guard let device = MetalOffscreen.makeDevice() else { return }
        let compiler = DisplayListCompiler()
        var pending: [(DisplayList, any GPUTexture)] = []
        for f in 0..<8 {
            var l = DisplayList(width: 64, height: 48, scale: 1)
            l.fill(Path(ellipseIn: Rect(x: Double(f * 5), y: 4, width: 18, height: Double(12 + f * 4))), Color(hex: 0xE2C255))
            let frame = compiler.compile(l, device: device)
            let target = device.makeTexture(width: 64, height: 48, format: .bgra8Unorm, usage: [.renderTarget, .transferSrc], label: "Frame\(f)")
            let encoder = device.makeCommandEncoder(pass: GPURenderPassDescriptor(
                viewport: PixelRect(x: 0, y: 0, width: 64, height: 48), loadAction: .clear(bg), targetTextureID: target.id))
            compiler.encode(frame: frame, into: encoder, device: device)
            device.submit()
            pending.append((l, target))
        }
        var worstFrame = 0.0
        for (l, target) in pending {
            guard let got = MetalOffscreen.readBitmap(device, target) else { c.expect(false, "frame reads back"); return }
            var cv = Canvas(width: l.width, height: l.height, scale: 1, background: bg)
            cv.draw(l)
            let want = cv.bitmap
            var sum = 0.0
            for i in 0..<got.pixels.count { sum += abs(Double(got.pixels[i]) - Double(want.pixels[i])) }
            worstFrame = max(worstFrame, sum / Double(got.pixels.count))
        }
        c.expect(worstFrame < 0.5, "8 frames in flight each match their own CPU frame (worst mean \(worstFrame)/255)")
    },

    Check("gpu.d3d12") { c in
        // Direct3D 12 parity with the CPU Canvas; passes with a note off Windows or without D3D12.
        let inter = try TextReference.font(root: c.root, "Inter-Regular.otf")
        let bg = Color(hex: 0x101012)
        let scene = gpuClipBlurScene(font: inter)
        guard let gpu = D3D12Offscreen.render(scene, background: bg) else {
            c.note("skipped: no Direct3D 12 device on this machine")
            return
        }
        var canvas = Canvas(width: scene.width, height: scene.height, scale: scene.scale, background: bg)
        canvas.draw(scene)
        let stats = gpuSceneDifferences(gpu, canvas.bitmap)
        for (label, d) in stats.probes {
            c.expect(d <= 2, "D3D12: \(label) matches the CPU Canvas (max channel difference \(d))")
        }
        c.expect(stats.blurMax <= 2, "D3D12 backdrop blur matches the CPU Canvas (max \(stats.blurMax))")
        c.expect(stats.maskedBlurMax <= 3, "D3D12 clip-path backdrop blur matches the CPU Canvas (max \(stats.maskedBlurMax))")
        c.expect(stats.mean < 0.75, "D3D12 scene mean channel error (\(stats.mean)) < 0.75/255")
        c.note("mean=\(stats.mean)/255, blurMax=\(stats.blurMax), maskedBlurMax=\(stats.maskedBlurMax)")
    },
]
