import Polymer

/// What the app checks about itself, without a window or a sound card.
@MainActor
enum Checks {
    static let kits: [Kit] = [.house, .dubstep, .jungle]

    static func bounce(_ s: Song, seconds: Double, held: [HeldEffect] = []) -> [Double] {
        Engine.bounce(s, Compiler.loop(s, 0), samples: [:], sampleRate: 48_000, frames: Int(seconds * 48_000), held: held)
    }
    static func loudness(_ x: [Double]) -> (lufs: Double, peak: Double, dc: Double, finite: Bool) {
        let m = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        m.process(x)
        return (m.integratedLUFS, x.reduce(0) { max($0, abs($1)) }, x.reduce(0, +) / Double(x.count), x.allSatisfy(\.isFinite))
    }
    static func tree(_ s: Studio, scale: Double = 1) -> ViewTree {
        var env = EnvironmentValues(); env.displayScale = scale
        let t = ViewTree(Shell(studio: s), environment: env)
        t.proposedSize = ProposedViewSize(Size(width: 1400, height: 880)); t.update()
        return t
    }
    /// One track playing a plain phrase of its own.
    static func solo(_ kind: Kind, _ preset: Preset) -> Song {
        var s = Song(); s.tempo = 140; s.swing = 0
        var t = Kit.track(kind, 0, slot: 3); preset.apply(to: &t)
        s.tracks = [t]
        let count = kind.styles?.names.count ?? 1
        s.patterns[0][0] = (0..<(kind.isTonal ? 4 : 8)).map { i in
            let step = kind.isTonal ? 192 : 96
            return Note(start: i * step, length: kind.isTonal ? 150 : 48, pitch: kind.isTonal ? s.key.pitch([0, 4, 7, 2][i % 4], from: kind.low) : kind == .breaks ? i : 60, velocity: 0.9, style: (i + (kind.styles?.first ?? 0)) % count)
        }
        return s
    }
    static func arrange(_ s: Studio) {
        let ids = s.song.tracks.map(\.id)
        for (part, bars, on) in [(Part.intro, 8, [2, 4, 5]), (.build, 4, [0, 2, 4]), (.drop, 16, ids), (.breakdown, 8, [4, 5, 7]), (.build, 4, [0, 2, 4, 5]), (.drop, 16, ids), (.outro, 8, [0, 1, 2])] as [(Part, Int, [Int])] {
            s.addSection()
            s.editSection(s.song.sections.count - 1) { $0.part = part; $0.bars = bars; $0.off = ids.filter { !on.contains($0) } }
        }
    }

    static var all: [AppSelfTest] {
        [
            AppSelfTest("instruments", description: "Every preset of every instrument sounds, stays finite and sits near the others; prints loudness") {
                var bad: [String] = []
                for kind in Kind.allCases {
                    var line = kind.name, seen: [[Double]] = []
                    for p in Preset.all(kind) {
                        let x = bounce(solo(kind, p), seconds: 3.4), l = loudness(x)
                        line += "  \(p.name) \(Format.decimal(l.lufs, places: 1))"
                        if p.sound.count != 6 { bad.append("\(kind.name) \(p.name) has \(p.sound.count) knobs") }
                        if !l.finite { bad.append("\(kind.name) \(p.name) is not finite") }
                        if l.lufs < -24 || l.lufs > -8.5 { bad.append("\(kind.name) \(p.name) is \(Format.decimal(l.lufs, places: 1)) LUFS") }
                        if abs(l.dc) > 0.01 { bad.append("\(kind.name) \(p.name) has an offset of \(Format.decimal(l.dc, places: 4))") }
                        if seen.contains(x) { bad.append("\(kind.name) \(p.name) sounds like another preset") }
                        seen.append(x)
                    }
                    print(line)
                }
                return bad
            },
            AppSelfTest("knobs", description: "Every knob, movement, insert and note style is heard, at both ends of its range") {
                var bad: [String] = []
                for kind in Kind.allCases {
                    var base = solo(kind, Preset.all(kind)[0])
                    base.tracks[0].sound = Array(repeating: 0.5, count: 6); base.tracks[0].movements = []; base.tracks[0].insert = .none
                    if kind.isTonal, !kind.isPoly { for n in base.patterns[0].parts[0].notes.indices { base.patterns[0].parts[0].notes[n].length = 192 } }   // touching, so they can glide
                    let plain = bounce(base, seconds: 1.8)
                    @MainActor func differs(_ what: String, _ change: (inout Song) -> Void) {
                        var s = base; change(&s)
                        let x = bounce(s, seconds: 1.8), l = loudness(x)
                        if x == plain { bad.append("\(kind.name): \(what) does nothing") }
                        if !l.finite || l.peak > 0.95 { bad.append("\(kind.name): \(what) peaks at \(l.peak)") }
                    }
                    for k in 0..<6 { for v in [0.0, 1] { differs("\(kind.knobs[k]) at \(v)") { $0.tracks[0].sound[k] = v } } }
                    for m in Movement.Shape.allCases { differs("\(m.title) movement") { $0.tracks[0].movements = [Movement(knob: 0, shape: m, speed: 5, depth: 1)] } }
                    for i in Insert.allCases where i != .none { for v in [0.4, 1] { differs("\(i.title) at \(v)") { $0.tracks[0].insert = i; $0.tracks[0].amount = v } } }
                    if let styles = kind.styles {
                        let all = styles.names.indices.map { i -> [Double] in var s = base; for n in s.patterns[0].parts[0].notes.indices { s.patterns[0].parts[0].notes[n].style = i }; return bounce(s, seconds: 1.8) }
                        for i in all.indices { for j in 0..<i where all[i] == all[j] { bad.append("\(kind.name): \(styles.names[i]) sounds like \(styles.names[j])") } }
                    }
                }
                return bad
            },
            AppSelfTest("pitch", description: "Tuned instruments play the note that is written") {
                var bad: [String] = []
                for kind in [Kind.sub, .reese, .acid, .chords, .lead, .hoover, .string, .voice, .grains, .chaos] {
                    for p in [kind.low + 7, kind.low + 19] {
                        var s = solo(kind, Preset.all(kind)[0])
                        s.tracks[0].movements = []; s.tracks[0].reverb = 0; s.tracks[0].echo = 0; s.tracks[0].insert = .none
                        if kind == .grains { s.tracks[0].sound = [0.05, 0, 0, 0, 0, 0.6] }
                        if kind == .chaos { s.tracks[0].sound = [0, 0.15, 0, 1, 0, 0] }
                        if kind == .hoover { s.tracks[0].sound[1] = 0; s.tracks[0].sound[5] = 0 }
                        s.patterns[0][0] = [Note(start: 0, length: 700, pitch: p, velocity: 0.9)]
                        let x = bounce(s, seconds: 1.6), mono = stride(from: 24_000, to: 24_000 + 16384 * 2, by: 2).map { x[$0] + x[$0 + 1] }
                        // The lag at which the sound best repeats, within a semitone and a half of the written note.
                        let want = 48_000 / pitchHz(Double(p))
                        func match(_ lag: Double) -> Double {
                            var a = 0.0, b = 0.0, c = 0.0
                            let j = Int(lag), f = lag - Double(j)
                            for i in 0..<8000 { let u = mono[i], v = lerp(mono[i + j], mono[i + j + 1], f); a += u * v; b += u * u; c += v * v }
                            return a / max((b * c).squareRoot(), 1e-12)
                        }
                        let lags: [Double] = (0...300).map { (i: Int) -> Double in want * (0.917 + Double(i) * 0.000556) }
                        var best = want, top = -2.0
                        for lag in lags { let m = match(lag); if m > top { top = m; best = lag } }
                        let cents: Double = 1200 * Math.log(want / best) / Math.log(2)
                        if abs(cents) > 22 { bad.append("\(kind.name) plays \(Key.name(p)) \(Format.decimal(cents, places: 0)) cents off, match \(Format.decimal(match(best), places: 2))") }
                    }
                }
                return bad
            },
            AppSelfTest("mix", description: "The kits are loud, clean and balanced; prints each track") {
                var bad: [String] = []
                for kit in kits {
                    let s = kit.song, l = loudness(bounce(s, seconds: 12))
                    var line = "\(kit.title) \(Format.decimal(l.lufs, places: 1)) LUFS, peak \(Format.decimal(l.peak, places: 2)):"
                    if !l.finite || l.peak > 0.95 || abs(l.dc) > 0.01 || l.lufs < -15 || l.lufs > -6 { bad.append("\(kit.title): \(l)") }
                    for t in s.tracks.indices {
                        var one = s; one.tracks[t].solo = true
                        let v = loudness(bounce(one, seconds: 6)).lufs
                        line += "  \(s.tracks[t].name) \(Format.decimal(v, places: 1))"
                        if v < -34 { bad.append("\(kit.title): \(s.tracks[t].name) is lost at \(v)") }
                    }
                    print(line)
                }
                return bad
            },
            AppSelfTest("held", description: "Every held effect changes the sound and stays finite") {
                let s = Kit.jungle.song, plain = bounce(s, seconds: 2)
                return HeldEffect.allCases.flatMap { w -> [String] in
                    let x = bounce(s, seconds: 2, held: [w]), l = loudness(x)
                    return (x == plain ? ["\(w.title) does nothing"] : []) + (l.finite && l.peak <= 0.95 ? [] : ["\(w.title) peaks at \(l.peak)"])
                }
            },
            AppSelfTest("files", description: "Songs save, open, export to WAV and MIDI, and damaged ones are refused") {
                var bad: [String] = []
                for kit in Kit.allCases {
                    let s = Studio(kit); if kit != .empty { arrange(s) }
                    do {
                        let back = try JSONDecoder().decode(Song.self, from: try JSONEncoder().encode(s.song))
                        if back != s.song { bad.append("\(kit.title): saving changes the song") }
                        if !back.isSound { bad.append("\(kit.title): its own song counts as damaged") }
                    } catch { bad.append("\(kit.title): \(error)") }
                    let m = MIDI.file(s.song, current: 0)
                    if Array(m.prefix(4)) != Array("MThd".utf8) || Int(m[11]) != s.song.tracks.count + 1 { bad.append("\(kit.title): wrong MIDI header") }
                }
                // Undo past Open must not leave the first song pointed at the second one's file.
                do {
                    let dir = Path.join(Platform.paths.appData, "PolymerStudio", "test"), a = Path.join(dir, "a.pstudio"), b = Path.join(dir, "b.pstudio")
                    try Platform.files.createDirectory(dir)
                    let u = Studio(.house); u.write(a); let first = u.song
                    u.new(.dubstep); u.write(b); let second = u.song
                    u.undo(); if u.song != first || u.file != a || u.isDirty { bad.append("undo leads back to the first song but its file is \(u.file ?? "none")") }
                    u.save(); u.redo(); if u.song != second || u.file != b { bad.append("redo leads to the wrong file") }
                    u.open(a); if u.song != first { bad.append("saving after undo changed the first file") }
                    u.open(b); if u.song != second { bad.append("saving after undo overwrote the second file") }
                    u.setTempo(99); let last = u.song; u.remember(at: Path.join(dir, "session.json"))
                    let v = Studio(.empty); v.recall(from: Path.join(dir, "session.json"))
                    if v.song != last || v.file != b || !v.isDirty || v.canUndo { bad.append("the next launch does not pick up where this one ended") }
                } catch { bad.append("files: \(error)") }
                var s = Kit.house.song; s.tracks[1].slot = 0; if s.isSound { bad.append("two tracks in one slot pass") }
                s = Kit.house.song; s.patterns[0].parts[0].notes[0].length = 9999; if s.isSound { bad.append("a note past the end passes") }
                return bad
            },
            AppSelfTest("studio", description: "Tracks, patterns, sections, keys, recording and undo behave") {
                let s = Studio(.jungle); var bad: [String] = []
                func expect(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
                let first = s.song
                for k in Kind.allCases { s.addTrack(k) }
                expect(s.song.tracks.count == Song.maxTracks && s.song.isSound, "sixteen tracks do not fit, or more do")
                while s.canUndo { s.undo() }; expect(s.song == first, "undo does not lead back")
                s.selected = 3; let gone = s.selected; s.removeTrack(gone)
                expect(s.song.track(gone) == nil && s.pattern[gone].isEmpty && s.track != nil, "removing a track leaves something")
                s.duplicateTrack(0); expect(s.pattern[s.selected] == s.pattern[0] && s.song.isSound, "a copied track lost its notes")
                s.randomSound(0); expect(s.song.track(0)!.sound != first.track(0)!.sound && s.pattern[0] == first.patterns[0][0], "a random sound changed the notes, or nothing")
                s.setBars(4); expect(s.pattern[0].count == first.patterns[0][0].count * 2 && s.song.isSound, "four bars are not twice two")
                s.setBars(1); expect(s.song.isSound, "one bar has notes past its end")
                s.addPattern(copying: false); expect(s.current == 1 && s.pattern.parts.isEmpty && s.pattern.name == "B", "a new pattern is not an empty B")
                arrange(s); s.enter(.arrange); expect(s.playsSong && s.songBars == 64, "the arrangement does not play")
                s.removePattern(1); expect(s.song.sections.isEmpty && !s.playsSong && s.song.isSound, "sections outlive their pattern")

                let r = Studio(.empty); r.addTrack(.lead); r.setKey(Key(root: 0, scale: .minor))
                r.play(); r.toggleRecording(); r.seek(100); r.press("a"); r.press("a"); r.seek(148); r.lift("a"); r.poll()
                expect(r.pattern[r.selected] == [Note(start: 96, length: 48, pitch: 60, velocity: 0.85)], "recording kept \(r.pattern[r.selected])")
                r.seek(757); r.press("d"); r.seek(20); r.lift("d"); r.poll()
                expect(r.pattern[r.selected].contains { $0.start == 0 && $0.pitch == 63 }, "a note just before the end does not go to the start: \(r.pattern[r.selected])")
                for k in Kind.allCases {
                    let t = Kit.track(k, 0, slot: 0)
                    for c in Studio.low + Studio.high { expect(r.notes(for: c, on: t)?.allSatisfy { !k.isTonal || r.song.key.contains($0.pitch) } ?? false, "\(k.name): \(c) leaves the key") }
                }
                r.setKey(Key(root: 2, scale: .major)); expect(r.pattern[r.selected].allSatisfy { r.song.key.contains($0.pitch) }, "a new key leaves notes behind")
                return bad
            },
            AppSelfTest("keys", description: "The letter keys play from the first moment, 1 to 6 hold effects, and nothing stays stuck") {
                let s = Studio(.empty); var bad: [String] = []
                func expect(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
                s.addTrack(.lead)
                let tree = tree(s)
                @MainActor func key(_ c: String, _ phase: KeyPress.Phases) -> Bool { guard var p = KeyPress(c) else { return false }; p.phase = phase; return tree.key(p) }
                s.play(); s.toggleRecording(); s.seek(96)
                expect(key("a", .down), "a letter does nothing in a new window"); expect(key("a", .repeat), "a held letter falls through to the commands")
                s.seek(148); _ = key("a", .up); s.poll()
                expect(s.pattern[s.selected].map(\.start) == [96], "playing a letter recorded \(s.pattern[s.selected])")
                _ = key("3", .down); expect(s.held.count == 1, "3 holds nothing"); _ = key("3", .up); expect(s.held.isEmpty, "3 stays held")
                let o = s.octave; _ = key("x", .down); _ = key("x", .up); expect(s.octave == o + 1, "x does not go up an octave")
                expect(!key("space", .down), "space is taken from Play")
                _ = key("4", .down); _ = key("escape", .down); expect(s.held.isEmpty, "escape lets go of nothing")
                // After a click on a button and in the circle the letters still play.
                for id in ["random", "dial", "room.edit"] { _ = tree.click(id: id); tree.update(); expect(key("d", .down), "letters stop after a click on \(id)"); _ = key("d", .up); expect(!key("space", .down), "space is taken after a click on \(id)") }
                return bad
            },
            AppSelfTest("hands", description: "Pulling, holding and clicking on the circle, the roll, the panel and the arrangement") {
                let s = Studio(.empty); var bad: [String] = []
                func expect(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
                for k in [Kind.kick, .hats, .breaks, .sub, .chords, .grains, .bounce, .chaos] { s.addTrack(k) }
                let tree = tree(s)
                guard let mid = tree.point(ofID: "dial") else { return ["no circle on screen"] }
                let R = Dial.radius(Size(width: (mid.x - 213) * 2, height: (mid.y - 51) * 2))
                @MainActor func spot(_ i: Int, _ step: Double, _ reach: Double) -> Point { Ring(s.song.tracks, s.pattern).point(i, turn: step / Double(s.pattern.bars * 16), reach: reach, center: mid, radius: R) }
                @MainActor func drag(_ p: [Point]) { tree.pointerMoved(to: p[0]); tree.pointerDown(at: p[0]); for q in p.dropFirst() { tree.pointerMoved(to: q) }; tree.pointerUp(at: p.last!); tree.update() }
                for (i, t) in s.song.tracks.enumerated() {
                    drag([spot(i, 5.5, 0.6)])
                    expect(s.pattern[t.id].first?.start == 5 * stepTicks && s.selected == t.id, "\(t.name): a press added \(s.pattern[t.id].map(\.start))")
                    let a = s.pattern[t.id].first
                    drag([spot(i, 5.5, 0.6), spot(i, 5.5, 0.3), spot(i, 5.5, 0.12)])
                    let b = s.pattern[t.id].first
                    expect(b != nil && (t.kind.isHit ? b!.velocity < a!.velocity : b!.pitch < a!.pitch), "\(t.name): pulling inward did nothing")
                    if t.kind.isTonal { drag([spot(i, 5.5, 0.3), spot(i, 8, 0.3), spot(i, 9.5, 0.3)]); expect(s.pattern[t.id].first?.length == 5 * stepTicks, "\(t.name): dragging around held it \(s.pattern[t.id].first?.length ?? 0) ticks") }
                    drag([spot(i, 5.5, 0.3)])
                    expect(s.pattern[t.id].isEmpty, "\(t.name): a click did not remove it")
                }
                let before = s.track!.sound
                if let p = tree.point(ofID: "pull." + s.track!.kind.knobs[0].lowercased()) { drag([p, Point(x: p.x + 40, y: p.y)]); expect(s.track!.sound != before, "a knob does not turn") } else { bad.append("no knob on screen") }
                _ = tree.click(id: "random"); tree.update(); expect(s.track!.preset == "Random", "no random sound")
                _ = tree.click(id: "room.edit"); tree.update()
                if let p = tree.point(ofID: "roll") {
                    drag([p]); expect(s.pattern[s.selected].count == 1 && s.selection == 0, "a click in the roll added \(s.pattern[s.selected].count) notes")
                    let n = s.pattern[s.selected].first
                    drag([Point(x: p.x + 4, y: p.y), Point(x: p.x + 64, y: p.y - 60)])
                    if let n, let m = s.pattern[s.selected].first { expect(m.start > n.start && m.pitch > n.pitch, "dragging a note went from \(n) to \(m)") } else { bad.append("the drag lost the note") }
                } else { bad.append("no roll") }
                _ = tree.click(id: "room.arrange"); tree.update()
                _ = tree.click(id: "section.add"); tree.update()
                expect(s.song.sections.count == 1, "no section was added")
                _ = tree.click(id: "cell.0.0"); tree.update(); expect(s.song.sections.first?.off == [0], "a cell does not switch off")
                _ = tree.click(id: "cell.0.0"); tree.update(); expect(s.song.sections.first?.off == [], "a cell does not switch on")
                return bad
            },
            AppSelfTest("deadline", description: "The slowest block of a full song, against the time a sound device allows") {
                var bad: [String] = []
                var full = Kit.jungle.song
                for k in [Kind.chords, .hoover, .voice, .metal, .growl, .acid, .chaos, .lead] {
                    let id = full.tracks.count; full.tracks.append(Kit.track(k, id, slot: id))
                    full.patterns[0][id] = (0..<8).flatMap { i in (k.isPoly ? [0, 2, 4] : [0]).map { Note(start: i * 96, length: 90, pitch: full.key.pitch($0 + i % 3, from: k.low), velocity: 0.8) } }
                }
                for (name, s) in kits.map({ ($0.title, $0.song) }) + [("16 tracks", full)] {
                    let e = Engine(sampleRate: 48_000), n = 256
                    for t in s.tracks { e.orders.push(.fit(t.slot, Instrument.make(t.kind, 48_000))); if t.kind.usesSample { e.orders.push(.sample(t.slot, Drummer.copy(48_000))) } }
                    for o in [.controls(Controls(s)), .score(Compiler.loop(s, 0), cue: false), .play(true)] as [Order] { e.orders.push(o) }
                    var block = [Double](repeating: 0, count: n * 2), times: [Double] = []
                    for _ in 0..<(48_000 * 12 / n) {
                        let t0 = ContinuousClock.now
                        block.withUnsafeMutableBufferPointer { e.render($0, n, 2) }
                        let d = (ContinuousClock.now - t0).components
                        times.append((Double(d.seconds) + Double(d.attoseconds) / 1e18) / (Double(n) / 48_000))
                        while e.pulses.pop() != nil {}
                        while e.trace.pop() != nil {}
                    }
                    times.sort()
                    let usual = times[times.count / 2], late = times[times.count * 999 / 1000]
                    print("\(name): usually \(Format.decimal(usual * 100, places: 1))% of the time allowed, 1 block in 1000 over \(Format.decimal(late * 100, places: 1))%")
                    if late > 0.5 { bad.append("\(name) blocks use \(late * 100)% of their time") }
                }
                return bad
            },
            AppSelfTest("frames", description: "What a frame costs while playing; prints milliseconds") {
                var bad: [String] = []
                for kit in kits {
                    for room in Room.allCases {
                        let s = Studio(kit); if room == .arrange { arrange(s) }
                        s.enter(room); s.pose(tick: 0)
                        let tree = tree(s, scale: 2)
                        _ = tree.render(background: Ink.ground)
                        let n = 40, t0 = Platform.clock.uptime
                        for i in 0..<n { s.pose(tick: Double(i) * 9); _ = tree.tick(1.0 / 60); tree.update(); _ = tree.render(background: Ink.ground) }
                        let d = Platform.clock.uptime - t0, ms = (Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15) / Double(n)
                        print("\(kit.title) \(room.rawValue): \(Format.decimal(ms, places: 1)) ms")
                        if ms > 33 { bad.append("\(kit.title) \(room.rawValue) takes \(Format.decimal(ms, places: 1)) ms a frame") }
                    }
                }
                return bad
            },
            AppSelfTest("demo-instruments", description: "Writes every instrument, one after another, into the data directory") {
                do {
                    let folder = Path.join(Path.join(Platform.paths.appData, "PolymerStudio"), "demo"); try Platform.files.createDirectory(folder)
                    var all: [Double] = []
                    for k in Kind.allCases { all += bounce(solo(k, Preset.all(k)[0]), seconds: 2.8) }
                    try Platform.files.write(WAVEncoder.encodePCM24(samples: all, sampleRate: 48_000, channels: 2), to: Path.join(folder, "instruments.wav"))
                    return []
                } catch { return ["\(error)"] }
            },
        ] + kits.map { kit in
            AppSelfTest("demo-\(kit.rawValue)", description: "Writes eight bars of the \(kit.title) kit into the data directory") {
                do {
                    let folder = Path.join(Platform.paths.appData, "PolymerStudio", "demo"); try Platform.files.createDirectory(folder)
                    try Platform.files.write(WAVEncoder.encodePCM24(samples: try Bouncer.render(kit.song, current: 0, sampleRate: 48_000), sampleRate: 48_000, channels: 2), to: Path.join(folder, kit.rawValue + ".wav"))
                    return []
                } catch { return ["\(error)"] }
            }
        }
    }
}
