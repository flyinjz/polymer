// Metal backend for the PolymerGPU protocols. The only place Metal is imported.
// On other OSes the module holds just `MetalOffscreen`, which reports that
// Metal is unavailable, so shared code can depend on it without `#if`.
import PolymerBase
import PolymerRender
import PolymerGPU

#if os(macOS)
import Metal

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

    init(id: UInt64, texture: MTLTexture, format: GPUFormat, usage: GPUTextureUsage, label: String) {
        self.id = id; self.texture = texture; self.width = texture.width; self.height = texture.height
        self.format = format; self.usage = usage; self.label = label
    }

    public func upload(bytes: UnsafeRawBufferPointer, bytesPerRow: Int, region: PixelRect) {
        guard let base = bytes.baseAddress, !region.isEmpty,
              region.x >= 0, region.y >= 0, region.x + region.width <= width, region.y + region.height <= height,
              bytes.count >= bytesPerRow * (region.height - 1) + region.width * format.bytesPerPixel else { return }
        texture.replace(
            region: MTLRegionMake2D(region.x, region.y, region.width, region.height),
            mipmapLevel: 0, withBytes: base, bytesPerRow: bytesPerRow
        )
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
    private let encoder: MTLRenderCommandEncoder
    private let targetWidth: Int
    private let targetHeight: Int
    /// An empty scissor cannot be set in Metal; draws are skipped until the next non-empty one.
    private var scissorEmpty = false
    private var ended = false

    init(encoder: MTLRenderCommandEncoder, viewport: PixelRect, targetWidth: Int, targetHeight: Int, sampler: MTLSamplerState) {
        self.encoder = encoder
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
        encoder.setViewport(MTLViewport(
            originX: Double(viewport.x), originY: Double(viewport.y),
            width: Double(viewport.width), height: Double(viewport.height), znear: 0, zfar: 1
        ))
        var uniforms = GPUShaderUniforms(viewportWidth: Float(viewport.width), viewportHeight: Float(viewport.height))
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<GPUShaderUniforms>.stride, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)
    }

    public func setPipeline(_ pipeline: any GPUPipeline) {
        guard !ended, let p = pipeline as? MetalGPUPipeline else { return }
        encoder.setRenderPipelineState(p.state)
    }

    public func setScissor(_ rect: PixelRect) {
        guard !ended else { return }
        let x0 = min(max(rect.x, 0), targetWidth), y0 = min(max(rect.y, 0), targetHeight)
        let x1 = min(max(rect.x + rect.width, x0), targetWidth), y1 = min(max(rect.y + rect.height, y0), targetHeight)
        scissorEmpty = x1 <= x0 || y1 <= y0
        if !scissorEmpty {
            encoder.setScissorRect(MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        }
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

    public func endEncoding() {
        guard !ended else { return }
        ended = true
        encoder.endEncoding()
    }
}

/// `GPUDevice` on Metal. Render passes must name a render-target texture made by
/// this device (`targetTextureID`); presenting to a window is not wired yet.
public final class MetalGPUDevice: GPUDevice {
    public let name: String
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let sampler: MTLSamplerState
    private var nextID: UInt64 = 1
    private var commandBuffer: MTLCommandBuffer?
    private var lastCommitted: MTLCommandBuffer?
    private struct WeakTexture { weak var texture: MetalGPUTexture? }
    private var renderTargets: [UInt64: WeakTexture] = [:]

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
        // Render targets stay on the GPU (read back by blit); uploadable textures are CPU-visible.
        if usage.contains(.renderTarget) {
            desc.storageMode = .private
        } else {
            desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        }
        guard let tex = device.makeTexture(descriptor: desc) else {
            preconditionFailure("MetalGPUDevice: could not make a \(width)x\(height) texture (\(label)); check the size is within the GPU limit")
        }
        tex.label = label
        let t = MetalGPUTexture(id: allocateID(), texture: tex, format: format, usage: usage, label: label)
        if usage.contains(.renderTarget) {
            renderTargets = renderTargets.filter { $0.value.texture != nil }
            renderTargets[t.id] = WeakTexture(texture: t)
        }
        return t
    }

    public func makePipeline(_ descriptor: GPUPipelineDescriptor) -> any GPUPipeline {
        guard let vs = library.makeFunction(name: descriptor.vertexFunction),
              let fs = library.makeFunction(name: descriptor.fragmentFunction) else {
            preconditionFailure("MetalGPUDevice: pipeline \(descriptor.label) names \(descriptor.vertexFunction)/\(descriptor.fragmentFunction), which GPUShaderSources.metalMSL does not define; available: \(library.functionNames.sorted())")
        }
        let pd = MTLRenderPipelineDescriptor()
        pd.label = descriptor.label
        pd.vertexFunction = vs
        pd.fragmentFunction = fs
        let att = pd.colorAttachments[0]!
        att.pixelFormat = Self.pixelFormat(descriptor.colorFormat)
        switch descriptor.blendMode {
        case .opaque:
            att.isBlendingEnabled = false
        case .premultipliedAlpha, .straightAlpha:
            att.isBlendingEnabled = true
            let src: MTLBlendFactor = descriptor.blendMode == .premultipliedAlpha ? .one : .sourceAlpha
            att.sourceRGBBlendFactor = src
            att.sourceAlphaBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let state: MTLRenderPipelineState
        do {
            state = try device.makeRenderPipelineState(descriptor: pd)
        } catch {
            preconditionFailure("MetalGPUDevice: pipeline \(descriptor.label) failed to build: \(error)")
        }
        return MetalGPUPipeline(id: allocateID(), descriptor: descriptor, state: state)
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
        return MetalGPUCommandEncoder(
            encoder: enc, viewport: pass.viewport,
            targetWidth: target.width, targetHeight: target.height, sampler: sampler
        )
    }

    private func currentCommandBuffer() -> MTLCommandBuffer {
        if let cb = commandBuffer { return cb }
        guard let cb = queue.makeCommandBuffer() else {
            preconditionFailure("MetalGPUDevice: the command queue could not make a command buffer")
        }
        commandBuffer = cb
        return cb
    }

    public func submit() {
        guard let cb = commandBuffer else { return }
        cb.commit()
        lastCommitted = cb
        commandBuffer = nil
    }

    /// Blocks until everything submitted so far has finished on the GPU.
    public func waitUntilIdle() {
        lastCommitted?.waitUntilCompleted()
    }

    /// Reads a texture back as tightly packed rows in its own format; waits for submitted work.
    public func readPixels(_ texture: any GPUTexture) -> [UInt8] {
        guard let t = texture as? MetalGPUTexture else { return [] }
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
        let bgra = device.readPixels(target)
        guard bgra.count == list.width * list.height * 4 else { return nil }
        // Premultiplied BGRA to straight RGBA, as Canvas.bitmap does.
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
        return Bitmap(width: list.width, height: list.height, pixels: out)
    }
}

#else

public enum MetalOffscreen {
    /// Metal exists only on Apple platforms; elsewhere this is always nil.
    public static func render(_ list: DisplayList, background: Color = .clear) -> Bitmap? { nil }
}

#endif
