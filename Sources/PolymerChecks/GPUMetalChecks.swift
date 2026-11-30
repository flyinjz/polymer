// Metal backend parity: a display list rendered offscreen through PolymerGPUMetal
// must match the CPU Canvas within the software rasterizer's tolerance.
// Passes with a note where no Metal device exists.
import PolymerBase
import PolymerText
import PolymerRender
import PolymerGPUMetal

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
    },
]
