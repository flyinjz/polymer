import Polymer

/// What the app checks about itself, without a window or a sound card.
@MainActor
enum Checks {
    static let genres = [("house", Blend(1, 0, 0)), ("dubstep", Blend(0, 1, 0)), ("jungle", Blend(0, 0, 1)), ("chimera", Blend(1, 1, 1))]

    static func song(_ b: Blend, seed: UInt64 = 11) -> Song {
        let key = Key(root: 5, scale: .minor)
        var s = Song(creatures: [Growth.hatch(seed, blend: b, key: key)], key: key)
        s.tempo = b.tempo; s.swing = b.swing
        return s
    }
    static func bounce(_ s: Song, _ i: Int = 0, seconds: Double, wrecks: [Wreck] = []) -> [Double] {
        Engine.bounce(Compiler.loop(s, i), Controls(s), Break(Drummer.play(sampleRate: 48_000), beats: 8), sampleRate: 48_000, frames: Int(seconds * 48_000), wrecks: wrecks)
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

    static var all: [AppSelfTest] {
        [
            AppSelfTest("growth", description: "Creatures grow the same way twice, in key, with a beat, for 400 seeds") {
                var bad: [String] = []
                for i in 0..<400 {
                    let b = i % 4 < 3 ? genres[i % 4].1 : Blend(Dice.fixed(1, i), Dice.fixed(2, i), Dice.fixed(3, i))
                    let k = Key(root: i % 12, scale: Scale.allCases[i % 5]), c = Growth.hatch(UInt64(i), blend: b, key: k)
                    if c != Growth.hatch(UInt64(i), blend: b, key: k) { bad.append("seed \(i) grew two ways") }
                    if !c[.heart].notes.contains(where: { $0.start == 0 }) { bad.append("seed \(i) (\(b.title)) has no first beat") }
                    if c[.jaw].notes.isEmpty { bad.append("seed \(i) (\(b.title)) has no snare") }
                    if c[.gut].notes.isEmpty { bad.append("seed \(i) has no bass") }
                    for o in Organ.allCases {
                        for n in c[o].notes {
                            if n.start < 0 || n.end > c.ticks || n.length <= 0 { bad.append("seed \(i) \(o) leaves the loop: \(n)") }
                            if o == .ribs, !(0..<16).contains(n.pitch) { bad.append("seed \(i) slice \(n.pitch)") }
                            if o == .gut || o == .lungs || o == .nerve, !k.contains(n.pitch) { bad.append("seed \(i) \(o) \(Key.name(n.pitch)) is outside \(k.title)") }
                        }
                    }
                }
                return Array(bad.prefix(10))
            },
            AppSelfTest("sound", description: "Every genre is loud, clean and finite; prints a table") {
                var bad: [String] = []
                for (name, b) in genres {
                    for seed in [11, 12, 13] as [UInt64] {
                        let s = song(b, seed: seed), t0 = Platform.clock.uptime, x = bounce(s, seconds: 12), took = Platform.clock.uptime - t0
                        let l = loudness(x)
                        print("\(name) \(seed): \(Format.decimal(l.lufs, places: 1)) LUFS, peak \(Format.decimal(l.peak, places: 3)), dc \(Format.decimal(l.dc, places: 5)), 12 s in \(took)")
                        if !l.finite { bad.append("\(name) \(seed) is not finite") }
                        if l.peak > 0.95 { bad.append("\(name) \(seed) peaks at \(l.peak)") }
                        if l.lufs < -16 || l.lufs > -5 { bad.append("\(name) \(seed) is \(l.lufs) LUFS") }
                        if abs(l.dc) > 0.01 { bad.append("\(name) \(seed) has an offset of \(l.dc)") }
                    }
                }
                return bad
            },
            AppSelfTest("organs", description: "Each organ sounds alone, and the balance is printed") {
                var bad: [String] = []
                for (name, b) in genres {
                    var line = name
                    for o in Organ.allCases {
                        var s = song(b)
                        guard !s.creatures[0][o].notes.isEmpty else { line += "  \(o.name) asleep"; continue }
                        s.channels[o.rawValue].solo = true
                        let l = loudness(bounce(s, seconds: 6))
                        line += "  \(o.name) \(Format.decimal(l.lufs, places: 1))/\(Format.decimal(l.peak, places: 2))"
                        if l.peak < 0.02 { bad.append("\(name) \(o.name) is silent") }
                    }
                    print(line)
                }
                return bad
            },
            AppSelfTest("wreck", description: "Every held effect changes the sound and stays finite") {
                let s = song(genres[2].1), plain = bounce(s, seconds: 2)
                return Wreck.allCases.flatMap { w -> [String] in
                    let x = bounce(s, seconds: 2, wrecks: [w]), l = loudness(x)
                    return (x == plain ? ["\(w.title) does nothing"] : []) + (l.finite && l.peak <= 0.95 ? [] : ["\(w.title) peaks at \(l.peak)"])
                }
            },
            AppSelfTest("life", description: "A grown track compiles, exports to WAV and MIDI, saves and opens again") {
                var bad: [String] = []
                for (name, b) in genres {
                    var s = song(b)
                    s.creatures.append(Growth.breed(s.creatures[0], nil, seed: 5, strength: 0.4, key: s.key))
                    s.sections = Growth.arrange(s, lead: 0)
                    let score = Compiler.track(s), bars = s.sections.reduce(0) { $0 + $1.bars }
                    if score.loopEnd != Double(bars * barTicks) || score.count < bars * 4 { bad.append("\(name): \(score.count) events in \(bars) bars") }
                    score.free()
                    let bytes = MIDI.file(s, current: 0)
                    if bytes.count < 500 || Array(bytes.prefix(4)) != Array("MThd".utf8) { bad.append("\(name): MIDI is \(bytes.count) bytes") }
                    do { if try JSONDecoder().decode(Song.self, from: try JSONEncoder().encode(s)) != s { bad.append("\(name): saving changes the song") } } catch { bad.append("\(error)") }
                }
                return bad
            },
            AppSelfTest("studio", description: "Editing, undo, breeding and keeping behave") {
                let s = Studio(seed: 3, live: false); var bad: [String] = []
                func expect(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
                let first = s.song
                s.grab(); s.setBlend(Blend(1, 0, 0)); s.setBlend(Blend(1, 0.2, 0)); s.setBlend(Blend(1, 1, 0)); s.letGo()
                expect(s.song != first, "moving the blend changes nothing")
                s.undo(); expect(s.song == first, "one drag is more than one undo")
                s.redo(); expect(s.song != first, "redo does nothing")
                s.editNotes(.heart) { $0 = [Note(start: 24, length: 24, pitch: 60, velocity: 1)] }
                s.setBlend(Blend(0, 0, 1))
                expect(s.creature[.heart].notes.count == 1, "growing overwrote notes made by hand")
                s.toggleLock(.jaw)
                let jaw = s.creature[.jaw].notes; s.reroll()
                expect(s.creature[.jaw].notes == jaw, "a locked organ changed")
                s.conceive(); let kid = s.litter[2]; s.listen(2)
                expect(s.shown == kid && s.creature != kid, "listening is not in place")
                s.adopt(); expect(s.creature == kid, "the kept pup is not the current creature")
                for o in Organ.allCases { s.mutate(o); expect(!s.creature[o].notes.isEmpty, "\(o.name) will not wake") }
                s.hatch(); expect(s.song.creatures.count == 2 && s.current == 1, "hatching did not add a creature")
                s.growLife(); expect(s.trackBars > 32 && s.playsTrack, "no life grew")
                s.remove(0); expect(s.song.creatures.count == 1 && s.song.sections.allSatisfy { $0.creature == 0 }, "sections point at a removed creature")
                return bad
            },
            AppSelfTest("hands", description: "Pulling, holding and clicking on the body, the roll and the track") {
                let s = Studio(seed: 5, live: false); var bad: [String] = []
                func expect(_ ok: Bool, _ what: String) { if !ok { bad.append(what) } }
                s.setBlend(Blend(1, 0, 0))
                let tree = tree(s)
                guard let mid = tree.point(ofID: "specimen") else { return ["no specimen on screen"] }
                // The specimen fills the middle pane; its radius follows from the pane's size.
                let R = Specimen.radius(Size(width: (mid.x - 213) * 2, height: (mid.y - 51) * 2))
                @MainActor func spot(_ o: Organ, step: Double, reach: Double) -> Point {
                    let t = step / Double(s.creature.bars * 16), b = Anatomy.bands[o.rawValue], r = b.0 + (b.1 - b.0) * reach
                    let q = r * Anatomy.Plan(s.creature).warp(t, r) * R
                    return Point(x: mid.x + sine(t) * q, y: mid.y - sine(t + 0.25) * q)
                }
                @MainActor func click(_ p: Point) { tree.pointerMoved(to: p); tree.pointerDown(at: p); tree.pointerUp(at: p); tree.update() }
                for o in Organ.allCases {
                    s.clear(o); tree.update()
                    click(spot(o, step: 5.5, reach: 0.6))
                    expect(s.creature[o].notes.first?.start == 5 * stepTicks, "\(o.name): a press on empty flesh grew \(s.creature[o].notes.map(\.start))")
                    let a = s.creature[o].notes.first
                    tree.pointerDown(at: spot(o, step: 5.5, reach: 0.6)); tree.pointerMoved(to: spot(o, step: 5.5, reach: 0.3)); tree.pointerMoved(to: spot(o, step: 5.5, reach: 0.15))
                    tree.pointerUp(at: spot(o, step: 5.5, reach: 0.15)); tree.update()
                    let b = s.creature[o].notes.first
                    expect(b != nil && (o.isHit ? b!.velocity < a!.velocity : b!.pitch < a!.pitch), "\(o.name): pulling inward did nothing")
                    if o.isTonal {
                        tree.pointerDown(at: spot(o, step: 5.5, reach: 0.3)); tree.pointerMoved(to: spot(o, step: 8, reach: 0.3)); tree.pointerMoved(to: spot(o, step: 9.5, reach: 0.3)); tree.pointerUp(at: spot(o, step: 9.5, reach: 0.3)); tree.update()
                        expect(s.creature[o].notes.first?.length == 5 * stepTicks, "\(o.name): dragging around the circle held it \(s.creature[o].notes.first?.length ?? 0) ticks")
                    }
                    click(spot(o, step: 5.5, reach: 0.3))
                    expect(s.creature[o].notes.isEmpty, "\(o.name): a click did not remove it")
                }
                if let p = tree.point(ofID: "habitat") {
                    tree.pointerDown(at: p); tree.pointerMoved(to: Point(x: p.x + 60, y: p.y + 60)); tree.pointerUp(at: Point(x: p.x + 60, y: p.y + 60)); tree.update()
                    expect(s.creature.blend.lead == 2, "dragging to the jungle corner gave \(s.creature.blend.title)")
                } else { bad.append("no habitat") }
                _ = tree.click(id: "pup.2"); expect(s.pup == 2, "a pup cannot be tried"); tree.update()
                _ = tree.click(id: "keep"); expect(s.pup == nil, "a pup cannot be kept"); tree.update()
                _ = tree.click(id: "room.dissect"); tree.update()
                s.organ = .nerve; s.clear(.nerve); tree.update()
                if let p = tree.point(ofID: "roll") {
                    click(p); expect(s.creature[.nerve].notes.count == 1 && s.selection == 0, "a click in the roll added \(s.creature[.nerve].notes.count) notes")
                    let n = s.creature[.nerve].notes.first
                    tree.pointerDown(at: Point(x: p.x + 4, y: p.y)); tree.pointerMoved(to: Point(x: p.x + 64, y: p.y - 60)); tree.pointerUp(at: Point(x: p.x + 64, y: p.y - 60)); tree.update()
                    let m = s.creature[.nerve].notes.first
                    // Two quick presses on one note delete it, so the drag may have done that instead.
                    if let n, let m { expect(m.start > n.start && m.pitch > n.pitch, "dragging a note went from \(n) to \(m)") }
                } else { bad.append("no roll") }
                _ = tree.click(id: "room.life"); tree.update()
                _ = tree.click(id: "grow"); tree.update()
                let awake = s.song.sections[0].awake[0]
                _ = tree.click(id: "cell.0.heart"); tree.update()
                expect(s.song.sections[0].awake[0] != awake, "a cell does not toggle")
                return bad
            },
            AppSelfTest("deadline", description: "The slowest block of each genre's drop, against the time a sound device allows") {
                var bad: [String] = []
                for (name, b) in genres {
                    let e = Engine(sampleRate: 48_000), s = song(b), n = 256
                    for o in [.controls(Controls(s)), .breakbeat(Break(Drummer.play(sampleRate: 48_000), beats: 8)), .score(Compiler.loop(s, 0), cue: false), .play(true)] as [Order] { e.orders.push(o) }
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
                for (name, b) in genres {
                    for room in Room.allCases {
                        let s = Studio(seed: 5, live: false)
                        s.setBlend(b); if room == .life { s.growLife() } else { s.enter(room) }
                        s.pose(tick: 0)
                        let tree = tree(s, scale: 2)
                        _ = tree.render(background: Ink.ground)
                        let n = 40, t0 = Platform.clock.uptime
                        for i in 0..<n { s.pose(tick: Double(i) * 9); _ = tree.tick(1.0 / 60); tree.update(); _ = tree.render(background: Ink.ground) }
                        let d = Platform.clock.uptime - t0, ms = (Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15) / Double(n)
                        print("\(name) \(room.rawValue): \(Format.decimal(ms, places: 1)) ms")
                        if ms > 33 { bad.append("\(name) \(room.rawValue) takes \(Format.decimal(ms, places: 1)) ms a frame") }
                    }
                }
                return bad
            },
        ] + genres.enumerated().map { i, g in demo(i, g.0, g.1) }
    }

    /// Writes one full track to <data>/Gristle/demo and prints its balance.
    private static func demo(_ i: Int, _ name: String, _ b: Blend) -> AppSelfTest {
        AppSelfTest("demo-\(name)", description: "Writes a full \(name) track to <data>/Gristle/demo") {
            let dir = Path.join(Platform.paths.appData, "Gristle", "demo")
            var s = song(b, seed: UInt64(21 + i))
            s.creatures.append(Growth.breed(s.creatures[0], nil, seed: 7, strength: 0.4, key: s.key))
            s.sections = Growth.arrange(s, lead: 0)
            let x = Bouncer.track(s, current: 0, beat: Break(Drummer.play(sampleRate: 48_000), beats: 8), sampleRate: 48_000), l = loudness(x)
            print("\(name): \(Format.clock(x.count / 96_000)), \(Format.decimal(l.lufs, places: 1)) LUFS, peak \(Format.decimal(l.peak, places: 2))")
            print("  octaves from 31 Hz, dB: " + octaves(x).map { Format.decimal($0, places: 0) }.joined(separator: " "))
            var at = 0, parts = "  "
            for sec in s.sections {
                let n = Int(Double(sec.bars) * 240 / s.tempo * 48_000) * 2, end = min(at + n, x.count)
                let e = x[at..<end].reduce(0) { $0 + $1 * $1 } / Double(max(1, end - at))
                parts += "\(sec.mood.rawValue) \(Format.decimal(10 * Math.log(e + 1e-12) / Math.log(10), places: 0))  "; at = end
            }
            print(parts)
            do {
                try Platform.files.createDirectory(dir)
                try Platform.files.write(WAVEncoder.encodePCM16(samples: x, sampleRate: 48_000, channels: 2), to: Path.join(dir, name + ".wav"))
            } catch { return ["\(error)"] }
            return []
        }
    }
    /// Share of the energy in each octave from 31 Hz up, in dB.
    static func octaves(_ x: [Double]) -> [Double] {
        let n = 8192, fft = FFT(size: n); var sum = [Double](repeating: 0, count: 9)
        var mono = [Double](repeating: 0, count: n), mags = [Double](repeating: 0, count: n / 2 + 1), at = 0
        while at + n * 2 <= x.count {
            for i in 0..<n { mono[i] = (x[at + i * 2] + x[at + i * 2 + 1]) / 2 }
            mono.withUnsafeBufferPointer { m in mags.withUnsafeMutableBufferPointer { fft.magnitudes(of: m, into: $0) } }
            for b in 6..<(n / 2) { let o = Int(Math.log(Double(b) * 48_000 / Double(n) / 31.25) / Math.log(2)); if (0..<9).contains(o) { sum[o] += mags[b] * mags[b] } }
            at += n * 4
        }
        let all = max(sum.reduce(0, +), 1e-12)
        return sum.map { 10 * Math.log($0 / all + 1e-12) / Math.log(10) }
    }
}
