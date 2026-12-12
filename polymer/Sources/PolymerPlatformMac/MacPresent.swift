// The Mac present path: frames go into a small ring of IOSurfaces shown as layer contents.
//
// STATUS (2026-12-12, present pass; see MacWindow.swift `MacPolymerView` for the frame loop):
// 1. Default path: CADisplayLink frame callback (display rate, ProMotion aware, paused when idle)
//    -> one render per vsync -> damage-only copy into a free IOSurface -> layer.contents. No Timer, no CGImage.
// 2. Fallback for comparison: POLYMER_PRESENT=legacy (120 Hz Timer + CGImage per draw, the old path).
//    POLYMER_PRESENT_STATS=1 prints frames/s, render and copy ms, bytes copied per second to stderr.
// 3. Checked headless by `polymer check platform.present` (CARenderer readback, bytes, allocations).
// 4. Never watched in a real window: orientation, resize edges, smoothness are for the owner to judge.
#if os(macOS)
import AppKit
import IOSurface
import Metal
import PolymerBase
import PolymerPlatform
import QuartzCore

/// Which present path windows use; read once. `POLYMER_PRESENT=legacy` keeps the old one.
enum MacPresentMode {
    static let legacy = ProcessInfo.processInfo.environment["POLYMER_PRESENT"] == "legacy"
    static let stats = ProcessInfo.processInfo.environment["POLYMER_PRESENT_STATS"] != nil
}

/// Shows frames as the contents of `layer`, from a ring of three IOSurfaces so the one being
/// written is never the one the compositor reads. Each present copies only what that surface
/// lacks (`PresentDamage`), converting straight RGBA to premultiplied BGRA. Surfaces are made
/// with spare room, so a live resize within it allocates nothing.
@MainActor
final class MacSurfacePresenter {
    let layer = CALayer()
    private static let ringSize = 3
    private var surfaces: [IOSurfaceRef] = []
    private var capacity = (w: 0, h: 0)
    private var size = (w: 0, h: 0)
    private var damage = PresentDamage(buffers: ringSize)
    private var current = -1
    private(set) var buffersCreated = 0
    /// Bytes written by the last present (0 when it changed nothing).
    private(set) var lastBytesCopied = 0
    /// Presents that found every surface still in use by the compositor.
    private(set) var contended = 0
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init() {
        let none = NSNull()
        layer.actions = ["contents": none, "contentsRect": none, "bounds": none, "position": none, "contentsScale": none]
        layer.contentsGravity = .resize
        layer.isOpaque = false
    }

    /// Writes the frame's changes into a surface the compositor is not reading. Returns the
    /// surface index, or nil when the frame changed nothing (nothing to show).
    func copy(_ fb: FrameBuffer) -> Int? {
        guard !fb.isEmpty else { return nil }
        let bounds = PixelRect(x: 0, y: 0, width: fb.width, height: fb.height)
        if fb.width != size.w || fb.height != size.h {
            fit(fb.width, fb.height)
            damage.invalidateAll(bounds)
        } else {
            if let d = fb.damage, d.isEmpty { lastBytesCopied = 0; return nil }
            damage.add(fb.damage, bounds: bounds)
        }
        let i = freeSurface()
        let s = surfaces[i]
        var bytes = 0
        IOSurfaceLock(s, [], nil)
        let base = IOSurfaceGetBaseAddress(s), bpr = IOSurfaceGetBytesPerRow(s), w = fb.width
        fb.pixels.withUnsafeBytes { src in
            damage.take(i) { rects in
                for r in rects { bytes += Self.convert(r, from: src.baseAddress!, width: w, to: base, bytesPerRow: bpr) }
            }
        }
        IOSurfaceUnlock(s, [], nil)
        lastBytesCopied = bytes
        return i
    }

    /// Shows surface `i` (from `copy`) at `scale` pixels per point.
    func show(_ i: Int, scale: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.contentsScale != scale { layer.contentsScale = scale }
        layer.contents = surfaces[i]
        let fw = Double(size.w) / Double(capacity.w), fh = Double(size.h) / Double(capacity.h)
        // Contents are upright either way; the unit rect's origin is the bottom unless flipped.
        layer.contentsRect = CGRect(x: 0, y: layer.contentsAreFlipped() ? 0 : 1 - fh, width: fw, height: fh)
        CATransaction.commit()
        current = i
    }

    /// Copies and shows; false when the frame changed nothing.
    @discardableResult
    func present(_ fb: FrameBuffer, scale: Double) -> Bool {
        guard let i = copy(fb) else { return false }
        show(i, scale: scale)
        return true
    }

    private func freeSurface() -> Int {
        for k in 1...Self.ringSize {
            let j = (current + k) % Self.ringSize
            if j != current, !IOSurfaceIsInUse(surfaces[j]) { return j }
        }
        contended += 1
        return (current + 1) % Self.ringSize
    }

    /// Keeps the surfaces when the size fits (with less than a third of them wasted),
    /// else makes new ones an eighth larger, rounded to 64 pixels.
    private func fit(_ w: Int, _ h: Int) {
        size = (w, h)
        if w <= capacity.w, h <= capacity.h, w * h * 3 >= capacity.w * capacity.h { return }
        func room(_ n: Int) -> Int { (n + n / 8 + 63) / 64 * 64 }
        capacity = (room(w), room(h))
        let props: [String: Any] = [
            kIOSurfaceWidth as String: capacity.w, kIOSurfaceHeight as String: capacity.h,
            kIOSurfaceBytesPerElement as String: 4,
            kIOSurfacePixelFormat as String: 0x4247_5241,  // 'BGRA'
        ]
        let space = colorSpace.copyPropertyList()
        surfaces = (0..<Self.ringSize).map { _ in
            let s = IOSurfaceCreate(props as CFDictionary)!
            if let space { IOSurfaceSetValue(s, "IOSurfaceColorSpace" as CFString, space) }
            return s
        }
        buffersCreated += Self.ringSize
        current = -1
    }

    /// Straight RGBA rows of `r` into premultiplied BGRA; returns the bytes written.
    /// Opaque rows (the common case) are a byte swap that vectorises.
    nonisolated static func convert(_ r: PixelRect, from src: UnsafeRawPointer, width: Int,
                                    to dst: UnsafeMutableRawPointer, bytesPerRow: Int) -> Int {
        for y in r.y..<(r.y + r.height) {
            let s = src + (y * width + r.x) * 4, d = dst + y * bytesPerRow + r.x * 4
            var opaque: UInt32 = 0xFF00_0000
            var i = 0, n = r.width * 4
            while i < n {
                let p = s.load(fromByteOffset: i, as: UInt32.self)
                opaque &= p
                d.storeBytes(of: (p & 0xFF00_FF00) | ((p & 0xFF) << 16) | ((p >> 16) & 0xFF), toByteOffset: i, as: UInt32.self)
                i &+= 4
            }
            guard opaque < 0xFF00_0000 else { continue }
            i = 0; n = r.width * 4
            while i < n {
                let a = UInt32(d.load(fromByteOffset: i + 3, as: UInt8.self))
                if a < 255 {
                    for c in 0..<3 {
                        let v = UInt32(d.load(fromByteOffset: i + c, as: UInt8.self))
                        d.storeBytes(of: UInt8((v * a + 127) / 255), toByteOffset: i + c, as: UInt8.self)
                    }
                }
                i &+= 4
            }
        }
        return r.width * r.height * 4
    }
}

/// Per-second numbers for `POLYMER_PRESENT_STATS=1`, printed to stderr.
@MainActor
final class MacPresentStats {
    private var windowStart = CACurrentMediaTime()
    private var frames = 0, ticks = 0, bytes = 0, skipped = 0
    private var renderTime = 0.0, copyTime = 0.0

    func record(render: Double, copy: Double, bytes b: Int, presented: Bool) {
        frames += presented ? 1 : 0
        skipped += presented ? 0 : 1
        renderTime += render; copyTime += copy; bytes += b
        let now = CACurrentMediaTime()
        guard now - windowStart >= 1 else { return }
        let n = max(1, frames + skipped)
        let mode = MacPresentMode.legacy ? "legacy" : "display link"
        let line = "present (\(mode)): \(frames) frames in \(String(format: "%.2f", now - windowStart)) s, \(skipped) unchanged, "
            + "render \(String(format: "%.2f", renderTime * 1000 / Double(n))) ms, copy \(String(format: "%.2f", copyTime * 1000 / Double(n))) ms, "
            + "\(bytes / 1024) KiB copied\n"
        FileHandle.standardError.write(line.data(using: .utf8)!)
        windowStart = now; frames = 0; ticks = 0; bytes = 0; skipped = 0; renderTime = 0; copyTime = 0
    }
}

extension MacWindowRunner {
    /// Presents `frames` through `MacSurfacePresenter` into a layer rendered offscreen by
    /// CARenderer into a Metal texture (no window), and reads each picture back.
    @MainActor
    public func presentProbe(_ frames: [FrameBuffer], flippedHost: Bool) -> PresentProbeReport? {
        var report = PresentProbeReport()
        let presenter = MacSurfacePresenter()
        let root = CALayer()
        root.isGeometryFlipped = flippedHost
        root.addSublayer(presenter.layer)
        let device = MTLCreateSystemDefaultDevice()
        let queue = device?.makeCommandQueue()
        if device == nil { report.notes.append("no Metal device: no readback") }
        var texture: MTLTexture?
        var renderer: CARenderer?
        for fb in frames {
            let w = fb.width, h = fb.height
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.frame = CGRect(x: 0, y: 0, width: w, height: h)
            presenter.layer.frame = root.bounds
            CATransaction.commit()
            let before = Self.heapBlocks()
            let t0 = DispatchTime.now().uptimeNanoseconds
            let index = presenter.copy(fb)
            let t1 = DispatchTime.now().uptimeNanoseconds
            report.copyAllocations.append(Self.heapBlocks() - before)
            report.copyNanoseconds.append(Int(t1 - t0))
            report.bytesCopied.append(index == nil ? 0 : presenter.lastBytesCopied)
            if let index { presenter.show(index, scale: 1) }
            // Read back frames up to a megapixel (bigger ones are for timing).
            guard let device, let queue, w > 0, h > 0, w * h <= 1 << 20 else { report.readback.append([]); continue }
            if texture?.width != w || texture?.height != h {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
                desc.usage = [.renderTarget, .shaderRead]
                desc.storageMode = .shared
                texture = device.makeTexture(descriptor: desc)
                renderer = texture.map {
                    CARenderer(mtlTexture: $0, options: [
                        kCARendererColorSpace as String: CGColorSpace(name: CGColorSpace.sRGB)!,
                        kCARendererMetalCommandQueue as String: queue,
                    ])
                }
                renderer?.layer = root
            }
            guard let texture, let renderer else { report.readback.append([]); continue }
            CATransaction.flush()
            renderer.bounds = root.bounds
            // The first frame after a change only commits it; the second draws it, onto a cleared target.
            for _ in 0..<2 {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = texture
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                pass.colorAttachments[0].storeAction = .store
                let clear = queue.makeCommandBuffer()
                clear?.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
                clear?.commit()
                renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                renderer.addUpdate(root.bounds)
                renderer.render()
                renderer.endFrame()
            }
            let done = queue.makeCommandBuffer()
            done?.commit()
            done?.waitUntilCompleted()
            var bgra = [UInt8](repeating: 0, count: w * h * 4)
            texture.getBytes(&bgra, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            // The texture's first row is the bottom of the layer: turn it to top-first straight RGBA.
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            for y in 0..<h {
                for x in 0..<w {
                    let s = ((h - 1 - y) * w + x) * 4, d = (y * w + x) * 4
                    let a = Int(bgra[s + 3])
                    func un(_ v: UInt8) -> UInt8 { a == 0 ? 0 : UInt8(min(255, (Int(v) * 255 + a / 2) / a)) }
                    rgba[d] = un(bgra[s + 2]); rgba[d + 1] = un(bgra[s + 1]); rgba[d + 2] = un(bgra[s]); rgba[d + 3] = UInt8(a)
                }
            }
            report.readback.append(rgba)
        }
        report.buffersCreated = presenter.buffersCreated
        if presenter.contended > 0 { report.notes.append("\(presenter.contended) presents found every surface in use") }
        return report
    }

    /// Heap blocks in use in every malloc zone (for counting allocations around a call).
    static func heapBlocks() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Int(stats.blocks_in_use)
    }
}
#endif
