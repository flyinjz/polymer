// iOS audio output: the RemoteIO unit under a playback audio session, which keeps sound
// going in the background and on the Lock Screen (`UIBackgroundModes` audio in Info.plist).
//
// The session asks the output for the stream's own rate (`preferredSampleRate`) and the unit
// takes 32-bit float, which holds 24-bit PCM exactly. A USB DAC usually takes the rate; the
// built-in speaker and AirPods run at 48 kHz and iOS converts. The system mixer and volume are
// always in the path, so `path` never says exclusive. `listDevices` reports the route's rate now.
#if os(iOS)
import AudioToolbox
import AVFAudio
import Foundation
import PolymerPlatform

public struct IOSAudioOutputBackend: AudioOutputBackend {
    public init() {}

    public func listDevices() -> [AudioDeviceInfo] {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.outputs
        let name = route.map(\.portName).joined(separator: " + ")
        return [AudioDeviceInfo(id: "ios-route", name: name.isEmpty ? "iPhone" : name, isDefault: true,
                                sampleRates: [session.sampleRate], channelCount: max(2, session.outputNumberOfChannels))]
    }

    public func defaultDevice() -> AudioDeviceInfo? { listDevices().first }

    /// Route changes (headphones out, a DAC plugged in) and interruptions (a call) that ended.
    @MainActor public func setDeviceChangeHandler(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) {
        IOSAudioObservers.shared.handler = handler
    }

    public func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> any AudioOutputStream {
        try validate(format)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(format.sampleRate)
            try session.setActive(true)
        } catch {
            throw AudioOutputError("the audio session refused playback: \(error)")
        }
        return try IOSAudioOutputStream(format: format, deviceRate: session.sampleRate, render: render)
    }
}

/// Watches the audio session and passes its changes to the app on the main actor.
@MainActor
final class IOSAudioObservers {
    static let shared = IOSAudioObservers()
    var handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)? {
        didSet { if handler != nil { observe() } }
    }
    private var tokens: [NSObjectProtocol] = []

    private func observe() {
        guard tokens.isEmpty else { return }
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { IOSAudioObservers.shared.handler?(.devicesChanged) }
        })
        tokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap { AVAudioSession.InterruptionType(rawValue: $0) } == .ended
            MainActor.assumeIsolated {
                // After a call the unit has stopped: the app opens a new stream.
                if ended { IOSAudioObservers.shared.handler?(.streamLost(deviceID: "ios-route")) }
            }
        })
    }
}

/// A RemoteIO output unit taking 32-bit float interleaved samples. Its render callback only
/// runs `AudioRenderBridge.render`, which is allocation-, lock- and I/O-free.
public final class IOSAudioOutputStream: AudioOutputStream, @unchecked Sendable {
    public let format: AudioStreamFormat
    /// iOS mixes every app's sound and applies the system volume, so no stream is exclusive;
    /// the rate matches when the route took the stream's own.
    public let path: AudioOutputPath
    private let bridge: AudioRenderBridge
    private let unit: AudioUnit

    init(format: AudioStreamFormat, deviceRate: Double, render: @escaping AudioRenderCallback) throws(AudioOutputError) {
        self.format = format
        path = AudioOutputPath(deviceRate: deviceRate, encoding: .float32, exclusive: false,
                               systemResamples: deviceRate != format.sampleRate,
                               refusal: format.exclusive ? "iOS mixes every app's sound, so it gives no app the output alone" : "")
        bridge = AudioRenderBridge(format: format, render: render)
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_RemoteIO,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw AudioOutputError("iOS has no RemoteIO output unit")
        }
        var made: AudioUnit?
        guard AudioComponentInstanceNew(component, &made) == noErr, let made else {
            throw AudioOutputError("could not create the RemoteIO output unit")
        }
        unit = made

        func set<T>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: T, _ what: String) throws(AudioOutputError) {
            var v = value
            let status = AudioUnitSetProperty(made, property, scope, 0, &v, UInt32(MemoryLayout<T>.size))
            guard status == noErr else {
                AudioComponentInstanceDispose(made)
                throw AudioOutputError("RemoteIO refused \(what) (status \(status))")
            }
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
            inputProc: iosAudioRender,
            inputProcRefCon: Unmanaged.passUnretained(bridge).toOpaque()
        )
        try set(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, callback, "the render callback")
        let status = AudioUnitInitialize(made)
        guard status == noErr else {
            AudioComponentInstanceDispose(made)
            throw AudioOutputError("could not initialise the RemoteIO output unit (status \(status))")
        }
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    public func start() throws(AudioOutputError) {
        let status = AudioOutputUnitStart(unit)
        guard status == noErr else { throw AudioOutputError("could not start RemoteIO output (status \(status))") }
    }

    public func stop() {
        AudioOutputUnitStop(unit)
    }
}

/// The RemoteIO render callback (real-time thread): fills the single interleaved float buffer.
private func iosAudioRender(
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
