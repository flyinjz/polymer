import Polymer

/// Plays the scratch library through Polymer's gapless engine. The audio device opens on the
/// first `play`, never in headless renders. A background task keeps the engine's read-ahead
/// full; the audio callback only renders.
@MainActor
@Observable
final class Player {
    static let sampleRate = 48_000.0

    enum Repeat: Sendable { case off, all, one }

    let tracks: [FixtureTrack]
    private(set) var current: Int?
    private(set) var isPlaying = false
    private(set) var position = 0.0
    private(set) var shuffle = false
    private(set) var repeatMode = Repeat.off
    /// Output level, 0...1 (the gain is its square, so the slider feels even).
    private(set) var volume = 1.0
    let duration = ScratchLibrary.trackSeconds

    @ObservationIgnored private let engine: GaplessPlaybackEngine
    @ObservationIgnored private let outputEnabled: Bool
    @ObservationIgnored private var stream: (any AudioOutputStream)?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private(set) var error: String?
    /// Play order: every track index once, shuffled or in library order.
    @ObservationIgnored private(set) var order: [Int] = []
    /// Where `current` is in `order`.
    @ObservationIgnored private var orderPos = 0
    /// The engine's queue position last seen; it only grows while a queue plays.
    @ObservationIgnored private var enginePos = 0
    /// Engine queue length, to know when the next track must be appended.
    @ObservationIgnored private var queued = 0

    init(tracks: [FixtureTrack], outputEnabled: Bool = true) {
        self.tracks = tracks
        self.outputEnabled = outputEnabled
        engine = GaplessPlaybackEngine(outputFormat: AudioFormat(sampleRate: Self.sampleRate, channelCount: 2, bitDepth: 64))
        order = Array(tracks.indices)
    }

    /// A player showing `index` at `position` seconds (headless renders; no audio).
    static func preview(tracks: [FixtureTrack], current: Int, position: Double, playing: Bool) -> Player {
        let p = Player(tracks: tracks, outputEnabled: false)
        p.current = current; p.orderPos = current; p.position = position; p.isPlaying = playing
        p.volume = 0.85
        return p
    }

    private func source(_ index: Int) -> AudioTrackSource {
        let rate = Self.sampleRate
        return AudioTrackSource(
            id: "fixture-\(index)", format: AudioFormat(sampleRate: rate, channelCount: 2, bitDepth: 64),
            totalFrames: Int(duration * rate)
        ) { start, count in ScratchLibrary.tone(index: index, start: start, frameCount: count, sampleRate: rate)[...] }
    }

    /// Starts `index`. With shuffle on, the rest of the library is reshuffled behind it.
    func play(_ index: Int) {
        guard tracks.indices.contains(index) else { return }
        if shuffle { order = Self.shuffled(tracks.indices, first: index) }
        orderPos = order.firstIndex(of: index) ?? 0
        start(atFrame: 0)
        engine.play()
        isPlaying = true
        startOutput()
    }

    func toggle() {
        guard current != nil else { if !tracks.isEmpty { play(shuffle ? Int.random(in: tracks.indices) : 0) }; return }
        if isPlaying { engine.pause() } else { engine.play(); startOutput() }
        isPlaying.toggle()
    }

    /// The next track in play order; at the end, wraps when repeating, else does nothing.
    func next() {
        guard current != nil else { return }
        if orderPos + 1 < order.count { orderPos += 1 } else if repeatMode != .off { orderPos = 0 } else { return }
        start(atFrame: 0)
    }

    func previous() {
        guard current != nil else { return }
        if position > 3 { seek(0); return }
        if orderPos > 0 { orderPos -= 1 } else if repeatMode == .all { orderPos = order.count - 1 } else { seek(0); return }
        start(atFrame: 0)
    }

    func seek(_ seconds: Double) {
        guard current != nil else { return }
        let s = min(max(seconds, 0), duration - 0.05)
        engine.seek(toFrame: Int(s * Self.sampleRate))
        position = s
    }

    /// Shuffle on: the tracks after the current one play in a new random order. Off: library order.
    func toggleShuffle() {
        shuffle.toggle()
        let c = current ?? order.first ?? 0
        order = shuffle ? Self.shuffled(tracks.indices, first: c) : Array(tracks.indices)
        orderPos = order.firstIndex(of: c) ?? 0
        requeue()
    }

    /// Off, then all, then one, then off again.
    func cycleRepeat() {
        repeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
        requeue()
    }

    func setVolume(_ v: Double) {
        volume = min(max(v, 0), 1)
        engine.audioGraph.masterGain = volume * volume
    }

    static func shuffled(_ indices: Range<Int>, first: Int) -> [Int] {
        var rest = indices.filter { $0 != first }
        rest.shuffle()
        return [first] + rest
    }

    /// Queues from `orderPos` and starts there at `frame`.
    private func start(atFrame frame: Int) {
        let i = order[orderPos]
        let ahead = repeatMode == .one ? [i, i] : Array(order[orderPos...])
        engine.setQueue(ahead.map(source), startIndex: 0)
        if frame > 0 { engine.seek(toFrame: frame, trackIndex: 0) }
        enginePos = 0; queued = ahead.count
        current = i; position = Double(frame) / Self.sampleRate
    }

    /// After a shuffle or repeat change: same track and place, new tracks behind it.
    private func requeue() {
        guard current != nil else { return }
        start(atFrame: Int(position * Self.sampleRate))
    }

    /// Reads the engine's state into the observable properties (the refresh task calls this), and
    /// keeps one track queued past the current one when repeating.
    func refresh() {
        let s = engine.snapshot()
        guard current != nil else { return }
        if s.trackIndex > enginePos {
            if repeatMode != .one { orderPos = (orderPos + s.trackIndex - enginePos) % order.count }
            enginePos = s.trackIndex
            if current != order[orderPos] { current = order[orderPos] }
        }
        if enginePos == queued - 1, repeatMode != .off {
            engine.enqueue(source(repeatMode == .one ? order[orderPos] : order[(orderPos + 1) % order.count]))
            queued += 1
        }
        // Set only on change: each set re-evaluates the views that show it.
        let p = Double(s.framePosition) / Self.sampleRate
        if p != position { position = p }
        if isPlaying && (s.state == .stopped || s.state == .ended) { isPlaying = false }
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

extension Player {
    /// Shuffle, repeat and volume, without a device. Empty when all is well.
    static func modeChecks() -> [String] {
        var problems: [String] = []
        let p = Player(tracks: ScratchLibrary.tracks(artists: 1, albumsPerArtist: 1, tracksPerAlbum: 4), outputEnabled: false)
        func run(_ seconds: Double) -> Double {
            var peak = 0.0
            for _ in 0..<Int(seconds * 50) { peak = max(peak, p.renderForTest(frames: 960)) }
            return peak
        }
        p.play(3); p.cycleRepeat()                                                  // repeat all
        if p.repeatMode != .all { problems.append("repeat after one press: \(p.repeatMode)") }
        p.seek(23); _ = run(2)
        if p.current != 0 { problems.append("repeat all: after the last track came \(String(describing: p.current))") }
        p.cycleRepeat()                                                             // repeat one
        p.seek(23); _ = run(2)
        if p.current != 0 || p.position > 3 { problems.append("repeat one: track \(String(describing: p.current)) at \(p.position)") }
        p.cycleRepeat()                                                             // off
        p.play(3); p.seek(23); _ = run(2)
        if p.current != 3 || p.isPlaying { problems.append("repeat off: track \(String(describing: p.current)), playing \(p.isPlaying)") }
        p.toggleShuffle(); p.play(1)
        if !p.shuffle || Set(p.order) != Set(0..<4) || p.order.first != 1 { problems.append("shuffle order \(p.order)") }
        var seen = [p.current ?? -1]
        for _ in 0..<3 { p.next(); seen.append(p.current ?? -1) }
        if Set(seen) != Set(0..<4) { problems.append("shuffle played \(seen)") }
        p.toggleShuffle()
        if p.order != [0, 1, 2, 3] { problems.append("unshuffled order \(p.order)") }
        p.play(0)
        let loud = run(1)
        p.setVolume(0.5)
        let half = run(1)
        p.setVolume(0)
        let silent = run(0.2)
        if abs(half / loud - 0.25) > 0.02 || silent != 0 { problems.append("volume peaks \(loud), \(half), \(silent)") }
        return problems
    }
}

extension Player {
    /// Frame costs of the main window, headless: what a position tick, a scroll, a hover and a click
    /// cost to evaluate, lay out and draw. Prints times; fails when a position tick re-evaluates more
    /// than the views that show the position.
    static func perfChecks(fonts: UIFonts) -> [String] {
        var problems: [String] = []
        let p = Player.preview(tracks: ScratchLibrary.library(), current: 0, position: 2, playing: true)
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(MainWindow(player: p, fonts: fonts), environment: env)
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        func time(_ label: String, _ n: Int, _ step: (Int) -> Void) -> Int {
            let b0 = tree.bodyEvaluations
            var upd = Duration.zero, total = Duration.zero
            for i in 0..<n {
                step(i)
                let t0 = Platform.clock.uptime
                tree.update()
                let t1 = Platform.clock.uptime
                _ = tree.render(background: Theme.i2s.colors.background)
                let t2 = Platform.clock.uptime
                upd += t1 - t0; total += t2 - t0
            }
            let bodies = (tree.bodyEvaluations - b0) / n
            Platform.process.writeStandardError("perf \(label): \(bodies) bodies, update \(Format.decimal(ms(upd) / Double(n), places: 2)) ms, frame \(Format.decimal(ms(total) / Double(n), places: 2)) ms\n")
            return bodies
        }
        _ = time("first frame", 1) { _ in }
        let tick = time("position tick", 20) { i in p.position = 2 + Double(i + 1) * 0.1 }
        _ = time("second tick", 20) { i in p.position = 5 + Double(i + 1) }
        let mid = Point(x: 700, y: 500)
        _ = time("scroll 21pt", 20) { _ in _ = tree.scroll(at: mid, dy: 21) }
        _ = time("hover row", 20) { i in tree.pointerMoved(to: Point(x: 700, y: 400 + Double(i % 2) * 21)) }
        let titles = (0..<5).compactMap { tree.point(ofText: p.tracks[22 + $0].title) }
        _ = time("click row", titles.count) { i in _ = tree.click(at: titles[i]) }
        if titles.count != 5 || p.current != 26 { problems.append("clicking rows did not play them (\(titles.count) found, current \(String(describing: p.current)))") }
        if tick > 6 { problems.append("a position tick re-evaluated \(tick) view bodies; only the seek bar and time labels should") }
        return problems
    }
}
