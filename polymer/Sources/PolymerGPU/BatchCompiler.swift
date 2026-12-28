// Compiles a PolymerRender.DisplayList into order-preserving, coalesced
// instanced GPU batches, uploads glyph and image/path textures, encodes
// commands into a GPUCommandEncoder, and provides a headless coverage
// verifier against PolymerRender.Canvas.
import PolymerBase
import PolymerText
import PolymerRender

/// One instanced quad emitted to the GPU vertex/fragment shader. The layout is the
/// `GPUQuadInstance` struct in `GPUShaderSources` byte for byte (88 bytes, every field
/// 4 bytes); `GPUShaderSources.validateLayouts()` checks it.
public struct GPUQuadInstance: Equatable, Sendable {
    public enum Kind: UInt32, Equatable, Hashable, Sendable {
        case solidRect = 0
        case glyph = 1
        case image = 2
        case pathCoverage = 3
        case backdropBlur = 4
    }

    /// Set in `flags` when coverage is multiplied by the clip mask (texture 1).
    public static let clipMaskFlag: UInt32 = 1

    /// `Kind.rawValue`, stored as the 4-byte `uint` the shaders read. A Swift enum
    /// field would be 1 byte plus 3 undefined padding bytes.
    public var kindRaw: UInt32
    /// Screen-space bounds in pixels. For `.backdropBlur`, the integer blur box.
    public var x: Float
    public var y: Float
    public var width: Float
    public var height: Float
    /// Normalized texture UVs (`0...1`).
    public var u0: Float
    public var v0: Float
    public var u1: Float
    public var v1: Float
    /// Premultiplied sRGB color (or opacity tint for images).
    public var r: Float
    public var g: Float
    public var b: Float
    public var a: Float
    /// Scissor / clip rectangle in screen pixels. For `.backdropBlur`, the pixels written.
    public var clipX: Float
    public var clipY: Float
    public var clipW: Float
    public var clipH: Float
    /// Optional rounded corner radius (pixels).
    public var cornerRadius: Float
    /// Optional backdrop blur sigma radius (pixels).
    public var blurRadius: Float
    /// `clipMaskFlag` or 0.
    public var flags: UInt32
    /// Clip-mask texel = screen pixel + this offset (integers), when `clipMaskFlag` is set.
    public var maskOffsetX: Float
    public var maskOffsetY: Float

    public var kind: Kind {
        get { Kind(rawValue: kindRaw) ?? .solidRect }
        set { kindRaw = newValue.rawValue }
    }

    public var hasClipMask: Bool { flags & Self.clipMaskFlag != 0 }

    public init(
        kind: Kind,
        x: Float, y: Float, width: Float, height: Float,
        u0: Float = 0, v0: Float = 0, u1: Float = 1, v1: Float = 1,
        r: Float, g: Float, b: Float, a: Float,
        clip: PixelRect,
        cornerRadius: Float = 0,
        blurRadius: Float = 0
    ) {
        self.kindRaw = kind.rawValue
        self.x = x; self.y = y; self.width = width; self.height = height
        self.u0 = u0; self.v0 = v0; self.u1 = u1; self.v1 = v1
        self.r = r; self.g = g; self.b = b; self.a = a
        self.clipX = Float(clip.x)
        self.clipY = Float(clip.y)
        self.clipW = Float(clip.width)
        self.clipH = Float(clip.height)
        self.cornerRadius = cornerRadius
        self.blurRadius = blurRadius
        self.flags = 0
        self.maskOffsetX = 0
        self.maskOffsetY = 0
    }
}

/// Coalesced instanced draw batch sharing kind, scissor clip, texture and clip-mask binding.
public struct GPUBatch: Equatable, Sendable {
    public var kind: GPUQuadInstance.Kind
    public var scissor: PixelRect
    public var textureID: UInt64
    /// Texture holding the clip mask the instances sample (0 when none of them is masked).
    public var maskTextureID: UInt64
    public var instances: [GPUQuadInstance]

    public init(kind: GPUQuadInstance.Kind, scissor: PixelRect, textureID: UInt64, maskTextureID: UInt64 = 0, instances: [GPUQuadInstance]) {
        self.kind = kind
        self.scissor = scissor
        self.textureID = textureID
        self.maskTextureID = maskTextureID
        self.instances = instances
    }
}

/// Result of compiling a `DisplayList` into GPU batches.
public struct CompiledFrame: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var scale: Double
    public var batches: [GPUBatch]
    public var totalInstances: Int

    public var drawCallCount: Int { batches.count }

    public init(width: Int, height: Int, scale: Double, batches: [GPUBatch], totalInstances: Int) {
        self.width = width
        self.height = height
        self.scale = scale
        self.batches = batches
        self.totalInstances = totalInstances
    }
}

/// Compiles `PolymerRender.DisplayList` items into minimized, painter-order-preserving
/// `GPUBatch`es and encodes them through a `GPUCommandEncoder`.
///
/// Clip paths: the items' combined clip mask is made by `Canvas.clipCoverageMask` (the
/// same analytical coverage the CPU uses), packed into the path atlas, and multiplied
/// into each masked instance's coverage by the shaders (texture 1).
public final class DisplayListCompiler {
    public let glyphAtlas: GlyphAtlas
    public let pathAtlas: GlyphAtlasPage

    /// Image textures by image, with the frame that last drew each.
    private var images: [RenderImage: (id: UInt64, lastFrame: Int)] = [:]
    private var imageTextures: [UInt64: any GPUTexture] = [:]
    private var pendingImages: [UInt64: RenderImage] = [:]
    /// Bytes of the images in `images`; over `imageBudget`, the ones off screen are dropped.
    private var imageBytes = 0
    static let imageBudget = 128 << 20
    /// Rasterised paths and clip masks, kept while the path atlas has room.
    private var coverage: [CoverageKey: PlacedCoverage] = [:]
    /// Coverage that did not fit the path atlas, in its own texture; kept while drawn.
    private var ownTextures: [UInt64: any GPUTexture] = [:]
    private var coverageTextureID: UInt64 = 0
    /// The atlas ran out of room: it starts over at the next compile.
    private var atlasFull = false
    private var frame = 0
    private var nextSyntheticTextureID: UInt64 = 10_000
    private var pipelines: [GPUQuadInstance.Kind: any GPUPipeline] = [:]
    private var boundDeviceID: ObjectIdentifier?
    private var instanceBufferDeviceID: ObjectIdentifier?
    private var instanceBufferRing: [(any GPUBuffer)?] = [nil, nil, nil]
    private var instanceRingIndex = 0
    private var scratchInstances: [GPUQuadInstance] = []

    public init(
        glyphAtlas: GlyphAtlas = GlyphAtlas(),
        pathAtlasSize: Int = 1024
    ) {
        self.glyphAtlas = glyphAtlas
        self.pathAtlas = GlyphAtlasPage(pageIndex: 0, width: max(64, pathAtlasSize), height: max(64, pathAtlasSize), padding: 1)
    }

    /// What a kept coverage mask was made from.
    private enum CoverageKey: Hashable {
        /// A filled path, and where its origin falls inside a pixel: moved by whole pixels
        /// (scrolling) it has the same coverage.
        case path(Path, scale: Double, x: Double, y: Double)
        /// The combined clip of paths in window pixels, cropped to a window of this size.
        case clip([Path], width: Int, height: Int)
    }

    /// Where a coverage mask landed: the pixels it covers (relative to the path's whole-pixel
    /// origin, or to the window for a clip), its texture, top-left texel and the texture size.
    private struct PlacedCoverage {
        var rect: PixelRect
        var textureID: UInt64
        var x = 0
        var y = 0
        var textureWidth: Int
        var textureHeight: Int
        var inAtlas = false
        var lastFrame: Int
    }

    /// The kept mask for `key`, or the one `make` returns, put in the path atlas (in a texture of
    /// its own when it does not fit). Without a device an oversize mask gets a synthetic ID only.
    private func placed(_ key: CoverageKey, device: (any GPUDevice)?,
                        make: () -> (rect: PixelRect, coverage: [Float])?) -> PlacedCoverage? {
        if let index = coverage.index(forKey: key) {
            coverage.values[index].lastFrame = frame
            return coverage.values[index]
        }
        guard let (rect, values) = make() else { return nil }
        let width = rect.width, height = rect.height
        var p = PlacedCoverage(rect: rect, textureID: coverageTextureID, textureWidth: width, textureHeight: height, lastFrame: frame)
        if let packed = pathAtlas.allocate(width: width, height: height) {
            pathAtlas.writeCoverage(values, into: packed)
            p.x = packed.x; p.y = packed.y
            p.textureWidth = pathAtlas.width; p.textureHeight = pathAtlas.height
            p.inAtlas = true
        } else {
            let room = 2 * pathAtlas.padding
            if width + room <= pathAtlas.width, height + room <= pathAtlas.height { atlasFull = true }
            if let device {
                let tex = device.makeTexture(width: width, height: height, format: .r8Unorm,
                                             usage: [.sampled, .transferDst], label: "Coverage(\(width)x\(height))")
                values.map { byteClamped($0 * 255.0) }.withUnsafeBytes { raw in
                    tex.upload(bytes: raw, bytesPerRow: width, region: PixelRect(x: 0, y: 0, width: width, height: height))
                }
                ownTextures[tex.id] = tex
                p.textureID = tex.id
            } else {
                p.textureID = nextSyntheticTextureID
                nextSyntheticTextureID += 1
            }
        }
        coverage[key] = p
        return p
    }

    /// Before a frame: starts the atlas over when it is nearly full (or its texture changed),
    /// and drops the separate textures the last frame did not draw.
    private func trimCoverage(textureID: UInt64) {
        let changed = textureID != coverageTextureID
        let restart = changed || atlasFull || pathAtlas.usedArea * 4 > pathAtlas.width * pathAtlas.height * 3
        coverageTextureID = textureID
        if restart { pathAtlas.resetSkyline(); atlasFull = false }
        guard restart || !ownTextures.isEmpty else { return }
        let last = frame - 1
        coverage = coverage.filter { $0.value.inAtlas ? !restart : !changed && $0.value.lastFrame == last }
        let kept = Set(coverage.values.lazy.filter { !$0.inAtlas }.map(\.textureID))
        ownTextures = ownTextures.filter { kept.contains($0.key) }
    }

    /// Before a frame: over the budget, drops the images not drawn for a few frames.
    private func trimImages() {
        guard imageBytes > Self.imageBudget else { return }
        for (image, entry) in images where entry.lastFrame < frame - 3 {
            images[image] = nil
            imageTextures[entry.id] = nil
            pendingImages[entry.id] = nil
            imageBytes -= image.width * image.height * 4
        }
    }

    /// The clip mask for `clipPaths` exactly as `Canvas` makes it, cropped to the target.
    private func clipMask(_ clipPaths: [Path], width: Int, height: Int, device: (any GPUDevice)?) -> PlacedCoverage? {
        placed(.clip(clipPaths, width: width, height: height), device: device) {
            let m = Canvas.clipCoverageMask(for: clipPaths, width: width, height: height)
            guard m.width > 0, m.height > 0 else { return nil }
            let rect = PixelRect(x: m.left, y: m.top, width: m.width, height: m.height)
                .clamped(to: PixelRect(x: 0, y: 0, width: width, height: height))
            guard !rect.isEmpty else { return nil }
            var cropped: [Float] = []
            cropped.reserveCapacity(rect.width * rect.height)
            for y in rect.y..<(rect.y + rect.height) {
                let start = (y - m.top) * m.width + (rect.x - m.left)
                cropped.append(contentsOf: m.coverage[start..<(start + rect.width)])
            }
            return (rect, cropped)
        }
    }

    /// Compiles `list` into coalesced `GPUBatch`es while strictly preserving painter's order.
    public func compile(_ list: DisplayList, device: (any GPUDevice)? = nil) -> CompiledFrame {
        var batches: [GPUBatch] = []
        var totalInstances = 0
        let scale = list.scale
        let canvasRect = PixelRect(x: 0, y: 0, width: list.width, height: list.height)

        frame += 1
        trimCoverage(textureID: device.map { pathAtlas.attachTexture(from: $0).id } ?? 9_000)
        trimImages()

        // Clip mask of the current item (consecutive items usually share their clip paths).
        var cachedClipPaths: [Path] = []
        var cachedMask: PlacedCoverage?
        var mask: PlacedCoverage?

        func emit(_ instance: GPUQuadInstance, scissor: PixelRect, textureID: UInt64) {
            var instance = instance
            let maskTextureID = mask?.textureID ?? 0
            if let mask {
                instance.flags = GPUQuadInstance.clipMaskFlag
                instance.maskOffsetX = Float(mask.x - mask.rect.x)
                instance.maskOffsetY = Float(mask.y - mask.rect.y)
            }
            totalInstances += 1
            // Backdrop blurs act as a resolve barrier and are never merged into an existing batch.
            if instance.kind != .backdropBlur,
               let lastIdx = batches.indices.last,
               batches[lastIdx].kind == instance.kind,
               batches[lastIdx].scissor == scissor,
               batches[lastIdx].textureID == textureID,
               batches[lastIdx].maskTextureID == maskTextureID {
                batches[lastIdx].instances.append(instance)
            } else {
                batches.append(GPUBatch(kind: instance.kind, scissor: scissor, textureID: textureID,
                                        maskTextureID: maskTextureID, instances: [instance]))
            }
        }

        for item in list.items {
            guard !item.bounds.isEmpty && !item.clip.isEmpty else { continue }
            var clip = item.clip
            mask = nil
            if !item.clipPaths.isEmpty {
                if item.clipPaths != cachedClipPaths {
                    cachedClipPaths = item.clipPaths
                    cachedMask = clipMask(item.clipPaths, width: list.width, height: list.height, device: device)
                }
                guard let m = cachedMask else { continue }
                clip = clip.clamped(to: m.rect)
                guard !clip.isEmpty else { continue }
                mask = m
            }
            switch item.operation {
            case .rect(let rect, let color):
                let a = Float(color.opacity)
                guard a > 0 else { continue }
                let x = Float((rect.minX + item.origin.x) * scale)
                let y = Float((rect.minY + item.origin.y) * scale)
                let w = Float(rect.width * scale)
                let h = Float(rect.height * scale)
                guard w > 0 && h > 0 else { continue }
                let inst = GPUQuadInstance(
                    kind: .solidRect,
                    x: x, y: y, width: w, height: h,
                    r: Float(color.red) * a, g: Float(color.green) * a, b: Float(color.blue) * a, a: a,
                    clip: clip
                )
                emit(inst, scissor: clip, textureID: 0)

            case .path(let path, let color):
                let a = Float(color.opacity)
                guard a > 0, !path.isEmpty else { continue }
                let ox = item.origin.x * scale, oy = item.origin.y * scale
                let ix = ox.rounded(.down), iy = oy.rounded(.down)
                let key = CoverageKey.path(path, scale: scale, x: ox - ix, y: oy - iy)
                let made = placed(key, device: device) {
                    let t = AffineTransform(a: scale, b: 0, c: 0, d: scale, tx: ox - ix, ty: oy - iy)
                    let m = Rasterizer.rasterize(path.applying(t).flattened(tolerance: 0.01))
                    guard m.width > 0, m.height > 0, !m.coverage.isEmpty else { return nil }
                    return (PixelRect(x: m.left, y: m.top, width: m.width, height: m.height), m.coverage)
                }
                guard let spot = made else { continue }
                let rect = spot.rect
                let invW = 1.0 / Float(spot.textureWidth)
                let invH = 1.0 / Float(spot.textureHeight)
                let inst = GPUQuadInstance(
                    kind: .pathCoverage,
                    x: Float(rect.x + Int(ix)), y: Float(rect.y + Int(iy)),
                    width: Float(rect.width), height: Float(rect.height),
                    u0: Float(spot.x) * invW, v0: Float(spot.y) * invH,
                    u1: Float(spot.x + rect.width) * invW, v1: Float(spot.y + rect.height) * invH,
                    r: Float(color.red) * a, g: Float(color.green) * a, b: Float(color.blue) * a, a: a,
                    clip: clip
                )
                emit(inst, scissor: clip, textureID: spot.textureID)

            case .glyphs(let run):
                let a = Float(run.color.opacity)
                guard a > 0, !run.glyphs.isEmpty else { continue }
                let px = run.size * scale
                let ox = (run.position.x + item.origin.x) * scale
                let oy = (run.position.y + item.origin.y) * scale
                let lin = run.color.linear
                let luminance = 0.2126 * Double(lin.r) + 0.7152 * Double(lin.g) + 0.0722 * Double(lin.b)
                let pr = Float(run.color.red) * a
                let pg = Float(run.color.green) * a
                let pb = Float(run.color.blue) * a

                let (iy, _, fyQ) = glyphAtlas.quantizePosition(oy)
                let deltaY = oy - (Double(iy) + fyQ)

                for g in run.glyphs {
                    let gx = ox + g.x * scale
                    let (ix, _, fxQ) = glyphAtlas.quantizePosition(gx)
                    let deltaX = gx - (Double(ix) + fxQ)
                    let region = glyphAtlas.glyph(
                        font: run.font,
                        glyphID: g.glyph,
                        pixelSize: px,
                        fractionalX: fxQ,
                        fractionalY: fyQ,
                        luminance: luminance,
                        options: run.options
                    )
                    guard !region.isEmpty else { continue }

                    let page = glyphAtlas.pages[region.pageIndex]
                    let atlasTexID: UInt64
                    if let device {
                        atlasTexID = page.attachTexture(from: device).id
                    } else if let existing = page.texture {
                        atlasTexID = existing.id
                    } else {
                        atlasTexID = 1_000 + UInt64(region.pageIndex)
                    }

                    let qx = Float(Double(ix + region.bearingX) + deltaX)
                    let qy = Float(Double(iy + region.bearingY) + deltaY)
                    let inst = GPUQuadInstance(
                        kind: .glyph,
                        x: qx, y: qy,
                        width: Float(region.pixelRect.width),
                        height: Float(region.pixelRect.height),
                        u0: region.u0, v0: region.v0, u1: region.u1, v1: region.v1,
                        r: pr, g: pg, b: pb, a: a,
                        clip: clip
                    )
                    emit(inst, scissor: clip, textureID: atlasTexID)
                }

            case .image(let img, let rect, let opacity, _):
                let op = Float(min(max(opacity, 0.0), 1.0))
                guard op > 0, img.width > 0, img.height > 0, !rect.isEmpty else { continue }
                let texID = registerImage(img, device: device)
                let x = Float((rect.minX + item.origin.x) * scale)
                let y = Float((rect.minY + item.origin.y) * scale)
                let w = Float(rect.width * scale)
                let h = Float(rect.height * scale)
                guard w > 0 && h > 0 else { continue }
                let inst = GPUQuadInstance(
                    kind: .image,
                    x: x, y: y, width: w, height: h,
                    u0: 0, v0: 0, u1: 1, v1: 1,
                    r: op, g: op, b: op, a: op,
                    clip: clip
                )
                emit(inst, scissor: clip, textureID: texID)

            case .backdropBlur(let rect, let radius):
                // As Canvas: blur the covered box (bounds, already inside the item's clip),
                // clamped at its edges, and write it back inside the (masked) clip.
                guard radius > 0, !rect.isEmpty else { continue }
                let radii = Canvas.gaussBoxRadii(sigma: radius * scale)
                guard radii.0 > 0 || radii.1 > 0 || radii.2 > 0 else { continue }
                let box = item.bounds.clamped(to: canvasRect)
                let write = box.clamped(to: clip)
                guard !box.isEmpty, !write.isEmpty else { continue }
                let inst = GPUQuadInstance(
                    kind: .backdropBlur,
                    x: Float(box.x), y: Float(box.y), width: Float(box.width), height: Float(box.height),
                    r: 1, g: 1, b: 1, a: 1,
                    clip: write,
                    blurRadius: Float(radius * scale)
                )
                emit(inst, scissor: write, textureID: 0)
            }
        }

        if let device {
            glyphAtlas.flush(to: device)
            pathAtlas.uploadDirtyRegions()
        }

        return CompiledFrame(
            width: list.width,
            height: list.height,
            scale: list.scale,
            batches: batches,
            totalInstances: totalInstances
        )
    }

    private func registerImage(_ image: RenderImage, device: (any GPUDevice)?) -> UInt64 {
        if let index = images.index(forKey: image) {
            images.values[index].lastFrame = frame
            let id = images.values[index].id
            if let device, imageTextures[id] == nil { uploadImage(image, id: id, device: device) }
            return id
        }
        let id: UInt64
        if let device {
            let tex = makeTexture(image, device: device)
            id = tex.id
            imageTextures[id] = tex
        } else {
            id = nextSyntheticTextureID
            nextSyntheticTextureID += 1
            pendingImages[id] = image
        }
        images[image] = (id, frame)
        imageBytes += image.width * image.height * 4
        return id
    }

    private func uploadImage(_ image: RenderImage, id: UInt64, device: any GPUDevice) {
        imageTextures[id] = makeTexture(image, device: device)
        pendingImages[id] = nil
    }

    private func makeTexture(_ image: RenderImage, device: any GPUDevice) -> any GPUTexture {
        let tex = device.makeTexture(
            width: image.width,
            height: image.height,
            format: .rgba8Unorm,
            usage: [.sampled, .transferDst],
            label: "RenderImage(\(image.width)x\(image.height))"
        )
        image.bitmap.pixels.withUnsafeBytes { raw in
            tex.upload(
                bytes: raw,
                bytesPerRow: image.width * 4,
                region: PixelRect(x: 0, y: 0, width: image.width, height: image.height)
            )
        }
        return tex
    }

    private func ensurePipelines(for device: any GPUDevice) {
        let devID = ObjectIdentifier(device)
        if boundDeviceID == devID && !pipelines.isEmpty { return }
        boundDeviceID = devID
        pipelines.removeAll(keepingCapacity: true)

        // Backdrop blur has no quad pipeline: it is the encoder's `backdropBlur` pass.
        let defs: [(GPUQuadInstance.Kind, String, String, String)] = [
            (.solidRect, "PolymerSolidRect", "quadVertex", "solidRectFragment"),
            (.glyph, "PolymerGlyph", "quadVertex", "glyphFragment"),
            (.image, "PolymerImage", "quadVertex", "imageFragment"),
            (.pathCoverage, "PolymerPathCoverage", "quadVertex", "pathCoverageFragment"),
        ]
        for (kind, label, vs, fs) in defs {
            let desc = GPUPipelineDescriptor(
                label: label,
                vertexFunction: vs,
                fragmentFunction: fs,
                colorFormat: .bgra8Unorm,
                blendMode: .premultipliedAlpha
            )
            pipelines[kind] = device.makePipeline(desc)
        }
    }

    private func resolveTexture(id: UInt64, device: any GPUDevice) -> (any GPUTexture)? {
        if id == 0 { return nil }
        if let imgTex = imageTextures[id] { return imgTex }
        if let t = ownTextures[id] { return t }
        if let pending = pendingImages[id] {
            uploadImage(pending, id: id, device: device)
            return imageTextures[id]
        }
        if let pathTex = pathAtlas.texture, pathTex.id == id { return pathTex }
        for page in glyphAtlas.pages {
            if let t = page.texture, t.id == id { return t }
        }
        if id >= 1_000 && id < 1_000 + UInt64(glyphAtlas.pages.count) {
            return glyphAtlas.pages[Int(id - 1_000)].attachTexture(from: device)
        }
        return nil
    }

    /// Encodes all batches of `frame` into `encoder` using a single uploaded instance buffer.
    /// Texture 1 always holds a clip-mask texture (the path atlas unless a batch names another).
    public func encode(frame: CompiledFrame, into encoder: any GPUCommandEncoder, device: any GPUDevice) {
        ensurePipelines(for: device)
        glyphAtlas.flush(to: device)
        let pathTexture = pathAtlas.attachTexture(from: device)
        pathAtlas.uploadDirtyRegions()

        guard frame.totalInstances > 0 else {
            encoder.endEncoding()
            return
        }

        // Pack all instances into one contiguous GPU instance buffer.
        scratchInstances.removeAll(keepingCapacity: true)
        if scratchInstances.capacity < frame.totalInstances {
            scratchInstances.reserveCapacity(frame.totalInstances)
        }
        for batch in frame.batches {
            scratchInstances.append(contentsOf: batch.instances)
        }

        let byteLength = scratchInstances.count * MemoryLayout<GPUQuadInstance>.stride
        let devID = ObjectIdentifier(device)
        if instanceBufferDeviceID != devID {
            instanceBufferDeviceID = devID
            instanceBufferRing = [nil, nil, nil]
            instanceRingIndex = 0
        }
        let slot = instanceRingIndex
        instanceRingIndex = (instanceRingIndex + 1) % instanceBufferRing.count
        let instanceBuffer: any GPUBuffer
        if let existing = instanceBufferRing[slot], existing.length >= byteLength {
            instanceBuffer = existing
        } else {
            let allocBytes = max(byteLength, byteLength + byteLength / 4)
            let created = device.makeBuffer(length: allocBytes, usage: [.vertex, .instance], label: "FrameInstances[\(slot)]")
            instanceBufferRing[slot] = created
            instanceBuffer = created
        }
        scratchInstances.withUnsafeBytes { raw in
            instanceBuffer.write(raw, offset: 0)
        }

        var currentKind: GPUQuadInstance.Kind?
        var currentScissor: PixelRect?
        var currentTextureID: UInt64?
        var currentMaskID: UInt64?
        var needsBind = true
        var instanceOffset = 0

        for batch in frame.batches {
            guard !batch.instances.isEmpty else { continue }
            if batch.kind == .backdropBlur {
                for inst in batch.instances {
                    let radii = Canvas.gaussBoxRadii(sigma: Double(inst.blurRadius))
                    let maskTex = inst.hasClipMask ? resolveTexture(id: batch.maskTextureID, device: device) : nil
                    encoder.backdropBlur(GPUBackdropBlur(
                        box: PixelRect(x: Int(inst.x), y: Int(inst.y), width: Int(inst.width), height: Int(inst.height)),
                        write: PixelRect(x: Int(inst.clipX), y: Int(inst.clipY), width: Int(inst.clipW), height: Int(inst.clipH)),
                        radii: GPUBlurRadii(radii.0, radii.1, radii.2),
                        mask: maskTex,
                        maskOffsetX: Int(inst.maskOffsetX), maskOffsetY: Int(inst.maskOffsetY)
                    ))
                }
                instanceOffset += batch.instances.count
                // Bound state is undefined after a blur pass.
                needsBind = true
                continue
            }
            if needsBind {
                encoder.setVertexBuffer(instanceBuffer, offset: 0, index: 0)
                currentKind = nil; currentScissor = nil; currentTextureID = nil; currentMaskID = nil
                needsBind = false
            }
            if currentKind != batch.kind, let pipe = pipelines[batch.kind] {
                encoder.setPipeline(pipe)
                currentKind = batch.kind
            }
            if currentScissor != batch.scissor {
                encoder.setScissor(batch.scissor)
                currentScissor = batch.scissor
            }
            if currentTextureID != batch.textureID {
                let tex = resolveTexture(id: batch.textureID, device: device)
                encoder.setTexture(tex, index: 0)
                currentTextureID = batch.textureID
            }
            let maskID = batch.maskTextureID == 0 ? pathTexture.id : batch.maskTextureID
            if currentMaskID != maskID {
                encoder.setTexture(resolveTexture(id: maskID, device: device) ?? pathTexture, index: 1)
                currentMaskID = maskID
            }
            encoder.drawInstanced(
                vertexCount: 6,
                instanceCount: batch.instances.count,
                firstVertex: 0,
                firstInstance: instanceOffset
            )
            instanceOffset += batch.instances.count
        }

        encoder.endEncoding()
    }
}

// MARK: - Headless Batch Coverage Verifier Against CPU Canvas

public struct CoverageVerificationResult: Equatable, Sendable {
    public var canvasNonBackgroundPixels: Int
    public var gpuCoveredPixels: Int
    public var uncoveredCanvasPixels: Int
    public var clipViolationCount: Int

    public var allCanvasPixelsCovered: Bool {
        uncoveredCanvasPixels == 0 && clipViolationCount == 0
    }
}

/// Verifies compiled GPU batches against CPU `PolymerRender.Canvas` rendering of the exact same `DisplayList`.
public enum GPUBatchVerifier {
    public static func verify(
        displayList: DisplayList,
        compiledFrame: CompiledFrame,
        background: Color = .clear
    ) -> CoverageVerificationResult {
        let w = displayList.width
        let h = displayList.height
        guard w > 0 && h > 0 else {
            return CoverageVerificationResult(
                canvasNonBackgroundPixels: 0,
                gpuCoveredPixels: 0,
                uncoveredCanvasPixels: 0,
                clipViolationCount: 0
            )
        }

        // 1. Render reference image on CPU Canvas.
        var canvas = Canvas(width: w, height: h, scale: displayList.scale, background: background)
        canvas.draw(displayList)

        let bgA = Float(background.opacity)
        let bgR = Float(background.red) * bgA
        let bgG = Float(background.green) * bgA
        let bgB = Float(background.blue) * bgA

        // 2. Rasterize GPU batch quad coverage bounded by each batch's scissor clip.
        var gpuCovered = [Bool](repeating: false, count: w * h)
        var clipViolations = 0

        for batch in compiledFrame.batches {
            let s = batch.scissor
            let sx0 = max(0, s.x)
            let sy0 = max(0, s.y)
            let sx1 = min(w, s.x + s.width)
            let sy1 = min(h, s.y + s.height)

            for inst in batch.instances {
                // Verify instance clip metadata matches its batch scissor.
                if Int(inst.clipX.rounded()) != s.x ||
                   Int(inst.clipY.rounded()) != s.y ||
                   Int(inst.clipW.rounded()) != s.width ||
                   Int(inst.clipH.rounded()) != s.height {
                    clipViolations += 1
                }
                guard sx0 < sx1 && sy0 < sy1 else { continue }
                let x0 = max(sx0, Int(Double(inst.x).rounded(.down)))
                let y0 = max(sy0, Int(Double(inst.y).rounded(.down)))
                let x1 = min(sx1, Int(Double(inst.x + inst.width).rounded(.up)))
                let y1 = min(sy1, Int(Double(inst.y + inst.height).rounded(.up)))
                guard x0 < x1 && y0 < y1 else { continue }
                for y in y0..<y1 {
                    let row = y * w
                    for x in x0..<x1 {
                        gpuCovered[row + x] = true
                    }
                }
            }
        }

        // 3. Compare every non-background pixel produced by CPU Canvas against GPU coverage.
        var canvasNonBg = 0
        var coveredCount = 0
        var uncovered = 0
        let eps: Float = 1e-5

        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                let idx = row + x
                if gpuCovered[idx] { coveredCount += 1 }
                let p = idx * 4
                let dr = abs(canvas.pixels[p] - bgR)
                let dg = abs(canvas.pixels[p + 1] - bgG)
                let db = abs(canvas.pixels[p + 2] - bgB)
                let da = abs(canvas.pixels[p + 3] - bgA)
                if dr > eps || dg > eps || db > eps || da > eps {
                    canvasNonBg += 1
                    if !gpuCovered[idx] {
                        uncovered += 1
                    }
                }
            }
        }

        return CoverageVerificationResult(
            canvasNonBackgroundPixels: canvasNonBg,
            gpuCoveredPixels: coveredCount,
            uncoveredCanvasPixels: uncovered,
            clipViolationCount: clipViolations
        )
    }
}
