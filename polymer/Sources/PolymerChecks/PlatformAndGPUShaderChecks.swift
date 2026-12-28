// Headless deterministic checks for PolymerPlatform windowing/clipboard/audio-output
// and PolymerGPU shaders + SoftwareGPURasterizer parity against CPU Canvas.
import PolymerBase
import PolymerPlatform
import PolymerText
import PolymerRender
import PolymerGPU
import PolymerUI
import PolymerApp

@MainActor public let platformAndGPUShaderChecks: [Check] = [
    Check("platform.window-headless") { c in
        @MainActor
        final class SessionRecorder {
            var events: [WindowEvent] = []
            var renderCount: Int = 0
            var remainingTicks: Int = 3
            var currentSize = Size(width: 320, height: 200)
        }

        let scripted: [WindowEvent] = [
            .resized(size: Size(width: 640, height: 480), scale: 2.0),
            .pointerMoved(Point(x: 120, y: 80)),
            .pointerDown(Point(x: 120, y: 80), .left),
            .pointerUp(Point(x: 120, y: 80), .left),
            .scroll(at: Point(x: 120, y: 80), dx: 0, dy: -24),
            .key(WindowKeyEvent(key: "k", characters: "k", command: true, isDown: true)),
            .key(WindowKeyEvent(key: "return", characters: "\r", isDown: true)),
            .pointerExited,
        ]

        let runner = HeadlessWindowRunner(events: scripted, renderOnEveryEvent: false, maxAnimationTicks: 6, tickInterval: 1.0 / 60.0)
        let recorder = SessionRecorder()
        let options = WindowOptions(title: "Polymer Headless Check", width: 640, height: 480, resizable: true, darkGlass: true)

        try runner.runWindow(
            options: options,
            onEvent: { event in
                recorder.events.append(event)
                switch event {
                case .resized(let size, _):
                    recorder.currentSize = size
                case .tick:
                    recorder.remainingTicks -= 1
                default:
                    break
                }
            },
            renderFrame: {
                recorder.renderCount += 1
                let w = max(1, Int(recorder.currentSize.width))
                let h = max(1, Int(recorder.currentSize.height))
                let byte = UInt8(recorder.renderCount & 0xFF)
                return FrameBuffer(width: w, height: h, pixels: [UInt8](repeating: byte, count: w * h * 4))
            },
            needsAnimation: {
                recorder.remainingTicks > 0
            }
        )

        c.expectEqual(runner.lastOptions, options, "window options recorded")
        c.expectEqual(runner.animationTickCount, 3, "animation loop stops as soon as needsAnimation returns false")
        c.expectEqual(recorder.events.first, scripted.first, "first event is resized")
        c.expectEqual(recorder.events.last, .closed, "window closes cleanly at end of scripted run")
        c.expectEqual(recorder.events.count, scripted.count + 3 + 1, "all scripted events + 3 ticks + closed delivered")
        c.expectEqual(runner.dispatchedEvents, recorder.events, "runner event log matches handler log")
        c.expect(runner.renderedFrames.count >= 4, "rendered frames captured (\(runner.renderedFrames.count))")
        c.expect(runner.renderedFrames.allSatisfy { !$0.isEmpty && $0.width == 640 && $0.height == 480 }, "all presented framebuffers are valid 640x480")

        let shortcut = WindowKeyEvent(key: "tab", characters: "\t", shift: true)
        c.expectEqual(shortcut.keyPressText, "shift+tab", "WindowKeyEvent.keyPressText formats shift+tab")
        let cmdK = WindowKeyEvent(key: "k", characters: "k", command: true)
        c.expectEqual(cmdK.keyPressText, "cmd+k", "WindowKeyEvent.keyPressText formats cmd+k")

        let clip = InMemoryClipboard()
        c.expectEqual(clip.getString(), nil, "clipboard starts empty")
        clip.setString("Polymer 64-bit Audio")
        c.expectEqual(clip.getString(), "Polymer 64-bit Audio", "clipboard stores and retrieves string")
        clip.setString("Updated Copy")
        c.expectEqual(clip.getString(), "Updated Copy", "clipboard overwrites cleanly")

        let audioBackend = HeadlessAudioOutputBackend()
        let devices = audioBackend.listDevices()
        c.expect(!devices.isEmpty, "headless audio backend reports at least one device")
        c.expectEqual(audioBackend.defaultDevice()?.id, "headless-default", "default headless audio device matches")
        c.expect(audioBackend.defaultDevice()?.sampleRates.contains(192_000) == true, "supports 192 kHz")
        c.expectEqual(AudioOutputMode.exclusive.rawValue, "exclusive", "AudioOutputMode rawValue")

        let installedAudio = Platform.audioOutput
        defer { Platform.installDesktop(audioOutput: installedAudio) }
        Platform.installDesktop(windowRunner: runner, clipboard: clip, audioOutput: audioBackend)
        c.expect(Platform.windowRunner != nil, "Platform.windowRunner installed")
        c.expectEqual(Platform.clipboard.getString(), "Updated Copy", "Platform.clipboard points to installed clipboard")
        c.expectEqual(Platform.audioOutput.defaultDevice()?.id, "headless-default", "Platform.audioOutput installed")

        c.note("events=\(recorder.events.count), frames=\(runner.renderedFrames.count), ticks=\(runner.animationTickCount)")
    },

    Check("gpu.shader-rasterizer") { c in
        c.expect(GPUShaderSources.validateLayouts(), "GPUShaderUniforms & GPUQuadInstance layouts and shader entry points validate")
        c.expectEqual(MemoryLayout<GPUShaderUniforms>.stride, 16, "GPUShaderUniforms stride is 16 bytes")
        c.expectEqual(MemoryLayout<GPUQuadInstance>.stride, 88, "GPUQuadInstance stride is 88 bytes")
        c.expectEqual(MemoryLayout<GPUQuadInstance>.offset(of: \.kindRaw), 0, "kind is the first field")
        var probe = GPUQuadInstance(kind: .glyph, x: 0, y: 0, width: 0, height: 0, r: 0, g: 0, b: 0, a: 0,
                                    clip: PixelRect(x: 0, y: 0, width: 0, height: 0))
        probe.kind = .pathCoverage
        let word = withUnsafeBytes(of: probe) { $0.load(fromByteOffset: 0, as: UInt32.self) }
        c.expectEqual(word, 3, "the 4 bytes the shaders read as uint kind hold the raw value, padding included")
        for name in GPUShaderSources.entryPoints {
            c.expect(GPUShaderSources.metalMSL.contains(name) && GPUShaderSources.d3d12HLSL.contains(name),
                     "MSL and HLSL both define \(name)")
        }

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
        let img = RenderImage(imgBmp)
        list.drawImage(img, in: Rect(x: 82, y: 10, width: 24, height: 24), opacity: 0.9, filter: .bilinear)

        list.fill(Path(roundedRect: Rect(x: 82, y: 38, width: 26, height: 18), cornerRadius: 4), Color(hex: 0x55B87A))

        list.clipped(to: Rect(x: 10, y: 38, width: 66, height: 22)) { l in
            l.fill(Rect(x: 0, y: 34, width: 120, height: 34), Color(hex: 0x18181E))
            let glyphs = TextLayout.line("Polymer", font: inter, pixelSize: 12)
            l.drawGlyphs(glyphs, font: inter, size: 12, at: Point(x: 14, y: 54), color: .white)
        }

        let compiler = DisplayListCompiler()
        let device = RecordingGPUDevice(name: "ShaderParityGPU")
        let compiled = compiler.compile(list, device: device)

        let gpuBitmap = SoftwareGPURasterizer.rasterize(
            frame: compiled,
            glyphAtlas: compiler.glyphAtlas,
            pathAtlas: compiler.pathAtlas,
            device: device,
            background: bg
        )

        var cpuCanvas = Canvas(width: list.width, height: list.height, scale: list.scale, background: bg)
        cpuCanvas.draw(list)
        let cpuBitmap = cpuCanvas.bitmap

        c.expectEqual(gpuBitmap.width, cpuBitmap.width, "bitmap width matches")
        c.expectEqual(gpuBitmap.height, cpuBitmap.height, "bitmap height matches")

        for (px, py, label) in [(28, 28, "opaque blue rect"), (76, 48, "alpha-blended overlap"), (2, 2, "outside background")] {
            let gPx = gpuBitmap[px, py]
            let cPx = cpuBitmap[px, py]
            c.expectEqual(gPx.r, cPx.r, "\(label) R matches")
            c.expectEqual(gPx.g, cPx.g, "\(label) G matches")
            c.expectEqual(gPx.b, cPx.b, "\(label) B matches")
            c.expectEqual(gPx.a, cPx.a, "\(label) A matches")
        }

        let outside = gpuBitmap[40, 130]
        let expectedBg = cpuBitmap[40, 130]
        c.expectEqual(outside.r, expectedBg.r, "clip boundary prevents R leak")
        c.expectEqual(outside.g, expectedBg.g, "clip boundary prevents G leak")
        c.expectEqual(outside.b, expectedBg.b, "clip boundary prevents B leak")

        var sumErr = 0.0
        let totalChannels = gpuBitmap.pixels.count
        for i in 0..<totalChannels {
            sumErr += abs(Double(gpuBitmap.pixels[i]) - Double(cpuBitmap.pixels[i]))
        }
        let meanAbsErr = sumErr / Double(max(1, totalChannels))
        c.expect(meanAbsErr < 1.5, "full-frame SoftwareGPURasterizer mean channel error (\(meanAbsErr)) < 1.5/255")

        var cpuInk = 0.0
        var gpuInk = 0.0
        let panelBase = Double(0x18)
        for y in 76..<120 {
            for x in 20..<152 {
                let cp = cpuBitmap[x, y]
                let gp = gpuBitmap[x, y]
                cpuInk += max(0, Double(cp.r) - panelBase)
                gpuInk += max(0, Double(gp.r) - panelBase)
            }
        }
        let inkRatio = cpuInk > 0 ? gpuInk / cpuInk : 0
        c.expect(cpuInk > 1000, "glyph region contains substantial ink (\(cpuInk))")
        c.expectClose(inkRatio, 1.0, tolerance: 0.08, "glyph ink ratio matches CPU Canvas")

        c.note("meanAbsErr=\(meanAbsErr)/255, glyphInkRatio=\(inkRatio), batches=\(compiled.drawCallCount)")
    },

    Check("gpu.coverage-cache") { c in
        // Path and clip coverage kept from frame to frame draws exactly what a fresh compiler
        // draws: moved by whole and part pixels, changed, and with an atlas that overflows.
        let bg = Color(hex: 0x101012)
        func scene(_ frame: Int) -> DisplayList {
            var list = DisplayList(width: 240, height: 180, scale: 2)
            let y = Double(frame) * (frame % 3 == 0 ? 0.3 : 0.5)
            for i in 0..<5 {
                let r = Rect(x: 4 + Double(i) * 22, y: 4 + y, width: 18, height: 14)
                list.fill(Path(roundedRect: r, cornerRadius: Double(1 + (i + frame / 4) % 5)), Color(hex: 0x3A82F6))
            }
            list.clipped(to: Path(roundedRect: Rect(x: 10, y: 24 + y, width: 90, height: 50), cornerRadius: 9)) { l in
                l.fill(Rect(x: 0, y: 20, width: 120, height: 70), Color(hex: 0xE25555, opacity: 0.7))
                l.fill(Path(ellipseIn: Rect(x: 40, y: 34, width: 40, height: 40)), Color(hex: 0x55B87A))
            }
            return list
        }
        func draw(_ list: DisplayList, _ compiler: DisplayListCompiler, _ device: RecordingGPUDevice) -> Bitmap {
            let frame = compiler.compile(list, device: device)
            return SoftwareGPURasterizer.rasterize(frame: frame, glyphAtlas: compiler.glyphAtlas,
                                                   pathAtlas: compiler.pathAtlas, device: device, background: bg)
        }
        for size in [1024, 128] {
            let device = RecordingGPUDevice(name: "CoverageCacheGPU")
            let kept = DisplayListCompiler(pathAtlasSize: size)
            var differing: [Int] = []
            for i in 0..<24 {
                let list = scene(i)
                let fresh = draw(list, DisplayListCompiler(pathAtlasSize: size), RecordingGPUDevice(name: "FreshGPU"))
                if draw(list, kept, device) != fresh { differing.append(i) }
            }
            c.expect(differing.isEmpty, "atlas \(size): kept coverage equals fresh coverage (frames that differ: \(differing))")
        }
    },

    Check("gpu.clip-paths") { c in
        // Clip-path masks and backdrop blur through DisplayListCompiler + SoftwareGPURasterizer
        // against the CPU Canvas.
        let inter = try TextReference.font(root: c.root, "Inter-Regular.otf")
        let bg = Color(hex: 0x101012)
        let list = gpuClipBlurScene(font: inter)
        let compiler = DisplayListCompiler()
        let device = RecordingGPUDevice(name: "ClipPathGPU")
        let compiled = compiler.compile(list, device: device)
        let masked = compiled.batches.reduce(0) { $0 + $1.instances.filter(\.hasClipMask).count }
        c.expect(masked >= 6, "clip-path items compile to masked instances (\(masked))")
        c.expect(compiled.batches.allSatisfy { b in b.instances.allSatisfy { !$0.hasClipMask } || b.maskTextureID != 0 },
                 "every masked batch names its mask texture")

        let gpu = SoftwareGPURasterizer.rasterize(frame: compiled, glyphAtlas: compiler.glyphAtlas,
                                                  pathAtlas: compiler.pathAtlas, device: device, background: bg)
        var canvas = Canvas(width: list.width, height: list.height, scale: list.scale, background: bg)
        canvas.draw(list)
        let cpu = canvas.bitmap
        let stats = gpuSceneDifferences(gpu, cpu)
        for (label, d) in stats.probes {
            c.expect(d <= 2, "\(label) matches the CPU Canvas (max channel difference \(d))")
        }
        c.expect(stats.blurMax <= 2, "unclipped backdrop blur matches the CPU Canvas (max \(stats.blurMax))")
        c.expect(stats.maskedBlurMax <= 3, "clip-path backdrop blur matches the CPU Canvas (max \(stats.maskedBlurMax))")
        c.expect(stats.mean < 0.5, "full-frame mean channel error (\(stats.mean)) < 0.5/255")
        c.note("mean=\(stats.mean)/255, blurMax=\(stats.blurMax), maskedBlurMax=\(stats.maskedBlurMax), masked instances=\(masked)")
    },

    Check("gpu.backends") { c in
        // The registry picks the best device that can be made; none means the CPU path.
        final class Probe: @unchecked Sendable { var made: [String] = [] }
        let probe = Probe()
        let names = ["check.low", "check.high", "check.broken"]
        defer { for n in names { GPUBackends.unregister(n) } }
        for n in names { GPUBackends.unregister(n) }
        let before = GPUBackends.registered
        GPUBackends.register(GPUBackend(name: "check.low", priority: -1_000) { probe.made.append("low"); return RecordingGPUDevice(name: "low") })
        GPUBackends.register(GPUBackend(name: "check.broken", priority: 1_000_001) { probe.made.append("broken"); return nil })
        GPUBackends.register(GPUBackend(name: "check.high", priority: 1_000_000) { probe.made.append("high"); return RecordingGPUDevice(name: "high") })
        c.expectEqual(Array(GPUBackends.registered.prefix(2)), ["check.broken", "check.high"], "backends are ordered best first")
        let device = GPUBackends.makeDevice()
        c.expectEqual(device?.name, "high", "the best backend that can make a device wins")
        c.expectEqual(probe.made, ["broken", "high"], "an unavailable backend falls through to the next")
        GPUBackends.register(GPUBackend(name: "check.high", priority: -2_000) { RecordingGPUDevice(name: "high2") })
        c.expectEqual(GPUBackends.registered.filter { $0 == "check.high" }.count, 1, "registering a name again replaces it")
        for n in names { GPUBackends.unregister(n) }
        c.expectEqual(GPUBackends.registered, before, "unregister restores the registry")
        c.note("registered on this OS: \(before.isEmpty ? "none (CPU Canvas)" : before.joined(separator: ", "))")
    },

    Check("gpu.surface-host") { c in
        @MainActor
        final class FakeSurfaceSession: WindowSession {
            var title: String = "GPU"
            var cursor: CursorShape = .arrow
            func requestRedraw() {}
            func close() {}
            var token: Int = 42
            var nativeSurfaceHandle: WindowSurfaceHandle? {
                withUnsafeMutablePointer(to: &token) { WindowSurfaceHandle(UnsafeMutableRawPointer($0)) }
            }
        }
        final class Box: @unchecked Sendable { var surface: RecordingGPUSurface? }
        let box = Box()
        let backendName = "check.surface"
        defer { GPUBackends.unregister(backendName) }
        GPUBackends.register(GPUBackend(
            name: backendName,
            priority: 1_000_000,
            makeDevice: { RecordingGPUDevice(name: "surface-rec") },
            makeSurface: { device, _, w, h in
                let s = RecordingGPUSurface(device: device, width: w, height: h)
                box.surface = s
                return s
            }
        ))
        let host = WindowHost(
            windowConfig: WindowConfig(title: "GPU", initialSize: Size(width: 200, height: 120), scale: 2),
            backgroundColor: Color(hex: 0x101214)
        ) {
            Color(hex: 0x3366FF).frame(width: 80, height: 40)
        }
        // Without a session/surface handle, renderGPUFrame returns false (clean CPU fallback).
        c.expect(!host.renderGPUFrame(width: 400, height: 240, scale: 2), "no native surface falls back to CPU")
        let fb = host.renderFrame()
        c.expectEqual(fb.width, 160, "CPU fallback renders view width at 2x scale")

        // With a native surface handle, WindowHost drives GPUSurface directly via DisplayListCompiler.
        let host2 = WindowHost(
            windowConfig: WindowConfig(title: "GPU2", initialSize: Size(width: 200, height: 120), scale: 2),
            backgroundColor: Color(hex: 0x101214)
        ) {
            Color(hex: 0x3366FF).frame(width: 80, height: 40)
        }
        let session = FakeSurfaceSession()
        host2.attach(session)
        c.expect(host2.renderGPUFrame(width: 400, height: 240, scale: 2), "GPU surface presents first frame")
        c.expect(host2.renderGPUFrame(width: 400, height: 240, scale: 2), "GPU surface presents second frame")
        c.expectEqual(box.surface?.presentedFrames, 2, "two frames presented on GPUSurface")
        c.expect((box.surface?.lastInstanceCount ?? 0) >= 1, "compiled frame contains rect instance")
        c.expectEqual(host2.frameCount, 2, "host frameCount tracks GPU frames")
    },
]
