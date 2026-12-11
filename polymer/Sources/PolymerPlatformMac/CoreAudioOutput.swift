// macOS native audio output discovery backend using CoreAudio HAL properties.
#if os(macOS)
import CoreAudio
import AudioToolbox
import PolymerPlatform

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

/// A CoreAudio output stream: an AUHAL output unit taking 32-bit float interleaved samples
/// (the unit converts to the device's rate and layout). Its render callback only runs
/// `AudioRenderBridge.render`, which is allocation-, lock- and I/O-free.
public final class MacAudioOutputStream: AudioOutputStream, @unchecked Sendable {
    public let format: AudioStreamFormat
    private let bridge: AudioRenderBridge
    private let unit: AudioUnit

    init(deviceID: AudioDeviceID?, format: AudioStreamFormat, render: @escaping AudioRenderCallback) throws(AudioOutputError) {
        self.format = format
        bridge = AudioRenderBridge(format: format, render: render)

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw AudioOutputError("CoreAudio has no HAL output unit")
        }
        var made: AudioUnit?
        guard AudioComponentInstanceNew(component, &made) == noErr, let made else {
            throw AudioOutputError("could not create the CoreAudio output unit")
        }
        unit = made

        func set<T>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: T, _ what: String) throws(AudioOutputError) {
            var v = value
            let status = AudioUnitSetProperty(made, property, scope, 0, &v, UInt32(MemoryLayout<T>.size))
            guard status == noErr else {
                AudioComponentInstanceDispose(made)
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
            throw AudioOutputError("could not initialise the CoreAudio output unit (status \(status))")
        }
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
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
