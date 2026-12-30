import Polymer

enum Room: String, CaseIterable, Sendable {
    case body, dissect, life
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var help: String {
        switch self {
        case .body: "Pull the creature about. Every organ is an instrument."
        case .dissect: "Open one organ: piano roll, velocities and sound."
        case .life: "The whole track, bar by bar."
        }
    }
}

/// The open song, what is selected, and the link to the engine.
@MainActor
@Observable
final class Studio {
    private(set) var song: Song
    private(set) var room = Room.body
    var current = 0 { didSet { if current != oldValue { selection = nil; refresh() } } }
    var organ = Organ.throat { didSet { if organ != oldValue { selection = nil } } }
    /// The note picked in the piano roll.
    var selection: Int?
    var grid = stepTicks
    private(set) var playing = false
    /// The whole track plays, not one creature.
    private(set) var playsTrack = false
    private(set) var litter: [Creature] = []
    /// A pup being listened to in place of the current creature.
    private(set) var pup: Int?
    /// The creature the litter also descends from.
    var mate: Int? { didSet { if mate != oldValue { conceive() } } }
    private(set) var held: Set<Wreck> = []
    private(set) var file: String?
    /// A short line about the last thing that happened.
    private(set) var word = ""
    private(set) var exporting = false
    var selectedSection: Int?

    @ObservationIgnored private var past: [Song] = []
    @ObservationIgnored private var future: [Song] = []
    @ObservationIgnored private var holding = false
    @ObservationIgnored private(set) var pulse = Pulse()
    /// Each organ's loudness, falling slowly enough to see.
    @ObservationIgnored private(set) var glow = [Double](repeating: 0, count: 8)
    @ObservationIgnored private(set) var skin = [Double](repeating: 0, count: 128)
    @ObservationIgnored private var skinAt = 0
    @ObservationIgnored private var loopStart = 0.0
    @ObservationIgnored private var engine: Engine?
    @ObservationIgnored private var stream: (any AudioOutputStream)?
    @ObservationIgnored private var dice: Dice
    @ObservationIgnored private var saved: Song
    @ObservationIgnored private let live: Bool
    @ObservationIgnored private let worker = SerialWorker()
    private(set) var changes = 0

    init(seed: UInt64, live: Bool) {
        var d = Dice(seed)
        let key = Key(root: Int(d.next() % 12), scale: d.unit() < 0.7 ? .minor : d.pick([.dorian, .phrygian]))
        let blend = d.pick([Blend(0.9, 0.05, 0.05), Blend(0.06, 0.88, 0.06), Blend(0.04, 0.08, 0.88), Blend(0.05, 0.42, 0.53)])
        var s = Song(creatures: [Growth.hatch(d.seed(), blend: blend, key: key)], key: key)
        s.tempo = blend.tempo; s.swing = blend.swing
        song = s; saved = s; dice = d; self.live = live
        organ = [.gut, .throat, .ribs][blend.lead]
        conceive()
    }

    // MARK: Reading

    var creature: Creature { song.creatures[min(current, song.creatures.count - 1)] }
    /// What is sounding and drawn: the pup being tried, or the current creature.
    var shown: Creature { pup.map { litter[$0] } ?? creature }
    var isDirty: Bool { song != saved }
    var canUndo: Bool { _ = changes; return !past.isEmpty }
    var canRedo: Bool { _ = changes; return !future.isEmpty }
    var trackBars: Int { song.sections.reduce(0) { $0 + $1.bars } }

    /// Where the loop is, 0...1.
    var phase: Double {
        let c = Double(shown.ticks)
        if playsTrack { return pulse.tick.truncatingRemainder(dividingBy: c) / c }
        let t = (pulse.tick - loopStart).truncatingRemainder(dividingBy: c)
        return (t < 0 ? t + c : t) / c
    }

    // MARK: Changing the song

    /// Every edit goes through here: it can be undone, and the engine hears it at once.
    func edit(_ change: (inout Song) -> Void) {
        let before = song
        change(&song)
        guard song != before else { return }
        if !holding { past.append(before); if past.count > 200 { past.removeFirst() }; if grip { holding = true } }
        future = []; changes += 1
        refresh()
    }
    /// While a drag goes on, its many small edits undo as one.
    @ObservationIgnored private var grip = false
    func grab() { grip = true; holding = false }
    func letGo() { grip = false; holding = false }

    func undo() { guard let s = past.popLast() else { return }; future.append(song); restore(s) }
    func redo() { guard let s = future.popLast() else { return }; past.append(song); restore(s) }
    private func restore(_ s: Song) {
        let otherBreak = s.breakPath != song.breakPath
        song = s; changes += 1; selection = nil; pup = nil
        current = min(current, s.creatures.count - 1)
        if let m = mate, m >= s.creatures.count { mate = nil }
        if otherBreak { loadBreak() }
        refresh()
    }

    func editCreature(_ change: (inout Creature) -> Void) {
        keepPup()
        let i = current
        edit { change(&$0.creatures[i]) }
    }
    /// Changes notes by hand; from then on growing leaves them alone.
    func editNotes(_ o: Organ, _ change: (inout [Note]) -> Void) {
        editCreature { change(&$0[o].notes); $0[o].edited = true }
    }
    /// Changes what a creature grows from, then grows it.
    func regrow(_ change: (inout Creature) -> Void) {
        let key = song.key
        editCreature { change(&$0); Growth.grow(&$0, key: key) }
    }

    func setBlend(_ b: Blend) {
        keepPup()
        let i = current
        edit { s in
            s.creatures[i].blend = b
            for o in Organ.allCases where !s.creatures[i][o].locked { s.creatures[i][o].blend = b }
            Growth.grow(&s.creatures[i], key: s.key)
            if !s.tempoPinned { s.tempo = b.tempo; s.swing = (b.swing * 100).rounded() / 100 }
        }
    }
    func setKey(_ k: Key) {
        edit { s in
            let old = s.key
            s.key = k
            for i in s.creatures.indices {
                // Notes made by hand keep their place in the scale; the rest grow again.
                for o in Organ.allCases where o.isTonal && (s.creatures[i][o].edited || s.creatures[i][o].locked) {
                    let shift = (k.root - old.root + 18) % 12 - 6
                    for n in s.creatures[i][o].notes.indices { s.creatures[i][o].notes[n].pitch += shift }
                }
                Growth.grow(&s.creatures[i], key: k)
            }
        }
        conceive()
    }
    func setTempo(_ t: Double) { edit { $0.tempo = min(max(t.rounded(), 60), 220); $0.tempoPinned = true } }
    func freeTempo() { edit { s in s.tempoPinned = false; s.tempo = s.creatures[min(current, s.creatures.count - 1)].blend.tempo } }
    func setBars(_ bars: Int) {
        regrow { c in
            for o in Organ.allCases { c[o].notes = Growth.tiled(c[o].notes, from: c.bars, to: bars) }
            c.bars = bars
        }
    }
    func mutate(_ o: Organ) {
        let a = dice.seed()
        regrow { $0[o].seed = a; $0[o].edited = false; $0[o].tuned = false; $0[o].locked = false }
        // An organ asleep in this genre wakes up when it is asked for.
        if creature[o].notes.isEmpty {
            let native = [Blend(1, 0, 0), Blend(0, 1, 0), Blend(1, 0, 0), Blend(0, 0, 1), Blend(1, 0, 0), Blend(0, 1, 0), Blend(1, 0, 0), Blend(0, 0, 1)][o.rawValue]
            for _ in 0..<12 where creature[o].notes.isEmpty {
                let s = dice.seed(), i = current, key = song.key
                song.creatures[i][o].seed = s; song.creatures[i][o].blend = native
                Growth.grow(&song.creatures[i], key: key)
            }
            changes += 1; refresh()
        }
        say("\(o.name) mutated")
    }
    func clear(_ o: Organ) { editNotes(o) { $0 = [] } }
    func toggleLock(_ o: Organ) { editCreature { $0[o].locked.toggle() } }
    func setKnob(_ o: Organ, _ k: Int, _ v: Double) { editCreature { $0[o].sound[k] = min(max(v, 0), 1); $0[o].tuned = true } }
    func editChannel(_ o: Organ, _ change: (inout Channel) -> Void) { edit { change(&$0.channels[o.rawValue]) } }

    // MARK: Breeding

    /// A new litter from the current creature, and its mate when it has one.
    func conceive() {
        pup = nil
        let mother = creature, father = mate.flatMap { song.creatures.indices.contains($0) && $0 != current ? song.creatures[$0] : nil }
        litter = (0..<6).map { Growth.breed(mother, father, seed: dice.seed(), strength: 0.2 + 0.13 * Double($0), key: song.key) }
        refresh()
    }
    /// Listens to a pup in place, without changing anything yet.
    func listen(_ i: Int?) {
        pup = pup == i ? nil : i
        if pup != nil, !playing { play() }
        refresh()
    }
    /// The pup being listened to takes the current creature's place.
    func keepPup() {
        guard let p = pup else { return }
        let c = litter[p], i = current
        pup = nil
        edit { $0.creatures[i] = c }
        say("\(c.name) took over")
    }
    func adopt() {
        keepPup()
        conceive()
    }
    /// Puts a copy, a pup or a stranger on the shelf.
    func shelve(_ c: Creature) {
        guard song.creatures.count < Song.maxCreatures else { say("The shelf holds \(Song.maxCreatures) creatures. Remove one first."); return }
        pup = nil
        edit { $0.creatures.append(c) }
        current = song.creatures.count - 1
        conceive()
    }
    func hatch() {
        let b = Blend(dice.unit() * dice.unit(), dice.unit() * dice.unit(), dice.unit() * dice.unit())
        shelve(Growth.hatch(dice.seed(), blend: b, key: song.key))
    }
    /// Everything about the current creature new, except what is locked.
    func reroll() {
        let fresh = Growth.hatch(dice.seed(), blend: creature.blend, key: song.key)
        regrow { c in
            let old = c
            c = fresh
            c.bars = old.bars
            for o in Organ.allCases where old[o].locked { c[o] = old[o] }
        }
        conceive()
    }
    func remove(_ i: Int) {
        guard song.creatures.count > 1 else { return }
        pup = nil; mate = nil
        edit { s in
            s.creatures.remove(at: i)
            s.sections.removeAll { $0.creature == i }
            for k in s.sections.indices where s.sections[k].creature > i { s.sections[k].creature -= 1 }
        }
        current = min(current > i ? current - 1 : current, song.creatures.count - 1)
        conceive()
    }
    func select(_ i: Int) { pup = nil; current = i; if mate == i { mate = nil }; conceive() }

    // MARK: Life

    func enter(_ r: Room) {
        room = r
        if r != .life, playsTrack { playsTrack = false; refresh() }
        if r == .life, !playsTrack, !song.sections.isEmpty { playsTrack = true; refresh(); seek(0) }
    }
    /// A whole track. With one creature on the shelf, a wilder sibling is bred for the second half.
    func growLife() {
        keepPup()
        let lead = current, key = song.key, seed = dice.seed()
        edit { s in
            if s.creatures.count == 1 { s.creatures.append(Growth.breed(s.creatures[0], nil, seed: seed, strength: 0.4, key: key)) }
            s.sections = Growth.arrange(s, lead: lead)
        }
        selectedSection = nil
        room = .life; playsTrack = true
        refresh(); seek(0)
        say("\(creature.name) has a life")
    }
    func addSection() {
        let id = (song.sections.map(\.id).max() ?? -1) + 1, c = current
        edit { $0.sections.append(Section(id: id, creature: c, mood: .groove, bars: 8, awake: Array(repeating: true, count: 8))) }
        if !playsTrack { playsTrack = true; refresh() }
    }
    func editSection(_ i: Int, _ change: (inout Section) -> Void) { guard song.sections.indices.contains(i) else { return }; edit { change(&$0.sections[i]) } }
    func duplicateSection(_ i: Int) {
        let id = (song.sections.map(\.id).max() ?? -1) + 1
        edit { var s = $0.sections[i]; s.id = id; $0.sections.insert(s, at: i + 1) }
    }
    func moveSection(_ i: Int, by d: Int) { guard song.sections.indices.contains(i + d) else { return }; edit { $0.sections.swapAt(i, i + d) } }
    func removeSection(_ i: Int) {
        selectedSection = nil
        edit { $0.sections.remove(at: i) }
        if song.sections.isEmpty { playsTrack = false; refresh() }
    }

    // MARK: Playing

    func start() {
        guard live, engine == nil else { return }
        let output = PlatformDesktop.audioOutput, device = output.defaultDevice()
        let rate = device?.sampleRates.contains(48_000) ?? true ? 48_000.0 : device?.sampleRates.first ?? 48_000
        let e = Engine(sampleRate: rate)
        engine = e
        loadBreak(); refresh()
        open(e)
        output.setDeviceChangeHandler { [weak self] event in
            guard case .defaultOutputChanged = event, let self, let e = self.engine else { return }
            self.stream?.stop(); self.stream = nil
            self.open(e)
        }
    }
    private func open(_ e: Engine) {
        do {
            let s = try PlatformDesktop.audioOutput.openStream(device: nil, format: AudioStreamFormat(sampleRate: e.sr, channelCount: 2, maxFrames: 1024)) { samples, frames, channels in
                e.render(samples, frames, channels)
            }
            try s.start()
            stream = s
        } catch { say("No sound: \(error.message)") }
    }
    func stopEngine() { stream?.stop(); stream = nil }

    /// Sends the engine what is on screen now.
    private func refresh(drop: Bool = false) {
        collect()
        var s = song
        if let p = pup { s.creatures[current] = litter[p] }
        let score = playsTrack && !drop ? Compiler.track(s) : Compiler.loop(s, min(current, s.creatures.count - 1), drop: drop)
        loopStart = score.loopStart
        guard let engine else { score.free(); return }
        send(.controls(Controls(s)), engine)
        send(.score(score, cue: drop), engine)
    }
    private func send(_ o: Order, _ e: Engine) { if !e.orders.push(o) { Engine.release(o) } }

    func play() { playing = true; engine.map { send(.play(true), $0) } }
    func toggle() { playing.toggle(); engine.map { send(.play(playing), $0) } }
    func seek(_ tick: Double) { pulse.tick = tick; engine.map { send(.seek(tick), $0) } }
    /// Two bars of build, then the loop lands.
    func drop() {
        if playsTrack { playsTrack = false }
        if room == .life { room = .body }
        refresh(drop: true)
        if !playing { play() }
    }
    func wreck(_ w: Wreck, _ on: Bool) {
        guard held.contains(w) != on else { return }
        if on { held.insert(w) } else { held.remove(w) }
        engine.map { send(.wreck(w.rawValue, on), $0) }
    }
    /// Lets the hand hear what it touches while nothing plays.
    func touch(_ o: Organ, _ n: Note) {
        guard let engine, !playing else { return }
        send(.touch(Event(start: 0, length: Double(min(n.length, 96)), kind: Int32(o.rawValue), bank: Int32(current), pitch: Double(n.pitch), velocity: n.velocity, twist: Int32(n.twist))), engine)
    }

    /// Takes in what the engine has said since the last frame.
    func poll() {
        guard let engine else { return }
        collect()
        while let p = engine.pulses.pop() { pulse = p }
        for i in 0..<8 { glow[i] = max(pulse.levels[i], glow[i] * 0.9) }
        while let s = engine.trace.pop() { skin[skinAt] = Double(s); skinAt = (skinAt + 1) & 127 }
    }
    private func collect() { while let o = engine?.spent.pop() { Engine.release(o) } }
    /// For screens drawn without sound.
    func pose(tick: Double) {
        playing = true; pulse.tick = tick
        for o in 0..<8 { glow[o] = 0.3 }
        for i in 0..<128 { skin[i] = 0.4 * sine(Double(i) / 128 * 5) * sine(Double(i) / 128 * 23) }
    }

    func say(_ s: String) { word = s }

    // MARK: Files

    private func loadBreak() {
        guard let engine else { return }
        guard let path = song.breakPath else { send(.breakbeat(Break(Drummer.play(sampleRate: engine.sr), beats: 8)), engine); return }
        do { send(.breakbeat(Break(try Sample.load(path, sampleRate: engine.sr), beats: Double(song.breakBars * 4))), engine) } catch {
            say("\(Path.fileName(path)): \(error)")
            send(.breakbeat(Break(Drummer.play(sampleRate: engine.sr), beats: 8)), engine)
        }
    }
    /// A dropped file: a song opens, a sound becomes the ribs.
    func feed(_ paths: [String]) -> Bool {
        guard let path = paths.first else { return false }
        if path.hasSuffix(".gristle") { open(path); return true }
        do {
            let sound = try Sample.load(path, sampleRate: 48_000), seconds = Double(sound.count / 2) / 48_000
            guard seconds < 60 else { say("\(Path.fileName(path)) is longer than a minute. Drop a loop of a few bars."); return true }
            // The number of bars that puts its own tempo nearest to 160.
            let bars = [1, 2, 4, 8, 16].min { abs(Double($0) * 240 / seconds - 160) < abs(Double($1) * 240 / seconds - 160) }!
            edit { $0.breakPath = path; $0.breakBars = bars }
            loadBreak()
            if creature[.ribs].notes.isEmpty { mutate(.ribs) }
            organ = .ribs
            say("The ribs are now \(Path.fileName(path)), \(bars) bars")
        } catch { say("\(Path.fileName(path)): \(error)") }
        return true
    }
    func ownBreak() { edit { $0.breakPath = nil; $0.breakBars = 2 }; loadBreak() }

    private static let type = FileTypeFilter("Gristle song", extensions: ["gristle"])
    func save(as new: Bool = false) {
        if let file, !new { write(file); return }
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Save song", filters: [Self.type], suggestedName: "\(creature.name).gristle")) { [weak self] path in
            if let path { self?.write(path.hasSuffix(".gristle") ? path : path + ".gristle") }
        }
    }
    func write(_ path: String) {
        do {
            try Platform.files.writeAtomically(try JSONEncoder().encode(song), to: path)
            file = path; saved = song; changes += 1; say("Saved \(Path.fileName(path))")
        } catch { say("Not saved: \(error)") }
    }
    func openFile() {
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Open song", filters: [Self.type])) { [weak self] paths in if let p = paths.first { self?.open(p) } }
    }
    func open(_ path: String) {
        do {
            let s = try JSONDecoder().decode(Song.self, from: try Platform.files.read(path))
            guard !s.creatures.isEmpty, s.creatures.count <= Song.maxCreatures, s.channels.count == 8,
                  s.creatures.allSatisfy({ $0.organs.count == 8 && (1...8).contains($0.bars) && $0.organs.allSatisfy { $0.sound.count == 8 } }),
                  s.sections.allSatisfy({ $0.awake.count == 8 && s.creatures.indices.contains($0.creature) && (1...256).contains($0.bars) }) else { say("\(Path.fileName(path)) is damaged and was not opened"); return }
            past.append(song); song = s; saved = s; file = path; future = []; changes += 1
            pup = nil; mate = nil; current = 0; selection = nil; selectedSection = nil
            if room == .life { playsTrack = !s.sections.isEmpty }
            loadBreak(); conceive(); say("Opened \(Path.fileName(path))")
        } catch { say("Not opened: \(error)") }
    }

    /// The track, or four times around the loop when there is no track, plus the time it takes to ring out.
    func exportWAV() {
        guard !exporting else { return }
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export WAV", filters: [FileTypeFilter("WAV audio", extensions: ["wav"])], suggestedName: "\(creature.name).wav")) { [weak self] path in
            if let path { self?.export(path.hasSuffix(".wav") ? path : path + ".wav") }
        }
    }
    func export(_ path: String) {
        exporting = true; say("Exporting")
        let song = song, current = current
        worker.run({ () -> String in
            do {
                let beat = try song.breakPath.map { Break(try Sample.load($0, sampleRate: 48_000), beats: Double(song.breakBars * 4)) } ?? Break(Drummer.play(sampleRate: 48_000), beats: 8)
                let samples = Bouncer.track(song, current: current, beat: beat, sampleRate: 48_000)
                try Platform.files.write(WAVEncoder.encodePCM24(samples: samples, sampleRate: 48_000, channels: 2), to: path)
                return "Exported \(Path.fileName(path))"
            } catch { return "Not exported: \(error)" }
        }) { [weak self] in self?.exporting = false; self?.say($0) }
    }
    func finishExport() { worker.finish() }
    func exportMIDI() {
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export MIDI", filters: [FileTypeFilter("MIDI file", extensions: ["mid"])], suggestedName: "\(creature.name).mid")) { [weak self] path in
            guard let self, let path else { return }
            do { try Platform.files.write(MIDI.file(self.song, current: self.current), to: path.hasSuffix(".mid") ? path : path + ".mid"); self.say("Exported \(Path.fileName(path))") } catch { self.say("Not exported: \(error)") }
        }
    }
    func revive() {
        let s = Studio(seed: dice.seed(), live: false).song
        past.append(song); future = []; song = s; saved = s; file = nil; changes += 1
        pup = nil; mate = nil; current = 0; selection = nil; selectedSection = nil; playsTrack = false; room = .body
        loadBreak(); conceive(); say("Something new crawled out")
    }
}

enum Sample {
    /// A WAV, AIFF, FLAC, MP3 or ALAC file as interleaved stereo at `sampleRate`.
    static func load(_ path: String, sampleRate: Double) throws -> [Double] {
        let bytes = try Platform.files.read(path), name = path.lowercased()
        let a: DecodedAudio = if name.hasSuffix(".flac") { try FLACDecoder.decode(bytes) } else if name.hasSuffix(".aif") || name.hasSuffix(".aiff") { try AIFFDecoder.decode(bytes) }
            else if name.hasSuffix(".wav") { try WAVDecoder.decode(bytes) } else { throw AudioOutputError("drop a WAV, AIFF or FLAC file") }
        let ch = max(1, a.format.channelCount), ratio = a.format.sampleRate / sampleRate, frames = Int(Double(a.frames) / ratio)
        var out = [Double](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let x = Double(i) * ratio, j = min(Int(x), a.frames - 1), k = min(j + 1, a.frames - 1), f = x - Double(j)
            for c in 0..<2 { let s = min(c, ch - 1); out[i * 2 + c] = lerp(a.samples[j * ch + s], a.samples[k * ch + s], f) }
        }
        return out
    }
}

enum Bouncer {
    static func track(_ song: Song, current: Int, beat: Break, sampleRate: Double) -> [Double] {
        let looping = song.sections.isEmpty
        let bars = looping ? song.creatures[current].bars * 4 : song.sections.reduce(0) { $0 + $1.bars }
        let length = Double(bars * barTicks)
        var s = song
        if looping { s.sections = [Section(id: 0, creature: current, mood: .groove, bars: bars, awake: Array(repeating: true, count: 8))] }
        // The loop end moves past the music so the last notes ring out instead of starting over.
        let base = Compiler.track(s)
        let score = Score(Array(UnsafeBufferPointer(start: base.events, count: base.count)), loopStart: 0, loopEnd: length * 2 + 1e6)
        base.free()
        return Engine.bounce(score, Controls(song), beat, sampleRate: sampleRate, frames: Int((length / Double(ppq) * 60 / song.tempo + 3) * sampleRate))
    }
}

enum MIDI {
    /// One track per organ, with drums on their usual keys.
    static func file(_ song: Song, current: Int) -> [UInt8] {
        let score = song.sections.isEmpty ? Compiler.loop(song, current) : Compiler.track(song)
        defer { score.free() }
        func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8((v >> ($0 * 8)) & 255) } }
        func vary(_ v: Int) -> [UInt8] { var out = [UInt8(v & 127)], x = v >> 7; while x > 0 { out.insert(UInt8(x & 127) | 128, at: 0); x >>= 7 }; return out }
        func chunk(_ body: [UInt8]) -> [UInt8] { Array("MTrk".utf8) + be(body.count + 4, 4) + body + [0, 0xFF, 0x2F, 0] }
        let us = Int(60_000_000 / song.tempo)
        var tracks = [chunk([0, 0xFF, 0x51, 3] + be(us, 3))]
        for o in Organ.allCases {
            var list: [(Int, [UInt8])] = []
            let ch = UInt8(o.rawValue < 4 ? 9 : o.rawValue)
            for i in 0..<score.count where score.events[i].kind == Int32(o.rawValue) {
                let e = score.events[i], v = UInt8(min(127, max(1, e.velocity * 127)))
                let p: Int = switch o { case .heart: 36; case .jaw: 38; case .teeth: e.twist == 1 ? 46 : 42; case .ribs: 60 + Int(e.pitch); default: Int(e.pitch) }
                let key = UInt8(min(max(p, 0), 127)), a = Int(e.start.rounded()), b = max(a + 1, Int((e.start + e.length).rounded()))
                list.append((a * 2 + 1, [0x90 | ch, key, v])); list.append((b * 2, [0x80 | ch, key, 0]))   // off before on at the same tick
            }
            list.sort { $0.0 < $1.0 }
            var body: [UInt8] = [0, 0xFF, 3, UInt8(o.name.utf8.count)] + Array(o.name.utf8), at = 0
            for (t, bytes) in list { body += vary(t / 2 - at) + bytes; at = t / 2 }
            tracks.append(chunk(body))
        }
        return Array("MThd".utf8) + be(6, 4) + be(1, 2) + be(tracks.count, 2) + be(ppq, 2) + tracks.flatMap { $0 }
    }
}
