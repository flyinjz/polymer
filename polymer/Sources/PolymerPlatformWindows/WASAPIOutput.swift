// UNVERIFIED: written without a Windows compiler. Every COM call below goes through the
// C vtables WinSDK imports (`p.pointee.lpVtbl!.pointee.Method!(p, ...)`); the first
// Windows build may need small signature fixes. The logic that is not COM lives in
// PolymerPlatform/AudioEndpoint.swift and is checked headlessly by `platform.wasapi-logic`.
//
// Windows audio output through WASAPI: endpoints from IMMDeviceEnumerator, event-driven
// shared-mode streams (float32; the audio engine converts rate and channels), optional
// exclusive-mode streams for bit-perfect output (float32 or the device's integer format),
// a render thread in the MMCSS "Pro Audio" class, and IMMNotificationClient for device
// changes. GUIDs, HRESULTs and flags are spelled out here so nothing depends on uuid.lib
// or on which macros the importer keeps; avrt.dll is loaded at run time like dwmapi.dll.
#if os(Windows)
import WinSDK
import PolymerWindowsC
import PolymerPlatform
import Synchronization

// MARK: - Constants

private enum WASAPI {
    static let ok: HRESULT = 0
    static func hr(_ v: UInt32) -> HRESULT { HRESULT(bitPattern: v) }
    static let deviceInvalidated = hr(0x8889_0004)    // AUDCLNT_E_DEVICE_INVALIDATED
    static let unsupportedFormat = hr(0x8889_0008)    // AUDCLNT_E_UNSUPPORTED_FORMAT
    static let deviceInUse = hr(0x8889_000A)          // AUDCLNT_E_DEVICE_IN_USE
    static let exclusiveNotAllowed = hr(0x8889_000E)  // AUDCLNT_E_EXCLUSIVE_MODE_NOT_ALLOWED
    static let bufferSizeNotAligned = hr(0x8889_0019) // AUDCLNT_E_BUFFER_SIZE_NOT_ALIGNED
    static let noInterface = hr(0x8000_4002)          // E_NOINTERFACE

    static let streamEventCallback: DWORD = 0x0004_0000 // AUDCLNT_STREAMFLAGS_EVENTCALLBACK
    static let streamAutoConvertPCM: DWORD = 0x8000_0000
    static let streamSRCDefaultQuality: DWORD = 0x0800_0000
    static let clsctxInprocServer: DWORD = 0x1
    static let deviceStateActive: DWORD = 0x1
    static let stgmRead: DWORD = 0
    static let coinitMultithreaded: DWORD = 0x0
    static let coinitApartmentThreaded: DWORD = 0x2
    static let waitObject0: DWORD = 0
    static let waitTimeout: DWORD = 0x102
    static let infinite: DWORD = 0xFFFF_FFFF
    static let vtLPWSTR: UInt16 = 31

    static let candidateRates = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000]
    static let idPrefix = "wasapi-"

    static var clsidMMDeviceEnumerator: GUID {
        GUID(Data1: 0xBCDE_0395, Data2: 0xE52F, Data3: 0x467C, Data4: (0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E))
    }
    static var iidIMMDeviceEnumerator: GUID {
        GUID(Data1: 0xA956_64D2, Data2: 0x9614, Data3: 0x4F35, Data4: (0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6))
    }
    static var iidIAudioClient: GUID {
        GUID(Data1: 0x1CB9_AD4C, Data2: 0xDBFA, Data3: 0x4C32, Data4: (0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2))
    }
    static var iidIAudioRenderClient: GUID {
        GUID(Data1: 0xF294_ACFC, Data2: 0x3146, Data3: 0x4483, Data4: (0xA7, 0xBF, 0xAD, 0xDC, 0xA7, 0xC2, 0x60, 0xE2))
    }
    static var iidIMMNotificationClient: GUID {
        GUID(Data1: 0x7991_EEC9, Data2: 0x7E89, Data3: 0x4D85, Data4: (0x83, 0x90, 0x6C, 0x70, 0x3C, 0xEC, 0x60, 0xC0))
    }
    static var iidIUnknown: GUID {
        GUID(Data1: 0, Data2: 0, Data3: 0, Data4: (0xC0, 0, 0, 0, 0, 0, 0, 0x46))
    }
    /// PKEY_Device_FriendlyName.
    static var friendlyNameKey: PROPERTYKEY {
        PROPERTYKEY(fmtid: GUID(Data1: 0xA45C_254E, Data2: 0xDF1C, Data3: 0x4EFD,
                                Data4: (0x80, 0x20, 0x67, 0xD1, 0x46, 0xA8, 0x50, 0xE0)), pid: 14)
    }

    static func describe(_ hr: HRESULT) -> String {
        "HRESULT 0x" + String(UInt32(bitPattern: hr), radix: 16, uppercase: true)
    }

    static func guidEquals(_ p: UnsafeRawPointer?, _ g: GUID) -> Bool {
        guard let p else { return false }
        return withUnsafeBytes(of: g) { $0.elementsEqual(UnsafeRawBufferPointer(start: p, count: 16)) }
    }

    static func string(_ p: UnsafePointer<UInt16>?) -> String? {
        guard let p else { return nil }
        return String(decodingCString: p, as: UTF16.self)
    }

    /// Releases any COM interface pointer through IUnknown.
    static func release<T>(_ p: UnsafeMutablePointer<T>?) {
        guard let p else { return }
        let u = UnsafeMutableRawPointer(p).assumingMemoryBound(to: IUnknown.self)
        _ = u.pointee.lpVtbl!.pointee.Release!(u)
    }
}

/// COM on the calling thread for the scope's lifetime. A thread already in another
/// apartment is used as it is (RPC_E_CHANGED_MODE is not an error here).
private struct COMScope {
    let owns: Bool
    init(_ model: DWORD = WASAPI.coinitApartmentThreaded) {
        owns = CoInitializeEx(nil, model) >= 0
    }
    func end() { if owns { CoUninitialize() } }
}

// MARK: - Endpoint helpers

private enum Endpoint {
    static func enumerator() throws(AudioOutputError) -> UnsafeMutablePointer<IMMDeviceEnumerator> {
        var clsid = WASAPI.clsidMMDeviceEnumerator
        var iid = WASAPI.iidIMMDeviceEnumerator
        var raw: UnsafeMutableRawPointer? = nil
        let hr = CoCreateInstance(&clsid, nil, WASAPI.clsctxInprocServer, &iid, &raw)
        guard hr == WASAPI.ok, let raw else {
            throw AudioOutputError("Windows audio device list unavailable (\(WASAPI.describe(hr))); check that the Windows Audio service is running")
        }
        return raw.assumingMemoryBound(to: IMMDeviceEnumerator.self)
    }

    static func defaultDevice(_ e: UnsafeMutablePointer<IMMDeviceEnumerator>) -> UnsafeMutablePointer<IMMDevice>? {
        var device: UnsafeMutablePointer<IMMDevice>? = nil
        let hr = e.pointee.lpVtbl!.pointee.GetDefaultAudioEndpoint!(e, eRender, eMultimedia, &device)
        return hr == WASAPI.ok ? device : nil
    }

    static func device(_ e: UnsafeMutablePointer<IMMDeviceEnumerator>, id: String) -> UnsafeMutablePointer<IMMDevice>? {
        var device: UnsafeMutablePointer<IMMDevice>? = nil
        let wide = Array(id.utf16) + [0]
        let hr = wide.withUnsafeBufferPointer { e.pointee.lpVtbl!.pointee.GetDevice!(e, $0.baseAddress, &device) }
        return hr == WASAPI.ok ? device : nil
    }

    static func id(_ device: UnsafeMutablePointer<IMMDevice>) -> String? {
        var p: LPWSTR? = nil
        guard device.pointee.lpVtbl!.pointee.GetId!(device, &p) == WASAPI.ok, let p else { return nil }
        defer { CoTaskMemFree(p) }
        return WASAPI.string(p)
    }

    static func friendlyName(_ device: UnsafeMutablePointer<IMMDevice>) -> String? {
        var store: UnsafeMutablePointer<IPropertyStore>? = nil
        guard device.pointee.lpVtbl!.pointee.OpenPropertyStore!(device, WASAPI.stgmRead, &store) == WASAPI.ok,
              let store else { return nil }
        defer { WASAPI.release(store) }
        var key = WASAPI.friendlyNameKey
        var value = PROPVARIANT()
        guard store.pointee.lpVtbl!.pointee.GetValue!(store, &key, &value) == WASAPI.ok else { return nil }
        // PROPVARIANT: VARTYPE at 0, the value union at 8 (on 32- and 64-bit Windows).
        let (vt, text) = withUnsafeBytes(of: &value) { raw in
            (raw.loadUnaligned(as: UInt16.self), raw.loadUnaligned(fromByteOffset: 8, as: UnsafeMutablePointer<UInt16>?.self))
        }
        guard vt == WASAPI.vtLPWSTR, let text else { return nil }
        defer { CoTaskMemFree(text) }
        return WASAPI.string(text)
    }

    static func activateClient(_ device: UnsafeMutablePointer<IMMDevice>) -> UnsafeMutablePointer<IAudioClient>? {
        var iid = WASAPI.iidIAudioClient
        var raw: UnsafeMutableRawPointer? = nil
        let hr = device.pointee.lpVtbl!.pointee.Activate!(device, &iid, WASAPI.clsctxInprocServer, nil, &raw)
        return hr == WASAPI.ok ? raw?.assumingMemoryBound(to: IAudioClient.self) : nil
    }

    /// The shared-mode engine format (IAudioClient::GetMixFormat).
    static func mixFormat(_ client: UnsafeMutablePointer<IAudioClient>) -> WaveFormat? {
        var p: UnsafeMutablePointer<WAVEFORMATEX>? = nil
        guard client.pointee.lpVtbl!.pointee.GetMixFormat!(client, &p) == WASAPI.ok, let p else { return nil }
        defer { CoTaskMemFree(p) }
        let raw = UnsafeRawPointer(p)
        let extra = Int(raw.loadUnaligned(fromByteOffset: 16, as: UInt16.self))
        return WaveFormat.parse(UnsafeRawBufferPointer(start: raw, count: 18 + extra))
    }

    static func withWaveFormat<R>(_ f: WaveFormat, _ body: (UnsafePointer<WAVEFORMATEX>) -> R) -> R {
        f.extensibleBytes.withUnsafeBytes { body($0.baseAddress!.assumingMemoryBound(to: WAVEFORMATEX.self)) }
    }

    static func supportsExclusive(_ client: UnsafeMutablePointer<IAudioClient>, _ f: WaveFormat) -> Bool {
        withWaveFormat(f) { client.pointee.lpVtbl!.pointee.IsFormatSupported!(client, AUDCLNT_SHAREMODE_EXCLUSIVE, $0, nil) } == WASAPI.ok
    }

    /// The first encoding the device takes in exclusive mode at this rate and channel count,
    /// integer formats that keep every bit of a `sourceBits` source first.
    static func exclusiveFormat(_ client: UnsafeMutablePointer<IAudioClient>, rate: Int, channels: Int, sourceBits: Int = 24) -> WaveFormat? {
        for enc in AudioSampleEncoding.exclusivePreference(sourceBits: sourceBits) {
            let f = WaveFormat(sampleRate: rate, channelCount: channels, encoding: enc)
            if supportsExclusive(client, f) { return f }
        }
        return nil
    }

    /// Channel count from the mix format, and the rates the device plays natively:
    /// the mix rate plus every candidate rate it takes in exclusive mode.
    static func capabilities(_ device: UnsafeMutablePointer<IMMDevice>) -> (rates: [Double], channels: Int) {
        guard let client = activateClient(device) else { return ([48_000], 2) }
        defer { WASAPI.release(client) }
        let mix = mixFormat(client)
        let channels = mix?.channelCount ?? 2
        var rates: [Int] = mix.map { [$0.sampleRate] } ?? []
        for rate in WASAPI.candidateRates where !rates.contains(rate) {
            if exclusiveFormat(client, rate: rate, channels: channels) != nil { rates.append(rate) }
        }
        if rates.isEmpty { rates = [48_000] }
        return (rates.sorted().map(Double.init), channels)
    }
}

// MARK: - Backend

public struct WindowsAudioOutputBackend: AudioOutputBackend {
    /// Shared (the Windows audio engine mixes and converts) or exclusive (Polymer owns the
    /// device; the stream's samples reach it unchanged, for bit-perfect playback).
    public let mode: AudioOutputMode
    private let monitor = WASAPIDeviceMonitor()

    public init(mode: AudioOutputMode = .shared) {
        self.mode = mode
    }

    public func listDevices() -> [AudioDeviceInfo] {
        let com = COMScope()
        defer { com.end() }
        guard let e = try? Endpoint.enumerator() else { return [] }
        defer { WASAPI.release(e) }
        var defaultID: String? = nil
        if let d = Endpoint.defaultDevice(e) {
            defaultID = Endpoint.id(d)
            WASAPI.release(d)
        }
        var collection: UnsafeMutablePointer<IMMDeviceCollection>? = nil
        guard e.pointee.lpVtbl!.pointee.EnumAudioEndpoints!(e, eRender, WASAPI.deviceStateActive, &collection) == WASAPI.ok,
              let collection else { return [] }
        defer { WASAPI.release(collection) }
        var count: UINT = 0
        guard collection.pointee.lpVtbl!.pointee.GetCount!(collection, &count) == WASAPI.ok else { return [] }

        var out: [AudioDeviceInfo] = []
        out.reserveCapacity(Int(count))
        for i in 0..<count {
            var device: UnsafeMutablePointer<IMMDevice>? = nil
            guard collection.pointee.lpVtbl!.pointee.Item!(collection, i, &device) == WASAPI.ok, let device else { continue }
            defer { WASAPI.release(device) }
            guard let id = Endpoint.id(device) else { continue }
            let caps = Endpoint.capabilities(device)
            out.append(AudioDeviceInfo(
                id: WASAPI.idPrefix + id,
                name: Endpoint.friendlyName(device) ?? "Audio output \(i + 1)",
                isDefault: id == defaultID,
                sampleRates: caps.rates,
                channelCount: caps.channels
            ))
        }
        return out
    }

    public func defaultDevice() -> AudioDeviceInfo? {
        let devices = listDevices()
        return devices.first(where: \.isDefault) ?? devices.first
    }

    @MainActor public func setDeviceChangeHandler(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) {
        monitor.setHandler(handler)
    }

    /// `format.exclusive` (or an exclusive backend) asks for exclusive mode; when the device
    /// refuses it, the stream opens shared and its `path.refusal` says why.
    public func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> any AudioOutputStream {
        guard format.exclusive || mode == .exclusive else { return try openStream(device: device, format: format, mode: .shared, render: render) }
        do {
            return try openStream(device: device, format: format, mode: .exclusive, render: render)
        } catch {
            let shared = try openStream(device: device, format: format, mode: .shared, render: render)
            shared.refusal = error.message
            return shared
        }
    }

    /// Opens a stream in `mode`. Exclusive mode never falls back to shared by itself: when
    /// the device refuses, the error says why, and the caller may open a shared stream.
    public func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, mode: AudioOutputMode, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> WindowsAudioOutputStream {
        try validate(format)
        var endpointID: String? = nil
        if let device {
            guard device.id.hasPrefix(WASAPI.idPrefix) else {
                throw AudioOutputError("\"\(device.id)\" is not a WASAPI device id; pick one from listDevices()")
            }
            endpointID = String(device.id.dropFirst(WASAPI.idPrefix.count))
        }
        return try WindowsAudioOutputStream(endpointID: endpointID, format: format, mode: mode, render: render, monitor: monitor)
    }
}

// MARK: - Stream

/// A WASAPI output stream. An event-driven render thread (MMCSS "Pro Audio") waits for
/// the device's buffer event and runs `AudioEndpointRenderer.service`, which only reads
/// the padding, renders through `AudioRenderBridge`, converts and releases the buffer:
/// no allocation, locks or I/O. If the device disappears the thread ends, `isDeviceLost`
/// turns true and the backend's device-change handler gets `.streamLost`.
public final class WindowsAudioOutputStream: AudioOutputStream, @unchecked Sendable {
    public let format: AudioStreamFormat
    public let mode: AudioOutputMode
    /// What the device is fed (float32 in shared mode; the negotiated format in exclusive).
    public let deviceFormat: WaveFormat
    public let deviceID: String
    public let bufferFrames: Int
    /// The shared-mode engine's rate (the device's own in exclusive mode).
    public let engineRate: Int
    /// Why exclusive mode was asked for and refused (set by the backend's fallback).
    public internal(set) var refusal = ""

    public var path: AudioOutputPath {
        AudioOutputPath(deviceRate: Double(engineRate), encoding: deviceFormat.encoding, exclusive: mode == .exclusive,
                        systemResamples: engineRate != deviceFormat.sampleRate, refusal: refusal)
    }

    private let renderer: AudioEndpointRenderer
    private let endpoint: WASAPIEndpoint
    private let device: UnsafeMutablePointer<IMMDevice>
    private let client: UnsafeMutablePointer<IAudioClient>
    private let renderClient: UnsafeMutablePointer<IAudioRenderClient>
    /// [buffer event, stop event], for WaitForMultipleObjects.
    private let handles: UnsafeMutablePointer<HANDLE?>
    private let waitMilliseconds: DWORD
    private let monitor: WASAPIDeviceMonitor
    /// Render thread handle (as an integer), 0 while stopped.
    private let thread = Mutex<Int>(0)
    private let lost = Atomic<Bool>(false)

    /// Times the device ran dry or the render thread missed a buffer event.
    public var underrunCount: Int { renderer.underrunCount }
    public var framesWritten: Int { renderer.framesWritten }
    public var isDeviceLost: Bool { lost.load(ordering: .acquiring) }

    fileprivate init(
        endpointID: String?, format: AudioStreamFormat, mode: AudioOutputMode,
        render: @escaping AudioRenderCallback, monitor: WASAPIDeviceMonitor
    ) throws(AudioOutputError) {
        self.format = format
        self.mode = mode
        self.monitor = monitor
        let rate = Int(format.sampleRate.rounded())
        guard Double(rate) == format.sampleRate else {
            throw AudioOutputError("WASAPI takes whole-number sample rates; \(format.sampleRate) Hz is not one")
        }

        let com = COMScope()
        defer { com.end() }
        let e = try Endpoint.enumerator()
        defer { WASAPI.release(e) }
        let found = if let endpointID { Endpoint.device(e, id: endpointID) } else { Endpoint.defaultDevice(e) }
        guard let device = found else {
            throw AudioOutputError(endpointID == nil
                ? "Windows has no default audio output; connect or enable one in Sound settings"
                : "audio output \"\(endpointID!)\" is gone; pick one from listDevices()")
        }
        var client: UnsafeMutablePointer<IAudioClient>? = nil
        var renderClient: UnsafeMutablePointer<IAudioRenderClient>? = nil
        var handlesMade = false
        let handles = UnsafeMutablePointer<HANDLE?>.allocate(capacity: 2)
        handles.initialize(repeating: nil, count: 2)
        func fail(_ message: String) -> AudioOutputError {
            WASAPI.release(renderClient)
            WASAPI.release(client)
            WASAPI.release(device)
            if handlesMade { CloseHandle(handles[0]); CloseHandle(handles[1]) }
            handles.deallocate()
            return AudioOutputError(message)
        }
        let name = Endpoint.friendlyName(device) ?? "the audio output"
        deviceID = WASAPI.idPrefix + (Endpoint.id(device) ?? "")

        guard let first = Endpoint.activateClient(device) else { throw fail("could not open \(name) (IAudioClient activation failed)") }
        client = first

        // Format and Initialize.
        let wave: WaveFormat
        if mode == .exclusive {
            guard let f = Endpoint.exclusiveFormat(first, rate: rate, channels: format.channelCount, sourceBits: format.sourceBits) else {
                let caps = Endpoint.capabilities(device)
                throw fail("\(name) does not take \(rate) Hz, \(format.channelCount) channels in exclusive mode "
                    + "(it plays \(caps.rates.map { Int($0) }) Hz, \(caps.channels) channels); use one of those or shared mode")
            }
            wave = f
            engineRate = rate
            var defaultPeriod: Int64 = 0, minimumPeriod: Int64 = 0
            _ = first.pointee.lpVtbl!.pointee.GetDevicePeriod!(first, &defaultPeriod, &minimumPeriod)
            var period = defaultPeriod > 0 ? defaultPeriod : 100_000
            var hr = Self.initialize(first, .exclusive, wave, period)
            if hr == WASAPI.bufferSizeNotAligned {
                // Retry with the aligned buffer size the device reports, on a fresh client.
                var frames: UINT32 = 0
                _ = first.pointee.lpVtbl!.pointee.GetBufferSize!(first, &frames)
                WASAPI.release(first)
                client = nil
                period = AudioEndpointTiming.duration(frames: Int(frames), sampleRate: rate)
                guard let again = Endpoint.activateClient(device) else { throw fail("could not reopen \(name) for an aligned buffer") }
                client = again
                hr = Self.initialize(again, .exclusive, wave, period)
            }
            switch hr {
            case WASAPI.ok: break
            case WASAPI.deviceInUse:
                throw fail("\(name) is in use by another app in exclusive mode; close it or use shared mode")
            case WASAPI.exclusiveNotAllowed:
                throw fail("\(name) does not allow exclusive mode; turn on \"Allow applications to take exclusive control\" in its Sound properties, or use shared mode")
            default:
                throw fail("could not start exclusive mode on \(name) (\(WASAPI.describe(hr))); use shared mode")
            }
        } else {
            wave = WaveFormat(sampleRate: rate, channelCount: format.channelCount, encoding: .float32)
            let mix = Endpoint.mixFormat(first)
            engineRate = mix?.sampleRate ?? rate
            let hr = Self.initialize(first, .shared, wave, 0,
                                     convert: mix?.sampleRate != rate || mix?.channelCount != format.channelCount)
            guard hr == WASAPI.ok else {
                throw fail(hr == WASAPI.unsupportedFormat
                    ? "the Windows audio engine refused \(rate) Hz, \(format.channelCount) channels float on \(name); use \(mix?.sampleRate ?? 48_000) Hz"
                    : "could not open \(name) in shared mode (\(WASAPI.describe(hr)))")
            }
        }
        let audio = client!
        deviceFormat = wave

        var frames: UINT32 = 0
        guard audio.pointee.lpVtbl!.pointee.GetBufferSize!(audio, &frames) == WASAPI.ok, frames > 0 else {
            throw fail("\(name) reported no buffer size")
        }
        bufferFrames = Int(frames)

        guard let bufferEvent = CreateEventW(nil, false, false, nil), let stopEvent = CreateEventW(nil, false, false, nil) else {
            throw fail("could not create audio events (Windows error \(GetLastError()))")
        }
        handles[0] = bufferEvent
        handles[1] = stopEvent
        handlesMade = true
        guard audio.pointee.lpVtbl!.pointee.SetEventHandle!(audio, bufferEvent) == WASAPI.ok else {
            throw fail("\(name) refused the buffer event")
        }
        var iid = WASAPI.iidIAudioRenderClient
        var raw: UnsafeMutableRawPointer? = nil
        let hr = audio.pointee.lpVtbl!.pointee.GetService!(audio, &iid, &raw)
        guard hr == WASAPI.ok, let raw else { throw fail("\(name) has no render service (\(WASAPI.describe(hr)))") }
        renderClient = raw.assumingMemoryBound(to: IAudioRenderClient.self)

        self.device = device
        self.client = audio
        self.renderClient = renderClient!
        self.handles = handles
        endpoint = WASAPIEndpoint(client: audio, renderClient: renderClient!, bufferFrames: Int(frames))
        renderer = AudioEndpointRenderer(format: wave, exclusive: mode == .exclusive, maxFrames: format.maxFrames, render: render)
        waitMilliseconds = DWORD(AudioEndpointTiming.waitTimeoutMilliseconds(bufferFrames: Int(frames), sampleRate: rate))
    }

    private static func initialize(
        _ client: UnsafeMutablePointer<IAudioClient>, _ mode: AudioOutputMode, _ wave: WaveFormat,
        _ period: Int64, convert: Bool = false
    ) -> HRESULT {
        var flags = WASAPI.streamEventCallback
        if convert { flags |= WASAPI.streamAutoConvertPCM | WASAPI.streamSRCDefaultQuality }
        let share = mode == .exclusive ? AUDCLNT_SHAREMODE_EXCLUSIVE : AUDCLNT_SHAREMODE_SHARED
        // Event-driven exclusive mode needs buffer duration == periodicity; shared mode takes 0 for both.
        return Endpoint.withWaveFormat(wave) {
            client.pointee.lpVtbl!.pointee.Initialize!(client, share, flags, period, mode == .exclusive ? period : 0, $0, nil)
        }
    }

    deinit {
        stop()
        WASAPI.release(renderClient)
        WASAPI.release(client)
        WASAPI.release(device)
        CloseHandle(handles[0])
        CloseHandle(handles[1])
        handles.deallocate()
    }

    public func start() throws(AudioOutputError) {
        var failure: AudioOutputError? = nil
        thread.withLock { running in
            guard running == 0 else { return }
            guard !lost.load(ordering: .acquiring) else {
                failure = AudioOutputError("the audio output was removed; open a new stream"); return
            }
            // Fill the empty buffer first so the device starts with real samples.
            if renderer.service(endpoint, priming: true) == .deviceLost {
                lost.store(true, ordering: .releasing)
                failure = AudioOutputError("the audio output was removed; open a new stream"); return
            }
            let hr = client.pointee.lpVtbl!.pointee.Start!(client)
            guard hr == WASAPI.ok else {
                failure = AudioOutputError("could not start audio output (\(WASAPI.describe(hr)))"); return
            }
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard let h = CreateThread(nil, 0, wasapiRenderThread, context, 0, nil) else {
                _ = client.pointee.lpVtbl!.pointee.Stop!(client)
                failure = AudioOutputError("could not create the audio thread (Windows error \(GetLastError()))"); return
            }
            running = Int(bitPattern: h)
        }
        if let failure { throw failure }
    }

    public func stop() {
        thread.withLock { running in
            guard running != 0, let h = UnsafeMutableRawPointer(bitPattern: running) else { return }
            SetEvent(handles[1])
            WaitForSingleObject(h, WASAPI.infinite)
            CloseHandle(h)
            running = 0
            _ = client.pointee.lpVtbl!.pointee.Stop!(client)
            _ = client.pointee.lpVtbl!.pointee.Reset!(client)
        }
    }

    /// Body of the render thread.
    fileprivate func renderLoop() {
        let com = COMScope(WASAPI.coinitMultithreaded)
        defer { com.end() }
        let mmcss = MMCSS.enter()
        defer { MMCSS.leave(mmcss) }
        let renderer = renderer, endpoint = endpoint, handles = handles, timeout = waitMilliseconds
        var deviceLost = false
        loop: while true {
            switch WaitForMultipleObjects(2, handles, false, timeout) {
            case WASAPI.waitObject0:
                if renderer.service(endpoint) == .deviceLost { deviceLost = true; break loop }
            case WASAPI.waitObject0 + 1:
                break loop
            case WASAPI.waitTimeout:
                renderer.recordStall()
            default:
                deviceLost = true
                break loop
            }
        }
        if deviceLost {
            lost.store(true, ordering: .releasing)
            monitor.report(.streamLost(deviceID: deviceID))
        }
    }
}

private let wasapiRenderThread: LPTHREAD_START_ROUTINE = { context in
    guard let context else { return 1 }
    Unmanaged<WindowsAudioOutputStream>.fromOpaque(context).takeUnretainedValue().renderLoop()
    return 0
}

/// The device buffer contract (`AudioEndpointBuffer`) over IAudioClient + IAudioRenderClient.
/// Each method is one COM call: real-time safe.
private struct WASAPIEndpoint: AudioEndpointBuffer {
    let client: UnsafeMutablePointer<IAudioClient>
    let renderClient: UnsafeMutablePointer<IAudioRenderClient>
    let bufferFrames: Int

    func currentPadding() -> Int? {
        var padding: UINT32 = 0
        return client.pointee.lpVtbl!.pointee.GetCurrentPadding!(client, &padding) == WASAPI.ok ? Int(padding) : nil
    }

    func acquire(frames: Int) -> UnsafeMutableRawPointer? {
        var data: UnsafeMutablePointer<BYTE>? = nil
        guard renderClient.pointee.lpVtbl!.pointee.GetBuffer!(renderClient, UINT32(frames), &data) == WASAPI.ok else { return nil }
        return UnsafeMutableRawPointer(data)
    }

    func release(frames: Int) {
        _ = renderClient.pointee.lpVtbl!.pointee.ReleaseBuffer!(renderClient, UINT32(frames), 0)
    }
}

/// MMCSS "Pro Audio" for the render thread, through avrt.dll loaded at run time.
private enum MMCSS {
    typealias SetFn = @convention(c) (UnsafePointer<UInt16>?, UnsafeMutablePointer<DWORD>?) -> UnsafeMutableRawPointer?
    typealias RevertFn = @convention(c) (UnsafeMutableRawPointer?) -> Int32

    struct Token { let module: HMODULE?; let task: UnsafeMutableRawPointer?; let revert: RevertFn? }

    static func enter() -> Token {
        let dll = Array("avrt.dll".utf16) + [0]
        guard let module = LoadLibraryW(dll) else { return Token(module: nil, task: nil, revert: nil) }
        guard let set = GetProcAddress(module, "AvSetMmThreadCharacteristicsW"),
              let revert = GetProcAddress(module, "AvRevertMmThreadCharacteristics") else {
            return Token(module: module, task: nil, revert: nil)
        }
        let name = Array("Pro Audio".utf16) + [0]
        var index: DWORD = 0
        let task = name.withUnsafeBufferPointer { unsafeBitCast(set, to: SetFn.self)($0.baseAddress, &index) }
        return Token(module: module, task: task, revert: unsafeBitCast(revert, to: RevertFn.self))
    }

    static func leave(_ t: Token) {
        if let task = t.task, let revert = t.revert { _ = revert(task) }
        if let module = t.module { _ = FreeLibrary(module) }
    }
}

// MARK: - Device notifications

/// Owns the IMMNotificationClient registration and forwards device changes to the
/// handler on the main actor. Registration state is only touched on the main actor.
final class WASAPIDeviceMonitor: @unchecked Sendable {
    typealias Handler = @MainActor @Sendable (AudioDeviceEvent) -> Void

    /// Laid out like a COM object: the vtable pointer first, then our context.
    private struct ClientObject {
        var vtable: UnsafeMutablePointer<IMMNotificationClientVtbl>
        var monitor: UnsafeMutableRawPointer
    }

    private let handler = Mutex<Handler?>(nil)
    private var enumerator: UnsafeMutablePointer<IMMDeviceEnumerator>? = nil
    private var object: UnsafeMutablePointer<ClientObject>? = nil
    private var com: COMScope? = nil

    /// Delivers `event` to the handler on the main actor (called on OS threads, never
    /// from the render loop's hot path).
    func report(_ event: AudioDeviceEvent) {
        guard let h = handler.withLock({ $0 }) else { return }
        Task { @MainActor in h(event) }
    }

    @MainActor func setHandler(_ h: Handler?) {
        handler.withLock { $0 = h }
        if h != nil, object == nil { register() }
        if h == nil, object != nil { unregister() }
    }

    @MainActor private func register() {
        let scope = COMScope()
        guard let e = try? Endpoint.enumerator() else { scope.end(); return }
        let vtable = UnsafeMutablePointer<IMMNotificationClientVtbl>.allocate(capacity: 1)
        vtable.initialize(to: Self.makeVtable())
        let obj = UnsafeMutablePointer<ClientObject>.allocate(capacity: 1)
        obj.initialize(to: ClientObject(vtable: vtable, monitor: Unmanaged.passUnretained(self).toOpaque()))
        let client = UnsafeMutableRawPointer(obj).assumingMemoryBound(to: IMMNotificationClient.self)
        guard e.pointee.lpVtbl!.pointee.RegisterEndpointNotificationCallback!(e, client) == WASAPI.ok else {
            obj.deallocate(); vtable.deallocate(); WASAPI.release(e); scope.end(); return
        }
        enumerator = e
        object = obj
        com = scope
    }

    @MainActor private func unregister() {
        guard let e = enumerator, let obj = object else { return }
        let client = UnsafeMutableRawPointer(obj).assumingMemoryBound(to: IMMNotificationClient.self)
        _ = e.pointee.lpVtbl!.pointee.UnregisterEndpointNotificationCallback!(e, client)
        WASAPI.release(e)
        obj.pointee.vtable.deallocate()
        obj.deallocate()
        enumerator = nil
        object = nil
        com?.end()
        com = nil
    }

    deinit {
        // Only reached when no backend copy holds the monitor; registration ends with it.
        if let e = enumerator, let obj = object {
            let client = UnsafeMutableRawPointer(obj).assumingMemoryBound(to: IMMNotificationClient.self)
            _ = e.pointee.lpVtbl!.pointee.UnregisterEndpointNotificationCallback!(e, client)
            WASAPI.release(e)
            obj.pointee.vtable.deallocate()
            obj.deallocate()
        }
    }

    /// The client's lifetime is the monitor's, so AddRef/Release are fixed.
    private static func makeVtable() -> IMMNotificationClientVtbl {
        var v = IMMNotificationClientVtbl()
        v.QueryInterface = { this, riid, ppv in
            if WASAPI.guidEquals(UnsafeRawPointer(riid), WASAPI.iidIUnknown)
                || WASAPI.guidEquals(UnsafeRawPointer(riid), WASAPI.iidIMMNotificationClient) {
                ppv?.pointee = UnsafeMutableRawPointer(this)
                return 0
            }
            ppv?.pointee = nil
            return WASAPI.noInterface
        }
        v.AddRef = { _ in 1 }
        v.Release = { _ in 1 }
        v.OnDeviceStateChanged = { this, _, _ in
            wasapiNotify(UnsafeMutableRawPointer(this), .devicesChanged); return 0
        }
        v.OnDeviceAdded = { this, _ in
            wasapiNotify(UnsafeMutableRawPointer(this), .devicesChanged); return 0
        }
        v.OnDeviceRemoved = { this, _ in
            wasapiNotify(UnsafeMutableRawPointer(this), .devicesChanged); return 0
        }
        v.OnDefaultDeviceChanged = { this, flow, role, id in
            if flow.rawValue == eRender.rawValue && role.rawValue == eMultimedia.rawValue {
                let deviceID = WASAPI.string(id).map { WASAPI.idPrefix + $0 }
                wasapiNotify(UnsafeMutableRawPointer(this), .defaultOutputChanged(deviceID: deviceID))
            }
            return 0
        }
        v.OnPropertyValueChanged = { _, _, _ in 0 }
        return v
    }

    fileprivate static func monitor(of this: UnsafeMutableRawPointer) -> WASAPIDeviceMonitor {
        let raw = this.assumingMemoryBound(to: ClientObject.self).pointee.monitor
        return Unmanaged<WASAPIDeviceMonitor>.fromOpaque(raw).takeUnretainedValue()
    }
}

/// Called from IMMNotificationClient methods on the MMDevice notification thread.
private func wasapiNotify(_ this: UnsafeMutableRawPointer?, _ event: AudioDeviceEvent) {
    guard let this else { return }
    WASAPIDeviceMonitor.monitor(of: this).report(event)
}
#endif
