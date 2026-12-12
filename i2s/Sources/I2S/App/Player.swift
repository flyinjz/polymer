import Polymer

/// Plays library tracks through Polymer's gapless engine: each file is decoded in blocks by
/// `library.source(for:)` and resampled to the output rate. The audio device opens on the first
/// `play`, never in headless runs. A background task keeps the engine's read-ahead full; the
/// audio callback only renders.
@MainActor
@Observable
final class Player {
    static let sampleRate = 48_000.0

    enum Repeat: Sendable { case off, all, one }

    let library: MusicLibrary
    /// The list playback started from (the table as shown when a row was clicked).
    private(set) var queue: [MusicTrack] = []
    /// Where the playing track is in `queue`.
    private(set) var currentIndex: Int? {
        didSet { if (currentIndex != nil) != hasTrack { hasTrack = currentIndex != nil } }
    }
    /// Whether a track is loaded; changes only between idle and loaded, so views that only size
    /// themselves by it (the now-playing card) are not re-evaluated on every track change.
    private(set) var hasTrack = false
    private(set) var isPlaying = false
    private(set) var position = 0.0
    private(set) var shuffle = false
    private(set) var repeatMode = Repeat.off
    /// Output level, 0...1 (the gain is its square, so the slider feels even).
    private(set) var volume = 1.0
    /// The Up Next sheet is open (its button and the sheet host read it).
    var showsUpNext = false

    @ObservationIgnored private let engine: GaplessPlaybackEngine
    @ObservationIgnored private let outputEnabled: Bool
    @ObservationIgnored private var stream: (any AudioOutputStream)?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private(set) var error: String?
    /// Play order: queue indices, shuffled or in queue order, edited by Up Next (Play Next, Add to
    /// Queue, remove, reorder). Observed only by the Up Next list.
    private(set) var order: [Int] = []
    /// Where `currentIndex` is in `order`.
    private(set) var orderPos = 0
    /// The playing track's lyrics; `refresh` and `seek` move its current line.
    @ObservationIgnored let lyrics: LyricsStore
    /// The engine's queue position last seen; it only grows while a queue plays.
    @ObservationIgnored private var enginePos = 0
    /// Engine queue length, to know when the next track must be appended.
    @ObservationIgnored private var queued = 0
    /// The equalizer's nodes, in graph order before the volume: preamp, ten bells, the spectrum tap.
    @ObservationIgnored let preamp = GainNode(name: "Preamp")
    @ObservationIgnored let eq = ParametricEQ(bands: EQProfile.graphicFrequencies.map { .peaking(frequency: $0, q: EQProfile.graphicQ, gainDB: 0) },
                                              sampleRate: Player.sampleRate, channelCount: 2)
    @ObservationIgnored let tap = SpectrumTap()
    /// The one reader of `tap`: the equalizer graph and the player bar's spectrum share it.
    @ObservationIgnored lazy var analyzer = SpectrumAnalyzer(tap: tap)
    /// The equalizer driving `preamp` and `eq`, for the player bar's button (on / preset name).
    @ObservationIgnored weak var equalizer: Equalizer?
    /// Times what is heard for the listening history (where a play is counted a listen begins); nil in screens.
    @ObservationIgnored var tracker: ListenTracker?

    init(library: MusicLibrary, outputEnabled: Bool = true) {
        self.library = library
        self.outputEnabled = outputEnabled
        lyrics = LyricsStore(files: library.files)
        engine = GaplessPlaybackEngine(outputFormat: AudioFormat(sampleRate: Self.sampleRate, channelCount: 2, bitDepth: 64))
        engine.audioGraph.addNode(preamp)
        engine.audioGraph.addNode(eq)
        engine.audioGraph.addNode(tap)
    }

    /// Sets the equalizer while playing (lock-free; the audio thread takes it at its next block).
    /// Off: every band and the preamp at 0 dB.
    func setEqualizer(gains: [Double], preampDB: Double, enabled: Bool) {
        preamp.gain = enabled ? AudioMath.dbToLinear(preampDB) : 1
        eq.setBandsLive(EQProfile.graphicFrequencies.indices.map { i in
            .peaking(frequency: EQProfile.graphicFrequencies[i], q: EQProfile.graphicQ, gainDB: enabled && gains.indices.contains(i) ? gains[i] : 0)
        })
    }

    /// The playing track, with the library's current likes and plays.
    var current: MusicTrack? { currentIndex.map { library.track(id: queue[$0].id) ?? queue[$0] } }
    /// The playing track's length in seconds (0 when none).
    var duration: Double { currentIndex.map { queue[$0].duration } ?? 0 }

    /// A player showing library track `index` at `position` seconds (headless renders; no audio).
    static func preview(library: MusicLibrary, current: Int, position: Double, playing: Bool) -> Player {
        let p = Player(library: library, outputEnabled: false)
        p.queue = library.tracks; p.order = Array(p.queue.indices)
        p.currentIndex = current; p.orderPos = current; p.position = position; p.isPlaying = playing
        p.volume = 0.85
        p.trackChanged()
        return p
    }

    /// Starts `track`, with `list` (the table it was clicked in) as what plays next.
    func play(_ track: MusicTrack, in list: [MusicTrack]) {
        guard let i = list.firstIndex(where: { $0.id == track.id }) else { return }
        queue = list
        order = Array(list.indices)
        play(i)
    }

    /// Starts queue entry `index`. With shuffle on, the rest of the queue is reshuffled behind it.
    func play(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        order = shuffle ? Self.shuffled(queue.indices, first: index) : Array(queue.indices)
        orderPos = order.firstIndex(of: index) ?? 0
        start()
        engine.play()
        if !isPlaying { isPlaying = true }
        startOutput()
        noteAudible()
    }

    /// Play / pause; with nothing loaded, starts the queue (or the whole library).
    func toggle() {
        guard currentIndex != nil else {
            if queue.isEmpty { queue = library.tracks }
            if !queue.isEmpty { play(shuffle ? Int.random(in: queue.indices) : 0) }
            return
        }
        if isPlaying { engine.pause() } else { engine.play(); startOutput() }
        isPlaying.toggle()
        noteAudible()
    }

    /// The next track in play order; at the end, wraps when repeating, else stops (meimei).
    func next() {
        guard currentIndex != nil else { return }
        if orderPos + 1 < order.count { orderPos += 1 } else if repeatMode != .off { orderPos = 0 } else { stop(); return }
        start()
    }

    /// Past 3 s, or on the first track with repeat off: back to the start of this track.
    /// Otherwise the track before, wrapping to the last.
    func previous() {
        guard currentIndex != nil else { return }
        if position > 3 || (orderPos == 0 && repeatMode == .off) { seek(0); return }
        orderPos = orderPos > 0 ? orderPos - 1 : order.count - 1
        start()
    }

    /// Nothing playing: the engine stops and the bar shows "Not Playing".
    func stop() {
        engine.stop()
        isPlaying = false
        currentIndex = nil
        position = 0
        trackChanged()
        tracker?.begin(nil, audible: false)
    }

    // MARK: Up Next

    /// The tracks after the current one, in play order (`order[orderPos + 1...]`).
    var upNext: [MusicTrack] {
        guard currentIndex != nil, orderPos + 1 < order.count else { return [] }
        return order[(orderPos + 1)...].map { library.track(id: queue[$0].id) ?? queue[$0] }
    }

    /// Plays `tracks` right after the current one; with nothing playing, plays them.
    func playNext(_ tracks: [MusicTrack]) { insert(tracks, afterCurrent: true) }

    /// Adds `tracks` at the end of the play order; with nothing playing, plays them.
    func addToQueue(_ tracks: [MusicTrack]) { insert(tracks, afterCurrent: false) }

    private func insert(_ tracks: [MusicTrack], afterCurrent: Bool) {
        guard let first = tracks.first else { return }
        guard currentIndex != nil else { play(first, in: tracks); return }
        let start = queue.count
        queue.append(contentsOf: tracks)
        let added = Array(start..<queue.count)
        if afterCurrent {
            order.insert(contentsOf: added, at: orderPos + 1)
            requeue()
        } else {
            order.append(contentsOf: added)
            if repeatMode == .off {
                for i in added { engine.enqueue(source(i)) }
                queued += added.count
            } else {
                requeue()
            }
        }
    }

    /// Removes Up Next entry `index` (0 is the track after the current one).
    func removeUpNext(at index: Int) {
        let k = orderPos + 1 + index
        guard currentIndex != nil, order.indices.contains(k) else { return }
        order.remove(at: k)
        requeue()
    }

    /// Moves Up Next entry `from` to `to` (both 0-based in Up Next, `to` after the removal).
    func moveUpNext(from: Int, to: Int) {
        let base = orderPos + 1
        guard currentIndex != nil, order.indices.contains(base + from), from != to else { return }
        let i = order.remove(at: base + from)
        order.insert(i, at: base + min(max(to, 0), order.count - base))
        requeue()
    }

    /// Empties Up Next: the current track plays to its end.
    func clearUpNext() {
        guard currentIndex != nil, orderPos + 1 < order.count else { return }
        order.removeSubrange((orderPos + 1)...)
        requeue()
    }

    /// Plays Up Next entry `index`; the entries before it are skipped, not removed.
    func jumpUpNext(to index: Int) {
        let k = orderPos + 1 + index
        guard currentIndex != nil, order.indices.contains(k) else { return }
        orderPos = k
        start()
        if !isPlaying { engine.play(); isPlaying = true; startOutput() }
        noteAudible()
    }

    func seek(_ seconds: Double) {
        guard let c = currentIndex else { return }
        let s = min(max(seconds, 0), max(duration - 0.05, 0))
        let frame = Int(s * Double(queue[c].sampleRate))
        engine.seek(toFrame: frame)
        position = s
        lyrics.sync(position: s)
    }

    /// Shuffle on: the tracks after the current one play in a new random order. Off: queue order.
    func toggleShuffle() {
        shuffle.toggle()
        let c = currentIndex ?? order.first ?? 0
        order = shuffle ? Self.shuffled(queue.indices, first: c) : Array(queue.indices)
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
        noteAudible()
    }

    /// Tells the listen tracker whether the track is heard (playing, volume above zero).
    private func noteAudible() { tracker?.setAudible(isPlaying && volume > 0) }

    static func shuffled(_ indices: Range<Int>, first: Int) -> [Int] {
        var rest = indices.filter { $0 != first }
        rest.shuffle()
        return [first] + rest
    }

    private func source(_ index: Int) -> AudioTrackSource { library.source(for: queue[index]) }

    /// Queues from `orderPos` and starts there at `seconds`; a start from the top counts as a play.
    private func start(atSeconds seconds: Double = 0, counts: Bool = true) {
        let i = order[orderPos]
        let ahead = repeatMode == .one ? [i] : Array(order[orderPos...])
        engine.setQueue(ahead.map(source), startIndex: 0)
        let frame = Int(seconds * Double(queue[i].sampleRate))
        if frame > 0 { engine.seek(toFrame: frame, trackIndex: 0) }
        enginePos = 0; queued = ahead.count
        currentIndex = i; position = seconds
        trackChanged()
        if counts {
            library.recordPlay(queue[i].id)
            tracker?.begin(queue[i], audible: isPlaying && volume > 0)
        }
    }

    /// After a shuffle or repeat change: same track and place, new tracks behind it.
    private func requeue() {
        guard currentIndex != nil else { return }
        start(atSeconds: position, counts: false)
    }

    /// Reads the engine's state into the observable properties (the refresh task calls this), and
    /// keeps one track queued past the current one when repeating.
    func refresh() {
        let s = engine.snapshot()
        guard currentIndex != nil else { return }
        if s.trackIndex > enginePos {
            if repeatMode != .one { orderPos = (orderPos + s.trackIndex - enginePos) % order.count }
            enginePos = s.trackIndex
            if currentIndex != order[orderPos] { currentIndex = order[orderPos]; trackChanged() }
            library.recordPlay(queue[order[orderPos]].id)
            tracker?.begin(queue[order[orderPos]], audible: isPlaying && volume > 0)
        }
        if enginePos == queued - 1, repeatMode != .off {
            engine.enqueue(source(repeatMode == .one ? order[orderPos] : order[(orderPos + 1) % order.count]))
            queued += 1
        }
        // Set only on change: each set re-evaluates the views that show it.
        // The engine counts position in the playing file's frames.
        let p = currentIndex.map { Double(s.framePosition) / Double(queue[$0].sampleRate) } ?? 0
        if p != position { position = p; lyrics.sync(position: p) }
        if isPlaying && (s.state == .stopped || s.state == .ended) { isPlaying = false }
        noteAudible()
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

    /// Loads the new track's lyrics (a `.lrc` beside the file, else the tags).
    private func trackChanged() {
        lyrics.load(current.map { (path: $0.path, title: $0.title) })
        lyrics.sync(position: position)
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
    /// Frame costs of the main window, headless: what a position tick, a scroll, a hover and a click
    /// cost to evaluate, lay out and draw. Prints times; fails when a position tick re-evaluates more
    /// than the views that show the position.
    static func perfChecks(fonts: UIFonts) -> [String] {
        var problems: [String] = []
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let p = Player.preview(library: library, current: 0, position: 2, playing: true)
        let browser = Browser(library: library)
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(MainWindow(player: p, browser: browser, fonts: fonts), environment: env)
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
        let rows = browser.rows
        let titles = (0..<5).compactMap { tree.point(ofText: rows[22 + $0].title) }
        _ = time("click row", titles.count) { i in _ = tree.click(at: titles[i]) }
        if titles.count != 5 || p.current?.id != rows[26].id {
            problems.append("clicking rows did not play them (\(titles.count) found, current \(p.current?.title ?? "none"))")
        }
        if tick > 6 { problems.append("a position tick re-evaluated \(tick) view bodies; only the seek bar and time labels should") }
        return problems
    }
}
