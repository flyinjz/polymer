// Metal backend for the PolymerGPU protocols. The only place Metal is imported.
// On other OSes the module holds just `MetalOffscreen`, which reports that
// Metal is unavailable, so shared code can depend on it without `#if`.
import PolymerBase
import PolymerRender
import PolymerGPU

#if os(macOS) || os(iOS)
import Metal
import QuartzCore
import Dispatch

/// Registers Metal with `GPUBackends`; the macOS and iOS backend installs call this once.
public enum MetalBackend {
    public static func register() {
        GPUBackends.register(GPUBackend(
            name: "Metal",
            priority: 100,
            makeDevice: { MetalGPUDevice() },
            makeSurface: { device, handle, width, height in
                guard let metal = device as? MetalGPUDevice else { return nil }
                let layer = Unmanaged<CAMetalLayer>.fromOpaque(handle).takeUnretainedValue()
                return MetalGPUSurface(device: metal, layer: layer, width: width, height: height)
            }
        ))
    }
}

public final class MetalGPUBuffer: GPUBuffer {
    public let id: UInt64
    public let length: Int
    public let usage: GPUBufferUsage
    public let label: String
    let buffer: MTLBuffer

    init(id: UInt64, buffer: MTLBuffer, length: Int, usage: GPUBufferUsage, label: String) {
        self.id = id; self.buffer = buffer; self.length = length; self.usage = usage; self.label = label
    }

    public func contents() -> UnsafeMutableRawPointer? { buffer.contents() }

    public func write(_ bytes: UnsafeRawBufferPointer, offset: Int) {
        guard let src = bytes.baseAddress, offset >= 0, offset + bytes.count <= length else { return }
        buffer.contents().advanced(by: offset).copyMemory(from: src, byteCount: bytes.count)
    }
}

public final class MetalGPUTexture: GPUTexture {
    public let id: UInt64
    public let width: Int
    public let height: Int
    public let format: GPUFormat
    public let usage: GPUTextureUsage
    public let label: String
    let texture: MTLTexture
    private weak var owner: MetalGPUDevice?

    init(id: UInt64, texture: MTLTexture, format: GPUFormat, usage: GPUTextureUsage, label: String, owner: MetalGPUDevice) {
        self.id = id; self.texture = texture; self.width = texture.width; self.height = texture.height
        self.format = format; self.usage = usage; self.label = label; self.owner = owner
    }

    /// Queued on the GPU ahead of the frame being encoded, so it never races a frame
    /// still reading this texture.
    public func upload(bytes: UnsafeRawBufferPointer, bytesPerRow: Int, region: PixelRect) {
        guard bytes.baseAddress != nil, !region.isEmpty,
              region.x >= 0, region.y >= 0, region.x + region.width <= width, region.y + region.height <= height,
              bytes.count >= bytesPerRow * (region.height - 1) + region.width * format.bytesPerPixel else { return }
        owner?.stageUpload(bytes, bytesPerRow: bytesPerRow, region: region, into: texture, bytesPerPixel: format.bytesPerPixel)
    }
}

public final class MetalGPUPipeline: GPUPipeline {
    public let id: UInt64
    public let descriptor: GPUPipelineDescriptor
    let state: MTLRenderPipelineState

    init(id: UInt64, descriptor: GPUPipelineDescriptor, state: MTLRenderPipelineState) {
        self.id = id; self.descriptor = descriptor; self.state = state
    }
}

public final class MetalGPUCommandEncoder: GPUCommandEncoder {
    private unowned let device: MetalGPUDevice
    private let commandBuffer: MTLCommandBuffer
    private let target: MTLTexture
    private let viewport: PixelRect
    private var encoder: MTLRenderCommandEncoder
    /// An empty scissor cannot be set in Metal; draws are skipped until the next non-empty one.
    private var scissorEmpty = false
    private var ended = false

    init(device: MetalGPUDevice, commandBuffer: MTLCommandBuffer, encoder: MTLRenderCommandEncoder,
         target: MTLTexture, viewport: PixelRect) {
        self.device = device
        self.commandBuffer = commandBuffer
        self.encoder = encoder
        self.target = target
        self.viewport = viewport
        applyPassState()
    }

    private func applyPassState() {
        encoder.setViewport(MTLViewport(
            originX: Double(viewport.x), originY: Double(viewport.y),
            width: Double(viewport.width), height: Double(viewport.height), znear: 0, zfar: 1
        ))
        var uniforms = GPUShaderUniforms(viewportWidth: Float(viewport.width), viewportHeight: Float(viewport.height))
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<GPUShaderUniforms>.stride, index: 1)
        encoder.setFragmentSamplerState(device.sampler, index: 0)
        scissorEmpty = false
    }

    public func setPipeline(_ pipeline: any GPUPipeline) {
        guard !ended, let p = pipeline as? MetalGPUPipeline else { return }
        encoder.setRenderPipelineState(p.state)
    }

    public func setScissor(_ rect: PixelRect) {
        guard !ended else { return }
        if let r = Self.clampedScissor(rect, target) {
            scissorEmpty = false
            encoder.setScissorRect(r)
        } else {
            scissorEmpty = true
        }
    }

    static func clampedScissor(_ rect: PixelRect, _ target: MTLTexture) -> MTLScissorRect? {
        let x0 = min(max(rect.x, 0), target.width), y0 = min(max(rect.y, 0), target.height)
        let x1 = min(max(rect.x + rect.width, x0), target.width), y1 = min(max(rect.y + rect.height, y0), target.height)
        guard x1 > x0, y1 > y0 else { return nil }
        return MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    public func setVertexBuffer(_ buffer: any GPUBuffer, offset: Int, index: Int) {
        guard !ended, let b = buffer as? MetalGPUBuffer else { return }
        encoder.setVertexBuffer(b.buffer, offset: offset, index: index)
    }

    public func setTexture(_ texture: (any GPUTexture)?, index: Int) {
        guard !ended else { return }
        encoder.setFragmentTexture((texture as? MetalGPUTexture)?.texture, index: index)
    }

    public func drawInstanced(vertexCount: Int, instanceCount: Int, firstVertex: Int, firstInstance: Int) {
        guard !ended, !scissorEmpty, vertexCount > 0, instanceCount > 0 else { return }
        encoder.drawPrimitives(
            type: .triangle, vertexStart: firstVertex, vertexCount: vertexCount,
            instanceCount: instanceCount, baseInstance: firstInstance
        )
    }

    /// Ends the pass, copies the box out, runs the box passes in float scratch textures,
    /// then resumes the pass (load) with a resolve draw that writes the result back.
    public func backdropBlur(_ blur: GPUBackdropBlur) {
        guard !ended else { return }
        let full = PixelRect(x: 0, y: 0, width: target.width, height: target.height)
        let box = blur.box.clamped(to: full)
        guard !box.isEmpty, let writeScissor = Self.clampedScissor(blur.write.clamped(to: box), target) else { return }
        let radii = blur.radii.all.filter { $0 > 0 }
        guard !radii.isEmpty else { return }
        encoder.endEncoding()

        let scratch = device.blurScratch(width: box.width, height: box.height, targetFormat: target.pixelFormat)
        guard let blit = commandBuffer.makeBlitCommandEncoder() else {
            preconditionFailure("MetalGPUDevice: could not begin a blit pass for backdrop blur")
        }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: box.x, y: box.y, z: 0),
                  sourceSize: MTLSize(width: box.width, height: box.height, depth: 1),
                  to: scratch.original, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()

        var params = GPUBlurParams(box: box, maskOffsetX: blur.maskOffsetX, maskOffsetY: blur.maskOffsetY,
                                   hasMask: blur.mask != nil)
        var source = scratch.original
        for r in radii {
            for (horizontal, dest) in [(true, scratch.a), (false, scratch.b)] {
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = dest
                rp.colorAttachments[0].loadAction = .dontCare
                rp.colorAttachments[0].storeAction = .store
                guard let pass = commandBuffer.makeRenderCommandEncoder(descriptor: rp) else {
                    preconditionFailure("MetalGPUDevice: could not begin a backdrop blur pass")
                }
                pass.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(box.width), height: Double(box.height), znear: 0, zfar: 1))
                pass.setScissorRect(MTLScissorRect(x: 0, y: 0, width: box.width, height: box.height))
                pass.setRenderPipelineState(device.blurBoxPipeline)
                params.radius = Int32(r)
                params.horizontal = horizontal ? 1 : 0
                pass.setFragmentBytes(&params, length: MemoryLayout<GPUBlurParams>.stride, index: 0)
                pass.setFragmentTexture(source, index: 0)
                pass.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                pass.endEncoding()
                source = dest
            }
        }

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .load
        rp.colorAttachments[0].storeAction = .store
        guard let resume = commandBuffer.makeRenderCommandEncoder(descriptor: rp) else {
            preconditionFailure("MetalGPUDevice: could not resume the render pass after backdrop blur")
        }
        resume.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: 0, zfar: 1))
        resume.setScissorRect(writeScissor)
        resume.setRenderPipelineState(device.blurResolvePipeline(format: target.pixelFormat))
        resume.setFragmentBytes(&params, length: MemoryLayout<GPUBlurParams>.stride, index: 0)
        resume.setFragmentTexture(source, index: 0)
        resume.setFragmentTexture(scratch.original, index: 1)
        resume.setFragmentTexture((blur.mask as? MetalGPUTexture)?.texture ?? scratch.original, index: 2)
        resume.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder = resume
        applyPassState()
    }

    public func endEncoding() {
        guard !ended else { return }
        ended = true
        encoder.endEncoding()
    }
}

/// `GPUDevice` on Metal. Render passes must name a render-target texture made by
/// this device (`targetTextureID`); presenting to a window is not wired yet.
///
/// Frames: the first upload or pass after `submit()` starts a frame, waiting while
/// `maxFramesInFlight` earlier frames are still on the GPU. Each frame has an upload
/// command buffer, queued before the frame's own, holding every texture upload as a
/// blit from that frame's staging buffer; the staging buffer is reused only after its
/// frame completed. So uploads never race a frame still reading the textures.
public final class MetalGPUDevice: GPUDevice {
    public static let maxFramesInFlight = 3

    public let name: String
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    let sampler: MTLSamplerState
    private var nextID: UInt64 = 1
    private var commandBuffer: MTLCommandBuffer?
    private var lastCommitted: MTLCommandBuffer?
    private struct WeakTexture { weak var texture: MetalGPUTexture? }
    private var renderTargets: [UInt64: WeakTexture] = [:]

    private let inFlight = DispatchSemaphore(value: MetalGPUDevice.maxFramesInFlight)
    private var frameSlot = 0
    private var staging: [MTLBuffer?] = Array(repeating: nil, count: MetalGPUDevice.maxFramesInFlight)
    private var stagingOffset = 0
    private var uploadBuffer: MTLCommandBuffer?
    private var uploadBlit: MTLBlitCommandEncoder?

    private var blurBoxState: MTLRenderPipelineState?
    private var blurResolveStates: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var scratch: (original: MTLTexture, a: MTLTexture, b: MTLTexture)?

    /// The system default Metal device, or nil where there is none.
    public convenience init?() {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        self.init(device: device)
    }

    public init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: GPUShaderSources.metalMSL, options: nil) else { return nil }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: sd) else { return nil }
        self.device = device
        self.queue = queue
        self.library = library
        self.sampler = sampler
        self.name = device.name
    }

    deinit {
        // Let in-flight frames finish before their semaphore goes away.
        lastCommitted?.waitUntilCompleted()
    }

    private func allocateID() -> UInt64 {
        defer { nextID += 1 }
        return nextID
    }

    public func makeBuffer(length: Int, usage: GPUBufferUsage, label: String) -> any GPUBuffer {
        // Metal cannot make a zero-length buffer; keep the reported length as asked.
        guard let buf = device.makeBuffer(length: max(16, length), options: .storageModeShared) else {
            preconditionFailure("MetalGPUDevice: could not allocate a \(length)-byte buffer (\(label)); the GPU is out of memory")
        }
        buf.label = label
        return MetalGPUBuffer(id: allocateID(), buffer: buf, length: max(0, length), usage: usage, label: label)
    }

    public func makeTexture(width: Int, height: Int, format: GPUFormat, usage: GPUTextureUsage, label: String) -> any GPUTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat(format), width: max(1, width), height: max(1, height), mipmapped: false
        )
        var mtlUsage: MTLTextureUsage = []
        if usage.contains(.sampled) { mtlUsage.insert(.shaderRead) }
        if usage.contains(.renderTarget) { mtlUsage.insert(.renderTarget) }
        desc.usage = mtlUsage.isEmpty ? .shaderRead : mtlUsage
        // Uploads are GPU blits and readback is a blit, so every texture lives on the GPU.
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else {
            preconditionFailure("MetalGPUDevice: could not make a \(width)x\(height) texture (\(label)); check the size is within the GPU limit")
        }
        tex.label = label
        let t = MetalGPUTexture(id: allocateID(), texture: tex, format: format, usage: usage, label: label, owner: self)
        if usage.contains(.renderTarget) {
            renderTargets = renderTargets.filter { $0.value.texture != nil }
            renderTargets[t.id] = WeakTexture(texture: t)
        }
        return t
    }

    func wrapRenderTarget(_ texture: MTLTexture, format: GPUFormat = .bgra8Unorm, label: String = "Drawable") -> MetalGPUTexture {
        let t = MetalGPUTexture(id: allocateID(), texture: texture, format: format, usage: [.renderTarget, .sampled], label: label, owner: self)
        renderTargets = renderTargets.filter { $0.value.texture != nil }
        renderTargets[t.id] = WeakTexture(texture: t)
        return t
    }

    public func makePipeline(_ descriptor: GPUPipelineDescriptor) -> any GPUPipeline {
        let state = makeState(label: descriptor.label, vertex: descriptor.vertexFunction, fragment: descriptor.fragmentFunction,
                              format: Self.pixelFormat(descriptor.colorFormat), blend: descriptor.blendMode)
        return MetalGPUPipeline(id: allocateID(), descriptor: descriptor, state: state)
    }

    private func makeState(label: String, vertex: String, fragment: String, format: MTLPixelFormat,
                           blend: GPUBlendMode) -> MTLRenderPipelineState {
        guard let vs = library.makeFunction(name: vertex), let fs = library.makeFunction(name: fragment) else {
            preconditionFailure("MetalGPUDevice: pipeline \(label) names \(vertex)/\(fragment), which GPUShaderSources.metalMSL does not define; available: \(library.functionNames.sorted())")
        }
        let pd = MTLRenderPipelineDescriptor()
        pd.label = label
        pd.vertexFunction = vs
        pd.fragmentFunction = fs
        let att = pd.colorAttachments[0]!
        att.pixelFormat = format
        switch blend {
        case .opaque:
            att.isBlendingEnabled = false
        case .premultipliedAlpha, .straightAlpha:
            att.isBlendingEnabled = true
            let src: MTLBlendFactor = blend == .premultipliedAlpha ? .one : .sourceAlpha
            att.sourceRGBBlendFactor = src
            att.sourceAlphaBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        do {
            return try device.makeRenderPipelineState(descriptor: pd)
        } catch {
            preconditionFailure("MetalGPUDevice: pipeline \(label) failed to build: \(error)")
        }
    }

    var blurBoxPipeline: MTLRenderPipelineState {
        if let s = blurBoxState { return s }
        let s = makeState(label: "PolymerBlurBox", vertex: "blurVertex", fragment: "blurBoxFragment",
                          format: .rgba32Float, blend: .opaque)
        blurBoxState = s
        return s
    }

    func blurResolvePipeline(format: MTLPixelFormat) -> MTLRenderPipelineState {
        if let s = blurResolveStates[format] { return s }
        let s = makeState(label: "PolymerBlurResolve", vertex: "blurVertex", fragment: "blurResolveFragment",
                          format: format, blend: .opaque)
        blurResolveStates[format] = s
        return s
    }

    /// Scratch textures for backdrop blur, grown to fit and shared by every blur (Metal
    /// orders the passes that use them, so reuse needs no fence).
    func blurScratch(width: Int, height: Int, targetFormat: MTLPixelFormat) -> (original: MTLTexture, a: MTLTexture, b: MTLTexture) {
        if let s = scratch, s.original.width >= width, s.original.height >= height, s.original.pixelFormat == targetFormat {
            return s
        }
        let w = max(width, scratch?.original.width ?? 0), h = max(height, scratch?.original.height ?? 0)
        func make(_ format: MTLPixelFormat, _ usage: MTLTextureUsage, _ label: String) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = .private
            guard let t = device.makeTexture(descriptor: d) else {
                preconditionFailure("MetalGPUDevice: could not make a \(w)x\(h) backdrop blur texture")
            }
            t.label = label
            return t
        }
        let s = (original: make(targetFormat, [.shaderRead], "BlurOriginal"),
                 a: make(.rgba32Float, [.shaderRead, .renderTarget], "BlurA"),
                 b: make(.rgba32Float, [.shaderRead, .renderTarget], "BlurB"))
        scratch = s
        return s
    }

    public func makeCommandEncoder(pass: GPURenderPassDescriptor) -> any GPUCommandEncoder {
        guard let id = pass.targetTextureID, let target = renderTargets[id]?.texture else {
            preconditionFailure("MetalGPUDevice: a render pass needs targetTextureID set to a texture made with usage .renderTarget by this device")
        }
        let rp = MTLRenderPassDescriptor()
        let att = rp.colorAttachments[0]!
        att.texture = target.texture
        switch pass.loadAction {
        case .dontCare: att.loadAction = .dontCare
        case .load: att.loadAction = .load
        case .clear(let c):
            att.loadAction = .clear
            // Targets hold premultiplied colour.
            att.clearColor = MTLClearColor(red: c.red * c.opacity, green: c.green * c.opacity, blue: c.blue * c.opacity, alpha: c.opacity)
        }
        att.storeAction = pass.storeAction == .store ? .store : .dontCare
        let cb = currentCommandBuffer()
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else {
            preconditionFailure("MetalGPUDevice: could not begin a render pass on \(target.label)")
        }
        return MetalGPUCommandEncoder(device: self, commandBuffer: cb, encoder: enc, target: target.texture, viewport: pass.viewport)
    }

    /// Starts a frame if none is open: waits for a free in-flight slot, then opens the
    /// upload command buffer (queued first) and the frame's command buffer.
    private func beginFrameIfNeeded() {
        guard commandBuffer == nil else { return }
        inFlight.wait()
        frameSlot = (frameSlot + 1) % Self.maxFramesInFlight
        stagingOffset = 0
        guard let upload = queue.makeCommandBuffer(), let cb = queue.makeCommandBuffer() else {
            preconditionFailure("MetalGPUDevice: the command queue could not make a command buffer")
        }
        upload.label = "PolymerUploads"
        upload.enqueue()
        uploadBuffer = upload
        commandBuffer = cb
    }

    private func currentCommandBuffer() -> MTLCommandBuffer {
        beginFrameIfNeeded()
        return commandBuffer!
    }

    /// Copies `bytes` into this frame's staging buffer and queues a blit into `texture`.
    func stageUpload(_ bytes: UnsafeRawBufferPointer, bytesPerRow: Int, region: PixelRect, into texture: MTLTexture, bytesPerPixel: Int) {
        guard let src = bytes.baseAddress else { return }
        beginFrameIfNeeded()
        let rowBytes = region.width * bytesPerPixel
        let length = rowBytes * region.height
        var offset = (stagingOffset + 15) & ~15
        var buffer = staging[frameSlot]
        if buffer == nil || offset + length > buffer!.length {
            // A larger buffer for this slot; blits already encoded keep the old one alive.
            let size = max(length, (buffer?.length ?? 0) * 2, 1 << 20)
            guard let b = device.makeBuffer(length: size, options: [.storageModeShared, .cpuCacheModeWriteCombined]) else {
                preconditionFailure("MetalGPUDevice: could not allocate a \(size)-byte upload buffer")
            }
            b.label = "PolymerStaging[\(frameSlot)]"
            staging[frameSlot] = b
            buffer = b
            offset = 0
        }
        let dst = buffer!.contents().advanced(by: offset)
        for row in 0..<region.height {
            dst.advanced(by: row * rowBytes).copyMemory(from: src.advanced(by: row * bytesPerRow), byteCount: rowBytes)
        }
        stagingOffset = offset + length
        if uploadBlit == nil { uploadBlit = uploadBuffer!.makeBlitCommandEncoder() }
        uploadBlit!.copy(from: buffer!, sourceOffset: offset, sourceBytesPerRow: rowBytes,
                         sourceBytesPerImage: length, sourceSize: MTLSize(width: region.width, height: region.height, depth: 1),
                         to: texture, destinationSlice: 0, destinationLevel: 0,
                         destinationOrigin: MTLOrigin(x: region.x, y: region.y, z: 0))
    }

    /// Commits the frame: its uploads, then its passes. Returns at once; the slot frees on completion.
    public func submit() {
        submit(presenting: nil)
    }

    func submit(presenting drawable: (any MTLDrawable)?) {
        guard let cb = commandBuffer, let upload = uploadBuffer else { return }
        uploadBlit?.endEncoding()
        uploadBlit = nil
        upload.commit()
        if let drawable { cb.present(drawable) }
        let semaphore = inFlight
        cb.addCompletedHandler { _ in semaphore.signal() }
        cb.commit()
        lastCommitted = cb
        commandBuffer = nil
        uploadBuffer = nil
    }

    /// Blocks until everything submitted so far has finished on the GPU.
    public func waitUntilIdle() {
        lastCommitted?.waitUntilCompleted()
    }

    /// Reads a texture back as tightly packed rows in its own format; submits the open frame and waits.
    public func readPixels(_ texture: any GPUTexture) -> [UInt8] {
        guard let t = texture as? MetalGPUTexture else { return [] }
        submit()
        let rowBytes = t.width * t.format.bytesPerPixel
        let length = rowBytes * t.height
        guard let buf = device.makeBuffer(length: length, options: .storageModeShared),
              let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return [] }
        blit.copy(
            from: t.texture, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1),
            to: buf, destinationOffset: 0, destinationBytesPerRow: rowBytes, destinationBytesPerImage: length
        )
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        return Array(UnsafeRawBufferPointer(start: buf.contents(), count: length))
    }

    /// Reads a `.bgra8Unorm` target back as a straight-alpha RGBA bitmap, as `Canvas.bitmap`.
    public func readBitmap(_ texture: any GPUTexture) -> Bitmap? {
        guard texture.format == .bgra8Unorm else { return nil }
        let bgra = readPixels(texture)
        guard bgra.count == texture.width * texture.height * 4 else { return nil }
        var out = [UInt8](repeating: 0, count: bgra.count)
        for i in stride(from: 0, to: bgra.count, by: 4) {
            let a = Int(bgra[i + 3])
            if a > 0 {
                out[i] = UInt8(min(255, (Int(bgra[i + 2]) * 255 + a / 2) / a))
                out[i + 1] = UInt8(min(255, (Int(bgra[i + 1]) * 255 + a / 2) / a))
                out[i + 2] = UInt8(min(255, (Int(bgra[i]) * 255 + a / 2) / a))
            }
            out[i + 3] = UInt8(a)
        }
        return Bitmap(width: texture.width, height: texture.height, pixels: out)
    }

    static func pixelFormat(_ f: GPUFormat) -> MTLPixelFormat {
        switch f {
        case .bgra8Unorm: return .bgra8Unorm
        case .rgba8Unorm: return .rgba8Unorm
        case .r8Unorm: return .r8Unorm
        case .rgba16Float: return .rgba16Float
        }
    }
}

public enum MetalOffscreen {
    /// The default Metal device, or nil without Metal.
    public static func makeDevice() -> (any GPUDevice)? { MetalGPUDevice() }
    /// Reads a texture of a `makeDevice()` device back as straight-alpha RGBA.
    public static func readBitmap(_ device: any GPUDevice, _ texture: any GPUTexture) -> Bitmap? {
        (device as? MetalGPUDevice)?.readBitmap(texture)
    }

    /// Renders `list` through `DisplayListCompiler` on the default Metal device into an
    /// offscreen texture and returns it as a straight-alpha RGBA bitmap, or nil without Metal.
    public static func render(_ list: DisplayList, background: Color = .clear) -> Bitmap? {
        guard list.width > 0, list.height > 0, let device = MetalGPUDevice() else { return nil }
        let compiler = DisplayListCompiler()
        let frame = compiler.compile(list, device: device)
        let target = device.makeTexture(
            width: list.width, height: list.height, format: .bgra8Unorm,
            usage: [.renderTarget, .transferSrc], label: "MetalOffscreenTarget"
        )
        let encoder = device.makeCommandEncoder(pass: GPURenderPassDescriptor(
            viewport: PixelRect(x: 0, y: 0, width: list.width, height: list.height),
            loadAction: .clear(background), targetTextureID: target.id
        ))
        compiler.encode(frame: frame, into: encoder, device: device)
        device.submit()
        return device.readBitmap(target)
    }

}

/// Metal `GPUSurface` presenting directly into a window's `CAMetalLayer`.
@MainActor
public final class MetalGPUSurface: GPUSurface {
    private let device: MetalGPUDevice
    private let layer: CAMetalLayer
    public private(set) var width: Int
    public private(set) var height: Int

    public init(device: MetalGPUDevice, layer: CAMetalLayer, width: Int, height: Int) {
        self.device = device
        self.layer = layer
        self.width = max(1, width)
        self.height = max(1, height)
        layer.device = device.device
        layer.pixelFormat = .bgra8Unorm
        // backdropBlur reads the render target; framebufferOnly must be false.
        layer.framebufferOnly = false
        #if os(macOS)
        layer.displaySyncEnabled = true
        #endif
        layer.drawableSize = CGSize(width: self.width, height: self.height)
    }

    public func resize(width: Int, height: Int) {
        let w = max(1, width), h = max(1, height)
        guard w != self.width || h != self.height else { return }
        self.width = w
        self.height = h
        layer.drawableSize = CGSize(width: w, height: h)
    }

    public func present(list: DisplayList, background: Color, compiler: DisplayListCompiler) -> Bool {
        guard list.width > 0, list.height > 0 else { return false }
        if list.width != width || list.height != height { resize(width: list.width, height: list.height) }
        guard let drawable = layer.nextDrawable() else { return false }
        let target = device.wrapRenderTarget(drawable.texture, format: .bgra8Unorm, label: "MetalDrawable")
        let frame = compiler.compile(list, device: device)
        let encoder = device.makeCommandEncoder(pass: GPURenderPassDescriptor(
            viewport: PixelRect(x: 0, y: 0, width: list.width, height: list.height),
            loadAction: .clear(background),
            targetTextureID: target.id
        ))
        compiler.encode(frame: frame, into: encoder, device: device)
        device.submit(presenting: drawable)
        return true
    }
}

#else

/// Metal exists only on Apple platforms; elsewhere registering does nothing.
public enum MetalBackend {
    public static func register() {}
}

public enum MetalOffscreen {
    /// Metal exists only on Apple platforms; elsewhere this is always nil.
    public static func makeDevice() -> (any GPUDevice)? { nil }
    public static func readBitmap(_ device: any GPUDevice, _ texture: any GPUTexture) -> Bitmap? { nil }

    /// Metal exists only on Apple platforms; elsewhere this is always nil.
    public static func render(_ list: DisplayList, background: Color = .clear) -> Bitmap? { nil }
}

#endif
