import Polymer

enum Room: String, CaseIterable, Sendable {
    case loop, edit, arrange
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var help: String {
        switch self {
        case .loop: "The loop as a circle: every track at once"
        case .edit: "Piano roll and velocities of one track"
        case .arrange: "Put patterns in order and mix them"
        }
    }
}

/// The open song, what is selected, and the link to the engine.
@MainActor
@Observable
final class Studio {
    private(set) var song: Song
    private(set) var room = Room.loop
    private(set) var current = 0
    /// The selected track's id.
    var selected = 0 { didSet { if selected != oldValue { selection = nil } } }
    /// The note picked in the piano roll.
    var selection: Int?
    var grid = stepTicks
    private(set) var playing = false
    /// The arrangement plays, not one pattern.
    private(set) var playsSong = false
    /// Notes played by hand are kept.
    private(set) var recording = false
    /// Octaves the keyboard is moved by.
    private(set) var octave = 0
    private(set) var held: Set<HeldEffect> = []
    /// Undo can lead back to the song that was open before, so each open song keeps its own file.
    private var files: [Int: String] = [:]
    private var opened = 0
    @ObservationIgnored private var lastOpened = 0
    var file: String? { files[opened] }
    /// A short line about the last thing that happened.
    private(set) var word = ""
    private(set) var exporting = false
    var selectedSection: Int?

    @ObservationIgnored private var past: [(song: Song, opened: Int)] = []
    @ObservationIgnored private var future: [(song: Song, opened: Int)] = []
    @ObservationIgnored private var holding = false
    @ObservationIgnored private(set) var pulse = Pulse()
    /// Each slot's loudness, falling slowly enough to see.
    @ObservationIgnored private(set) var glow = [Double](repeating: 0, count: Song.maxTracks)
    @ObservationIgnored private(set) var wave = [Double](repeating: 0, count: 128)
    @ObservationIgnored private var waveAt = 0
    @ObservationIgnored private var loopStart = 0.0
    @ObservationIgnored private var engine: Engine?
    @ObservationIgnored private var stream: (any AudioOutputStream)?
    @ObservationIgnored private var dice: Dice
    @ObservationIgnored private var saved: [Int: Song]
    @ObservationIgnored private let live: Bool
    @ObservationIgnored private let worker = SerialWorker()
    /// What the engine has in each slot, so only changes are sent.
    private struct Fitted: Equatable { var id: Int, kind: Kind, sample: String?, bars: Int }
    @ObservationIgnored private var fitted: [Fitted?] = Array(repeating: nil, count: Song.maxTracks)
    /// Keys down now: what they play and when they went down.
    private struct Finger { var track: Int, slot: Int, notes: [Note], at: Double, pattern: Int, records: Bool }
    @ObservationIgnored private var fingers: [Character: Finger] = [:]
    /// Recorded notes the loop has not passed yet; adding them sooner would play them twice.
    @ObservationIgnored private var waiting: [(track: Int, pattern: Int, notes: [Note])] = []
    private(set) var changes = 0

    init(_ kit: Kit, seed: UInt64 = 1, live: Bool = false) {
        let first = kit.song
        song = first; saved = [0: first]; dice = Dice(seed); self.live = live
        selected = (song.tracks.first { $0.kind.isTonal && $0.kind != .perc } ?? song.tracks.first)?.id ?? 0
    }

    // MARK: Between launches

    private struct Session: Codable { var song: Song, file: String?, saved: Song? }
    static var sessionPath: String { Path.join(Path.join(Platform.paths.appData, "PolymerStudio"), "session.json") }
    /// Quitting never asks and never loses anything: the song is kept as it is and is there next time.
    func remember(at path: String) {
        do {
            try Platform.files.createDirectory(Path.parent(path))
            try Platform.files.writeAtomically(try JSONEncoder().encode(Session(song: song, file: file, saved: saved[opened])), to: path)
        } catch { say("Not kept: \(error)") }
    }
    func recall(from path: String) {
        guard let bytes = try? Platform.files.read(path), let s = try? JSONDecoder().decode(Session.self, from: bytes), s.song.isSound else { return }
        replace(with: s.song, file: s.file); saved[opened] = s.saved ?? s.song
        past = []; changes += 1
    }

    // MARK: Reading

    var pattern: Pattern { song.patterns[min(current, song.patterns.count - 1)] }
    var track: Track? { song.track(selected) }
    var isDirty: Bool { song != saved[opened] }
    var canUndo: Bool { _ = changes; return !past.isEmpty }
    var canRedo: Bool { _ = changes; return !future.isEmpty }
    var songBars: Int { song.sections.reduce(0) { $0 + $1.bars } }

    /// Where the loop is, 0...1.
    var phase: Double {
        let c = Double(pattern.ticks)
        if playsSong { return pulse.tick.truncatingRemainder(dividingBy: c) / c }
        let t = (pulse.tick - loopStart).truncatingRemainder(dividingBy: c)
        return (t < 0 ? t + c : t) / c
    }

    // MARK: Changing the song

    /// Every edit goes through here: it can be undone, and the engine hears it at once.
    func edit(_ change: (inout Song) -> Void) {
        let before = song
        change(&song)
        guard song != before else { return }
        if !holding { past.append((before, opened)); if past.count > 200 { past.removeFirst() }; if grip { holding = true } }
        future = []; changes += 1
        refresh()
    }
    /// While a drag goes on, its many small edits undo as one.
    @ObservationIgnored private var grip = false
    func grab() { grip = true; holding = false }
    func letGo() { grip = false; holding = false }

    func undo() { guard let s = past.popLast() else { return }; future.append((song, opened)); restore(s) }
    func redo() { guard let s = future.popLast() else { return }; past.append((song, opened)); restore(s) }
    private func restore(_ back: (song: Song, opened: Int)) {
        let s = back.song
        song = s; opened = back.opened; changes += 1; selection = nil; waiting = []
        current = min(current, s.patterns.count - 1)
        if s.track(selected) == nil { selected = s.tracks.first?.id ?? 0 }
        if let i = selectedSection, i >= s.sections.count { selectedSection = nil }
        if s.sections.isEmpty { playsSong = false }
        refresh()
    }

    func editNotes(_ id: Int, _ change: (inout [Note]) -> Void) {
        let i = current
        edit { change(&$0.patterns[i][id]) }
    }
    func editTrack(_ id: Int, _ change: (inout Track) -> Void) {
        edit { s in if let i = s.tracks.firstIndex(where: { $0.id == id }) { change(&s.tracks[i]) } }
    }
    func setKnob(_ id: Int, _ k: Int, _ v: Double) { editTrack(id) { $0.sound[k] = v } }

    func setKey(_ k: Key) {
        edit { s in
            let old = s.key, shift = (k.root - old.root + 18) % 12 - 6
            s.key = k
            for p in s.patterns.indices {
                for q in s.patterns[p].parts.indices where s.track(s.patterns[p].parts[q].track)?.kind.isTonal ?? false {
                    for n in s.patterns[p].parts[q].notes.indices {
                        // Notes keep their place in the scale; the ones outside it move by the same distance as the root.
                        var v = s.patterns[p].parts[q].notes[n].pitch
                        if let degree = old.scale.steps.firstIndex(of: ((v - old.root) % 12 + 12) % 12) { v += k.scale.steps[degree] - old.scale.steps[degree] }
                        s.patterns[p].parts[q].notes[n].pitch = min(max(v + shift, 12), 115)
                    }
                }
            }
        }
    }
    func setTempo(_ t: Double) { edit { $0.tempo = min(max(t.rounded(), 60), 220) } }
    func setSwing(_ v: Double) { edit { $0.swing = v } }
    func setBars(_ bars: Int) { let i = current; selection = nil; edit { $0.patterns[i].resize(bars) } }

    // MARK: Tracks

    func addTrack(_ kind: Kind) {
        guard let slot = song.freeSlot else { say("A song holds \(Song.maxTracks) tracks"); return }
        let id = (song.tracks.map(\.id).max() ?? -1) + 1, same = song.tracks.filter { $0.kind == kind }.count
        var t = Kit.track(kind, id, slot: slot)
        if same > 0 { t.name += " \(same + 1)" }
        edit { $0.tracks.append(t) }
        selected = id
        audition()
    }
    func duplicateTrack(_ id: Int) {
        guard let slot = song.freeSlot, var t = song.track(id) else { say("A song holds \(Song.maxTracks) tracks"); return }
        let new = (song.tracks.map(\.id).max() ?? -1) + 1
        t.id = new; t.slot = slot; t.name += " copy"
        edit { s in
            s.tracks.insert(t, at: s.tracks.firstIndex { $0.id == id }! + 1)
            for p in s.patterns.indices { s.patterns[p][new] = s.patterns[p][id] }
            for i in s.sections.indices where s.sections[i].off.contains(id) { s.sections[i].off.append(new) }
        }
        selected = new
    }
    func removeTrack(_ id: Int) {
        guard let at = song.tracks.firstIndex(where: { $0.id == id }) else { return }
        edit { s in
            s.tracks.remove(at: at)
            for p in s.patterns.indices { s.patterns[p][id] = [] }
            for i in s.sections.indices { s.sections[i].off.removeAll { $0 == id } }
        }
        if selected == id { selected = song.tracks.isEmpty ? 0 : song.tracks[min(at, song.tracks.count - 1)].id }
    }
    func moveTrack(_ id: Int, by d: Int) {
        guard let i = song.tracks.firstIndex(where: { $0.id == id }), song.tracks.indices.contains(i + d) else { return }
        edit { $0.tracks.swapAt(i, i + d) }
    }
    func use(_ p: Preset, on id: Int) { editTrack(id) { p.apply(to: &$0) }; audition() }
    /// A new sound for one track; its notes stay.
    func randomSound(_ id: Int) {
        guard let t = song.track(id) else { return }
        let presets = Preset.all(t.kind), a = presets[Int(dice.unit() * Double(presets.count) * 0.999)], b = presets[Int(dice.unit() * Double(presets.count) * 0.999)]
        // Between two good sounds, and past them.
        let sound = (0..<6).map { i in min(max(a.sound[i] + (b.sound[i] - a.sound[i]) * dice.unit() * 1.3 + (dice.unit() - 0.5) * 0.5, 0), 1) }
        let insert = dice.unit() < 0.45 ? Insert(rawValue: 1 + Int(dice.unit() * 5.99))! : .none, amount = 0.25 + dice.unit() * 0.55
        let moves = (0..<(dice.unit() < 0.5 ? 1 : 0)).map { _ in Movement(knob: Int(dice.unit() * 5.99), shape: Movement.Shape(rawValue: Int(dice.unit() * 3.99))!, speed: Int(dice.unit() * 5.99), depth: dice.unit() < 0.5 ? 0.7 : 0.85) }
        editTrack(id) { $0.preset = "Random"; $0.sound = sound; $0.insert = insert; $0.amount = amount; $0.movements = moves }
        audition()
    }

    // MARK: Patterns

    func select(_ i: Int) {
        guard song.patterns.indices.contains(i) else { return }
        current = i; selection = nil
        if room != .arrange { playsSong = false }
        refresh()
    }
    func addPattern(copying: Bool) {
        guard song.patterns.count < Song.maxPatterns else { say("A song holds \(Song.maxPatterns) patterns"); return }
        let id = (song.patterns.map(\.id).max() ?? -1) + 1
        let name = (0..<26).map { String(Character(UnicodeScalar(UInt8(65 + $0)))) }.first { n in !song.patterns.contains { $0.name == n } } ?? "\(id)"
        var p = copying ? pattern : Pattern(id: id, name: name, bars: pattern.bars)
        p.id = id; p.name = name
        edit { $0.patterns.append(p) }
        select(song.patterns.count - 1)
    }
    func removePattern(_ i: Int) {
        guard song.patterns.count > 1 else { return }
        let id = song.patterns[i].id
        edit { s in s.patterns.remove(at: i); s.sections.removeAll { $0.pattern == id } }
        selectedSection = nil
        select(min(current > i ? current - 1 : current, song.patterns.count - 1))
        if song.sections.isEmpty, playsSong { playsSong = false; refresh() }
    }

    // MARK: Arranging

    func enter(_ r: Room) {
        room = r
        if r != .arrange, playsSong { playsSong = false; refresh() }
        if r == .arrange, !playsSong, !song.sections.isEmpty { playsSong = true; refresh(); seek(0) }
    }
    func addSection() {
        let id = (song.sections.map(\.id).max() ?? -1) + 1, p = pattern.id
        edit { $0.sections.append(Section(id: id, pattern: p, part: .verse, bars: 8)) }
        selectedSection = song.sections.count - 1
        if room == .arrange, !playsSong { playsSong = true; refresh() }
    }
    func editSection(_ i: Int, _ change: (inout Section) -> Void) { guard song.sections.indices.contains(i) else { return }; edit { change(&$0.sections[i]) } }
    func toggle(_ id: Int, in i: Int) { editSection(i) { if let k = $0.off.firstIndex(of: id) { $0.off.remove(at: k) } else { $0.off.append(id) } } }
    func duplicateSection(_ i: Int) {
        let id = (song.sections.map(\.id).max() ?? -1) + 1
        edit { var s = $0.sections[i]; s.id = id; $0.sections.insert(s, at: i + 1) }
        selectedSection = i + 1
    }
    func moveSection(_ i: Int, by d: Int) { guard song.sections.indices.contains(i + d) else { return }; edit { $0.sections.swapAt(i, i + d) }; selectedSection = i + d }
    func removeSection(_ i: Int) {
        selectedSection = nil
        edit { $0.sections.remove(at: i) }
        if song.sections.isEmpty { playsSong = false; refresh() }
    }

    // MARK: Playing

    func start() {
        guard live, engine == nil else { return }
        let output = PlatformDesktop.audioOutput, device = output.defaultDevice()
        let rate = device?.sampleRates.contains(48_000) ?? true ? 48_000.0 : device?.sampleRates.first ?? 48_000
        let e = Engine(sampleRate: rate)
        engine = e
        refresh()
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
        let score = playsSong && !drop ? Compiler.arrangement(song) : Compiler.loop(song, min(current, song.patterns.count - 1), drop: drop)
        loopStart = score.loopStart
        guard let engine else { score.free(); return }
        fit(engine)
        send(.controls(Controls(song)), engine)
        send(.score(score, cue: drop), engine)
    }
    /// Puts the right instrument in every slot.
    private func fit(_ e: Engine) {
        for slot in 0..<Song.maxTracks {
            let t = song.tracks.first { $0.slot == slot }, want = t.map { Fitted(id: $0.id, kind: $0.kind, sample: $0.sample, bars: $0.sampleBars) }, has = fitted[slot]
            guard want != has else { continue }
            fitted[slot] = want
            if want?.id != has?.id || want?.kind != has?.kind { send(.fit(slot, t.map { Instrument.make($0.kind, e.sr) }), e) }
            if let t, t.kind.usesSample { send(.sample(slot, load(t, e.sr)), e) }
        }
    }
    private func load(_ t: Track, _ sr: Double) -> Break {
        guard let path = t.sample else { return Drummer.copy(sr) }
        do { return Break(try Sample.load(path, sampleRate: sr), beats: Double(t.sampleBars * 4)) } catch {
            say("\(Path.fileName(path)): \(error)")
            return Drummer.copy(sr)
        }
    }
    private func send(_ o: Order, _ e: Engine) { if !e.orders.push(o) { Engine.release(o) } }

    func play() { playing = true; engine.map { send(.play(true), $0) } }
    func toggle() { playing.toggle(); engine.map { send(.play(playing), $0) }; if !playing { liftAll(); flush(all: true) } }
    func seek(_ tick: Double) { pulse.tick = tick; engine.map { send(.seek(tick), $0) } }
    /// Two bars of build, then the loop lands.
    func drop() {
        if playsSong { playsSong = false }
        if room == .arrange { room = .loop }
        refresh(drop: true)
        if !playing { play() }
    }
    func hold(_ w: HeldEffect, _ on: Bool) {
        guard held.contains(w) != on else { return }
        if on { held.insert(w) } else { held.remove(w) }
        engine.map { send(.hold(w.rawValue, on), $0) }
    }
    /// Lets the hand hear what it touches while nothing plays.
    func touch(_ t: Track, _ n: Note) {
        guard let engine, !playing else { return }
        sound(n, on: t.slot, for: Double(min(n.length, 96)), engine)
    }
    private func sound(_ n: Note, on slot: Int, for ticks: Double, _ e: Engine) {
        send(.touch(Event(start: 0, length: ticks, kind: Int32(slot), pitch: Double(n.pitch), velocity: n.velocity, style: Int32(n.style))), e)
    }
    /// One note of the selected track, so a new sound is heard when it is chosen.
    func audition() {
        guard let t = track else { return }
        touch(t, Note(start: 0, length: 96, pitch: t.kind.isHit ? 60 : t.kind.isTonal ? song.key.pitch(t.kind.isBass ? 0 : 7, from: t.kind.low) : 0, velocity: 0.9, style: t.kind.styles?.first ?? 0))
    }

    // MARK: The computer keyboard

    func toggleRecording() { recording.toggle(); if recording, !playing { play() } }
    func shift(_ by: Int) { octave = min(max(octave + by, -2), 2); say(octave == 0 ? "Keyboard back to its own octave" : "Keyboard \(octave > 0 ? "up" : "down") \(abs(octave)) octave\(abs(octave) == 1 ? "" : "s")") }

    /// The two rows of letters, low then high.
    static let low = Array("asdfghjkl;'"), high = Array("qwertyuiop")
    /// What a key plays on a track. Every key is in the scale, so none of them is wrong.
    func notes(for key: Character, on t: Track) -> [Note]? {
        let step: Int
        if let i = Self.low.firstIndex(of: key) { step = i } else if let i = Self.high.firstIndex(of: key) { step = i + (t.kind == .breaks ? 8 : 7) } else { return nil }
        let v = 0.85
        switch t.kind.input {
        case .hit: return [Note(start: 0, length: stepTicks, pitch: 60, velocity: Self.high.contains(key) ? 0.5 : v, style: t.kind == .hats && step % 7 % 2 == 1 ? 1 : 0)]
        case .slice: return [Note(start: 0, length: stepTicks * 2, pitch: min(step, 15), velocity: v)]
        case .tonal:
            let base = step + octave * 7, style = t.kind.styles?.first ?? 0
            return (t.kind == .chords ? [0, 2, 4] : [0]).map { Note(start: 0, length: stepTicks, pitch: min(max(song.key.pitch(base + $0, from: t.kind.low), 0), 127), velocity: v, style: style) }
        }
    }
    /// Returns false when the key plays nothing.
    @discardableResult
    func press(_ key: Character) -> Bool {
        guard let t = track, let notes = notes(for: key, on: t) else { return false }
        // Already down: its release went missing, as when the window lost the keyboard. Start it again.
        if let f = fingers.removeValue(forKey: key), let engine { for n in f.notes { send(.lift(f.slot, Double(n.pitch)), engine) } }
        fingers[key] = Finger(track: t.id, slot: t.slot, notes: notes, at: phase * Double(pattern.ticks), pattern: pattern.id, records: recording && playing && !playsSong)
        if let engine { for n in notes { sound(n, on: t.slot, for: 1e6, engine) } }
        return true
    }
    func lift(_ key: Character) {
        guard let f = fingers.removeValue(forKey: key) else { return }
        if let engine { for n in f.notes { send(.lift(f.slot, Double(n.pitch)), engine) } }
        guard f.records, let p = song.patterns.first(where: { $0.id == f.pattern }), let t = song.track(f.track) else { return }
        let ticks = p.ticks
        var now = phase * Double(ticks); if now < f.at { now += Double(ticks) }
        let start = Int((f.at / Double(grid)).rounded()) * grid % ticks
        let length = t.kind.isHit ? stepTicks : max(grid, Int(((now - f.at) / Double(grid)).rounded()) * grid)
        waiting.append((f.track, f.pattern, f.notes.map { var n = $0; n.start = start; n.length = min(length, ticks - start); return n }))
        flush()
    }
    func liftAll() { for k in Array(fingers.keys) { lift(k) }; for w in held { hold(w, false) } }
    /// Writes down the recorded notes the loop has passed.
    private func flush(all: Bool = false) {
        guard !waiting.isEmpty else { return }
        let ticks = Double(pattern.ticks), now = phase * ticks
        let due = waiting.filter { w in
            var since = now - Double(w.notes[0].start); if since < 0 { since += ticks }
            return all || since < ticks / 2
        }
        guard !due.isEmpty else { return }
        waiting = all ? [] : waiting.filter { w in !due.contains { $0.notes == w.notes && $0.track == w.track } }
        edit { s in
            for w in due {
                guard let i = s.patterns.firstIndex(where: { $0.id == w.pattern }) else { continue }
                s.patterns[i][w.track].removeAll { old in w.notes.contains { $0.start == old.start && $0.pitch == old.pitch } }
                s.patterns[i][w.track] += w.notes
            }
        }
    }

    /// Takes in what the engine has said since the last frame.
    func poll() {
        flush()
        guard let engine else { return }
        collect()
        while let p = engine.pulses.pop() { pulse = p }
        for i in 0..<Song.maxTracks { glow[i] = max(pulse.levels[i], glow[i] * 0.9) }
        while let s = engine.trace.pop() { wave[waveAt] = Double(s); waveAt = (waveAt + 1) & 127 }
    }
    private func collect() { while let o = engine?.spent.pop() { Engine.release(o) } }
    /// For screens drawn without sound.
    func pose(tick: Double) {
        playing = true; pulse.tick = tick
        for o in 0..<Song.maxTracks { glow[o] = 0.3 }
        for i in 0..<128 { wave[i] = 0.4 * sine(Double(i) / 128 * 5) * sine(Double(i) / 128 * 23) }
    }

    func say(_ s: String) { word = s }

    // MARK: Files

    /// A dropped file: a song opens, a sound becomes the selected break or grains, or a new break.
    func feed(_ paths: [String]) -> Bool {
        guard let path = paths.first else { return false }
        if path.hasSuffix(".pstudio") { open(path); return true }
        do {
            let sound = try Sample.load(path, sampleRate: 48_000), seconds = Double(sound.count / 2) / 48_000
            guard seconds < 60 else { say("\(Path.fileName(path)) is longer than a minute. Drop a loop of a few bars."); return true }
            // The number of bars that puts its own tempo nearest to the song's.
            let tempo = song.tempo, bars = [1, 2, 4, 8, 16].min { abs(Double($0) * 240 / seconds - tempo) < abs(Double($1) * 240 / seconds - tempo) }!
            if !(track?.kind.usesSample ?? false) {
                if let t = song.tracks.first(where: { $0.kind == .breaks }) { selected = t.id } else { addTrack(.breaks) }
            }
            guard track?.kind.usesSample ?? false else { return true }
            editTrack(selected) { $0.sample = path; $0.sampleBars = bars }
            say("\(track!.name) plays \(Path.fileName(path)), \(bars) bar\(bars == 1 ? "" : "s")")
        } catch { say("\(Path.fileName(path)): \(error)") }
        return true
    }
    func chooseSample() {
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Choose a loop", filters: [FileTypeFilter("Audio", extensions: ["wav", "aif", "aiff", "flac"])])) { [weak self] paths in _ = self?.feed(paths) }
    }

    private static let type = FileTypeFilter("Polymer Studio song", extensions: ["pstudio"])
    private var title: String { file.map { Path.fileName($0) }.map { $0.hasSuffix(".pstudio") ? String($0.dropLast(8)) : $0 } ?? "Untitled" }
    func save(as new: Bool = false) {
        if let file, !new { write(file); return }
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Save song", filters: [Self.type], suggestedName: "\(title).pstudio")) { [weak self] path in
            if let path { self?.write(path.hasSuffix(".pstudio") ? path : path + ".pstudio") }
        }
    }
    func write(_ path: String) {
        do {
            try Platform.files.writeAtomically(try JSONEncoder().encode(song), to: path)
            files[opened] = path; saved[opened] = song; changes += 1; say("Saved \(Path.fileName(path))")
        } catch { say("Not saved: \(error)") }
    }
    func openFile() {
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Open song", filters: [Self.type])) { [weak self] paths in if let p = paths.first { self?.open(p) } }
    }
    func open(_ path: String) {
        do {
            let s = try JSONDecoder().decode(Song.self, from: try Platform.files.read(path))
            guard s.isSound else { say("\(Path.fileName(path)) is damaged and was not opened"); return }
            replace(with: s, file: path); say("Opened \(Path.fileName(path))")
        } catch { say("Not opened: \(error)") }
    }
    /// Another song takes this one's place; undo brings the old one back.
    private func replace(with s: Song, file path: String?) {
        liftAll(); past.append((song, opened)); future = []
        lastOpened += 1; opened = lastOpened; song = s; saved[opened] = s; files[opened] = path; changes += 1; waiting = []; fingers = [:]
        current = 0; selection = nil; selectedSection = nil
        selected = (s.tracks.first { $0.kind.isTonal && $0.kind != .perc } ?? s.tracks.first)?.id ?? 0
        playsSong = room == .arrange && !s.sections.isEmpty
        refresh()
    }
    func new(_ kit: Kit) { replace(with: kit.song, file: nil); room = .loop; playsSong = false; refresh(); say("New song") }

    /// The arrangement, or four times around the loop when there is none, plus the time it takes to ring out.
    func exportWAV() {
        guard !exporting else { return }
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export WAV", filters: [FileTypeFilter("WAV audio", extensions: ["wav"])], suggestedName: "\(title).wav")) { [weak self] path in
            if let path { self?.export(path.hasSuffix(".wav") ? path : path + ".wav") }
        }
    }
    func export(_ path: String) {
        exporting = true; say("Exporting")
        let song = song, current = current
        worker.run({ () -> String in
            do {
                try Platform.files.write(WAVEncoder.encodePCM24(samples: try Bouncer.render(song, current: current, sampleRate: 48_000), sampleRate: 48_000, channels: 2), to: path)
                return "Exported \(Path.fileName(path))"
            } catch { return "Not exported: \(error)" }
        }) { [weak self] in self?.exporting = false; self?.say($0) }
    }
    func finishExport() { worker.finish() }
    func exportMIDI() {
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export MIDI", filters: [FileTypeFilter("MIDI file", extensions: ["mid"])], suggestedName: "\(title).mid")) { [weak self] path in
            guard let self, let path else { return }
            do { try Platform.files.write(MIDI.file(self.song, current: self.current), to: path.hasSuffix(".mid") ? path : path + ".mid"); self.say("Exported \(Path.fileName(path))") } catch { self.say("Not exported: \(error)") }
        }
    }
}

enum Sample {
    /// A WAV, AIFF or FLAC file as interleaved stereo at `sampleRate`.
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
    static func render(_ song: Song, current: Int, sampleRate: Double) throws -> [Double] {
        var s = song
        if s.sections.isEmpty { let p = song.patterns[current]; s.sections = [Section(id: 0, pattern: p.id, part: .verse, bars: p.bars * 4)] }
        let length = Double(s.sections.reduce(0) { $0 + $1.bars } * barTicks)
        var samples: [Int: Break] = [:]
        for t in song.tracks where t.kind.usesSample {
            if let path = t.sample { samples[t.id] = Break(try Sample.load(path, sampleRate: sampleRate), beats: Double(t.sampleBars * 4)) }
        }
        // The loop end moves past the music so the last notes ring out instead of starting over.
        let base = Compiler.arrangement(s), score = Score(Array(UnsafeBufferPointer(start: base.events, count: base.count)), loopStart: 0, loopEnd: length * 2 + 1e6)
        base.free()
        return Engine.bounce(song, score, samples: samples, sampleRate: sampleRate, frames: Int((length / Double(ppq) * 60 / song.tempo + 3) * sampleRate))
    }
}

enum MIDI {
    /// One MIDI track per track, with drums on their usual keys.
    static func file(_ song: Song, current: Int) -> [UInt8] {
        let score = song.sections.isEmpty ? Compiler.loop(song, current) : Compiler.arrangement(song)
        defer { score.free() }
        func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8((v >> ($0 * 8)) & 255) } }
        func vary(_ v: Int) -> [UInt8] { var out = [UInt8(v & 127)], x = v >> 7; while x > 0 { out.insert(UInt8(x & 127) | 128, at: 0); x >>= 7 }; return out }
        func chunk(_ body: [UInt8]) -> [UInt8] { Array("MTrk".utf8) + be(body.count + 4, 4) + body + [0, 0xFF, 0x2F, 0] }
        var tracks = [chunk([0, 0xFF, 0x51, 3] + be(Int(60_000_000 / song.tempo), 3))], channel = 0
        for t in song.tracks {
            var list: [(Int, [UInt8])] = []
            let drum = !t.kind.isTonal
            if !drum { channel = channel == 8 ? 10 : (channel + 1) % 16 }     // channel ten is for drums
            let ch = UInt8(drum ? 9 : channel)
            for i in 0..<score.count where score.events[i].kind == Int32(t.slot) {
                let e = score.events[i], v = UInt8(min(127, max(1, e.velocity * 127)))
                let p: Int = switch t.kind { case .kick: 36; case .snare: 38; case .clap: 39; case .hats: e.style == 1 ? 46 : 42; case .breaks: 60 + Int(e.pitch); default: Int(e.pitch) }
                let key = UInt8(min(max(p, 0), 127)), a = Int(e.start.rounded()), b = max(a + 1, Int((e.start + e.length).rounded()))
                list.append((a * 2 + 1, [0x90 | ch, key, v])); list.append((b * 2, [0x80 | ch, key, 0]))   // off before on at the same tick
            }
            list.sort { $0.0 < $1.0 }
            let name = Array(t.name.utf8.prefix(120))
            var body: [UInt8] = [0, 0xFF, 3, UInt8(name.count)] + name, at = 0
            for (time, bytes) in list { body += vary(time / 2 - at) + bytes; at = time / 2 }
            tracks.append(chunk(body))
        }
        return Array("MThd".utf8) + be(6, 4) + be(1, 2) + be(tracks.count, 2) + be(ppq, 2) + tracks.flatMap { $0 }
    }
}
