// UNVERIFIED: written without a Windows compiler. The first Windows build must compile
// it and present a frame to a real window by hand (checks never open windows).
//
// A flip-model DXGI swap chain on a window, paced to the display: `nextTarget()` waits on
// the frame-latency waitable object (at most one frame queued), `present()` presents with
// sync interval 1, so frames come exactly at the display's refresh rate, whatever it is.
import PolymerBase
import PolymerRender
import PolymerGPU

#if os(Windows)
import WinSDK
import WinSDK.DirectX.Direct3D11
import WinSDK.DirectX.Direct3D12
import WinSDK.DirectX._DXGI

public final class D3D12SwapChain {
    public static let bufferCount = 3
    private let device: D3D12GPUDevice
    private let swapChain: UnsafeMutablePointer<IDXGISwapChain3>
    private let waitable: HANDLE?
    private var buffers: [D3D12GPUTexture] = []
    private var current: D3D12GPUTexture?
    public private(set) var width: Int
    public private(set) var height: Int

    /// A swap chain on `window` (an HWND) of `width` x `height` pixels, BGRA8, or nil.
    public init?(device: D3D12GPUDevice, window: HWND, width: Int, height: Int) {
        self.device = device
        self.width = max(1, width)
        self.height = max(1, height)
        var desc = DXGI_SWAP_CHAIN_DESC1()
        desc.Width = UInt32(self.width)
        desc.Height = UInt32(self.height)
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM
        desc.SampleDesc = DXGI_SAMPLE_DESC(Count: 1, Quality: 0)
        desc.BufferUsage = DXGI_USAGE(UInt32(0x20)) // DXGI_USAGE_RENDER_TARGET_OUTPUT
        desc.BufferCount = UInt32(Self.bufferCount)
        desc.Scaling = DXGI_SCALING_NONE
        desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD
        desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE
        desc.Flags = UInt32(DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT.rawValue)
        let factory = device.factory
        let queue = UnsafeMutableRawPointer(device.queue).assumingMemoryBound(to: IUnknown.self)
        var sc1: UnsafeMutablePointer<IDXGISwapChain1>?
        guard factory.pointee.lpVtbl!.pointee.CreateSwapChainForHwnd!(factory, queue, window, &desc, nil, nil, &sc1) >= 0,
              let sc1 else { return nil }
        defer { D3D.release(sc1) }
        _ = factory.pointee.lpVtbl!.pointee.MakeWindowAssociation!(factory, window, 0x2) // DXGI_MWA_NO_ALT_ENTER
        let unknown = UnsafeMutableRawPointer(sc1).assumingMemoryBound(to: IUnknown.self)
        guard let sc3: UnsafeMutablePointer<IDXGISwapChain3> = D3D.make(D3D.iidSwapChain3, "swap chain", {
            unknown.pointee.lpVtbl!.pointee.QueryInterface!(unknown, $0, $1) }) else { return nil }
        swapChain = sc3
        _ = sc3.pointee.lpVtbl!.pointee.SetMaximumFrameLatency!(sc3, 1)
        waitable = sc3.pointee.lpVtbl!.pointee.GetFrameLatencyWaitableObject!(sc3)
        wrapBuffers()
    }

    deinit {
        device.waitUntilIdle()
        buffers.removeAll()
        current = nil
        if let waitable { CloseHandle(waitable) }
        D3D.release(swapChain)
    }

    private func wrapBuffers() {
        buffers = (0..<Self.bufferCount).compactMap { i in
            guard let r: UnsafeMutablePointer<ID3D12Resource> = D3D.make(D3D.iidResource, "back buffer", {
                swapChain.pointee.lpVtbl!.pointee.GetBuffer!(swapChain, UInt32(i), $0, $1) }) else { return nil }
            return device.wrapTexture(r, state: D3D12_RESOURCE_STATE_PRESENT, width: width, height: height, gpuFormat: .bgra8Unorm,
                                      dxgiFormat: DXGI_FORMAT_B8G8R8A8_UNORM, usage: [.renderTarget], label: "BackBuffer[\(i)]")
        }
    }

    /// Waits until the display can take another frame, then returns the back buffer to
    /// render into (use its `id` as the pass's `targetTextureID`).
    public func nextTarget() -> any GPUTexture {
        if let waitable { _ = WaitForSingleObjectEx(waitable, 1000, true) }
        let index = Int(swapChain.pointee.lpVtbl!.pointee.GetCurrentBackBufferIndex!(swapChain))
        let t = buffers[index]
        current = t
        return t
    }

    /// Submits the frame and queues the back buffer for the next refresh.
    public func present() {
        guard let t = current else { return }
        device.transition(t.resource, to: D3D12_RESOURCE_STATE_PRESENT)
        device.submit()
        _ = swapChain.pointee.lpVtbl!.pointee.Present!(swapChain, 1, 0)
        current = nil
    }

    /// Resizes the buffers to `width` x `height` pixels (call on window resize).
    public func resize(width: Int, height: Int) {
        let w = max(1, width), h = max(1, height)
        guard w != self.width || h != self.height else { return }
        device.submit()
        device.waitUntilIdle()
        buffers.removeAll()
        current = nil
        device.waitUntilIdle() // releases the old buffers' references before ResizeBuffers
        _ = swapChain.pointee.lpVtbl!.pointee.ResizeBuffers!(swapChain, UInt32(Self.bufferCount), UInt32(w), UInt32(h),
                                                            DXGI_FORMAT_B8G8R8A8_UNORM,
                                                            UInt32(DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT.rawValue))
        self.width = w
        self.height = h
        wrapBuffers()
    }
}

/// Direct3D 12 `GPUSurface` presenting directly into a window's `D3D12SwapChain`.
@MainActor
public final class D3D12GPUSurface: GPUSurface {
    private let device: D3D12GPUDevice
    private let swapChain: D3D12SwapChain
    public var width: Int { swapChain.width }
    public var height: Int { swapChain.height }

    public init(device: D3D12GPUDevice, swapChain: D3D12SwapChain) {
        self.device = device
        self.swapChain = swapChain
    }

    public func resize(width: Int, height: Int) {
        swapChain.resize(width: width, height: height)
    }

    public func present(list: DisplayList, background: Color, compiler: DisplayListCompiler) -> Bool {
        guard list.width > 0, list.height > 0 else { return false }
        if list.width != width || list.height != height { swapChain.resize(width: list.width, height: list.height) }
        let target = swapChain.nextTarget()
        let frame = compiler.compile(list, device: device)
        let encoder = device.makeCommandEncoder(pass: GPURenderPassDescriptor(
            viewport: PixelRect(x: 0, y: 0, width: list.width, height: list.height),
            loadAction: .clear(background),
            targetTextureID: target.id
        ))
        compiler.encode(frame: frame, into: encoder, device: device)
        swapChain.present()
        return true
    }
}

#endif
