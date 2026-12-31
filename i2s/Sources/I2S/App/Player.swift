import Polymer

/// Plays library tracks through Polymer's gapless engine: each file is decoded in blocks by
/// `library.source(for:)`. Bit-perfect (the default setting), each file plays at its own rate
/// with the device to itself, and the device is reopened when the rate changes; otherwise
/// everything is resampled to `sampleRate`. The audio device opens on the first `play`, never
/// in headless runs. A background task keeps the engine's read-ahead full; the audio callback
/// only renders.
@MainActor
@Observable
final class Player {
    /// The output rate when playback is not bit-perfect (and before anything plays).
    nonisolated static let sampleRate = 48_000.0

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
    /// The sleep timer (App/SleepTimer.swift); `refresh` moves it on.
    let sleep = SleepTimer()
    /// Changes when output devices come and go, for lists of them.
    private(set) var devicesRevision = 0
    /// The Up Next sheet is open (its button and the sheet host read it).
    var showsUpNext = false
    /// What happens to the playing track on its way to the device; nil while nothing plays.
    private(set) var output: OutputStatus?
    /// The rate the device runs at now.
    @ObservationIgnored private(set) var outputRate = Player.sampleRate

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
    /// Changes with `queue` and `order`, so the session knows when to save them.
    @ObservationIgnored private(set) var queueRevision = 0
    /// The song standing ready has not been counted as played yet: it was reached while pausing,
    /// or came back with the last session.
    @ObservationIgnored private var countsOnPlay = false
    /// The level `toggleMute` goes back to.
    @ObservationIgnored private var unmuted = 0.7
    /// Crossfade, leveling, the pause fade, the output (App/PlayerOptions.swift).
    @ObservationIgnored private(set) var options = PlayerOptions()
    @ObservationIgnored private let blend = HeadphoneCrossfeed(preset: .off, sampleRate: Player.sampleRate)
    /// What the system's media overlay was last told.
    @ObservationIgnored private var published: (id: UUID?, playing: Bool) = (nil, false)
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
        lyrics.readsLater = outputEnabled
        // The pump task reads the files; a click never waits for one.
        engine = GaplessPlaybackEngine(outputFormat: AudioFormat(sampleRate: Self.sampleRate, channelCount: 2, bitDepth: 64), prefillsOnSeek: false)
        engine.audioGraph.addNode(preamp)
        engine.audioGraph.addNode(eq)
        engine.audioGraph.addNode(blend)
        engine.audioGraph.addNode(tap)
        engine.enableReplayGain = true
        sleep.onStart = { [weak self] in self?.startRefreshing() }
        sleep.onCancelFade = { [weak self] in self?.fadeBackIn() }
    }

    /// Takes the playback settings; all of them act on what is playing now.
    func apply(_ new: PlayerOptions) {
        let old = options
        guard new != old else { return }
        options = new
        engine.crossfadeSeconds = new.crossfade
        engine.crossfadeCurve = new.shape == .smooth ? .equalPower : .linear
        engine.fadesJoinedTracks = new.fadesAlbums
        engine.replayGainPreampDB = new.boost
        blend.configure(preset: new.blend.preset, sampleRate: outputRate)
        if new.leveling != old.leveling { requeue() }                 // the gain travels with each queued song
        // Without a device (checks, screens) the engine keeps its one rate: nothing would reopen it.
        // The device's own rates take the place of these when it opens.
        if new.bitPerfect != old.bitPerfect, outputEnabled { engine.trackRates = new.bitPerfect ? Self.nativeRates([]) : nil }
        if new.device != old.device || new.bitPerfect != old.bitPerfect || new.exclusive != old.exclusive, stream != nil || opening { openOutput() }
        if new.notifies, !old.notifies, outputEnabled { Platform.notifications.requestAuthorization { _ in } }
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
        order = shuffle ? SongRules.shuffled(queue, first: index, by: options.shuffleBy) : Array(queue.indices)
        orderPos = order.firstIndex(of: index) ?? 0
        start()
        engine.play()
        if !isPlaying { isPlaying = true }
        countIfWaiting()
        startOutput()
        noteAudible()
    }

    /// Turns shuffle on and plays `list` from a random place (by albums, from the start of one).
    func playShuffled(_ list: [MusicTrack]) {
        guard !list.isEmpty else { return }
        let i = shuffleStart(list)
        if !shuffle { toggleShuffle() }
        play(list[i], in: list)
    }

    private func shuffleStart(_ list: [MusicTrack]) -> Int {
        let i = Int.random(in: list.indices)
        guard options.shuffleBy == .albums, !list[i].album.isEmpty else { return i }
        let key = list[i].albumKey
        return list.indices.filter { list[$0].albumKey == key }.min { MusicTrack.albumOrder(list[$0], list[$1]) } ?? i
    }

    /// Opens `track` from `list` as Settings asks: plays it there, next, or after everything queued.
    func open(_ track: MusicTrack, in list: [MusicTrack], as click: SongClick) {
        switch click {
        case .play: play(track, in: list)
        case .next: playNext([track])
        case .queue: addToQueue([track])
        }
    }

    /// Play / pause; with nothing loaded, starts the queue (or the whole library).
    func toggle() {
        guard currentIndex != nil else {
            if queue.isEmpty { queue = library.tracks }
            if !queue.isEmpty { play(shuffle ? shuffleStart(queue) : 0) }
            return
        }
        if isPlaying {
            engine.pause(fadingOver: options.pauseFade)
        } else {
            // After the last song the queue starts again from its first.
            if engine.state == .ended { orderPos = 0; start() }
            engine.play(fadingOver: options.pauseFade)
            startOutput()
        }
        isPlaying.toggle()
        if isPlaying { countIfWaiting() }
        noteAudible()
    }

    /// Counts a song that was standing ready, now that it plays.
    private func countIfWaiting() {
        guard countsOnPlay, let i = currentIndex else { return }
        countsOnPlay = false
        notePlay(queue[i])
        tracker?.begin(queue[i], audible: volume > 0)
    }

    /// The next track in play order; at the end, wraps when repeating, else stops (meimei).
    func next() {
        guard currentIndex != nil else { return }
        if orderPos + 1 >= order.count, options.keepsPlaying { extendQueue() }
        if orderPos + 1 < order.count { orderPos += 1 } else if repeatMode != .off { orderPos = 0 } else { stop(); return }
        start()
    }

    /// Past 3 s, or on the first track with repeat off: back to the start of this track.
    /// Otherwise the track before, wrapping to the last.
    func previous() {
        guard currentIndex != nil else { return }
        if (options.previousRestarts && position > 3) || (orderPos == 0 && repeatMode == .off) { seek(0); return }
        orderPos = orderPos > 0 ? orderPos - 1 : order.count - 1
        start()
    }

    /// Nothing playing: the engine stops and the bar shows "Not Playing".
    func stop() {
        engine.stop()
        sleep.set(.off)
        countsOnPlay = false
        uncounted = nil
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
                for k in (order.count - added.count)..<order.count { engine.enqueue(source(at: k)) }
                queueRevision += 1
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
        if !isPlaying { engine.play(); isPlaying = true; startOutput(); countIfWaiting() }
        noteAudible()
    }

    func seek(_ seconds: Double) {
        guard let c = currentIndex else { return }
        let s = min(max(seconds, 0), max(duration - 0.05, 0))
        let frame = Int(s * Double(queue[c].sampleRate))
        engine.seek(toFrame: frame)
        position = s
        lyrics.sync(position: s)
        publish(force: true)
    }

    /// Forward (or back) by `seconds`; past the end goes to the next track.
    func skip(_ seconds: Double) {
        guard currentIndex != nil else { return }
        if position + seconds >= duration { next() } else { seek(position + seconds) }
    }

    /// Shuffle on: the tracks after the current one play in a new random order. Off: queue order.
    func toggleShuffle() {
        shuffle.toggle()
        let c = currentIndex ?? order.first ?? 0
        order = shuffle ? SongRules.shuffled(queue, first: c, by: options.shuffleBy) : Array(queue.indices)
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
        if volume > 0.001 { unmuted = volume }
        engine.audioGraph.masterGain = volume * volume
        noteAudible()
    }

    /// Silent, or back to the level before (at least a tenth).
    func toggleMute() { setVolume(volume > 0.001 ? 0 : max(0.1, unmuted)) }

    /// Likes the playing song, or unlikes it if it is liked (⌥⌘L).
    func toggleLike() {
        if let t = current { library.setLiked([t.id], !t.liked) }
    }

    /// Tells the listen tracker whether the track is heard (playing, volume above zero).
    private func noteAudible() { tracker?.setAudible(isPlaying && volume > 0) }

    /// The engine's source for the song at `k` in the play order, after `previous` (the one before
    /// it unless given): the gain that levels it, and whether the album runs on from the last song.
    private func source(at k: Int, after previous: Int? = nil) -> AudioTrackSource {
        let track = queue[order[k]], before = previous ?? k - 1
        var s = library.source(for: track)
        if order.indices.contains(before), before != k { s.joinsPrevious = SongRules.runsOn(track, from: queue[order[before]]) }
        if let level = options.leveling.gain(of: track) { s.replayGainDB = level.gain; s.peak = level.peak }
        return s
    }

    /// Queues from `orderPos` and starts there at `seconds`; a start from the top counts as a play.
    private func start(atSeconds seconds: Double = 0, counts: Bool = true) {
        let i = order[orderPos]
        let ahead = repeatMode == .one ? orderPos..<orderPos + 1 : orderPos..<order.count
        engine.setQueue(ahead.map { source(at: $0) }, startIndex: 0)
        queueRevision += 1
        let frame = Int(seconds * Double(queue[i].sampleRate))
        if frame > 0 { engine.seek(toFrame: frame, trackIndex: 0) }
        enginePos = 0; queued = ahead.count
        currentIndex = i; position = seconds
        if isPlaying { engine.play(); sleep.songStarted() }
        trackChanged()
        if counts { countsOnPlay = !isPlaying }
        if counts && isPlaying {
            notePlay(queue[i])
            tracker?.begin(queue[i], audible: isPlaying && volume > 0)
        }
    }

    /// A play of `t` began: it counts now, or once enough of the song has played.
    private func notePlay(_ t: MusicTrack) {
        let needed = options.countPlay.needed(t.duration)
        if needed <= 0 { library.recordPlay(t.id); uncounted = nil } else { uncounted = (t.id, needed) }
    }
    /// The playing song while it has not counted yet, and the seconds it still has to play.
    @ObservationIgnored private var uncounted: (id: UUID, left: Double)?

    /// After a shuffle or repeat change: same track and place, new tracks behind it.
    private func requeue() {
        guard currentIndex != nil else { return }
        start(atSeconds: position, counts: false)
    }

    /// Reads the engine's state into the observable properties (the refresh task calls this), and
    /// keeps one track queued past the current one when repeating.
    func refresh() {
        let s = engine.snapshot()
        defer { sleep.tick(self) }
        guard currentIndex != nil else { return }
        // The engine stops by itself: at the end of the queue, or when the sleep timer is up.
        let stopped = isPlaying && s.state != .playing
        if s.trackIndex > enginePos {
            if repeatMode != .one { orderPos = (orderPos + s.trackIndex - enginePos) % order.count }
            enginePos = s.trackIndex
            if currentIndex != order[orderPos] { currentIndex = order[orderPos]; trackChanged() }
            if stopped && s.state == .paused {
                countsOnPlay = true
                tracker?.begin(nil, audible: false)
            } else {
                notePlay(queue[order[orderPos]])
                tracker?.begin(queue[order[orderPos]], audible: isPlaying && volume > 0)
                notifySongChange()
            }
        }
        if enginePos == queued - 1, repeatMode != .off {
            engine.enqueue(source(at: repeatMode == .one ? orderPos : (orderPos + 1) % order.count, after: orderPos))
            queued += 1
        }
        if options.keepsPlaying, isPlaying, repeatMode == .off, orderPos == order.count - 1,
           duration - position < max(20, options.crossfade + 5) { extendQueue() }
        // Set only on change: each set re-evaluates the views that show it.
        // The engine counts position in the playing file's frames.
        let p = currentIndex.map { Double(s.framePosition) / Double(queue[$0].sampleRate) } ?? 0
        if p != position {
            // Time that passed by playing, not by a seek or a new song.
            if let u = uncounted, isPlaying, p > position, p - position < 2 {
                uncounted?.left -= p - position
                if u.left <= p - position { library.recordPlay(u.id); uncounted = nil }
            }
            position = p
            lyrics.sync(position: p)
        }
        if stopped { isPlaying = false }
        // While the device opens, what was last known stands.
        if !opening {
            let status = OutputStatus(signal: engine.signal(), path: stream?.path, track: current, bitPerfectMode: options.bitPerfect)
            if status != output { output = status }
        }
        publish()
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

    /// The whole queue in the order it plays.
    var playingOrder: [MusicTrack] { order.map { queue[$0] } }

    // MARK: Ending by itself

    /// Up Next grows by songs like the last ones, for "Play similar songs".
    private func extendQueue() {
        guard let i = currentIndex else { return }
        addToQueue(SongRules.similar(to: queue[i], in: library.tracks, avoiding: Set(queue.suffix(400).map(\.id)), count: 10))
    }

    /// Fades out over `seconds` and pauses there; `refresh` notices.
    func fadeOut(over seconds: Double) { engine.pause(fadingOver: max(0.05, seconds)) }

    /// Back to full level, when the sleep timer is called off during its fade.
    func fadeBackIn() { if isPlaying { engine.play(fadingOver: 1) } }

    /// Stops at the end of the playing song, with the next one ready.
    var pausesAtTrackEnd: Bool {
        get { engine.pausesAtTrackEnd }
        set { if engine.pausesAtTrackEnd != newValue { engine.pausesAtTrackEnd = newValue } }
    }

    /// The engine played the queue to its end.
    var queueEnded: Bool { engine.state == .ended }

    /// Whether the song after this one is on another album (or there is none).
    var endsAlbumHere: Bool {
        guard let i = currentIndex, repeatMode != .one else { return true }
        guard orderPos + 1 < order.count || repeatMode == .all else { return true }
        let a = queue[i], b = queue[order[(orderPos + 1) % order.count]]
        return a.album != b.album || a.displayArtist != b.displayArtist
    }

    // MARK: The last session

    /// The queue as it was, paused where it was; nothing counts as played until it plays.
    func restore(_ tracks: [MusicTrack], order newOrder: [Int], at pos: Int, position seconds: Double) {
        guard currentIndex == nil, tracks.indices.count == newOrder.count, newOrder.indices.contains(pos) else { return }
        queue = tracks
        order = newOrder
        orderPos = pos
        start(atSeconds: min(max(0, seconds), max(0, tracks[newOrder[pos]].duration - 1)), counts: false)
        countsOnPlay = seconds < 1
    }

    /// Shuffle and repeat as they were, before anything plays.
    func restoreModes(shuffle: Bool, repeat mode: Repeat) {
        guard currentIndex == nil else { return }
        self.shuffle = shuffle
        repeatMode = mode
    }

    // MARK: Telling the system

    /// The song in the system's media overlay (Control Center): sent on a new song, play, pause and
    /// seek; the system counts on by itself.
    private func publish(force: Bool = false) {
        let track = current
        guard force || published.id != track?.id || published.playing != isPlaying else { return }
        let isNew = published.id != track?.id
        published = (track?.id, isPlaying)
        guard outputEnabled || Self.publishesInTests else { return }
        guard let track else { Platform.mediaControls.publish(nil); return }
        var info = NowPlaying(title: track.title, artist: track.artist, album: track.album, duration: track.duration,
                              position: position, isPlaying: isPlaying, artwork: isNew ? nil : artwork)
        guard isNew, let key = track.coverKey else {
            if isNew { artwork = nil }
            Platform.mediaControls.publish(info)
            return
        }
        // The cover is read off the main actor and follows.
        artwork = nil
        Platform.mediaControls.publish(info)
        let store = library.artwork, id = track.id
        Task { [weak self] in
            guard let bytes = await Task.detached(operation: { store.load(key) }).value, let self, self.published.id == id else { return }
            self.artwork = NowPlayingArtwork(bytes: bytes)
            info.artwork = self.artwork
            info.position = self.position
            info.isPlaying = self.isPlaying
            Platform.mediaControls.publish(info)
        }
    }
    @ObservationIgnored private var artwork: NowPlayingArtwork?
    /// Checks watch what a player without a device would tell the system.
    static var publishesInTests = false

    private func notifySongChange() {
        guard options.notifies, let t = current else { return }
        Platform.notifications.post(LocalNotification(id: "now-playing", title: t.title,
                                                      body: [t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " — ")))
    }

    // MARK: Output

    /// The refresh loop, without which the sleep timer would not run while nothing has played yet.
    func startRefreshing() {
        guard outputEnabled, !refreshing else { return }
        refreshing = true
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(100))
            }
        })
    }
    @ObservationIgnored private var refreshing = false

    /// Follows devices as they come and go: the one chosen in Settings, else the system's.
    func followDevices() {
        guard outputEnabled else { return }
        Platform.audioOutput.setDeviceChangeHandler { [weak self] event in
            guard let self else { return }
            self.devicesRevision += 1
            guard self.stream != nil || self.opening else { return }
            if case .streamLost = event { self.openOutput() } else { self.checkDevices() }
        }
    }

    /// Looks at the devices there are now, and moves the sound if it belongs elsewhere.
    private func checkDevices() {
        // While one opens, once it is open.
        guard !opening else { devicesChanged = true; return }
        let outputs = Platform.audioOutput
        worker.run { outputs.listDevices() } then: { [weak self] devices in
            guard let self, self.stream != nil else { return }
            guard !self.opening else { self.devicesChanged = true; return }
            if let open = self.openDevice, !devices.contains(where: { $0.id == open }) { self.outputLost() }
            if let next = self.newDefault(in: devices) { self.openOutput(on: next) }
            else if Self.device(in: devices, chosen: self.options.device, held: self.heldDevice)?.id != self.openDevice { self.openOutput() }
        }
    }

    /// The device playing went away (headphones unplugged): pause rather than carry on through another.
    func outputLost() {
        guard options.pausesOnLoss, isPlaying else { return }
        engine.pause(fadingOver: 0)
        isPlaying = false
        noteAudible()
        publish()
    }

    /// The device sound goes to: the chosen one when it is there, else the system's. A device i2s has
    /// to itself stays: the system names another one its default for just as long.
    nonisolated private static func device(in all: [AudioDeviceInfo], chosen: String, held: String?) -> AudioDeviceInfo? {
        all.first { $0.name == chosen && !chosen.isEmpty } ?? held.flatMap { id in all.first { $0.id == id } } ?? all.first(where: \.isDefault)
    }
    /// The device i2s has to itself.
    private var heldDevice: String? { stream?.path.exclusive == true ? openDevice : nil }

    /// While i2s has the system's device to itself: the default the user moved to since, or that was
    /// plugged in. Not the one the system put in its place, which following would give the device
    /// back, make it the default again, and so on without end.
    private func newDefault(in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        guard options.device.isEmpty, stream?.path.exclusive == true, devices.contains(where: { $0.id == openDevice }),
              let now = devices.first(where: \.isDefault), now.id != openDevice else { return nil }
        guard devicesAtOpen.contains(now.id) else { return now }
        guard let standIn, devices.contains(where: { $0.id == standIn }) else { standIn = now.id; return nil }
        return now.id == standIn ? nil : now
    }
    /// The devices there when the stream was opened, and the default the system chose in its device's place.
    @ObservationIgnored private var devicesAtOpen: Set<String> = []
    @ObservationIgnored private var standIn: String?
    /// The id of the device the stream was opened on.
    @ObservationIgnored private var openDevice: String?

    /// For bit-perfect playback: the output rate for each source rate, from the rates `device`
    /// runs at. Its own rate when the device has it, else the device's nearest in the same family
    /// (44.1 or 48 kHz multiples), which the engine resamples to.
    nonisolated static func nativeRates(_ device: [Double]) -> @Sendable (Double) -> Double {
        { rate in
            guard !device.isEmpty, !device.contains(rate) else { return rate }
            let family = device.filter { a in
                let (x, y) = a > rate ? (a, rate) : (rate, a)
                return y > 0 && (x / y).rounded() == x / y
            }
            let pool = family.isEmpty ? device : family
            return pool.filter { $0 <= rate }.max() ?? pool.min()!
        }
    }

    /// Opening a device takes up to a second (a DAC changing its rate), so none of it is done on the main actor.
    @ObservationIgnored let worker = SerialWorker()
    @ObservationIgnored private var opening = false
    /// Asked for while a device was opening: to open again, and to look at the devices again.
    @ObservationIgnored private var opensAgain = false
    @ObservationIgnored private var devicesChanged = false

    /// The stream to close, let go where it is closed: its device is given back before the next is taken.
    private final class Closing: @unchecked Sendable {
        var stream: (any AudioOutputStream)?
        init(_ stream: (any AudioOutputStream)?) { self.stream = stream }
        func close() { stream?.stop(); stream = nil }
    }

    /// A device that was opened, or why it was not.
    private struct Opened: Sendable {
        var stream: (any AudioOutputStream)?
        var device: String?
        var devices: Set<String> = []
        var rate: Double
        var problem: String?
    }

    /// (Re)opens the device: bit-perfect at the rate the playing track (or the one waiting for
    /// the device) wants, with the device to itself only when asked for; else at `sampleRate`.
    private func openOutput(on next: AudioDeviceInfo? = nil) {
        guard !opening else { opensAgain = true; return }
        opening = true
        let held = heldDevice, old = Closing(stream)
        stream = nil
        let engine = engine, outputs = Platform.audioOutput, track = current, options = options, now = outputRate
        worker.run {
            // Asked before the device is given back, or the next song's rate would move the sound.
            let device = next ?? Self.device(in: outputs.listDevices(), chosen: options.device, held: held)
            old.close()
            var rate = Self.sampleRate, bits = 0
            if options.bitPerfect {
                let rates = Self.nativeRates(device?.sampleRates ?? [])
                engine.trackRates = rates
                rate = engine.outputRateNeeded ?? track.map { rates(Double($0.sampleRate)) } ?? now
                if let track, track.isLossless, rates(Double(track.sampleRate)) == rate { bits = track.bitDepth }
            } else {
                engine.trackRates = nil
            }
            if rate != now || engine.outputRateNeeded != nil { engine.setOutputRate(rate) }
            var made = Opened(rate: rate)
            do {
                let format = AudioStreamFormat(sampleRate: rate, channelCount: 2, maxFrames: 1024, matchesDevice: options.bitPerfect, exclusive: options.exclusive, sourceBits: bits)
                let s = try outputs.openStream(device: device, format: format) { samples, frames, channels in
                    engine.renderOutput(into: AudioBufferView(samples: samples, channelCount: channels, frameCapacity: frames), frameCount: frames)
                }
                try s.start()
                made.stream = s
                made.device = device?.id
                made.devices = Set(outputs.listDevices().map(\.id))
            } catch {
                made.problem = "\(error)"
            }
            return made
        } then: { [weak self] made in self?.opened(made) }
    }

    private func opened(_ made: Opened) {
        opening = false
        if made.rate != outputRate {
            outputRate = made.rate
            blend.configure(preset: options.blend.preset, sampleRate: made.rate)
            analyzer.sampleRate = made.rate
        }
        error = made.problem
        if let problem = made.problem { Platform.process.writeStandardError("i2s: no audio output: \(problem)\n") }
        stream = made.stream
        if stream != nil {
            openDevice = made.device
            devicesAtOpen = made.devices
            standIn = nil
        }
        let again = opensAgain, changed = devicesChanged
        opensAgain = false
        devicesChanged = false
        if again { openOutput() } else if changed, stream != nil { checkDevices() }
    }

    private func startOutput() {
        guard outputEnabled, stream == nil, !opening else { return }
        openOutput()
        guard !pumping else { return }
        pumping = true
        startRefreshing()
        tasks.append(Task.detached { [engine, weak self] in
            while !Task.isCancelled {
                engine.pumpReadAhead()
                // The next track wants the device at another rate, and all before it has played.
                if engine.outputRateNeeded != nil { await self?.followRate() }
                // Quick while playing (a seek is heard within a few milliseconds), calm while paused.
                try? await Task.sleep(for: .milliseconds(engine.state == .playing ? 5 : 25))
            }
        })
    }
    @ObservationIgnored private var pumping = false

    /// Reopens the device at the rate the engine waits for (bit-perfect playback between rates).
    private func followRate() {
        guard stream != nil, !opening, engine.outputRateNeeded != nil else { return }
        openOutput()
    }
}

/// What happens to the playing track's samples on their way to the device, for the format line
/// and Settings. Bit-perfect only when the engine hands the file's own samples on untouched and
/// the OS gives them to the device as they are, at the file's rate, in a format that holds them.
struct OutputStatus: Equatable {
    var isBitPerfect: Bool
    /// The device's rate and how it is fed, as in "96 kHz, 24-bit, exclusive".
    var device: String
    /// Why it is not bit-perfect, most important first, in plain words; empty when it is.
    var reasons: [String]

    init?(signal: PlaybackSignal?, path: AudioOutputPath?, track: MusicTrack?, bitPerfectMode: Bool) {
        guard let signal, let track else { return nil }
        var why: [String] = []
        if !bitPerfectMode { why.append("Bit-perfect output is off") }
        if let path, !path.refusal.isEmpty { why.append("i2s could not take the device for itself: \(path.refusal)") }
        if signal.resampled { why.append("Resampled to \(Self.khz(signal.outputRate))") }
        if let path, path.systemResamples { why.append("The system converts it to \(Self.khz(path.deviceRate))") }
        if !track.isLossless { why.append("A lossy file has no original samples to keep") }
        if signal.gainApplied { why.append("Volume leveling changes the level") }
        if signal.processed { why.append("The volume, equalizer or headphone blend changes the sound") }
        if signal.channelsChanged { why.append("Mono is spread to both channels") }
        if let path, !path.encoding.holds(bits: track.bitDepth) { why.append("The device takes fewer than \(track.bitDepth) bits") }
        if let path, !path.exclusive, !path.isAlone, path.refusal.isEmpty, bitPerfectMode { why.append("Other apps are mixed in") }
        if path == nil { why.append("No output device is open") }
        reasons = why
        isBitPerfect = why.isEmpty && (path?.isBitPerfect(rate: signal.sourceRate, bits: track.bitDepth) ?? false)
        if let path {
            let bits = path.encoding.isFloat ? "32-bit float" : "\(path.encoding.validBits)-bit"
            device = "\(Self.khz(path.deviceRate)), \(bits)" + (path.exclusive ? ", exclusive" : ", shared")
        } else {
            device = ""
        }
    }

    static func khz(_ hz: Double) -> String {
        let k = hz / 1000
        return k == k.rounded() ? "\(Int(k)) kHz" : Format.decimal(k, places: 1) + " kHz"
    }
}
