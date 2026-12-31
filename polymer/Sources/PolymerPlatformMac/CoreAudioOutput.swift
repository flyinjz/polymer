// macOS native audio output discovery backend using CoreAudio HAL properties.
#if os(macOS)
import CoreAudio
import AudioToolbox
import Darwin
import Dispatch
import PolymerPlatform
import Synchronization

public struct MacAudioOutputBackend: AudioOutputBackend {
    private static let candidateSampleRates: [Double] = [
        44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000,
    ]

    public init() {}

    public func listDevices() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.stride
        guard count > 0 else { return [] }

        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        var readSize = dataSize
        let status = deviceIDs.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &readSize,
                base
            )
        }
        guard status == noErr else { return [] }

        let defaultID = defaultOutputDeviceID()
        var out: [AudioDeviceInfo] = []
        out.reserveCapacity(count)

        for deviceID in deviceIDs {
            guard hasOutputStreams(deviceID) else { continue }
            let name = deviceName(deviceID)
            let rates = availableSampleRates(deviceID)
            let channels = outputChannelCount(deviceID)
            out.append(AudioDeviceInfo(
                id: "coreaudio-\(deviceID)",
                name: name,
                isDefault: deviceID == defaultID,
                sampleRates: rates,
                channelCount: channels
            ))
        }

        return out
    }

    public func defaultDevice() -> AudioDeviceInfo? {
        let devices = listDevices()
        return devices.first(where: \.isDefault) ?? devices.first
    }

    public func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> any AudioOutputStream {
        try validate(format)
        var deviceID: AudioDeviceID? = nil
        if let device {
            guard device.id.hasPrefix("coreaudio-"), let n = UInt32(device.id.dropFirst("coreaudio-".count)) else {
                throw AudioOutputError("\"\(device.id)\" is not a CoreAudio device id; pick one from listDevices()")
            }
            deviceID = n
        }
        return try MacAudioOutputStream(deviceID: deviceID, format: format, render: render)
    }

    private func defaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    private func hasOutputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        return status == noErr && size > 0
    }

    private func outputChannelCount(_ deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 2
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        var readSize = size
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &readSize, rawPtr) == noErr else {
            return 2
        }

        let listPtr = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
        var total = 0
        for buffer in buffers {
            total += Int(buffer.mNumberChannels)
        }
        return max(1, total)
    }

    private func deviceName(_ deviceID: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &cfName) { ptr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, ptr)
        }
        guard status == noErr, let cfStr = cfName?.takeRetainedValue() else {
            return "CoreAudio Output \(deviceID)"
        }
        return Self.swiftString(from: cfStr) ?? "CoreAudio Output \(deviceID)"
    }

    private func availableSampleRates(_ deviceID: AudioDeviceID) -> [Double] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0 else {
            return [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        }

        let count = Int(size) / MemoryLayout<AudioValueRange>.stride
        guard count > 0 else {
            return [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        }

        var ranges = [AudioValueRange](repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: count)
        var readSize = size
        let status = ranges.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &readSize, base)
        }
        guard status == noErr else {
            return [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        }

        var rates: Set<Double> = []
        for range in ranges {
            if range.mMinimum > 0, range.mMinimum == range.mMaximum {
                rates.insert(range.mMinimum)
            } else if range.mMaximum >= range.mMinimum {
                for candidate in Self.candidateSampleRates {
                    if candidate >= range.mMinimum && candidate <= range.mMaximum {
                        rates.insert(candidate)
                    }
                }
            }
        }
        let sorted = rates.sorted()
        return sorted.isEmpty ? [44_100, 48_000, 88_200, 96_000, 176_400, 192_000] : sorted
    }

    private static func swiftString(from cfString: CFString) -> String? {
        let encoding = CFStringBuiltInEncodings.UTF8.rawValue
        if let cPtr = CFStringGetCStringPtr(cfString, encoding) {
            return String(cString: cPtr)
        }
        let length = CFStringGetLength(cfString)
        let maxBytes = CFStringGetMaximumSizeForEncoding(length, encoding) + 1
        guard maxBytes > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: maxBytes)
        guard CFStringGetCString(cfString, &buf, maxBytes, encoding) else {
            return nil
        }
        let utf8 = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: utf8, as: UTF8.self)
    }
}

/// HAL property reads and writes.
private enum HAL {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var addr = address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> OSStatus {
        var addr = address(selector, scope)
        var v = value
        return AudioObjectSetPropertyData(object, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &v)
    }

    static func array<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ zero: T,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [T] {
        var addr = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var out = [T](repeating: zero, count: Int(size) / MemoryLayout<T>.stride)
        let status = out.withUnsafeMutableBytes { raw -> OSStatus in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, raw.baseAddress!)
        }
        return status == noErr ? Array(out.prefix(Int(size) / MemoryLayout<T>.stride)) : []
    }

    static func defaultOutput() -> AudioDeviceID? {
        let id = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(kAudioObjectUnknown))
        return id.flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    /// How a physical stream format stores samples; nil for anything but linear PCM.
    static func encoding(_ f: AudioStreamBasicDescription) -> AudioSampleEncoding? {
        guard f.mFormatID == kAudioFormatLinearPCM, f.mChannelsPerFrame > 0 else { return nil }
        let bytes = Int(f.mBytesPerFrame) / Int(f.mChannelsPerFrame), bits = Int(f.mBitsPerChannel)
        if f.mFormatFlags & kAudioFormatFlagIsFloat != 0 { return bits == 32 ? .float32 : nil }
        switch (bytes, bits) {
        case (2, 16): return .int16
        case (3, 24): return .int24
        case (4, 24), (4, 32): return .int32(validBits: bits)
        default: return nil
        }
    }
}

/// Puts a device in the state bit-perfect playback needs: its own clock at the stream's rate,
/// a physical format that holds every bit of the source, and, only when asked for, no other app
/// mixed in (hog mode).
private enum BitPerfectSetup {
    /// Switches the device's nominal rate to `rate` when it has that rate; waits up to a second
    /// for the switch. Returns the rate the device runs at afterwards.
    static func setRate(_ device: AudioDeviceID, _ rate: Double) -> Double {
        let current = HAL.get(device, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0
        guard current != rate else { return current }
        let ranges = HAL.array(device, kAudioDevicePropertyAvailableNominalSampleRates, AudioValueRange(mMinimum: 0, mMaximum: 0))
        guard ranges.contains(where: { rate >= $0.mMinimum && rate <= $0.mMaximum }),
              HAL.set(device, kAudioDevicePropertyNominalSampleRate, Float64(rate)) == noErr else { return current }
        for _ in 0..<100 {
            if let now = HAL.get(device, kAudioDevicePropertyNominalSampleRate, Float64(0)), now == rate { return now }
            usleep(10_000)
        }
        return HAL.get(device, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? current
    }

    /// Picks the output stream's physical format at `rate` that keeps `bits`-bit samples whole
    /// (the widest integer format, else float32), keeping its channel count. Returns how the
    /// device is fed afterwards.
    static func setPhysicalFormat(_ device: AudioDeviceID, rate: Double, bits: Int) -> AudioSampleEncoding? {
        let streams = HAL.array(device, kAudioDevicePropertyStreams, AudioStreamID(0), scope: kAudioDevicePropertyScopeOutput)
        guard let stream = streams.first,
              let now = HAL.get(stream, kAudioStreamPropertyPhysicalFormat, AudioStreamBasicDescription()) else { return nil }
        let zero = AudioStreamRangedDescription(mFormat: AudioStreamBasicDescription(), mSampleRateRange: AudioValueRange(mMinimum: 0, mMaximum: 0))
        let wanted = bits > 0 ? bits : 24
        func score(_ e: AudioSampleEncoding) -> Int {
            (e.holds(bits: wanted) ? 1000 : 0) + (e.isFloat ? 0 : 100) + e.validBits
        }
        let candidates = HAL.array(stream, kAudioStreamPropertyAvailablePhysicalFormats, zero).filter {
            rate >= $0.mSampleRateRange.mMinimum && rate <= $0.mSampleRateRange.mMaximum
                && $0.mFormat.mChannelsPerFrame == now.mChannelsPerFrame && HAL.encoding($0.mFormat) != nil
        }
        guard let best = candidates.max(by: { score(HAL.encoding($0.mFormat)!) < score(HAL.encoding($1.mFormat)!) }) else {
            return encoding(device)
        }
        var chosen = best.mFormat
        chosen.mSampleRate = rate
        if HAL.encoding(now) != HAL.encoding(chosen) || now.mSampleRate != rate {
            HAL.set(stream, kAudioStreamPropertyPhysicalFormat, chosen)
        }
        return encoding(device)
    }

    /// How the device gets the samples of a float32 stream now. Float32 carries 24 bits, so a wider format holds no more.
    static func encoding(_ device: AudioDeviceID) -> AudioSampleEncoding? {
        let stream = HAL.array(device, kAudioDevicePropertyStreams, AudioStreamID(0), scope: kAudioDevicePropertyScopeOutput).first
        let now = stream.flatMap { HAL.get($0, kAudioStreamPropertyPhysicalFormat, AudioStreamBasicDescription()) }.flatMap(HAL.encoding)
        return now == .int32(validBits: 32) ? .int32(validBits: 24) : now
    }

    /// Whether no other process plays to the device now.
    static func isAlone(on device: AudioDeviceID) -> Bool {
        let processes = HAL.array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, AudioObjectID(0))
        guard !processes.isEmpty else { return false }      // the system doesn't say
        return !processes.contains { p in
            HAL.get(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 && HAL.get(p, kAudioProcessPropertyPID, pid_t(-1)) != getpid()
                && HAL.array(p, kAudioProcessPropertyDevices, AudioDeviceID(0), scope: kAudioObjectPropertyScopeOutput).contains(device)
        }
    }

    /// Takes the device for this process alone (hog mode). True when this process holds it.
    static func hog(_ device: AudioDeviceID) -> Bool {
        let me = getpid()
        if HAL.get(device, kAudioDevicePropertyHogMode, pid_t(-1)) == me { return true }
        guard HAL.get(device, kAudioDevicePropertyHogMode, pid_t(-1)) == -1 else { return false }
        HAL.set(device, kAudioDevicePropertyHogMode, me)
        return HAL.get(device, kAudioDevicePropertyHogMode, pid_t(-1)) == me
    }

    static func releaseHog(_ device: AudioDeviceID) {
        if HAL.get(device, kAudioDevicePropertyHogMode, pid_t(-1)) == getpid() {
            HAL.set(device, kAudioDevicePropertyHogMode, pid_t(-1))
        }
    }
}

/// A CoreAudio output stream: an AUHAL output unit taking 32-bit float interleaved samples
/// (the unit converts to the device's rate and layout). Its render callback only runs
/// `AudioRenderBridge.render`, which is allocation-, lock- and I/O-free. A stream that matches the
/// device first switches it to the stream's rate and a physical format that holds the source, so the
/// AUHAL converts nothing. The device stays shared: the HAL adds up what the apps play, which with
/// one app is that app's samples; float32 carries 24 bits exactly and the HAL turns them back into
/// the same integers. The volume of a DAC that has one is set in the DAC. An exclusive stream also
/// takes the device in hog mode, so nothing can be mixed in.
public final class MacAudioOutputStream: AudioOutputStream, @unchecked Sendable {
    public let format: AudioStreamFormat
    private let bridge: AudioRenderBridge
    private let unit: AudioUnit
    /// The device this stream holds in hog mode, released when the stream goes.
    private let hogged: AudioDeviceID?
    private let target: AudioDeviceID?

    private struct Seen { var path: AudioOutputPath; var at: ContinuousClock.Instant; var isLooking = false }
    private let seen: Mutex<Seen>
    private static let looking = DispatchQueue(label: "polymer.audio.path", qos: .utility)

    /// Other apps come and go, and may change the device's rate. Asking the HAL can take a while, so what was seen last is given
    /// at once and looked at again, at most once a second.
    public var path: AudioOutputPath {
        let (path, isOld) = seen.withLock { s in
            let isOld = !s.path.exclusive && !s.isLooking && .now - s.at > .seconds(1)
            if isOld { s.isLooking = true }
            return (s.path, isOld)
        }
        if isOld, let target {
            Self.looking.async { [weak self] in
                guard let self else { return }
                let refusal = seen.withLock { $0.path.refusal }, now = Self.sharedPath(target, format, refusal: refusal)
                seen.withLock { $0 = Seen(path: now, at: .now) }
            }
        }
        return path
    }

    private static func sharedPath(_ device: AudioDeviceID, _ format: AudioStreamFormat, refusal: String = "") -> AudioOutputPath {
        let rate = HAL.get(device, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? format.sampleRate
        return AudioOutputPath(deviceRate: rate, encoding: BitPerfectSetup.encoding(device) ?? .float32, isAlone: BitPerfectSetup.isAlone(on: device),
                               systemResamples: rate != format.sampleRate, refusal: refusal)
    }

    init(deviceID: AudioDeviceID?, format: AudioStreamFormat, render: @escaping AudioRenderCallback) throws(AudioOutputError) {
        self.format = format
        bridge = AudioRenderBridge(format: format, render: render)

        // The device's own state first, so the output unit opens on it as it will play.
        let target = deviceID ?? HAL.defaultOutput()
        self.target = target
        var first = AudioOutputPath(deviceRate: format.sampleRate), hog: AudioDeviceID?
        if let target {
            var refusal = "", encoding: AudioSampleEncoding?, rate = format.sampleRate
            if format.exclusive {
                if BitPerfectSetup.hog(target) { hog = target } else { refusal = "another app has this device to itself" }
            }
            if format.exclusive || format.matchesDevice {
                rate = BitPerfectSetup.setRate(target, format.sampleRate)
                encoding = BitPerfectSetup.setPhysicalFormat(target, rate: rate, bits: format.sourceBits)
                if hog != nil, rate != format.sampleRate { refusal = "the device does not run at \(Int(format.sampleRate)) Hz" }
            }
            first = hog == nil ? Self.sharedPath(target, format, refusal: refusal)
                : AudioOutputPath(deviceRate: rate, encoding: encoding ?? .float32, exclusive: true, systemResamples: rate != format.sampleRate, refusal: refusal)
        }
        hogged = hog
        seen = Mutex(Seen(path: first, at: .now))

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            if let hog { BitPerfectSetup.releaseHog(hog) }
            throw AudioOutputError("CoreAudio has no HAL output unit")
        }
        var made: AudioUnit?
        guard AudioComponentInstanceNew(component, &made) == noErr, let made else {
            if let hog { BitPerfectSetup.releaseHog(hog) }
            throw AudioOutputError("could not create the CoreAudio output unit")
        }
        unit = made

        func set<T>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: T, _ what: String) throws(AudioOutputError) {
            var v = value
            let status = AudioUnitSetProperty(made, property, scope, 0, &v, UInt32(MemoryLayout<T>.size))
            guard status == noErr else {
                AudioComponentInstanceDispose(made)
                if let hog { BitPerfectSetup.releaseHog(hog) }
                throw AudioOutputError("CoreAudio refused \(what) (status \(status))")
            }
        }

        if let id = deviceID {
            try set(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, id, "device \(id); pick one from listDevices()")
        }
        let bytes = UInt32(MemoryLayout<Float>.size * format.channelCount)
        let asbd = AudioStreamBasicDescription(
            mSampleRate: format.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytes,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytes,
            mChannelsPerFrame: UInt32(format.channelCount),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        try set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, asbd,
                "\(format.sampleRate) Hz, \(format.channelCount) channels")
        let callback = AURenderCallbackStruct(
            inputProc: macAudioRender,
            inputProcRefCon: Unmanaged.passUnretained(bridge).toOpaque()
        )
        try set(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, callback, "the render callback")
        let status = AudioUnitInitialize(made)
        guard status == noErr else {
            AudioComponentInstanceDispose(made)
            if let hog { BitPerfectSetup.releaseHog(hog) }
            throw AudioOutputError("could not initialise the CoreAudio output unit (status \(status))")
        }
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        if let hogged { BitPerfectSetup.releaseHog(hogged) }
    }

    public func start() throws(AudioOutputError) {
        let status = AudioOutputUnitStart(unit)
        guard status == noErr else { throw AudioOutputError("could not start CoreAudio output (status \(status))") }
    }

    public func stop() {
        AudioOutputUnitStop(unit)
    }
}

/// The AUHAL render callback (real-time thread): fills the single interleaved float buffer.
private func macAudioRender(
    _ refCon: UnsafeMutableRawPointer,
    _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    _ timeStamp: UnsafePointer<AudioTimeStamp>,
    _ bus: UInt32,
    _ frameCount: UInt32,
    _ ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    guard let ioData else { return noErr }
    let bridge = Unmanaged<AudioRenderBridge>.fromOpaque(refCon).takeUnretainedValue()
    let buffers = UnsafeMutableAudioBufferListPointer(ioData)
    let frameBytes = MemoryLayout<Float>.size * bridge.channelCount
    guard buffers.count == 1, let data = buffers[0].mData,
          Int(buffers[0].mNumberChannels) == bridge.channelCount else {
        for b in buffers { if let d = b.mData { d.initializeMemory(as: UInt8.self, repeating: 0, count: Int(b.mDataByteSize)) } }
        flags.pointee.insert(.unitRenderAction_OutputIsSilence)
        return noErr
    }
    let frames = min(Int(frameCount), Int(buffers[0].mDataByteSize) / frameBytes)
    bridge.render(into: data.assumingMemoryBound(to: Float.self), frameCount: frames)
    return noErr
}
#endif
