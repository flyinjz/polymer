// Real-time gapless playback engine bridging decoded audio tracks into
// lock-free SPSC ring buffers and the 64-bit float AudioGraph.
// Standard library + Synchronization only; renderOutput performs zero heap
// allocations, zero locks, and zero I/O.
import PolymerBase
import Synchronization

// MARK: - Playback State & Codec Hints

/// Transport state of `GaplessPlaybackEngine`.
public enum PlaybackState: Int, Equatable, Hashable, Sendable {
    case stopped = 0
    case playing = 1
    case paused = 2
    case ended = 3
}

/// Optional codec hint for `AudioTrackSource.decode(fromBytes:...)`.
public enum AudioCodecHint: Equatable, Hashable, Sendable {
    case auto
    case wav
    case aiff
    case flac
    case alac
    case mp3
}

/// Lock-free telemetry snapshot read safely from UI or diagnostic threads.
public struct PlaybackSnapshot: Equatable, Sendable {
    public var state: PlaybackState
    public var trackIndex: Int
    public var framePosition: Int
    public var totalFrames: Int
    public var peakL: Double
    public var peakR: Double
    public var rmsL: Double
    public var rmsR: Double
    public var underrunCount: Int
    public var trackChangeCount: Int

    public init(
        state: PlaybackState,
        trackIndex: Int,
        framePosition: Int,
        totalFrames: Int,
        peakL: Double,
        peakR: Double,
        rmsL: Double,
        rmsR: Double,
        underrunCount: Int,
        trackChangeCount: Int = 0
    ) {
        self.state = state
        self.trackIndex = trackIndex
        self.framePosition = framePosition
        self.totalFrames = totalFrames
        self.peakL = peakL
        self.peakR = peakR
        self.rmsL = rmsL
        self.rmsR = rmsR
        self.underrunCount = underrunCount
        self.trackChangeCount = trackChangeCount
    }
}

// MARK: - Audio Track Source

/// Represents a decoded or chunk-streamed PCM track queued for playback.
public struct AudioTrackSource: Sendable {
    public let id: String
    public let format: AudioFormat
    public let totalFrames: Int
    public let replayGainDB: Double?
    public let samples: [Double]

    private let chunkProvider: (@Sendable (Int, Int) -> ArraySlice<Double>)?

    /// Creates a track backed by an in-memory interleaved 64-bit float PCM array.
    public init(
        id: String,
        format: AudioFormat,
        samples: [Double],
        replayGainDB: Double? = nil
    ) {
        self.id = id
        self.format = format
        self.totalFrames = format.channelCount > 0 ? (samples.count / format.channelCount) : 0
        self.replayGainDB = replayGainDB
        self.samples = samples
        self.chunkProvider = nil
    }

    /// Creates a track backed by a chunked PCM provider `(startFrame, frameCount) -> ArraySlice<Double>`.
    public init(
        id: String,
        format: AudioFormat,
        totalFrames: Int,
        replayGainDB: Double? = nil,
        provider: @escaping @Sendable (Int, Int) -> ArraySlice<Double>
    ) {
        self.id = id
        self.format = format
        self.totalFrames = max(0, totalFrames)
        self.replayGainDB = replayGainDB
        self.samples = []
        self.chunkProvider = provider
    }

    /// Reads interleaved PCM samples for `[startFrame ..< startFrame + frameCount]`.
    public func readFrames(startFrame: Int, frameCount: Int) -> ArraySlice<Double> {
        guard startFrame >= 0, frameCount > 0, startFrame < totalFrames else {
            return ArraySlice<Double>()
        }
        let clamped = min(frameCount, totalFrames - startFrame)
        if let provider = chunkProvider {
            return provider(startFrame, clamped)
        }
        let ch = format.channelCount
        let startIdx = startFrame * ch
        let endIdx = min(samples.count, (startFrame + clamped) * ch)
        guard startIdx < endIdx else { return ArraySlice<Double>() }
        return samples[startIdx..<endIdx]
    }

    /// Decodes an audio file byte buffer (WAV, AIFF, FLAC, ALAC/M4A, or MP3) into an `AudioTrackSource`.
    public static func decode(
        fromBytes data: [UInt8],
        id: String = "",
        replayGainDB: Double? = nil,
        formatHint: AudioCodecHint = .auto
    ) throws(AudioDecoderError) -> AudioTrackSource {
        let resolved: AudioCodecHint
        if formatHint == .auto {
            resolved = detectCodec(in: data)
        } else {
            resolved = formatHint
        }

        let decoded: DecodedAudio
        switch resolved {
        case .wav:
            decoded = try WAVDecoder.decode(data)
        case .aiff:
            decoded = try AIFFDecoder.decode(data)
        case .flac:
            decoded = try FLACDecoder.decode(data)
        case .alac:
            decoded = try ALACDecoder.decodeM4A(data)
        case .mp3:
            decoded = try MP3Decoder.decode(data)
        case .auto:
            throw AudioDecoderError.unsupportedFormat("unable to detect audio format from input bytes")
        }

        return AudioTrackSource(
            id: id,
            format: decoded.format,
            samples: decoded.samples,
            replayGainDB: replayGainDB
        )
    }

    private static func detectCodec(in data: [UInt8]) -> AudioCodecHint {
        guard data.count >= 4 else { return .auto }
        let tag = String(decoding: data[0..<4], as: UTF8.self)
        if tag == "RIFF" && data.count >= 12 && String(decoding: data[8..<12], as: UTF8.self) == "WAVE" {
            return .wav
        }
        if tag == "FORM" && data.count >= 12 {
            let form = String(decoding: data[8..<12], as: UTF8.self)
            if form == "AIFF" || form == "AIFC" { return .aiff }
        }
        if tag == "fLaC" {
            return .flac
        }
        if data.count >= 8 && String(decoding: data[4..<8], as: UTF8.self) == "ftyp" {
            return .alac
        }
        if data[0] == 0x49 && data[1] == 0x44 && data[2] == 0x33 { // "ID3"
            return .mp3
        }
        if MP3FrameHeader.parse(from: data, at: 0) != nil {
            return .mp3
        }
        return .auto
    }
}

// MARK: - Internal Boundary Telemetry Event

private struct TrackBoundaryEvent: Sendable {
    var streamFrame: Int
    var trackIndex: Int
    var totalFrames: Int
    var initialTrackFrame: Int
    var fileFramesPerOutputFrame: Double
}

/// A telemetry value with the low 16 bits of the generation it was written in, in one atomic word.
private enum Stamped {
    static func pack(_ value: Int, _ generation: Int) -> UInt64 {
        UInt64(generation & 0xFFFF) << 48 | UInt64(max(0, value)) & 0xFFFF_FFFF_FFFF
    }
    static func value(_ word: UInt64) -> Int { Int(word & 0xFFFF_FFFF_FFFF) }

    /// Writes from the audio thread unless a control call has moved on to another generation.
    @inline(__always)
    static func publish(_ value: Int, _ generation: Int, to word: borrowing Atomic<UInt64>) {
        let old = word.load(ordering: .relaxed)
        guard old >> 48 == UInt64(generation & 0xFFFF) else { return }
        _ = word.compareExchange(expected: old, desired: pack(value, generation), ordering: .acquiringAndReleasing)
    }
}

// MARK: - Gapless Playback Engine

/// Real-time gapless playback controller bridging a playlist of `AudioTrackSource`s
/// into pre-allocated lock-free `SPSCRingBuffer<Double>` read-ahead queues and `AudioGraph`.
///
/// Threading contract:
/// - Control and decode methods (`setQueue`, `enqueue`, `play`, `pause`, `stop`, `seek`,
///   `nextTrack`, `previousTrack`, `pumpReadAhead`) may be called from any thread but the audio
///   thread, at the same time. A control call waits at most for one short block to be resampled,
///   never for a file: tracks are read outside the lock, and a block read for a position that a
///   seek has since left is dropped.
/// - `renderOutput(into:frameCount:)` is real-time safe (zero heap allocations, zero locks,
///   zero I/O) and may execute concurrently on a real-time audio callback thread.
/// - `snapshot()` is lock-free and safe to call from any thread.
public final class GaplessPlaybackEngine: @unchecked Sendable {
    public let outputFormat: AudioFormat
    public let maxCallbackFrames: Int
    public let audioGraph: AudioGraph

    /// How tracks are mixed into the read-ahead.
    private struct Mix {
        var replayGain = false
        var preampDB = 0.0
        var crossfadeSeconds = 0.0
        var curve = CrossfadeCurve.equalPower
    }
    public var enableReplayGain: Bool {
        get { control.withLock { _ in mix.replayGain } }
        set { control.withLock { _ in mix.replayGain = newValue } }
    }
    public var replayGainPreampDB: Double {
        get { control.withLock { _ in mix.preampDB } }
        set { control.withLock { _ in mix.preampDB = newValue } }
    }
    public var crossfadeSeconds: Double {
        get { control.withLock { _ in mix.crossfadeSeconds } }
        set { control.withLock { _ in mix.crossfadeSeconds = newValue } }
    }
    public var crossfadeCurve: CrossfadeCurve {
        get { control.withLock { _ in mix.curve } }
        set { control.withLock { _ in mix.curve = newValue } }
    }
    /// Whether `seek` fills the read-ahead before it returns, which reads the file on the calling
    /// thread. Apps with a pump task turn it off: the task fills it within its next turn.
    public let prefillsOnSeek: Bool

    /// The playlist.
    public var queue: [AudioTrackSource] { control.withLock { _ in tracks } }

    // Lock order: `pumping` (one pump at a time, held while files are read), then `control` (short).
    private let pumping = Mutex<Void>(())
    private let control = Mutex<Void>(())

    // Guarded by `control`: the playlist, the mix and the producer's place in it.
    private var mix = Mix()
    private var tracks: [AudioTrackSource] = []
    private var producerTrackIndex: Int = 0
    private var producerFrameCursor: Int = 0
    private var producerStreamFramesWritten: Int = 0
    /// The track the resampler's history belongs to; -1 after a seek (it starts from silence).
    private var resamplerTrackIndex: Int = -1
    private var resamplerPendingOut: [Double] = []
    private var resamplerPendingOffset: Int = 0
    private var producerChunkScratch: [Double] = []
    private var resamplerInScratch: [Double] = []
    private var resamplerOutScratch: [Double] = []
    /// Guarded by `pumping`. Kept between tracks and seeks: its filter table takes a while to make.
    private var resampler: SincResampler?

    // Ping-pong pre-allocated SPSC ring buffers so seek/reset never race with renderOutput.
    // `generation` counts resets; its low bit names the ring in use.
    private let ringBuffers: (SPSCRingBuffer<Double>, SPSCRingBuffer<Double>)
    private let boundaryRings: (SPSCRingBuffer<TrackBoundaryEvent>, SPSCRingBuffer<TrackBoundaryEvent>)
    private let generation = Atomic<Int>(0)
    private let consumerReadingRing = Atomic<Int>(-1)
    /// The generation whose last track has been read to its end; -1 while there is more to read.
    private let endOfStreamGeneration = Atomic<Int>(-1)
    private let seekInitialTrackFrame = Atomic<Int>(0)
    private let seekFileFramesPerOutputFrameBits = Atomic<UInt64>(1.0.bitPattern)

    // Pre-allocated audio-thread scratch buffer and audio-thread-only consumer cursors.
    private let pullScratch: AudioBufferStorage
    private var consumerGeneration: Int = 0
    private var consumedStreamFrames: Int = 0
    // Track position = consumerBaseFrame + consumerOutFrames * consumerRatio (file frames).
    private var consumerBaseFrame: Int = 0
    private var consumerOutFrames: Int = 0
    private var consumerRatio: Double = 1.0
    private var consumerTotalFrames: Int = 0
    private var pendingBoundary: TrackBoundaryEvent? = nil

    // Lock-free atomic transport & telemetry state.
    private let stateRaw = Atomic<Int>(PlaybackState.stopped.rawValue)
    // Written by control calls and by the audio thread, so each carries its generation: a callback
    // that was already running during a seek cannot overwrite the new position.
    private let currentTrackIndexAtomic = Atomic<UInt64>(0)
    private let currentFramePositionAtomic = Atomic<UInt64>(0)
    private let currentTotalFramesAtomic = Atomic<UInt64>(0)
    private let trackChangeCounter = Atomic<Int>(0)
    private let underrunCounter = Atomic<Int>(0)
    private let peakLBits = Atomic<UInt64>(0.0.bitPattern)
    private let peakRBits = Atomic<UInt64>(0.0.bitPattern)
    private let rmsLBits = Atomic<UInt64>(0.0.bitPattern)
    private let rmsRBits = Atomic<UInt64>(0.0.bitPattern)

    public init(
        outputFormat: AudioFormat = AudioFormat(sampleRate: 48_000.0, channelCount: 2, bitDepth: 64),
        readAheadFrames: Int = 16_384,
        maxCallbackFrames: Int = 4096,
        prefillsOnSeek: Bool = true,
        audioGraph: AudioGraph = AudioGraph()
    ) {
        precondition(outputFormat.sampleRate > 0 && outputFormat.channelCount > 0 && maxCallbackFrames > 0)
        self.outputFormat = outputFormat
        self.maxCallbackFrames = maxCallbackFrames
        self.prefillsOnSeek = prefillsOnSeek
        self.audioGraph = audioGraph
        self.audioGraph.prepare(
            maxFrames: maxCallbackFrames,
            channelCount: outputFormat.channelCount,
            sampleRate: outputFormat.sampleRate
        )

        let ringSamples = max(maxCallbackFrames * 2, readAheadFrames) * outputFormat.channelCount
        self.ringBuffers = (
            SPSCRingBuffer<Double>(minimumCapacity: ringSamples),
            SPSCRingBuffer<Double>(minimumCapacity: ringSamples)
        )
        self.boundaryRings = (
            SPSCRingBuffer<TrackBoundaryEvent>(minimumCapacity: 64),
            SPSCRingBuffer<TrackBoundaryEvent>(minimumCapacity: 64)
        )
        self.pullScratch = AudioBufferStorage(frameCapacity: maxCallbackFrames, channelCount: outputFormat.channelCount)
        self.producerChunkScratch = [Double](repeating: 0.0, count: 1024 * outputFormat.channelCount)
        self.resamplerInScratch = [Double](repeating: 0.0, count: 512 * outputFormat.channelCount)
        self.resamplerOutScratch = [Double](repeating: 0.0, count: 2048 * outputFormat.channelCount)
    }

    /// Current transport state (lock-free atomic load).
    public var state: PlaybackState {
        PlaybackState(rawValue: stateRaw.load(ordering: .acquiring)) ?? .stopped
    }

    /// Current track index (lock-free atomic load).
    public var currentTrackIndex: Int {
        Stamped.value(currentTrackIndexAtomic.load(ordering: .acquiring))
    }

    /// Number of gapless/crossfaded track transitions observed so far.
    public var trackChangeCount: Int {
        trackChangeCounter.load(ordering: .acquiring)
    }

    /// Number of buffer underruns observed during playback.
    public var underrunCount: Int {
        underrunCounter.load(ordering: .acquiring)
    }

    /// Number of frames currently buffered in the active read-ahead ring buffer.
    public var bufferedFrames: Int {
        let ring = ring(at: generation.load(ordering: .acquiring) & 1)
        return max(0, ring.availableToRead) / outputFormat.channelCount
    }

    /// Replaces the playlist queue and resets playback position to the start of `startIndex`.
    public func setQueue(_ tracks: [AudioTrackSource], startIndex: Int = 0) {
        var old = tracks
        control.withLock { _ in
            swap(&self.tracks, &old)
            reset(track: min(max(0, startIndex), max(0, tracks.count - 1)), frame: 0)
        }
        // The old sources (and their files) go here, outside the lock.
    }

    /// Appends a track to the end of the playlist queue. If read-ahead had already passed the
    /// end of the queue, it continues gaplessly into the new track; if playback had already
    /// ended, the engine pauses at the start of the new track, so `play()` continues from it.
    public func enqueue(_ track: AudioTrackSource) {
        control.withLock { _ in
            let index = tracks.count
            tracks.append(track)
            if index == 0 {
                reset(track: 0, frame: 0)
                return
            }
            // `advance` found no track here, so the boundary was never announced.
            if producerTrackIndex == index { announce(index, frame: 0) }
            endOfStreamGeneration.store(-1, ordering: .releasing)
            if state == .ended {
                reset(track: index, frame: 0)
                stateRaw.store(PlaybackState.paused.rawValue, ordering: .releasing)
            }
        }
    }

    /// Starts or resumes playback.
    public func play() {
        let restarted: Bool? = control.withLock { _ in
            guard !tracks.isEmpty else { return nil }
            guard state == .ended else { return false }
            reset(track: 0, frame: 0)
            return true
        }
        guard let restarted else { return }
        if restarted && prefillsOnSeek { pumpReadAhead() }
        stateRaw.store(PlaybackState.playing.rawValue, ordering: .releasing)
    }

    /// Pauses playback while preserving buffered position for instantaneous resume.
    public func pause() {
        _ = stateRaw.compareExchange(expected: PlaybackState.playing.rawValue, desired: PlaybackState.paused.rawValue,
                                     ordering: .acquiringAndReleasing)
    }

    /// Stops playback and rewinds to frame 0 of the current track.
    public func stop() {
        stateRaw.store(PlaybackState.stopped.rawValue, ordering: .releasing)
        control.withLock { _ in reset(track: min(currentTrackIndex, max(0, tracks.count - 1)), frame: 0) }
        audioGraph.reset()
        clearMeters()
    }

    /// Seeks to `frame` within `trackIndex` (or the current track if `nil`).
    /// Swaps the ping-pong read-ahead ring buffer so the audio thread never waits, and drops what
    /// a pump was reading for the old place. With `prefillsOnSeek` the very next `renderOutput`
    /// begins at the seek target; without it the output is silent until the next pump.
    public func seek(toFrame frame: Int, trackIndex: Int? = nil) {
        let moved = control.withLock { _ in seekLocked(toFrame: frame, trackIndex: trackIndex ?? currentTrackIndex) }
        if moved && prefillsOnSeek { pumpReadAhead() }
    }

    private func seekLocked(toFrame frame: Int, trackIndex: Int) -> Bool {
        guard !tracks.isEmpty else { return false }
        let target = min(max(0, trackIndex), tracks.count - 1)
        reset(track: target, frame: min(max(0, frame), tracks[target].totalFrames))
        return true
    }

    /// Advances to the next queued track (if available).
    public func nextTrack() { skip(1) }

    /// Returns to the previous queued track (if available).
    public func previousTrack() { skip(-1) }

    private func skip(_ by: Int) {
        let moved = control.withLock { _ in
            let from = currentTrackIndex, to = max(0, from + by)
            guard to < tracks.count else { return false }
            if to != from { trackChangeCounter.wrappingAdd(1, ordering: .relaxed) }
            return seekLocked(toFrame: 0, trackIndex: to)
        }
        if moved && prefillsOnSeek { pumpReadAhead() }
    }

    /// Returns a lock-free snapshot of transport state, position, metering, and underrun telemetry.
    /// `framePosition` and `totalFrames` are in the current track's file frames (the unit of
    /// `seek(toFrame:)`), whatever the output rate.
    public func snapshot() -> PlaybackSnapshot {
        PlaybackSnapshot(
            state: state,
            trackIndex: currentTrackIndex,
            framePosition: Stamped.value(currentFramePositionAtomic.load(ordering: .acquiring)),
            totalFrames: Stamped.value(currentTotalFramesAtomic.load(ordering: .acquiring)),
            peakL: Double(bitPattern: peakLBits.load(ordering: .acquiring)),
            peakR: Double(bitPattern: peakRBits.load(ordering: .acquiring)),
            rmsL: Double(bitPattern: rmsLBits.load(ordering: .acquiring)),
            rmsR: Double(bitPattern: rmsRBits.load(ordering: .acquiring)),
            underrunCount: underrunCounter.load(ordering: .acquiring),
            trackChangeCount: trackChangeCounter.load(ordering: .acquiring)
        )
    }

    // MARK: Producer Read-Ahead (Off Audio Thread)

    /// What a pump does next: nothing, count what was already written, or read a block of a track.
    private enum Step {
        case done
        case wrote(Int)
        case read(Block)
    }

    /// A block to read outside the lock, with the generation it is for.
    private struct Block {
        var generation: Int
        var track: AudioTrackSource
        var start: Int
        var frames: Int
        /// Room for output frames.
        var free: Int
        /// The next track, when this block lies in the crossfade.
        var next: AudioTrackSource?
        var fadeOffset = 0
        var fadeFrames = 0
        var resamples = false
    }

    /// Pumps decoded audio from the playlist into the read-ahead ring until it is full or
    /// `maxFrames` output frames were written. Call it periodically off the audio thread (or
    /// before `renderOutput` in deterministic tests). Returns the number of frames written.
    @discardableResult
    public func pumpReadAhead(maxFrames: Int = .max) -> Int {
        pumping.withLock { _ in
            var total = 0
            while total < maxFrames {
                switch control.withLock({ _ in nextStep(limit: maxFrames - total) }) {
                case .done: return total
                case .wrote(let n): total += n
                case .read(let block):
                    // Files are read and the filter table is made here, with `control` free.
                    let a = block.track.readFrames(startFrame: block.start, frameCount: block.frames)
                    let b = block.next?.readFrames(startFrame: block.fadeOffset, frameCount: block.frames)
                    if block.resamples, resampler?.sourceRate != block.track.format.sampleRate {
                        resampler = SincResampler(sourceRate: block.track.format.sampleRate, targetRate: outputFormat.sampleRate,
                                                  channelCount: outputFormat.channelCount)
                        control.withLock { _ in resamplerTrackIndex = -1 }
                    }
                    total += control.withLock { _ in
                        // A seek or a new queue since: this block belongs nowhere now.
                        guard block.generation == generation.load(ordering: .relaxed) else { return 0 }
                        if let next = block.next, let b { return mixFade(block, a, next, b) }
                        return block.resamples ? resample(block, a) : copy(block, a)
                    }
                }
            }
            return total
        }
    }

    // Everything below down to the pull path runs with `control` held.

    /// Moves the producer to `frame` of `track` on the other ring, which the audio thread takes over.
    private func reset(track index: Int, frame: Int) {
        let next = generation.load(ordering: .relaxed) &+ 1, side = next & 1
        // Wait only if a running audio callback still reads the ring to be cleared.
        while consumerReadingRing.load(ordering: .sequentiallyConsistent) == side {}
        ring(at: side).reset()
        boundaryRing(at: side).reset()

        producerTrackIndex = index
        producerFrameCursor = frame
        producerStreamFramesWritten = 0
        resamplerTrackIndex = -1
        resamplerPendingOut.removeAll(keepingCapacity: true)
        resamplerPendingOffset = 0
        endOfStreamGeneration.store(tracks.isEmpty ? next : -1, ordering: .releasing)

        let track = tracks.indices.contains(index) ? tracks[index] : nil
        seekFileFramesPerOutputFrameBits.store((track.map(fileFramesPerOutputFrame) ?? 1).bitPattern, ordering: .releasing)
        seekInitialTrackFrame.store(frame, ordering: .releasing)
        currentTrackIndexAtomic.store(Stamped.pack(index, next), ordering: .releasing)
        currentFramePositionAtomic.store(Stamped.pack(frame, next), ordering: .releasing)
        currentTotalFramesAtomic.store(Stamped.pack(track?.totalFrames ?? 0, next), ordering: .releasing)
        generation.store(next, ordering: .sequentiallyConsistent)
    }

    private func nextStep(limit: Int) -> Step {
        let ch = outputFormat.channelCount, gen = generation.load(ordering: .relaxed), ring = ring(at: gen & 1)
        guard producerTrackIndex < tracks.count else {
            if resamplerPendingOffset >= resamplerPendingOut.count {
                endOfStreamGeneration.store(gen, ordering: .releasing)
                return .done
            }
            return flushPending(ring, limit: limit)
        }
        // First what the resampler made beyond the room there was.
        if resamplerPendingOffset < resamplerPendingOut.count { return flushPending(ring, limit: limit) }

        // Each step may announce one track; with no room to announce it, wait for the audio thread.
        let free = min(ring.availableToWrite / ch, limit)
        guard free > 0, boundaryRing(at: gen & 1).availableToWrite > 0 else { return .done }

        let track = tracks[producerTrackIndex], left = track.totalFrames - producerFrameCursor
        guard left > 0 else { advance(); return .wrote(0) }
        var block = Block(generation: gen, track: track, start: producerFrameCursor, frames: 0, free: free)
        if !isNativeRate(track) {
            block.resamples = true
            block.frames = min(resamplerInScratch.count / ch, left)
            return .read(block)
        }
        let next = producerTrackIndex + 1 < tracks.count ? tracks[producerTrackIndex + 1] : nil
        let fade = next.map { effectiveCrossfadeFrames(trackA: track, trackB: $0) } ?? 0
        let room = min(free, producerChunkScratch.count / ch)
        if left > fade {
            block.frames = min(room, left - fade)
        } else {
            block.frames = min(room, left)
            block.next = next
            block.fadeFrames = fade
            block.fadeOffset = fade - left
        }
        return .read(block)
    }

    private func flushPending(_ ring: SPSCRingBuffer<Double>, limit: Int) -> Step {
        let ch = outputFormat.channelCount
        let frames = min((resamplerPendingOut.count - resamplerPendingOffset) / ch, min(ring.availableToWrite / ch, limit))
        guard frames > 0 else { return .done }
        let offset = resamplerPendingOffset
        write(resamplerPendingOut, from: offset, frames: frames, to: ring)
        resamplerPendingOffset += frames * ch
        if resamplerPendingOffset >= resamplerPendingOut.count {
            resamplerPendingOut.removeAll(keepingCapacity: true)
            resamplerPendingOffset = 0
        }
        return .wrote(frames)
    }

    /// Writes frames that are known to fit (only this side adds to the ring).
    private func write(_ samples: [Double], from offset: Int, frames: Int, to ring: SPSCRingBuffer<Double>) {
        let ch = outputFormat.channelCount
        samples.withUnsafeBufferPointer { _ = ring.write(from: UnsafeBufferPointer(rebasing: $0[offset..<offset + frames * ch])) }
        producerStreamFramesWritten += frames
    }

    private func activeRing() -> SPSCRingBuffer<Double> { ring(at: generation.load(ordering: .relaxed) & 1) }

    private func gainLinear(for track: AudioTrackSource) -> Double {
        guard mix.replayGain, let rgDB = track.replayGainDB else { return 1.0 }
        return AudioMath.dbToLinear(rgDB + mix.preampDB)
    }

    private func isNativeRate(_ track: AudioTrackSource) -> Bool {
        abs(track.format.sampleRate - outputFormat.sampleRate) <= 1e-6
    }

    /// File frames advanced per output frame: exactly 1 at the native rate.
    private func fileFramesPerOutputFrame(_ track: AudioTrackSource) -> Double {
        isNativeRate(track) ? 1.0 : track.format.sampleRate / outputFormat.sampleRate
    }

    private func effectiveCrossfadeFrames(trackA: AudioTrackSource, trackB: AudioTrackSource) -> Int {
        // Crossfade requires matching native sample rates on both tracks.
        guard mix.crossfadeSeconds > 0.0, isNativeRate(trackA), isNativeRate(trackB) else { return 0 }
        let requested = Int((mix.crossfadeSeconds * outputFormat.sampleRate).rounded())
        guard requested > 0 else { return 0 }
        return min(requested, min(trackA.totalFrames / 2, trackB.totalFrames / 2))
    }

    /// Whole frames in what a source returned for `block`.
    private func frames(in samples: ArraySlice<Double>, of track: AudioTrackSource, _ block: Block) -> Int {
        let ch = track.format.channelCount
        return ch > 0 ? min(block.frames, samples.count / ch) : 0
    }

    /// A block at the output rate; a source that returns nothing ends its track.
    private func copy(_ block: Block, _ samples: ArraySlice<Double>) -> Int {
        let n = frames(in: samples, of: block.track, block)
        guard n > 0 else { advance(); return 0 }
        adaptAndGain(source: samples, sourceChannels: block.track.format.channelCount, destination: &producerChunkScratch,
                     destChannels: outputFormat.channelCount, frames: n, gain: gainLinear(for: block.track))
        write(producerChunkScratch, from: 0, frames: n, to: activeRing())
        producerFrameCursor += n
        if producerFrameCursor >= block.track.totalFrames { advance() }
        return n
    }

    /// A block of the crossfade between the tail of one track and the head of the next.
    private func mixFade(_ block: Block, _ a: ArraySlice<Double>, _ next: AudioTrackSource, _ b: ArraySlice<Double>) -> Int {
        let ch = outputFormat.channelCount, chA = block.track.format.channelCount, chB = next.format.channelCount
        let n = min(frames(in: a, of: block.track, block), frames(in: b, of: next, block))
        guard n > 0 else { advance(startingAt: block.fadeFrames); return 0 }
        let gainA = gainLinear(for: block.track), gainB = gainLinear(for: next)
        let invDen = block.fadeFrames > 1 ? (1.0 / Double(block.fadeFrames - 1)) : 0.0
        for f in 0..<n {
            let t = block.fadeFrames > 1 ? Double(block.fadeOffset + f) * invDen : 1.0
            let (gA, gB) = Crossfader.gains(position: t, curve: mix.curve)
            let wA = gainA * gA
            let wB = gainB * gB
            for c in 0..<ch {
                let sA = sampleAt(a, base: a.startIndex, frame: f, channel: c, srcChannels: chA, dstChannels: ch)
                let sB = sampleAt(b, base: b.startIndex, frame: f, channel: c, srcChannels: chB, dstChannels: ch)
                producerChunkScratch[f * ch + c] = sA * wA + sB * wB
            }
        }
        write(producerChunkScratch, from: 0, frames: n, to: activeRing())
        producerFrameCursor += n
        if producerFrameCursor >= block.track.totalFrames { advance(startingAt: block.fadeFrames) }
        return n
    }

    /// A block at another rate; output beyond the room there is waits in `resamplerPendingOut`.
    private func resample(_ block: Block, _ samples: ArraySlice<Double>) -> Int {
        let ch = outputFormat.channelCount, n = frames(in: samples, of: block.track, block)
        guard n > 0, let resampler else { advance(); return 0 }
        if resamplerTrackIndex != producerTrackIndex {
            resampler.reset()
            resamplerTrackIndex = producerTrackIndex
        }
        adaptAndGain(source: samples, sourceChannels: block.track.format.channelCount, destination: &resamplerInScratch,
                     destChannels: ch, frames: n, gain: gainLinear(for: block.track))
        let capacity = resamplerOutScratch.count / ch
        let (consumed, produced) = resamplerInScratch.withUnsafeBufferPointer { inBuf in
            resamplerOutScratch.withUnsafeMutableBufferPointer { outBuf in
                resampler.process(input: inBuf, inputFrames: n, output: outBuf, outputFrameCapacity: capacity)
            }
        }
        producerFrameCursor += consumed
        let fits = min(produced, block.free)
        if fits > 0 { write(resamplerOutScratch, from: 0, frames: fits, to: activeRing()) }
        if produced > fits {
            resamplerPendingOut.append(contentsOf: resamplerOutScratch[fits * ch..<produced * ch])
        }
        if producerFrameCursor >= block.track.totalFrames && resamplerPendingOut.isEmpty { advance() }
        return fits
    }

    /// On to the next track. At the same rate the resampler keeps its history, so an album stays
    /// gapless whatever the output rate.
    private func advance(startingAt frame: Int = 0) {
        let last = producerTrackIndex, continues = resamplerTrackIndex == last
        producerTrackIndex += 1
        producerFrameCursor = frame
        guard producerTrackIndex < tracks.count else { return }
        let next = tracks[producerTrackIndex]
        resamplerTrackIndex = continues && next.format.sampleRate == tracks[last].format.sampleRate ? producerTrackIndex : -1
        announce(producerTrackIndex, frame: frame)
    }

    /// Tells the audio thread where in the stream track `index` begins.
    private func announce(_ index: Int, frame: Int) {
        _ = boundaryRing(at: generation.load(ordering: .relaxed) & 1).push(TrackBoundaryEvent(
            streamFrame: producerStreamFramesWritten,
            trackIndex: index,
            totalFrames: tracks[index].totalFrames,
            initialTrackFrame: frame,
            fileFramesPerOutputFrame: fileFramesPerOutputFrame(tracks[index])
        ))
    }

    @inline(__always)
    private func sampleAt(
        _ slice: ArraySlice<Double>,
        base: Int,
        frame: Int,
        channel: Int,
        srcChannels: Int,
        dstChannels: Int
    ) -> Double {
        if srcChannels == dstChannels {
            return slice[base + frame * srcChannels + channel]
        } else if srcChannels == 1 {
            return slice[base + frame]
        } else if dstChannels == 1 {
            var sum = 0.0
            let off = base + frame * srcChannels
            for c in 0..<srcChannels { sum += slice[off + c] }
            return sum / Double(srcChannels)
        } else {
            return slice[base + frame * srcChannels + min(channel, srcChannels - 1)]
        }
    }

    private func adaptAndGain(
        source: ArraySlice<Double>,
        sourceChannels: Int,
        destination: inout [Double],
        destChannels: Int,
        frames: Int,
        gain: Double
    ) {
        let srcBase = source.startIndex
        if sourceChannels == destChannels {
            let total = frames * destChannels
            if gain == 1.0 {
                for i in 0..<total {
                    destination[i] = source[srcBase + i]
                }
            } else {
                for i in 0..<total {
                    destination[i] = source[srcBase + i] * gain
                }
            }
        } else {
            for f in 0..<frames {
                let dOff = f * destChannels
                for c in 0..<destChannels {
                    destination[dOff + c] = sampleAt(
                        source,
                        base: srcBase,
                        frame: f,
                        channel: c,
                        srcChannels: sourceChannels,
                        dstChannels: destChannels
                    ) * gain
                }
            }
        }
    }

    /// The engine as an output stream's render callback (`AudioRenderCallback` in PolymerPlatform):
    /// `backend.openStream(device: nil, format: ..., render: engine.outputRenderer)`.
    /// Renders in chunks of `maxCallbackFrames`; a channel count other than the engine's gets silence.
    public var outputRenderer: @Sendable (UnsafeMutableBufferPointer<Double>, Int, Int) -> Void {
        { [self] samples, frameCount, channelCount in
            guard channelCount == outputFormat.channelCount else {
                samples.update(repeating: 0)
                return
            }
            var done = 0
            while done < frameCount {
                let n = min(maxCallbackFrames, frameCount - done)
                let chunk = UnsafeMutableBufferPointer(rebasing: samples[(done * channelCount)..<((done + n) * channelCount)])
                renderOutput(into: AudioBufferView(samples: chunk, channelCount: channelCount, frameCapacity: n), frameCount: n)
                done += n
            }
        }
    }

    // MARK: Real-Time Audio Pull Path (ZERO Allocations, ZERO Locks, ZERO I/O)

    /// Real-time audio callback pull method.
    ///
    /// Pulls `frameCount` frames from the pre-allocated SPSC ring buffer into a pre-allocated
    /// scratch buffer, runs `audioGraph`, writes the result into `output`, and updates lock-free
    /// transport telemetry and per-channel peak/RMS meters.
    ///
    /// Strictly zero heap allocations, zero locks, and zero I/O.
    public func renderOutput(into output: AudioBufferView, frameCount: Int) {
        let frames = min(frameCount, min(maxCallbackFrames, output.frameCapacity))
        guard frames > 0 else { return }

        let currentState = stateRaw.load(ordering: .acquiring)
        if currentState != PlaybackState.playing.rawValue {
            output.silence(frameCount: frames)
            clearMeters()
            return
        }

        // Pin the ring in use so a concurrent seek cannot clear it mid-read. The pin counts only
        // if the generation is still the same after it was set.
        var gen = generation.load(ordering: .sequentiallyConsistent)
        while true {
            consumerReadingRing.store(gen & 1, ordering: .sequentiallyConsistent)
            let now = generation.load(ordering: .sequentiallyConsistent)
            if now == gen { break }
            gen = now
        }

        if gen != consumerGeneration {
            consumerGeneration = gen
            consumedStreamFrames = 0
            consumerBaseFrame = seekInitialTrackFrame.load(ordering: .acquiring)
            consumerOutFrames = 0
            consumerRatio = Double(bitPattern: seekFileFramesPerOutputFrameBits.load(ordering: .acquiring))
            consumerTotalFrames = Stamped.value(currentTotalFramesAtomic.load(ordering: .acquiring))
            pendingBoundary = nil
        }

        let ring = ring(at: gen & 1)
        let boundaries = boundaryRing(at: gen & 1)
        let ch = outputFormat.channelCount
        let neededSamples = frames * ch

        let scratchView = pullScratch.view
        var samplesRead = 0
        if let scratchBase = scratchView.samples.baseAddress {
            let slice = UnsafeMutableBufferPointer(start: scratchBase, count: neededSamples)
            samplesRead = ring.read(into: slice)
            if samplesRead < neededSamples {
                for i in samplesRead..<neededSamples {
                    scratchBase[i] = 0.0
                }
            }
        }

        let framesRead = ch > 0 ? (samplesRead / ch) : 0
        consumedStreamFrames += framesRead
        consumerOutFrames += framesRead

        // Advance lock-free track boundary telemetry without allocating.
        while true {
            if pendingBoundary == nil {
                pendingBoundary = boundaries.pop()
            }
            guard let ev = pendingBoundary else { break }
            if ev.streamFrame <= consumedStreamFrames {
                Stamped.publish(ev.trackIndex, gen, to: currentTrackIndexAtomic)
                Stamped.publish(ev.totalFrames, gen, to: currentTotalFramesAtomic)
                trackChangeCounter.wrappingAdd(1, ordering: .relaxed)
                consumerBaseFrame = ev.initialTrackFrame
                consumerOutFrames = consumedStreamFrames - ev.streamFrame
                consumerRatio = ev.fileFramesPerOutputFrame
                consumerTotalFrames = ev.totalFrames
                pendingBoundary = nil
            } else {
                break
            }
        }
        let position = min(consumerTotalFrames, consumerBaseFrame + Int(Double(consumerOutFrames) * consumerRatio))
        Stamped.publish(position, gen, to: currentFramePositionAtomic)

        // Distinguish true end-of-stream from real-time buffer underrun.
        if samplesRead < neededSamples {
            if endOfStreamGeneration.load(ordering: .acquiring) == gen && ring.isEmpty {
                let playing = PlaybackState.playing.rawValue, ended = PlaybackState.ended.rawValue
                _ = stateRaw.compareExchange(expected: playing, desired: ended, ordering: .acquiringAndReleasing)
                // A seek or an appended track got in between: there is more to play after all.
                if endOfStreamGeneration.load(ordering: .acquiring) != gen {
                    _ = stateRaw.compareExchange(expected: ended, desired: playing, ordering: .acquiringAndReleasing)
                }
            } else {
                underrunCounter.wrappingAdd(1, ordering: .relaxed)
            }
        }

        consumerReadingRing.store(-1, ordering: .releasing)

        // Run the 64-bit float AudioGraph (EQ / crossfeed / limiter / master gain).
        audioGraph.render(source: scratchView, destination: output, frameCount: frames)

        // Update lock-free stereo peak & RMS meters directly from output view.
        if let dst = output.samples.baseAddress {
            let outCh = output.channelCount
            var pL = 0.0
            var pR = 0.0
            var sumSqL = 0.0
            var sumSqR = 0.0
            if outCh >= 2 {
                for f in 0..<frames {
                    let base = f * outCh
                    let l = dst[base]
                    let r = dst[base + 1]
                    let al = abs(l)
                    let ar = abs(r)
                    if al > pL { pL = al }
                    if ar > pR { pR = ar }
                    sumSqL += l * l
                    sumSqR += r * r
                }
            } else {
                for f in 0..<frames {
                    let l = dst[f]
                    let al = abs(l)
                    if al > pL { pL = al }
                    sumSqL += l * l
                }
                pR = pL
                sumSqR = sumSqL
            }
            let invFrames = 1.0 / Double(frames)
            peakLBits.store(pL.bitPattern, ordering: .releasing)
            peakRBits.store(pR.bitPattern, ordering: .releasing)
            rmsLBits.store((sumSqL * invFrames).squareRoot().bitPattern, ordering: .releasing)
            rmsRBits.store((sumSqR * invFrames).squareRoot().bitPattern, ordering: .releasing)
        }
    }

    // MARK: Ring Access Helpers

    @inline(__always)
    private func ring(at index: Int) -> SPSCRingBuffer<Double> {
        index == 0 ? ringBuffers.0 : ringBuffers.1
    }

    @inline(__always)
    private func boundaryRing(at index: Int) -> SPSCRingBuffer<TrackBoundaryEvent> {
        index == 0 ? boundaryRings.0 : boundaryRings.1
    }

    @inline(__always)
    private func clearMeters() {
        let z = 0.0.bitPattern
        peakLBits.store(z, ordering: .releasing)
        peakRBits.store(z, ordering: .releasing)
        rmsLBits.store(z, ordering: .releasing)
        rmsRBits.store(z, ordering: .releasing)
    }
}
