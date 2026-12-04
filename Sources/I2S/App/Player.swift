import Polymer

/// Plays the scratch library through Polymer's gapless engine. The audio device opens on the
/// first `play`, never in headless renders. A background task keeps the engine's read-ahead
/// full; the audio callback only renders.
@MainActor
@Observable
final class Player {
    static let sampleRate = 48_000.0

    let tracks: [FixtureTrack]
    private(set) var current: Int?
    private(set) var isPlaying = false
    private(set) var position = 0.0
    let duration = ScratchLibrary.trackSeconds

    @ObservationIgnored private let engine: GaplessPlaybackEngine
    @ObservationIgnored private let outputEnabled: Bool
    @ObservationIgnored private var stream: (any AudioOutputStream)?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private(set) var error: String?

    init(tracks: [FixtureTrack], outputEnabled: Bool = true) {
        self.tracks = tracks
        self.outputEnabled = outputEnabled
        engine = GaplessPlaybackEngine(outputFormat: AudioFormat(sampleRate: Self.sampleRate, channelCount: 2, bitDepth: 64))
    }

    /// A paused player showing `index` at `position` seconds (headless renders).
    static func preview(tracks: [FixtureTrack], current: Int, position: Double, playing: Bool) -> Player {
        let p = Player(tracks: tracks, outputEnabled: false)
        p.current = current; p.position = position; p.isPlaying = playing
        return p
    }

    private func source(_ index: Int) -> AudioTrackSource {
        let rate = Self.sampleRate
        return AudioTrackSource(
            id: "fixture-\(index)", format: AudioFormat(sampleRate: rate, channelCount: 2, bitDepth: 64),
            totalFrames: Int(duration * rate)
        ) { start, count in ScratchLibrary.tone(index: index, start: start, frameCount: count, sampleRate: rate)[...] }
    }

    /// Starts `index` and queues the rest of the library behind it (gapless).
    func play(_ index: Int) {
        guard tracks.indices.contains(index) else { return }
        engine.setQueue(tracks.indices.map(source), startIndex: index)
        current = index; position = 0
        engine.play()
        isPlaying = true
        startOutput()
    }

    func toggle() {
        guard current != nil else { if !tracks.isEmpty { play(0) }; return }
        if isPlaying { engine.pause() } else { engine.play(); startOutput() }
        isPlaying.toggle()
    }

    func next() { if let c = current, c + 1 < tracks.count { play(c + 1) } }
    func previous() {
        guard let c = current else { return }
        if position > 3 || c == 0 { seek(0) } else { play(c - 1) }
    }

    func seek(_ seconds: Double) {
        guard current != nil else { return }
        let s = min(max(seconds, 0), duration - 0.05)
        engine.seek(toFrame: Int(s * Self.sampleRate))
        position = s
    }

    /// Reads the engine's state into the observable properties (the refresh task calls this).
    func refresh() {
        let s = engine.snapshot()
        guard current != nil else { return }
        if s.trackIndex != current { current = s.trackIndex }
        position = Double(s.framePosition) / Self.sampleRate
        if s.state != .playing && isPlaying && s.state == .stopped { isPlaying = false }
    }

    /// Without a device: pump and render `frames` frames into scratch memory (checks).
    func renderForTest(frames: Int) -> Double {
        var buf = [Double](repeating: 0, count: frames * 2)
        var peak = 0.0
        buf.withUnsafeMutableBufferPointer { p in
            engine.pumpReadAhead()
            engine.renderOutput(into: AudioBufferView(samples: p, channelCount: 2, frameCapacity: frames), frameCount: frames)
            for v in p { peak = max(peak, abs(v)) }
        }
        refresh()
        return peak
    }

    private func startOutput() {
        guard outputEnabled, stream == nil else { return }
        let engine = engine
        do {
            let format = AudioStreamFormat(sampleRate: Self.sampleRate, channelCount: 2, maxFrames: 1024)
            let s = try Platform.audioOutput.openStream(device: nil, format: format) { samples, frames, channels in
                engine.renderOutput(into: AudioBufferView(samples: samples, channelCount: channels, frameCapacity: frames), frameCount: frames)
            }
            try s.start()
            stream = s
        } catch {
            self.error = "\(error)"
            Platform.process.writeStandardError("i2s: no audio output: \(error)\n")
            return
        }
        tasks.append(Task.detached { [engine] in
            while !Task.isCancelled {
                engine.pumpReadAhead()
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        })
    }
}
