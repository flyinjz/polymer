// The OS-independent half of a pull-model audio device (WASAPI's shape): sample
// encodings and their conversion, the WAVEFORMATEXTENSIBLE byte layout, period math,
// and the per-event buffer fill with underrun accounting. Backends keep only the OS
// calls; everything here is checked headlessly by `platform.wasapi-logic`.
import Synchronization

/// How one sample is stored in a device buffer (little-endian).
public enum AudioSampleEncoding: Equatable, Hashable, Sendable {
    case float32
    case int16
    /// 24-bit integer packed in 3 bytes.
    case int24
    /// Integer in a 32-bit container with `validBits` (24 or 32) significant bits, left-aligned.
    case int32(validBits: Int)

    public var bytesPerSample: Int {
        switch self {
        case .float32, .int32: 4
        case .int16: 2
        case .int24: 3
        }
    }

    public var validBits: Int {
        switch self {
        case .float32: 32
        case .int16: 16
        case .int24: 24
        case .int32(let bits): bits
        }
    }

    public var isFloat: Bool { self == .float32 }

    /// Order tried when a device takes only its own formats (exclusive mode), for any source.
    public static let exclusivePreference: [AudioSampleEncoding] = exclusivePreference(sourceBits: 24)

    /// Order tried in exclusive mode for a source of `sourceBits` (0: unknown, taken as 24).
    /// The device's own integer formats come first, widest first, then float32 (exact for
    /// up to 24 bits, but the driver turns it into integers itself); a format that would drop
    /// bits of the source comes only after every one that keeps them all.
    public static func exclusivePreference(sourceBits: Int) -> [AudioSampleEncoding] {
        let bits = sourceBits > 0 ? sourceBits : 24
        let all: [AudioSampleEncoding] = [.int32(validBits: 32), .int32(validBits: 24), .int24, .int16, .float32]
        return all.filter { $0.holds(bits: bits) } + all.filter { !$0.holds(bits: bits) }
    }

    /// Every sample of an integer source with `bits` significant bits reaches the device exactly.
    public func holds(bits: Int) -> Bool {
        isFloat ? bits <= 24 : bits <= validBits
    }

    /// Writes `count` float samples (-1...1) to `dst` in this encoding, clamping out-of-range
    /// values. Integer encodings of sources with at most 24 significant bits are exact.
    /// Real-time safe: no allocation, locks or I/O.
    public func encode(_ src: UnsafePointer<Float>, count: Int, into dst: UnsafeMutableRawPointer) {
        if self == .float32 {
            dst.copyMemory(from: src, byteCount: count * 4)
            return
        }
        var i = 0
        while i < count {
            store(Double(src[i]), at: i, into: dst)
            i += 1
        }
    }

    /// Writes `count` 64-bit samples (-1...1) in this encoding. Integer encodings are exact for
    /// sources of up to `validBits` bits (32-bit sources included); float32 keeps 24 bits.
    /// Real-time safe.
    public func encode(_ src: UnsafePointer<Double>, count: Int, into dst: UnsafeMutableRawPointer) {
        var i = 0
        while i < count {
            store(src[i], at: i, into: dst)
            i += 1
        }
    }

    @inline(__always)
    private func store(_ x: Double, at i: Int, into dst: UnsafeMutableRawPointer) {
        switch self {
        case .float32:
            dst.storeBytes(of: Float(x).bitPattern.littleEndian, toByteOffset: i * 4, as: UInt32.self)
        case .int16:
            dst.storeBytes(of: Int16(Self.quantize(x, bits: 16)).littleEndian, toByteOffset: i * 2, as: Int16.self)
        case .int24:
            let v = UInt32(bitPattern: Int32(Self.quantize(x, bits: 24)))
            dst.storeBytes(of: UInt8(truncatingIfNeeded: v), toByteOffset: i * 3, as: UInt8.self)
            dst.storeBytes(of: UInt8(truncatingIfNeeded: v >> 8), toByteOffset: i * 3 + 1, as: UInt8.self)
            dst.storeBytes(of: UInt8(truncatingIfNeeded: v >> 16), toByteOffset: i * 3 + 2, as: UInt8.self)
        case .int32(let bits):
            // Left-aligned; computed in 64 bits so a full-scale 32-bit sample does not overflow.
            let v = Int32(truncatingIfNeeded: Self.quantize(x, bits: bits) << Int64(32 - bits))
            dst.storeBytes(of: v.littleEndian, toByteOffset: i * 4, as: Int32.self)
        }
    }

    /// Nearest `bits`-bit signed integer to `x * 2^(bits-1)`, clamped to the integer range.
    @inline(__always)
    static func quantize(_ x: Float, bits: Int) -> Int64 { quantize(Double(x), bits: bits) }

    @inline(__always)
    static func quantize(_ x: Double, bits: Int) -> Int64 {
        let scale = Double(Int64(1) << (bits - 1))
        let v = (x * scale).rounded(.toNearestOrEven)
        if !(v >= -scale) { return -Int64(scale) }  // also catches NaN
        if v >= scale { return Int64(scale) - 1 }
        return Int64(v)
    }
}

/// A PCM device format as Windows describes it (WAVEFORMATEX / WAVEFORMATEXTENSIBLE),
/// built and read as bytes so the layout is checked on every OS.
public struct WaveFormat: Equatable, Hashable, Sendable {
    public var sampleRate: Int
    public var channelCount: Int
    public var encoding: AudioSampleEncoding
    public var channelMask: UInt32

    public init(sampleRate: Int, channelCount: Int, encoding: AudioSampleEncoding, channelMask: UInt32? = nil) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.encoding = encoding
        self.channelMask = channelMask ?? Self.defaultChannelMask(channelCount)
    }

    /// Size of WAVEFORMATEXTENSIBLE (packed): 18-byte WAVEFORMATEX + 22 extension bytes.
    public static let extensibleSize = 40
    static let tagPCM: UInt16 = 1, tagFloat: UInt16 = 3, tagExtensible: UInt16 = 0xFFFE
    /// Tail shared by KSDATAFORMAT_SUBTYPE_PCM (…0001) and _IEEE_FLOAT (…0003):
    /// {0000000X-0000-0010-8000-00AA00389B71}, little-endian bytes 4..<16.
    static let subtypeTail: [UInt8] = [0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71]

    /// KSAUDIO_SPEAKER_* masks: mono, stereo, 3.0, quad, 5.0, 5.1, 6.1, 7.1 surround.
    public static func defaultChannelMask(_ channels: Int) -> UInt32 {
        switch channels {
        case 1: 0x4
        case 2: 0x3
        case 3: 0x7
        case 4: 0x33
        case 5: 0x37
        case 6: 0x3F
        case 7: 0x13F
        case 8: 0x63F
        default: 0
        }
    }

    public var blockAlign: Int { channelCount * encoding.bytesPerSample }

    /// The 40 WAVEFORMATEXTENSIBLE bytes for this format.
    public var extensibleBytes: [UInt8] {
        var b: [UInt8] = []
        b.reserveCapacity(Self.extensibleSize)
        func u16(_ v: UInt16) { b.append(UInt8(v & 0xFF)); b.append(UInt8(v >> 8)) }
        func u32(_ v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { b.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
        u16(Self.tagExtensible)
        u16(UInt16(channelCount))
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * blockAlign))
        u16(UInt16(blockAlign))
        u16(UInt16(encoding.bytesPerSample * 8))
        u16(22)
        u16(UInt16(encoding.validBits))
        u32(channelMask)
        u32(encoding.isFloat ? 3 : 1)
        b.append(contentsOf: Self.subtypeTail)
        return b
    }

    /// Reads a WAVEFORMATEX (18 bytes + cbSize) or WAVEFORMATEXTENSIBLE. Nil for formats
    /// Polymer does not write (compressed, 8-bit, 64-bit float).
    public static func parse(_ raw: UnsafeRawBufferPointer) -> WaveFormat? {
        guard raw.count >= 16 else { return nil }
        func u16(_ o: Int) -> UInt16 { UInt16(raw[o]) | UInt16(raw[o + 1]) << 8 }
        func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
        var tag = u16(0)
        let channels = Int(u16(2)), rate = Int(u32(4)), bits = Int(u16(14))
        var valid = bits
        var mask: UInt32? = nil
        if tag == tagExtensible {
            guard raw.count >= extensibleSize, u16(16) >= 22 else { return nil }
            valid = Int(u16(18))
            mask = u32(20)
            for i in 0..<12 where raw[28 + i] != subtypeTail[i] { return nil }
            let sub = u32(24)
            guard sub == 1 || sub == 3 else { return nil }
            tag = UInt16(sub)
            if valid == 0 { valid = bits }
        }
        let encoding: AudioSampleEncoding
        switch (tag, bits, valid) {
        case (tagFloat, 32, 32): encoding = .float32
        case (tagPCM, 16, 16): encoding = .int16
        case (tagPCM, 24, 24): encoding = .int24
        case (tagPCM, 32, let v) where v == 24 || v == 32: encoding = .int32(validBits: v)
        default: return nil
        }
        guard channels >= 1, rate > 0 else { return nil }
        return WaveFormat(sampleRate: rate, channelCount: channels, encoding: encoding, channelMask: mask)
    }
}

/// Device periods in WASAPI's REFERENCE_TIME units (100 ns).
public enum AudioEndpointTiming {
    public static let unitsPerSecond: Int64 = 10_000_000

    /// Duration of `frames` at `sampleRate`, rounded to the nearest 100 ns. Exclusive mode
    /// passes this for both buffer duration and period after a BUFFER_SIZE_NOT_ALIGNED retry.
    public static func duration(frames: Int, sampleRate: Int) -> Int64 {
        (Int64(frames) * unitsPerSecond + Int64(sampleRate) / 2) / Int64(sampleRate)
    }

    /// Frames in `duration` at `sampleRate`, rounded to the nearest frame.
    public static func frames(duration: Int64, sampleRate: Int) -> Int {
        Int((duration * Int64(sampleRate) + unitsPerSecond / 2) / unitsPerSecond)
    }

    /// How long the render thread waits for a buffer event before counting a stall:
    /// four buffers, but at least 100 ms so a slow first wake-up is not a stall.
    public static func waitTimeoutMilliseconds(bufferFrames: Int, sampleRate: Int) -> Int {
        max(100, (4 * 1000 * bufferFrames + sampleRate - 1) / sampleRate)
    }
}

/// The device side of a pull-model output buffer, as WASAPI's IAudioClient and
/// IAudioRenderClient present it. `PolymerChecks` drives a fake one.
public protocol AudioEndpointBuffer {
    /// Total device buffer size in frames (IAudioClient::GetBufferSize).
    var bufferFrames: Int { get }
    /// Frames queued and not yet played (GetCurrentPadding); nil when the device is gone.
    func currentPadding() -> Int?
    /// Space for `frames` frames to write (GetBuffer); nil when the device is gone.
    func acquire(frames: Int) -> UnsafeMutableRawPointer?
    /// Hands the `frames` written back to the device (ReleaseBuffer).
    func release(frames: Int)
}

/// What one buffer event did.
public enum AudioEndpointService: Equatable, Sendable {
    case wrote(frames: Int)
    /// The device buffer was already full; nothing to do.
    case full
    /// The device went away (unplugged, disabled, format changed); stop and reopen.
    case deviceLost
}

/// Fills a device buffer from an `AudioRenderCallback` on each buffer event: asks the
/// device how much room there is, renders through `AudioRenderBridge`, converts to the
/// device encoding and counts underruns. Real-time safe once created.
public final class AudioEndpointRenderer: @unchecked Sendable {
    public let format: WaveFormat
    /// Exclusive mode: every event refills the whole buffer (no padding read).
    public let exclusive: Bool
    public let bridge: AudioRenderBridge
    /// 64-bit samples for integer device formats, encoded straight from 64 bits.
    private let doubles: UnsafeMutableBufferPointer<Double>
    private let underruns = Atomic<Int>(0)
    private let written = Atomic<Int>(0)

    public init(format: WaveFormat, exclusive: Bool, maxFrames: Int, render: @escaping AudioRenderCallback) {
        self.format = format
        self.exclusive = exclusive
        bridge = AudioRenderBridge(
            format: AudioStreamFormat(sampleRate: Double(format.sampleRate), channelCount: format.channelCount, maxFrames: maxFrames),
            render: render)
        doubles = .allocate(capacity: format.encoding.isFloat ? 0 : bridge.maxFrames * bridge.channelCount)
    }

    deinit { doubles.deallocate() }

    /// Times the device ran dry (shared mode: the buffer was empty at an event) or the
    /// render thread waited too long for an event (`recordStall`).
    public var underrunCount: Int { underruns.load(ordering: .relaxed) }
    public var framesWritten: Int { written.load(ordering: .relaxed) }

    /// Counts a missed event (the wait for the device timed out).
    public func recordStall() { underruns.add(1, ordering: .relaxed) }

    /// One buffer event. `priming` fills the empty buffer before the device starts and
    /// does not count the empty buffer as an underrun.
    public func service<D: AudioEndpointBuffer>(_ device: D, priming: Bool = false) -> AudioEndpointService {
        let frames: Int
        if exclusive {
            frames = device.bufferFrames
        } else {
            guard let padding = device.currentPadding() else { return .deviceLost }
            if padding == 0 && !priming { underruns.add(1, ordering: .relaxed) }
            frames = device.bufferFrames - padding
        }
        guard frames > 0 else { return .full }
        guard let out = device.acquire(frames: frames) else { return .deviceLost }
        if format.encoding.isFloat {
            bridge.render(into: out.assumingMemoryBound(to: Float.self), frameCount: frames)
        } else {
            let channels = format.channelCount, chunk = bridge.maxFrames
            let bytesPerFrame = format.blockAlign
            var done = 0
            while done < frames {
                let n = min(chunk, frames - done)
                bridge.render(doubles: doubles.baseAddress!, frameCount: n)
                format.encoding.encode(UnsafePointer(doubles.baseAddress!), count: n * channels, into: out + done * bytesPerFrame)
                done += n
            }
        }
        device.release(frames: frames)
        written.add(frames, ordering: .relaxed)
        return .wrote(frames: frames)
    }
}

/// A change to the system's audio outputs, reported on the main actor through
/// `AudioOutputBackend.setDeviceChangeHandler`. Polymer does not move a stream by itself:
/// reopen it on the new device.
public enum AudioDeviceEvent: Equatable, Hashable, Sendable {
    /// The system default output changed; nil when there is no output device left.
    case defaultOutputChanged(deviceID: String?)
    /// An output device was added, removed, enabled or disabled; call `listDevices()` again.
    case devicesChanged
    /// A running stream's device went away; the stream has stopped. Open a new one.
    case streamLost(deviceID: String)
}
