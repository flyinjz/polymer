// UNVERIFIED: written without a Windows compiler. The first Windows build must compile
// and run `polymer check gpu.d3d12`; expect small fixes in WinSDK import details.
//
// Direct3D 12 backend for the PolymerGPU protocols. The only place D3D12 is imported.
// COM is called through the C vtables WinSDK imports (`p.pointee.lpVtbl!.pointee.M!(p, ...)`).
// GUIDs and the few macros used are spelled out, so nothing depends on dxguid.lib or on
// which macros the importer keeps.
//
// Frames: the first upload or pass after `submit()` opens a frame on one of
// `maxFramesInFlight` slots, first waiting on the slot's fence. Uploads are copies from
// the slot's upload ring recorded in the frame's command list ahead of the draws that
// use them; resources dropped by Swift are released only after the GPU passed the frame
// that last used them. Off Windows the module holds only stubs.
import PolymerBase
import PolymerRender
import PolymerGPU

#if os(Windows)
import WinSDK
// DirectX is an explicit submodule of WinSDK: `import WinSDK` alone leaves it out.
// Direct3D11 owns DXGI and d3dcommon (DXGI_FORMAT, ID3DBlob, IDXGIFactory4).
import WinSDK.DirectX.Direct3D11
import WinSDK.DirectX.Direct3D12
import WinSDK.DirectX._DXGI
import WinSDK.DirectX.D3DCompiler

/// Registers Direct3D 12 with `GPUBackends`; the Windows backend install calls this once.
public enum D3D12Backend {
    public static func register() {
        GPUBackends.register(GPUBackend(
            name: "Direct3D 12",
            priority: 100,
            makeDevice: { D3D12GPUDevice() },
            makeSurface: { device, handle, width, height in
                guard let d3d = device as? D3D12GPUDevice else { return nil }
                let hwnd = HWND(bitPattern: Int(bitPattern: handle))
                guard let hwnd, let swap = D3D12SwapChain(device: d3d, window: hwnd, width: width, height: height) else { return nil }
                return D3D12GPUSurface(device: d3d, swapChain: swap)
            }
        ))
    }
}

// MARK: - Constants

enum D3D {
    static func hr(_ v: UInt32) -> HRESULT { HRESULT(bitPattern: v) }
    static let notFound = hr(0x887A_0002)              // DXGI_ERROR_NOT_FOUND
    static let allSubresources: UInt32 = 0xFFFF_FFFF   // D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES
    static let defaultComponentMapping: UInt32 = 0x1688 // D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING
    static let pitchAlignment = 256                    // D3D12_TEXTURE_DATA_PITCH_ALIGNMENT
    static let placementAlignment = 512                // D3D12_TEXTURE_DATA_PLACEMENT_ALIGNMENT
    static let compileOptimizationLevel3: UInt32 = 1 << 15 // D3DCOMPILE_OPTIMIZATION_LEVEL3
    static let infinite: DWORD = 0xFFFF_FFFF
    static let adapterFlagSoftware: UInt32 = 2         // DXGI_ADAPTER_FLAG_SOFTWARE

    static func guid(_ d1: UInt32, _ d2: UInt16, _ d3: UInt16, _ d4: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> GUID {
        GUID(Data1: d1, Data2: d2, Data3: d3, Data4: d4)
    }
    static var iidDevice: GUID { guid(0x1898_19F1, 0x1DB6, 0x4B57, (0xBE, 0x54, 0x18, 0x21, 0x33, 0x9B, 0x85, 0xF7)) }
    static var iidCommandQueue: GUID { guid(0x0EC8_70A6, 0x5D7E, 0x4C22, (0x8C, 0xFC, 0x5B, 0xAA, 0xE0, 0x76, 0x16, 0xED)) }
    static var iidCommandAllocator: GUID { guid(0x6102_DEE4, 0xAF59, 0x4B09, (0xB9, 0x99, 0xB4, 0x4D, 0x73, 0xF0, 0x9B, 0x24)) }
    static var iidGraphicsCommandList: GUID { guid(0x5B16_0D0F, 0xAC1B, 0x4185, (0x8B, 0xA8, 0xB3, 0xAE, 0x42, 0xA5, 0xA4, 0x55)) }
    static var iidFence: GUID { guid(0x0A75_3DCF, 0xC4D8, 0x4B91, (0xAD, 0xF6, 0xBE, 0x5A, 0x60, 0xD9, 0x5A, 0x76)) }
    static var iidResource: GUID { guid(0x6964_42BE, 0xA72E, 0x4059, (0xBC, 0x79, 0x5B, 0x5C, 0x98, 0x04, 0x0F, 0xAD)) }
    static var iidDescriptorHeap: GUID { guid(0x8EFB_471D, 0x616C, 0x4F49, (0x90, 0xF7, 0x12, 0x7B, 0xB7, 0x63, 0xFA, 0x51)) }
    static var iidRootSignature: GUID { guid(0xC54A_6B66, 0x72DF, 0x4EE8, (0x8B, 0xE5, 0xA9, 0x46, 0xA1, 0x42, 0x92, 0x14)) }
    static var iidPipelineState: GUID { guid(0x765A_30F3, 0xF624, 0x4C6F, (0xA8, 0x28, 0xAC, 0xE9, 0x48, 0x62, 0x24, 0x45)) }
    static var iidFactory4: GUID { guid(0x1BC6_EA02, 0xEF36, 0x464F, (0xBF, 0x0C, 0x21, 0xCA, 0x39, 0xE5, 0x16, 0x8A)) }
    static var iidSwapChain3: GUID { guid(0x94D9_9BDB, 0xF1F8, 0x4AB0, (0xB2, 0x36, 0x7D, 0xA0, 0x17, 0x0E, 0xDA, 0xB1)) }

    static func describe(_ hr: HRESULT) -> String {
        "HRESULT 0x" + String(UInt32(bitPattern: hr), radix: 16, uppercase: true)
    }

    /// Releases any COM interface pointer through IUnknown.
    static func release<T>(_ p: UnsafeMutablePointer<T>?) {
        guard let p else { return }
        let u = UnsafeMutableRawPointer(p).assumingMemoryBound(to: IUnknown.self)
        _ = u.pointee.lpVtbl!.pointee.Release!(u)
    }

    /// Calls a COM factory method of the `(…, REFIID, void**)` shape and returns the typed pointer.
    static func make<T>(_ iid: GUID, _ what: String, _ body: (UnsafePointer<GUID>, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> HRESULT) -> UnsafeMutablePointer<T>? {
        var iid = iid
        var raw: UnsafeMutableRawPointer?
        let hr = body(&iid, &raw)
        guard hr >= 0, let raw else { return nil }
        return raw.assumingMemoryBound(to: T.self)
    }

    static func format(_ f: GPUFormat) -> DXGI_FORMAT {
        switch f {
        case .bgra8Unorm: return DXGI_FORMAT_B8G8R8A8_UNORM
        case .rgba8Unorm: return DXGI_FORMAT_R8G8B8A8_UNORM
        case .r8Unorm: return DXGI_FORMAT_R8_UNORM
        case .rgba16Float: return DXGI_FORMAT_R16G16B16A16_FLOAT
        }
    }

    static func align(_ v: Int, _ a: Int) -> Int { (v + a - 1) / a * a }
}

// MARK: - Resources

/// A COM resource plus the D3D12 state it is in when the current command list reaches it.
final class D3D12Resource {
    let pointer: UnsafeMutablePointer<ID3D12Resource>
    var state: D3D12_RESOURCE_STATES
    private weak var owner: D3D12GPUDevice?

    init(_ pointer: UnsafeMutablePointer<ID3D12Resource>, state: D3D12_RESOURCE_STATES, owner: D3D12GPUDevice?) {
        self.pointer = pointer; self.state = state; self.owner = owner
    }

    var gpuAddress: UInt64 { pointer.pointee.lpVtbl!.pointee.GetGPUVirtualAddress!(pointer) }

    deinit {
        if let owner { owner.releaseLater(pointer) } else { D3D.release(pointer) }
    }
}

public final class D3D12GPUBuffer: GPUBuffer {
    public let id: UInt64
    public let length: Int
    public let usage: GPUBufferUsage
    public let label: String
    let resource: D3D12Resource
    private let mapped: UnsafeMutableRawPointer

    init(id: UInt64, resource: D3D12Resource, mapped: UnsafeMutableRawPointer, length: Int, usage: GPUBufferUsage, label: String) {
        self.id = id; self.resource = resource; self.mapped = mapped; self.length = length; self.usage = usage; self.label = label
    }

    public func contents() -> UnsafeMutableRawPointer? { mapped }

    public func write(_ bytes: UnsafeRawBufferPointer, offset: Int) {
        guard let src = bytes.baseAddress, offset >= 0, offset + bytes.count <= length else { return }
        mapped.advanced(by: offset).copyMemory(from: src, byteCount: bytes.count)
    }
}

public final class D3D12GPUTexture: GPUTexture {
    public let id: UInt64
    public let width: Int
    public let height: Int
    public let format: GPUFormat
    public let usage: GPUTextureUsage
    public let label: String
    let resource: D3D12Resource
    let dxgiFormat: DXGI_FORMAT
    /// Slot in the device's CPU-side SRV heap, copied into the frame's shader-visible ring when bound.
    let srvSlot: Int
    /// Slot in the device's RTV heap, or -1.
    let rtvSlot: Int
    private weak var owner: D3D12GPUDevice?

    init(id: UInt64, resource: D3D12Resource, width: Int, height: Int, format: GPUFormat, dxgiFormat: DXGI_FORMAT,
         usage: GPUTextureUsage, label: String, srvSlot: Int, rtvSlot: Int, owner: D3D12GPUDevice) {
        self.id = id; self.resource = resource; self.width = width; self.height = height
        self.format = format; self.dxgiFormat = dxgiFormat; self.usage = usage; self.label = label
        self.srvSlot = srvSlot; self.rtvSlot = rtvSlot; self.owner = owner
    }

    /// Recorded as a copy in the current frame, ahead of the draws that read it.
    public func upload(bytes: UnsafeRawBufferPointer, bytesPerRow: Int, region: PixelRect) {
        guard bytes.baseAddress != nil, !region.isEmpty,
              region.x >= 0, region.y >= 0, region.x + region.width <= width, region.y + region.height <= height,
              bytes.count >= bytesPerRow * (region.height - 1) + region.width * format.bytesPerPixel else { return }
        owner?.stageUpload(bytes, bytesPerRow: bytesPerRow, region: region, into: self)
    }

    deinit {
        owner?.freeSlots(srv: srvSlot, rtv: rtvSlot)
    }
}

public final class D3D12GPUPipeline: GPUPipeline {
    public let id: UInt64
    public let descriptor: GPUPipelineDescriptor
    let state: UnsafeMutablePointer<ID3D12PipelineState>

    init(id: UInt64, descriptor: GPUPipelineDescriptor, state: UnsafeMutablePointer<ID3D12PipelineState>) {
        self.id = id; self.descriptor = descriptor; self.state = state
    }

    deinit { D3D.release(state) }
}

// MARK: - Device

/// `GPUDevice` on Direct3D 12. Render passes name a render-target texture made by this
/// device (`targetTextureID`), or a swap-chain back buffer (`D3D12SwapChain`).
public final class D3D12GPUDevice: GPUDevice {
    public static let maxFramesInFlight = 3
    static let srvHeapSize = 4096
    static let rtvHeapSize = 256
    static let ringDescriptorsPerFrame = 2048

    public let name: String
    let device: UnsafeMutablePointer<ID3D12Device>
    let factory: UnsafeMutablePointer<IDXGIFactory4>
    let queue: UnsafeMutablePointer<ID3D12CommandQueue>
    private let list: UnsafeMutablePointer<ID3D12GraphicsCommandList>
    private let fence: UnsafeMutablePointer<ID3D12Fence>
    private let fenceEvent: HANDLE
    private var fenceValue: UInt64 = 0
    let rootSignature: UnsafeMutablePointer<ID3D12RootSignature>

    private struct Frame {
        var allocator: UnsafeMutablePointer<ID3D12CommandAllocator>
        var fenceValue: UInt64 = 0
        var upload: D3D12GPUBuffer?
        var uploadOffset = 0
    }
    private var frames: [Frame] = []
    private var slot = 0
    private(set) var frameOpen = false

    private let cpuSRVHeap: UnsafeMutablePointer<ID3D12DescriptorHeap>
    private let gpuSRVHeap: UnsafeMutablePointer<ID3D12DescriptorHeap>
    private let rtvHeap: UnsafeMutablePointer<ID3D12DescriptorHeap>
    private let srvIncrement: Int
    private let rtvIncrement: Int
    private var freeSRV: [Int]
    private var freeRTV: [Int]
    private var ringUsed = 0

    private var nextID: UInt64 = 1
    private struct WeakTexture { weak var texture: D3D12GPUTexture? }
    private var renderTargets: [UInt64: WeakTexture] = [:]
    private var pendingReleases: [(fence: UInt64, pointer: UnsafeMutableRawPointer)] = []
    private var shaderCache: [String: [UInt8]] = [:]
    private var blurBoxState: UnsafeMutablePointer<ID3D12PipelineState>?
    private var blurResolveStates: [UInt32: UnsafeMutablePointer<ID3D12PipelineState>] = [:]
    private var scratch: (original: D3D12GPUTexture, a: D3D12GPUTexture, b: D3D12GPUTexture)?
    private var placeholder: D3D12GPUTexture?

    /// The first hardware adapter that runs Direct3D 12 (feature level 11.0), or nil.
    public init?() {
        guard let factory: UnsafeMutablePointer<IDXGIFactory4> = D3D.make(D3D.iidFactory4, "factory", { CreateDXGIFactory2(0, $0, $1) }) else { return nil }
        var chosen: UnsafeMutablePointer<ID3D12Device>?
        var adapterName = "Direct3D 12"
        var index: UInt32 = 0
        while chosen == nil {
            var adapter: UnsafeMutablePointer<IDXGIAdapter1>?
            guard factory.pointee.lpVtbl!.pointee.EnumAdapters1!(factory, index, &adapter) != D3D.notFound, let adapter else { break }
            index += 1
            defer { D3D.release(adapter) }
            var desc = DXGI_ADAPTER_DESC1()
            guard adapter.pointee.lpVtbl!.pointee.GetDesc1!(adapter, &desc) >= 0, desc.Flags & D3D.adapterFlagSoftware == 0 else { continue }
            let unknown = UnsafeMutableRawPointer(adapter).assumingMemoryBound(to: IUnknown.self)
            chosen = D3D.make(D3D.iidDevice, "device") { D3D12CreateDevice(unknown, D3D_FEATURE_LEVEL_11_0, $0, $1) }
            if chosen != nil {
                adapterName = withUnsafeBytes(of: desc.Description) { raw in
                    String(decoding: raw.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self)
                }
            }
        }
        guard let device = chosen else { D3D.release(factory); return nil }

        var qd = D3D12_COMMAND_QUEUE_DESC(Type: D3D12_COMMAND_LIST_TYPE_DIRECT, Priority: 0, Flags: D3D12_COMMAND_QUEUE_FLAG_NONE, NodeMask: 0)
        guard let queue: UnsafeMutablePointer<ID3D12CommandQueue> = D3D.make(D3D.iidCommandQueue, "queue", {
                  device.pointee.lpVtbl!.pointee.CreateCommandQueue!(device, &qd, $0, $1) }),
              let fence: UnsafeMutablePointer<ID3D12Fence> = D3D.make(D3D.iidFence, "fence", {
                  device.pointee.lpVtbl!.pointee.CreateFence!(device, 0, D3D12_FENCE_FLAG_NONE, $0, $1) }),
              let event = CreateEventW(nil, false, false, nil) else {
            D3D.release(device); D3D.release(factory); return nil
        }
        var allocators: [UnsafeMutablePointer<ID3D12CommandAllocator>] = []
        for _ in 0..<Self.maxFramesInFlight {
            guard let a: UnsafeMutablePointer<ID3D12CommandAllocator> = D3D.make(D3D.iidCommandAllocator, "allocator", {
                device.pointee.lpVtbl!.pointee.CreateCommandAllocator!(device, D3D12_COMMAND_LIST_TYPE_DIRECT, $0, $1) }) else { return nil }
            allocators.append(a)
        }
        guard let list: UnsafeMutablePointer<ID3D12GraphicsCommandList> = D3D.make(D3D.iidGraphicsCommandList, "list", {
            device.pointee.lpVtbl!.pointee.CreateCommandList!(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocators[0], nil, $0, $1) }) else { return nil }
        _ = list.pointee.lpVtbl!.pointee.Close!(list)

        func heap(_ type: D3D12_DESCRIPTOR_HEAP_TYPE, _ count: Int, _ visible: Bool) -> UnsafeMutablePointer<ID3D12DescriptorHeap>? {
            var hd = D3D12_DESCRIPTOR_HEAP_DESC(Type: type, NumDescriptors: UInt32(count),
                                                Flags: visible ? D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE : D3D12_DESCRIPTOR_HEAP_FLAG_NONE, NodeMask: 0)
            return D3D.make(D3D.iidDescriptorHeap, "heap") { device.pointee.lpVtbl!.pointee.CreateDescriptorHeap!(device, &hd, $0, $1) }
        }
        guard let cpuSRV = heap(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, Self.srvHeapSize, false),
              let gpuSRV = heap(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, Self.ringDescriptorsPerFrame * Self.maxFramesInFlight, true),
              let rtv = heap(D3D12_DESCRIPTOR_HEAP_TYPE_RTV, Self.rtvHeapSize, false),
              let root = Self.makeRootSignature(device) else { return nil }

        self.name = adapterName
        self.device = device
        self.factory = factory
        self.queue = queue
        self.list = list
        self.fence = fence
        self.fenceEvent = event
        self.rootSignature = root
        self.frames = allocators.map { Frame(allocator: $0) }
        self.cpuSRVHeap = cpuSRV
        self.gpuSRVHeap = gpuSRV
        self.rtvHeap = rtv
        self.srvIncrement = Int(device.pointee.lpVtbl!.pointee.GetDescriptorHandleIncrementSize!(device, D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV))
        self.rtvIncrement = Int(device.pointee.lpVtbl!.pointee.GetDescriptorHandleIncrementSize!(device, D3D12_DESCRIPTOR_HEAP_TYPE_RTV))
        self.freeSRV = Array((0..<Self.srvHeapSize).reversed())
        self.freeRTV = Array((0..<Self.rtvHeapSize).reversed())
    }

    deinit {
        waitUntilIdle()
        scratch = nil
        placeholder = nil
        renderTargets.removeAll()
        for p in pendingReleases { D3D.release(p.pointer.assumingMemoryBound(to: IUnknown.self)) }
        if let s = blurBoxState { D3D.release(s) }
        for s in blurResolveStates.values { D3D.release(s) }
        for f in frames { D3D.release(f.allocator) }
        D3D.release(rootSignature)
        D3D.release(cpuSRVHeap); D3D.release(gpuSRVHeap); D3D.release(rtvHeap)
        D3D.release(list); D3D.release(fence); D3D.release(queue); D3D.release(device); D3D.release(factory)
        CloseHandle(fenceEvent)
    }

    /// b0 = 4 root constants, t0 = root SRV (instances), t1/t2/t3 = one-SRV tables,
    /// b1 = 12 root constants (blur), s0 = static linear clamp sampler. As `GPUShaderSources.d3d12HLSL`.
    private static func makeRootSignature(_ device: UnsafeMutablePointer<ID3D12Device>) -> UnsafeMutablePointer<ID3D12RootSignature>? {
        var ranges = [1, 2, 3].map {
            D3D12_DESCRIPTOR_RANGE(RangeType: D3D12_DESCRIPTOR_RANGE_TYPE_SRV, NumDescriptors: 1, BaseShaderRegister: UInt32($0),
                                   RegisterSpace: 0, OffsetInDescriptorsFromTableStart: 0)
        }
        return ranges.withUnsafeMutableBufferPointer { r -> UnsafeMutablePointer<ID3D12RootSignature>? in
            var params = [D3D12_ROOT_PARAMETER](repeating: D3D12_ROOT_PARAMETER(), count: 6)
            params[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_32BIT_CONSTANTS
            params[0].Constants = D3D12_ROOT_CONSTANTS(ShaderRegister: 0, RegisterSpace: 0, Num32BitValues: 4)
            params[0].ShaderVisibility = D3D12_SHADER_VISIBILITY_ALL
            params[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_SRV
            params[1].Descriptor = D3D12_ROOT_DESCRIPTOR(ShaderRegister: 0, RegisterSpace: 0)
            params[1].ShaderVisibility = D3D12_SHADER_VISIBILITY_VERTEX
            for i in 0..<3 {
                params[2 + i].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE
                params[2 + i].DescriptorTable = D3D12_ROOT_DESCRIPTOR_TABLE(NumDescriptorRanges: 1, pDescriptorRanges: UnsafePointer(r.baseAddress! + i))
                params[2 + i].ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL
            }
            params[5].ParameterType = D3D12_ROOT_PARAMETER_TYPE_32BIT_CONSTANTS
            params[5].Constants = D3D12_ROOT_CONSTANTS(ShaderRegister: 1, RegisterSpace: 0, Num32BitValues: 12)
            params[5].ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL
            var sampler = D3D12_STATIC_SAMPLER_DESC(
                Filter: D3D12_FILTER_MIN_MAG_MIP_LINEAR,
                AddressU: D3D12_TEXTURE_ADDRESS_MODE_CLAMP, AddressV: D3D12_TEXTURE_ADDRESS_MODE_CLAMP, AddressW: D3D12_TEXTURE_ADDRESS_MODE_CLAMP,
                MipLODBias: 0, MaxAnisotropy: 1, ComparisonFunc: D3D12_COMPARISON_FUNC_NEVER,
                BorderColor: D3D12_STATIC_BORDER_COLOR_TRANSPARENT_BLACK, MinLOD: 0, MaxLOD: 0,
                ShaderRegister: 0, RegisterSpace: 0, ShaderVisibility: D3D12_SHADER_VISIBILITY_PIXEL)
            return params.withUnsafeMutableBufferPointer { p -> UnsafeMutablePointer<ID3D12RootSignature>? in
                withUnsafePointer(to: &sampler) { samplerPointer -> UnsafeMutablePointer<ID3D12RootSignature>? in
                    var desc = D3D12_ROOT_SIGNATURE_DESC(NumParameters: UInt32(p.count), pParameters: UnsafePointer(p.baseAddress),
                                                         NumStaticSamplers: 1, pStaticSamplers: samplerPointer,
                                                         Flags: D3D12_ROOT_SIGNATURE_FLAG_NONE)
                    var blob: UnsafeMutablePointer<ID3DBlob>?
                    var errors: UnsafeMutablePointer<ID3DBlob>?
                    let hr = D3D12SerializeRootSignature(&desc, D3D_ROOT_SIGNATURE_VERSION_1, &blob, &errors)
                    defer { D3D.release(blob); D3D.release(errors) }
                    guard hr >= 0, let blob else {
                        preconditionFailure("D3D12GPUDevice: root signature did not serialize (\(D3D.describe(hr))): \(Self.blobString(errors))")
                    }
                    let ptr = blob.pointee.lpVtbl!.pointee.GetBufferPointer!(blob)
                    let size = blob.pointee.lpVtbl!.pointee.GetBufferSize!(blob)
                    return D3D.make(D3D.iidRootSignature, "root signature") {
                        device.pointee.lpVtbl!.pointee.CreateRootSignature!(device, 0, ptr, size, $0, $1)
                    }
                }
            }
        }
    }

    static func blobString(_ blob: UnsafeMutablePointer<ID3DBlob>?) -> String {
        guard let blob, let p = blob.pointee.lpVtbl!.pointee.GetBufferPointer!(blob) else { return "" }
        let n = Int(blob.pointee.lpVtbl!.pointee.GetBufferSize!(blob))
        return String(decoding: UnsafeRawBufferPointer(start: p, count: n).prefix { $0 != 0 }, as: UTF8.self)
    }

    private func allocateID() -> UInt64 {
        defer { nextID += 1 }
        return nextID
    }

    // MARK: Descriptors

    private func cpuHandle(_ heap: UnsafeMutablePointer<ID3D12DescriptorHeap>, _ slot: Int, _ increment: Int) -> D3D12_CPU_DESCRIPTOR_HANDLE {
        var h = D3D12_CPU_DESCRIPTOR_HANDLE()
        _ = heap.pointee.lpVtbl!.pointee.GetCPUDescriptorHandleForHeapStart!(heap, &h)
        h.ptr += UInt64(slot * increment)
        return h
    }

    func rtvHandle(_ slot: Int) -> D3D12_CPU_DESCRIPTOR_HANDLE { cpuHandle(rtvHeap, slot, rtvIncrement) }

    func freeSlots(srv: Int, rtv: Int) {
        // Descriptor contents were already copied into the frame ring, so slots free at once.
        if srv >= 0 { freeSRV.append(srv) }
        if rtv >= 0 { freeRTV.append(rtv) }
    }

    /// Copies `texture`'s SRV into the frame's shader-visible ring and returns its GPU handle.
    func bindSRV(_ texture: D3D12GPUTexture) -> D3D12_GPU_DESCRIPTOR_HANDLE {
        guard ringUsed < Self.ringDescriptorsPerFrame else {
            preconditionFailure("D3D12GPUDevice: more than \(Self.ringDescriptorsPerFrame) texture bindings in one frame; raise ringDescriptorsPerFrame")
        }
        let index = slot * Self.ringDescriptorsPerFrame + ringUsed
        ringUsed += 1
        let dst = cpuHandle(gpuSRVHeap, index, srvIncrement)
        device.pointee.lpVtbl!.pointee.CopyDescriptorsSimple!(device, 1, dst, cpuHandle(cpuSRVHeap, texture.srvSlot, srvIncrement),
                                                              D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV)
        var g = D3D12_GPU_DESCRIPTOR_HANDLE()
        _ = gpuSRVHeap.pointee.lpVtbl!.pointee.GetGPUDescriptorHandleForHeapStart!(gpuSRVHeap, &g)
        g.ptr += UInt64(index * srvIncrement)
        return g
    }

    // MARK: Resources

    private func committed(_ desc: D3D12_RESOURCE_DESC, heap: D3D12_HEAP_TYPE, state: D3D12_RESOURCE_STATES, label: String) -> UnsafeMutablePointer<ID3D12Resource> {
        var props = D3D12_HEAP_PROPERTIES(Type: heap, CPUPageProperty: D3D12_CPU_PAGE_PROPERTY_UNKNOWN,
                                          MemoryPoolPreference: D3D12_MEMORY_POOL_UNKNOWN, CreationNodeMask: 1, VisibleNodeMask: 1)
        var desc = desc
        guard let r: UnsafeMutablePointer<ID3D12Resource> = D3D.make(D3D.iidResource, label, {
            device.pointee.lpVtbl!.pointee.CreateCommittedResource!(device, &props, D3D12_HEAP_FLAG_NONE, &desc, state, nil, $0, $1)
        }) else {
            preconditionFailure("D3D12GPUDevice: could not create \(label) (\(desc.Width)x\(desc.Height)); the GPU is out of memory or the size is over its limit")
        }
        return r
    }

    private static func bufferDesc(_ length: Int) -> D3D12_RESOURCE_DESC {
        D3D12_RESOURCE_DESC(Dimension: D3D12_RESOURCE_DIMENSION_BUFFER, Alignment: 0, Width: UInt64(max(256, length)), Height: 1,
                            DepthOrArraySize: 1, MipLevels: 1, Format: DXGI_FORMAT_UNKNOWN, SampleDesc: DXGI_SAMPLE_DESC(Count: 1, Quality: 0),
                            Layout: D3D12_TEXTURE_LAYOUT_ROW_MAJOR, Flags: D3D12_RESOURCE_FLAG_NONE)
    }

    /// Upload-heap buffer, persistently mapped (CPU writes, GPU reads).
    public func makeBuffer(length: Int, usage: GPUBufferUsage, label: String) -> any GPUBuffer {
        let r = committed(Self.bufferDesc(length), heap: D3D12_HEAP_TYPE_UPLOAD, state: D3D12_RESOURCE_STATE_GENERIC_READ, label: label)
        var range = D3D12_RANGE(Begin: 0, End: 0)
        var mapped: UnsafeMutableRawPointer?
        guard r.pointee.lpVtbl!.pointee.Map!(r, 0, &range, &mapped) >= 0, let mapped else {
            preconditionFailure("D3D12GPUDevice: could not map buffer \(label)")
        }
        return D3D12GPUBuffer(id: allocateID(), resource: D3D12Resource(r, state: D3D12_RESOURCE_STATE_GENERIC_READ, owner: self),
                              mapped: mapped, length: max(0, length), usage: usage, label: label)
    }

    public func makeTexture(width: Int, height: Int, format: GPUFormat, usage: GPUTextureUsage, label: String) -> any GPUTexture {
        makeTexture(width: width, height: height, gpuFormat: format, dxgiFormat: D3D.format(format), usage: usage, label: label)
    }

    func makeTexture(width: Int, height: Int, gpuFormat: GPUFormat, dxgiFormat: DXGI_FORMAT, usage: GPUTextureUsage, label: String) -> D3D12GPUTexture {
        let rt = usage.contains(.renderTarget)
        let desc = D3D12_RESOURCE_DESC(Dimension: D3D12_RESOURCE_DIMENSION_TEXTURE2D, Alignment: 0, Width: UInt64(max(1, width)),
                                       Height: UInt32(max(1, height)), DepthOrArraySize: 1, MipLevels: 1, Format: dxgiFormat,
                                       SampleDesc: DXGI_SAMPLE_DESC(Count: 1, Quality: 0), Layout: D3D12_TEXTURE_LAYOUT_UNKNOWN,
                                       Flags: rt ? D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET : D3D12_RESOURCE_FLAG_NONE)
        let initial = rt ? D3D12_RESOURCE_STATE_RENDER_TARGET : D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE
        let r = committed(desc, heap: D3D12_HEAP_TYPE_DEFAULT, state: initial, label: label)
        return wrapTexture(r, state: initial, width: width, height: height, gpuFormat: gpuFormat, dxgiFormat: dxgiFormat, usage: usage, label: label)
    }

    /// Wraps a resource (made here or a swap-chain buffer) with SRV/RTV descriptors.
    func wrapTexture(_ r: UnsafeMutablePointer<ID3D12Resource>, state: D3D12_RESOURCE_STATES, width: Int, height: Int,
                     gpuFormat: GPUFormat, dxgiFormat: DXGI_FORMAT, usage: GPUTextureUsage, label: String) -> D3D12GPUTexture {
        guard let srv = freeSRV.popLast() else {
            preconditionFailure("D3D12GPUDevice: more than \(Self.srvHeapSize) live textures; raise srvHeapSize")
        }
        var sd = D3D12_SHADER_RESOURCE_VIEW_DESC()
        sd.Format = dxgiFormat
        sd.ViewDimension = D3D12_SRV_DIMENSION_TEXTURE2D
        sd.Shader4ComponentMapping = D3D.defaultComponentMapping
        sd.Texture2D = D3D12_TEX2D_SRV(MostDetailedMip: 0, MipLevels: 1, PlaneSlice: 0, ResourceMinLODClamp: 0)
        device.pointee.lpVtbl!.pointee.CreateShaderResourceView!(device, r, &sd, cpuHandle(cpuSRVHeap, srv, srvIncrement))
        var rtv = -1
        if usage.contains(.renderTarget) {
            guard let s = freeRTV.popLast() else {
                preconditionFailure("D3D12GPUDevice: more than \(Self.rtvHeapSize) live render targets; raise rtvHeapSize")
            }
            rtv = s
            device.pointee.lpVtbl!.pointee.CreateRenderTargetView!(device, r, nil, rtvHandle(s))
        }
        let t = D3D12GPUTexture(id: allocateID(), resource: D3D12Resource(r, state: state, owner: self), width: max(1, width),
                                height: max(1, height), format: gpuFormat, dxgiFormat: dxgiFormat, usage: usage, label: label,
                                srvSlot: srv, rtvSlot: rtv, owner: self)
        if rtv >= 0 {
            renderTargets = renderTargets.filter { $0.value.texture != nil }
            renderTargets[t.id] = WeakTexture(texture: t)
        }
        return t
    }

    /// Releases `pointer` once the GPU has finished every frame that may use it: those
    /// submitted so far, and the open one if any.
    func releaseLater(_ pointer: UnsafeMutablePointer<ID3D12Resource>) {
        pendingReleases.append((fence: frameOpen ? fenceValue + 1 : fenceValue, pointer: UnsafeMutableRawPointer(pointer)))
    }

    private func sweepReleases() {
        let done = fence.pointee.lpVtbl!.pointee.GetCompletedValue!(fence)
        pendingReleases.removeAll { entry in
            guard entry.fence <= done else { return false }
            D3D.release(entry.pointer.assumingMemoryBound(to: IUnknown.self))
            return true
        }
    }

    // MARK: Pipelines

    private func bytecode(_ entry: String, target: String) -> [UInt8] {
        if let c = shaderCache[entry] { return c }
        var code: UnsafeMutablePointer<ID3DBlob>?
        var errors: UnsafeMutablePointer<ID3DBlob>?
        let source = GPUShaderSources.d3d12HLSL
        let hr = source.withCString { src in
            D3DCompile(src, UInt64(source.utf8.count), "PolymerShaders.hlsl", nil, nil, entry, target,
                       D3D.compileOptimizationLevel3, 0, &code, &errors)
        }
        defer { D3D.release(code); D3D.release(errors) }
        guard hr >= 0, let code, let p = code.pointee.lpVtbl!.pointee.GetBufferPointer!(code) else {
            preconditionFailure("D3D12GPUDevice: HLSL entry point \(entry) (\(target)) did not compile (\(D3D.describe(hr))): \(Self.blobString(errors))")
        }
        let bytes = Array(UnsafeRawBufferPointer(start: p, count: Int(code.pointee.lpVtbl!.pointee.GetBufferSize!(code))))
        shaderCache[entry] = bytes
        return bytes
    }

    func makeState(label: String, vertex: String, fragment: String, format: DXGI_FORMAT, blend: GPUBlendMode) -> UnsafeMutablePointer<ID3D12PipelineState> {
        let vs = bytecode(vertex, target: "vs_5_1")
        let ps = bytecode(fragment, target: "ps_5_1")
        var desc = D3D12_GRAPHICS_PIPELINE_STATE_DESC()
        desc.pRootSignature = rootSignature
        var rt = D3D12_RENDER_TARGET_BLEND_DESC()
        rt.BlendEnable = WindowsBool(blend != .opaque)
        rt.LogicOpEnable = false
        rt.SrcBlend = blend == .straightAlpha ? D3D12_BLEND_SRC_ALPHA : D3D12_BLEND_ONE
        rt.DestBlend = D3D12_BLEND_INV_SRC_ALPHA
        rt.BlendOp = D3D12_BLEND_OP_ADD
        rt.SrcBlendAlpha = D3D12_BLEND_ONE
        rt.DestBlendAlpha = D3D12_BLEND_INV_SRC_ALPHA
        rt.BlendOpAlpha = D3D12_BLEND_OP_ADD
        rt.LogicOp = D3D12_LOGIC_OP_NOOP
        rt.RenderTargetWriteMask = UInt8(D3D12_COLOR_WRITE_ENABLE_ALL.rawValue)
        desc.BlendState.RenderTarget.0 = rt
        desc.SampleMask = UInt32.max
        desc.RasterizerState.FillMode = D3D12_FILL_MODE_SOLID
        desc.RasterizerState.CullMode = D3D12_CULL_MODE_NONE
        desc.RasterizerState.DepthClipEnable = true
        desc.DepthStencilState.DepthEnable = false
        desc.DepthStencilState.StencilEnable = false
        desc.PrimitiveTopologyType = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE
        desc.NumRenderTargets = 1
        desc.RTVFormats.0 = format
        desc.SampleDesc = DXGI_SAMPLE_DESC(Count: 1, Quality: 0)
        let made: UnsafeMutablePointer<ID3D12PipelineState>? = vs.withUnsafeBytes { v in
            ps.withUnsafeBytes { p in
                desc.VS = D3D12_SHADER_BYTECODE(pShaderBytecode: v.baseAddress, BytecodeLength: UInt64(v.count))
                desc.PS = D3D12_SHADER_BYTECODE(pShaderBytecode: p.baseAddress, BytecodeLength: UInt64(p.count))
                return D3D.make(D3D.iidPipelineState, label) { device.pointee.lpVtbl!.pointee.CreateGraphicsPipelineState!(device, &desc, $0, $1) }
                    as UnsafeMutablePointer<ID3D12PipelineState>?
            }
        }
        guard let made else { preconditionFailure("D3D12GPUDevice: pipeline \(label) (\(vertex)/\(fragment)) failed to build") }
        return made
    }

    public func makePipeline(_ descriptor: GPUPipelineDescriptor) -> any GPUPipeline {
        let state = makeState(label: descriptor.label, vertex: descriptor.vertexFunction, fragment: descriptor.fragmentFunction,
                              format: D3D.format(descriptor.colorFormat), blend: descriptor.blendMode)
        return D3D12GPUPipeline(id: allocateID(), descriptor: descriptor, state: state)
    }

    var blurBoxPipeline: UnsafeMutablePointer<ID3D12PipelineState> {
        if let s = blurBoxState { return s }
        let s = makeState(label: "PolymerBlurBox", vertex: "blurVertex", fragment: "blurBoxFragment",
                          format: DXGI_FORMAT_R32G32B32A32_FLOAT, blend: .opaque)
        blurBoxState = s
        return s
    }

    func blurResolvePipeline(_ format: DXGI_FORMAT) -> UnsafeMutablePointer<ID3D12PipelineState> {
        let key = UInt32(bitPattern: format.rawValue)
        if let s = blurResolveStates[key] { return s }
        let s = makeState(label: "PolymerBlurResolve", vertex: "blurVertex", fragment: "blurResolveFragment", format: format, blend: .opaque)
        blurResolveStates[key] = s
        return s
    }

    /// Scratch textures for backdrop blur, grown to fit; the command list orders their reuse.
    func blurScratch(width: Int, height: Int, target: D3D12GPUTexture) -> (original: D3D12GPUTexture, a: D3D12GPUTexture, b: D3D12GPUTexture) {
        if let s = scratch, s.original.width >= width, s.original.height >= height, s.original.dxgiFormat == target.dxgiFormat {
            return s
        }
        let w = max(width, scratch?.original.width ?? 0), h = max(height, scratch?.original.height ?? 0)
        let s = (original: makeTexture(width: w, height: h, gpuFormat: target.format, dxgiFormat: target.dxgiFormat, usage: [.sampled], label: "BlurOriginal"),
                 // Float scratch is never uploaded or read back, so its GPUFormat is nominal.
                 a: makeTexture(width: w, height: h, gpuFormat: .rgba16Float, dxgiFormat: DXGI_FORMAT_R32G32B32A32_FLOAT, usage: [.sampled, .renderTarget], label: "BlurA"),
                 b: makeTexture(width: w, height: h, gpuFormat: .rgba16Float, dxgiFormat: DXGI_FORMAT_R32G32B32A32_FLOAT, usage: [.sampled, .renderTarget], label: "BlurB"))
        scratch = s
        return s
    }

    /// A 1x1 texture bound wherever a shader declares a texture the batch does not use.
    var placeholderTexture: D3D12GPUTexture {
        if let p = placeholder { return p }
        let p = makeTexture(width: 1, height: 1, gpuFormat: .r8Unorm, dxgiFormat: DXGI_FORMAT_R8_UNORM, usage: [.sampled], label: "Placeholder")
        placeholder = p
        return p
    }

    // MARK: Frames and command recording

    /// The open frame's command list, opening a frame first if needed.
    var commandList: UnsafeMutablePointer<ID3D12GraphicsCommandList> {
        beginFrameIfNeeded()
        return list
    }

    private func beginFrameIfNeeded() {
        guard !frameOpen else { return }
        slot = (slot + 1) % Self.maxFramesInFlight
        waitForFence(frames[slot].fenceValue)
        sweepReleases()
        frames[slot].uploadOffset = 0
        ringUsed = 0
        _ = frames[slot].allocator.pointee.lpVtbl!.pointee.Reset!(frames[slot].allocator)
        _ = list.pointee.lpVtbl!.pointee.Reset!(list, frames[slot].allocator, nil)
        var heaps: [UnsafeMutablePointer<ID3D12DescriptorHeap>?] = [gpuSRVHeap]
        list.pointee.lpVtbl!.pointee.SetDescriptorHeaps!(list, 1, &heaps)
        list.pointee.lpVtbl!.pointee.SetGraphicsRootSignature!(list, rootSignature)
        frameOpen = true
    }

    private func waitForFence(_ value: UInt64) {
        guard value > 0, fence.pointee.lpVtbl!.pointee.GetCompletedValue!(fence) < value else { return }
        _ = fence.pointee.lpVtbl!.pointee.SetEventOnCompletion!(fence, value, fenceEvent)
        _ = WaitForSingleObject(fenceEvent, D3D.infinite)
    }

    func transition(_ r: D3D12Resource, to state: D3D12_RESOURCE_STATES) {
        guard r.state != state else { return }
        var b = D3D12_RESOURCE_BARRIER()
        b.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION
        b.Flags = D3D12_RESOURCE_BARRIER_FLAG_NONE
        b.Transition = D3D12_RESOURCE_TRANSITION_BARRIER(pResource: r.pointer, Subresource: D3D.allSubresources,
                                                         StateBefore: r.state, StateAfter: state)
        commandList.pointee.lpVtbl!.pointee.ResourceBarrier!(list, 1, &b)
        r.state = state
    }

    /// Copies rows into the frame's upload ring and records a copy into `texture`.
    func stageUpload(_ bytes: UnsafeRawBufferPointer, bytesPerRow: Int, region: PixelRect, into texture: D3D12GPUTexture) {
        guard let src = bytes.baseAddress else { return }
        let cl = commandList
        let rowBytes = region.width * texture.format.bytesPerPixel
        let pitch = D3D.align(rowBytes, D3D.pitchAlignment)
        let length = pitch * region.height
        var offset = D3D.align(frames[slot].uploadOffset, D3D.placementAlignment)
        if frames[slot].upload == nil || offset + length > frames[slot].upload!.length {
            // A larger ring for this slot; the old one is released after the GPU used it.
            let size = max(length, (frames[slot].upload?.length ?? 0) * 2, 4 << 20)
            frames[slot].upload = makeBuffer(length: size, usage: [], label: "PolymerUploadRing[\(slot)]") as? D3D12GPUBuffer
            offset = 0
        }
        let ring = frames[slot].upload!
        let dst = ring.contents()!.advanced(by: offset)
        for row in 0..<region.height {
            dst.advanced(by: row * pitch).copyMemory(from: src.advanced(by: row * bytesPerRow), byteCount: rowBytes)
        }
        frames[slot].uploadOffset = offset + length

        transition(texture.resource, to: D3D12_RESOURCE_STATE_COPY_DEST)
        var to = D3D12_TEXTURE_COPY_LOCATION()
        to.pResource = texture.resource.pointer
        to.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX
        to.SubresourceIndex = 0
        var from = D3D12_TEXTURE_COPY_LOCATION()
        from.pResource = ring.resource.pointer
        from.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT
        from.PlacedFootprint = D3D12_PLACED_SUBRESOURCE_FOOTPRINT(
            Offset: UInt64(offset),
            Footprint: D3D12_SUBRESOURCE_FOOTPRINT(Format: texture.dxgiFormat, Width: UInt32(region.width), Height: UInt32(region.height),
                                                   Depth: 1, RowPitch: UInt32(pitch)))
        cl.pointee.lpVtbl!.pointee.CopyTextureRegion!(cl, &to, UInt32(region.x), UInt32(region.y), 0, &from, nil)
        let rt = texture.usage.contains(.renderTarget)
        transition(texture.resource, to: rt ? D3D12_RESOURCE_STATE_RENDER_TARGET : D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE)
    }

    public func makeCommandEncoder(pass: GPURenderPassDescriptor) -> any GPUCommandEncoder {
        guard let id = pass.targetTextureID, let target = renderTargets[id]?.texture else {
            preconditionFailure("D3D12GPUDevice: a render pass needs targetTextureID set to a texture made with usage .renderTarget by this device")
        }
        return D3D12GPUCommandEncoder(device: self, target: target, pass: pass)
    }

    /// Closes and executes the frame's command list, then signals the slot's fence. Returns at once.
    public func submit() {
        guard frameOpen else { return }
        _ = list.pointee.lpVtbl!.pointee.Close!(list)
        var lists: [UnsafeMutablePointer<ID3D12CommandList>?] = [UnsafeMutableRawPointer(list).assumingMemoryBound(to: ID3D12CommandList.self)]
        queue.pointee.lpVtbl!.pointee.ExecuteCommandLists!(queue, 1, &lists)
        fenceValue += 1
        _ = queue.pointee.lpVtbl!.pointee.Signal!(queue, fence, fenceValue)
        frames[slot].fenceValue = fenceValue
        frameOpen = false
    }

    /// Blocks until everything submitted so far has finished on the GPU.
    public func waitUntilIdle() {
        waitForFence(fenceValue)
        sweepReleases()
    }

    /// Reads a `.bgra8Unorm` render target back as a straight-alpha RGBA bitmap, as `Canvas.bitmap`.
    public func readBitmap(_ texture: any GPUTexture) -> Bitmap? {
        guard let t = texture as? D3D12GPUTexture, t.format == .bgra8Unorm else { return nil }
        let rowBytes = t.width * 4
        let pitch = D3D.align(rowBytes, D3D.pitchAlignment)
        let readback = committed(Self.bufferDesc(pitch * t.height), heap: D3D12_HEAP_TYPE_READBACK, state: D3D12_RESOURCE_STATE_COPY_DEST, label: "Readback")
        defer { D3D.release(readback) }
        let cl = commandList
        let after = t.resource.state
        transition(t.resource, to: D3D12_RESOURCE_STATE_COPY_SOURCE)
        var to = D3D12_TEXTURE_COPY_LOCATION()
        to.pResource = readback
        to.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT
        to.PlacedFootprint = D3D12_PLACED_SUBRESOURCE_FOOTPRINT(
            Offset: 0, Footprint: D3D12_SUBRESOURCE_FOOTPRINT(Format: t.dxgiFormat, Width: UInt32(t.width), Height: UInt32(t.height),
                                                              Depth: 1, RowPitch: UInt32(pitch)))
        var from = D3D12_TEXTURE_COPY_LOCATION()
        from.pResource = t.resource.pointer
        from.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX
        from.SubresourceIndex = 0
        cl.pointee.lpVtbl!.pointee.CopyTextureRegion!(cl, &to, 0, 0, 0, &from, nil)
        transition(t.resource, to: after)
        submit()
        waitUntilIdle()
        var range = D3D12_RANGE(Begin: 0, End: UInt64(pitch * t.height))
        var mapped: UnsafeMutableRawPointer?
        guard readback.pointee.lpVtbl!.pointee.Map!(readback, 0, &range, &mapped) >= 0, let mapped else { return nil }
        var written = D3D12_RANGE(Begin: 0, End: 0)
        defer { readback.pointee.lpVtbl!.pointee.Unmap!(readback, 0, &written) }
        var out = [UInt8](repeating: 0, count: t.width * t.height * 4)
        for y in 0..<t.height {
            let row = mapped.advanced(by: y * pitch).assumingMemoryBound(to: UInt8.self)
            for x in 0..<t.width {
                let i = (y * t.width + x) * 4
                let a = Int(row[x * 4 + 3])
                if a > 0 {
                    out[i] = UInt8(min(255, (Int(row[x * 4 + 2]) * 255 + a / 2) / a))
                    out[i + 1] = UInt8(min(255, (Int(row[x * 4 + 1]) * 255 + a / 2) / a))
                    out[i + 2] = UInt8(min(255, (Int(row[x * 4]) * 255 + a / 2) / a))
                }
                out[i + 3] = UInt8(a)
            }
        }
        return Bitmap(width: t.width, height: t.height, pixels: out)
    }
}

// MARK: - Command encoder

public final class D3D12GPUCommandEncoder: GPUCommandEncoder {
    private unowned let device: D3D12GPUDevice
    private let target: D3D12GPUTexture
    private let viewport: PixelRect
    private var instanceAddress: UInt64 = 0
    private var ended = false

    init(device: D3D12GPUDevice, target: D3D12GPUTexture, pass: GPURenderPassDescriptor) {
        self.device = device
        self.target = target
        self.viewport = pass.viewport
        let cl = device.commandList
        device.transition(target.resource, to: D3D12_RESOURCE_STATE_RENDER_TARGET)
        if case .clear(let c) = pass.loadAction {
            // Targets hold premultiplied colour.
            let a = Float(c.opacity)
            let rgba: [Float] = [Float(c.red) * a, Float(c.green) * a, Float(c.blue) * a, a]
            rgba.withUnsafeBufferPointer { cl.pointee.lpVtbl!.pointee.ClearRenderTargetView!(cl, device.rtvHandle(target.rtvSlot), $0.baseAddress, 0, nil) }
        }
        applyPassState()
    }

    private func applyPassState() {
        let cl = device.commandList
        var rtv = device.rtvHandle(target.rtvSlot)
        cl.pointee.lpVtbl!.pointee.OMSetRenderTargets!(cl, 1, &rtv, false, nil)
        var vp = D3D12_VIEWPORT(TopLeftX: Float(viewport.x), TopLeftY: Float(viewport.y), Width: Float(viewport.width),
                                Height: Float(viewport.height), MinDepth: 0, MaxDepth: 1)
        cl.pointee.lpVtbl!.pointee.RSSetViewports!(cl, 1, &vp)
        cl.pointee.lpVtbl!.pointee.SetGraphicsRootSignature!(cl, device.rootSignature)
        var uniforms = GPUShaderUniforms(viewportWidth: Float(viewport.width), viewportHeight: Float(viewport.height))
        cl.pointee.lpVtbl!.pointee.SetGraphicsRoot32BitConstants!(cl, 0, 4, &uniforms, 0)
        cl.pointee.lpVtbl!.pointee.IASetPrimitiveTopology!(cl, D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST)
        let ph = device.bindSRV(device.placeholderTexture)
        for param in UInt32(2)...4 { cl.pointee.lpVtbl!.pointee.SetGraphicsRootDescriptorTable!(cl, param, ph) }
    }

    public func setPipeline(_ pipeline: any GPUPipeline) {
        guard !ended, let p = pipeline as? D3D12GPUPipeline else { return }
        let cl = device.commandList
        cl.pointee.lpVtbl!.pointee.SetPipelineState!(cl, p.state)
    }

    public func setScissor(_ rect: PixelRect) {
        guard !ended else { return }
        // A zero-area scissor is legal in D3D12 and draws nothing.
        let r = rect.clamped(to: PixelRect(x: 0, y: 0, width: target.width, height: target.height))
        var s = D3D12_RECT(left: Int32(r.x), top: Int32(r.y), right: Int32(r.x + r.width), bottom: Int32(r.y + r.height))
        let cl = device.commandList
        cl.pointee.lpVtbl!.pointee.RSSetScissorRects!(cl, 1, &s)
    }

    /// Index 0 is the instance buffer (root SRV t0); other indices are not used by Polymer's shaders.
    public func setVertexBuffer(_ buffer: any GPUBuffer, offset: Int, index: Int) {
        guard !ended, index == 0, let b = buffer as? D3D12GPUBuffer else { return }
        instanceAddress = b.resource.gpuAddress + UInt64(offset)
    }

    /// Index 0 is t1 (the batch texture), 1 is t2 (clip mask); nil binds a placeholder.
    public func setTexture(_ texture: (any GPUTexture)?, index: Int) {
        guard !ended, (0...2).contains(index) else { return }
        let t = (texture as? D3D12GPUTexture) ?? device.placeholderTexture
        let cl = device.commandList
        cl.pointee.lpVtbl!.pointee.SetGraphicsRootDescriptorTable!(cl, UInt32(2 + index), device.bindSRV(t))
    }

    /// SV_InstanceID starts at 0 whatever the start instance is, so the instance SRV
    /// is offset to `firstInstance` instead (Metal's instance_id includes the base).
    public func drawInstanced(vertexCount: Int, instanceCount: Int, firstVertex: Int, firstInstance: Int) {
        guard !ended, vertexCount > 0, instanceCount > 0 else { return }
        let cl = device.commandList
        let address = instanceAddress + UInt64(firstInstance * MemoryLayout<GPUQuadInstance>.stride)
        cl.pointee.lpVtbl!.pointee.SetGraphicsRootShaderResourceView!(cl, 1, address)
        cl.pointee.lpVtbl!.pointee.DrawInstanced!(cl, UInt32(vertexCount), UInt32(instanceCount), UInt32(firstVertex), 0)
    }

    public func backdropBlur(_ blur: GPUBackdropBlur) {
        guard !ended else { return }
        let full = PixelRect(x: 0, y: 0, width: target.width, height: target.height)
        let box = blur.box.clamped(to: full)
        let write = blur.write.clamped(to: box)
        let radii = blur.radii.all.filter { $0 > 0 }
        guard !box.isEmpty, !write.isEmpty, !radii.isEmpty else { return }
        let cl = device.commandList
        let scratch = device.blurScratch(width: box.width, height: box.height, target: target)

        // Copy the box out of the target.
        device.transition(target.resource, to: D3D12_RESOURCE_STATE_COPY_SOURCE)
        device.transition(scratch.original.resource, to: D3D12_RESOURCE_STATE_COPY_DEST)
        var to = D3D12_TEXTURE_COPY_LOCATION()
        to.pResource = scratch.original.resource.pointer
        to.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX
        to.SubresourceIndex = 0
        var from = D3D12_TEXTURE_COPY_LOCATION()
        from.pResource = target.resource.pointer
        from.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX
        from.SubresourceIndex = 0
        var src = D3D12_BOX(left: UInt32(box.x), top: UInt32(box.y), front: 0,
                            right: UInt32(box.x + box.width), bottom: UInt32(box.y + box.height), back: 1)
        cl.pointee.lpVtbl!.pointee.CopyTextureRegion!(cl, &to, 0, 0, 0, &from, &src)
        device.transition(scratch.original.resource, to: D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE)

        var params = GPUBlurParams(box: box, maskOffsetX: blur.maskOffsetX, maskOffsetY: blur.maskOffsetY, hasMask: blur.mask != nil)
        var vp = D3D12_VIEWPORT(TopLeftX: 0, TopLeftY: 0, Width: Float(box.width), Height: Float(box.height), MinDepth: 0, MaxDepth: 1)
        var sc = D3D12_RECT(left: 0, top: 0, right: Int32(box.width), bottom: Int32(box.height))
        cl.pointee.lpVtbl!.pointee.SetPipelineState!(cl, device.blurBoxPipeline)
        cl.pointee.lpVtbl!.pointee.RSSetViewports!(cl, 1, &vp)
        cl.pointee.lpVtbl!.pointee.RSSetScissorRects!(cl, 1, &sc)
        var source = scratch.original
        for r in radii {
            for (horizontal, dest) in [(true, scratch.a), (false, scratch.b)] {
                device.transition(dest.resource, to: D3D12_RESOURCE_STATE_RENDER_TARGET)
                var rtv = device.rtvHandle(dest.rtvSlot)
                cl.pointee.lpVtbl!.pointee.OMSetRenderTargets!(cl, 1, &rtv, false, nil)
                params.radius = Int32(r)
                params.horizontal = horizontal ? 1 : 0
                cl.pointee.lpVtbl!.pointee.SetGraphicsRoot32BitConstants!(cl, 5, 12, &params, 0)
                cl.pointee.lpVtbl!.pointee.SetGraphicsRootDescriptorTable!(cl, 2, device.bindSRV(source))
                cl.pointee.lpVtbl!.pointee.DrawInstanced!(cl, 3, 1, 0, 0)
                device.transition(dest.resource, to: D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE)
                source = dest
            }
        }

        // Resolve into the target inside `write`, mixed by the mask.
        device.transition(target.resource, to: D3D12_RESOURCE_STATE_RENDER_TARGET)
        var rtv = device.rtvHandle(target.rtvSlot)
        cl.pointee.lpVtbl!.pointee.OMSetRenderTargets!(cl, 1, &rtv, false, nil)
        vp = D3D12_VIEWPORT(TopLeftX: 0, TopLeftY: 0, Width: Float(target.width), Height: Float(target.height), MinDepth: 0, MaxDepth: 1)
        sc = D3D12_RECT(left: Int32(write.x), top: Int32(write.y), right: Int32(write.x + write.width), bottom: Int32(write.y + write.height))
        cl.pointee.lpVtbl!.pointee.RSSetViewports!(cl, 1, &vp)
        cl.pointee.lpVtbl!.pointee.RSSetScissorRects!(cl, 1, &sc)
        cl.pointee.lpVtbl!.pointee.SetPipelineState!(cl, device.blurResolvePipeline(target.dxgiFormat))
        cl.pointee.lpVtbl!.pointee.SetGraphicsRoot32BitConstants!(cl, 5, 12, &params, 0)
        cl.pointee.lpVtbl!.pointee.SetGraphicsRootDescriptorTable!(cl, 2, device.bindSRV(source))
        cl.pointee.lpVtbl!.pointee.SetGraphicsRootDescriptorTable!(cl, 3, device.bindSRV(scratch.original))
        let mask = (blur.mask as? D3D12GPUTexture) ?? scratch.original
        cl.pointee.lpVtbl!.pointee.SetGraphicsRootDescriptorTable!(cl, 4, device.bindSRV(mask))
        cl.pointee.lpVtbl!.pointee.DrawInstanced!(cl, 3, 1, 0, 0)
        applyPassState()
    }

    public func endEncoding() {
        ended = true
    }
}

// MARK: - Offscreen

public enum D3D12Offscreen {
    /// Renders `list` through `DisplayListCompiler` on a D3D12 device into an offscreen
    /// texture and returns it as a straight-alpha RGBA bitmap, or nil without D3D12.
    public static func render(_ list: DisplayList, background: Color = .clear) -> Bitmap? {
        guard list.width > 0, list.height > 0, let device = D3D12GPUDevice() else { return nil }
        let compiler = DisplayListCompiler()
        let frame = compiler.compile(list, device: device)
        let target = device.makeTexture(width: list.width, height: list.height, format: .bgra8Unorm,
                                        usage: [.renderTarget, .transferSrc], label: "D3D12OffscreenTarget")
        let encoder = device.makeCommandEncoder(pass: GPURenderPassDescriptor(
            viewport: PixelRect(x: 0, y: 0, width: list.width, height: list.height),
            loadAction: .clear(background), targetTextureID: target.id))
        compiler.encode(frame: frame, into: encoder, device: device)
        return device.readBitmap(target)
    }
}

#else

/// Direct3D 12 exists only on Windows; elsewhere registering does nothing.
public enum D3D12Backend {
    public static func register() {}
}

public enum D3D12Offscreen {
    /// Direct3D 12 exists only on Windows; elsewhere this is always nil.
    public static func render(_ list: DisplayList, background: Color = .clear) -> Bitmap? { nil }
}

#endif
