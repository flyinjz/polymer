import Polymer

/// A small seeded generator, the same on every machine.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// A seed that survives being saved: JSON numbers hold 53 bits.
    mutating func seed() -> UInt64 { next() >> 11 }
    mutating func unit() -> Double { Double(next() >> 11) / 9007199254740992 }
    mutating func pick<T>(_ a: [T]) -> T { a[Int(next() % UInt64(a.count))] }
    /// A number that depends only on the seed and `salt`, so a pattern morphs hit by hit as the blend moves.
    static func fixed(_ seed: UInt64, _ salt: Int) -> Double {
        var d = Dice(seed ^ (UInt64(bitPattern: Int64(salt)) &* 0xD6E8_FEB8_6659_FD93))
        return d.unit()
    }
}

/// How notes and sounds grow from seeds. Everything here is a pure function: the same
/// creature always grows the same way, and only organs not edited by hand change.
enum Growth {
    // Chance of a hit on each 16th of two bars, 0...9, for house, dubstep and jungle.
    private static let hits: [[String]] = [
        ["90009000900090009000900090019020", "90020004002000009003000000400020", "90600000005900009050000000920200"],   // heart
        ["00009000000090010000900000109002", "00000000900000000000000090000033", "00009003030090030000900303000093"],   // jaw
        ["20922092209220922092209220922194", "50305030503050305030503250305344", "70727072707270727072707270727273"],   // teeth
    ]

    // Bass lines as (step, length, scale step), one bar each.
    private static let gutLines: [[[(Int, Int, Int)]]] = [
        [[(2, 2, 0), (6, 2, 0), (10, 2, 0), (14, 2, 0)], [(0, 3, 0), (3, 3, 0), (6, 2, 2), (10, 2, 0), (13, 3, -1)],
         [(2, 1, 0), (3, 2, 7), (6, 2, 0), (10, 1, 0), (11, 2, 4), (14, 2, 6)], [(3, 2, 0), (6, 2, 0), (11, 2, 2), (14, 2, 0)]],
        [[(0, 14, 0)], [(0, 7, 0), (10, 6, 0)], [(0, 6, 0), (6, 6, 0), (12, 4, 1)], [(0, 10, 0), (12, 4, -1)]],
        [[(0, 6, 0), (6, 4, 0), (10, 6, 4)], [(0, 10, 0), (10, 3, 2), (13, 3, 0)], [(0, 3, 0), (3, 7, 0), (10, 2, 7), (12, 4, 4)], [(2, 8, 0), (10, 6, -3)]],
    ]
    // Half-bar growl phrases as (step, length).
    private static let growls: [[(Int, Int)]] = [
        [(0, 8)], [(0, 4), (4, 4)], [(0, 6), (6, 2)], [(0, 3), (3, 3), (6, 2)], [(2, 6)], [(0, 2), (2, 1), (3, 1), (4, 4)], [(0, 1), (2, 1), (4, 3)],
    ]
    private static let stabs = [[0, 3, 6, 10], [2, 6, 10, 14], [0, 3, 8, 11], [3, 6, 11, 14], [0, 7, 10], [2, 5, 10, 13]]
    private static let walks = [[0, 0], [0, 5], [0, 3], [5, 6], [0, 6], [3, 4], [0, 2]]
    private static let rhythms = [[0, 3, 6], [0, 2, 5, 7], [0, 3, 4, 7], [2, 3, 6], [0, 6], [0, 1, 3, 6], [3, 6, 7]]

    /// Grows the notes of every organ not edited by hand.
    static func grow(_ c: inout Creature, key: Key) {
        for o in Organ.allCases where !c[o].edited && !c[o].locked { c[o].notes = notes(o, of: c, key: key) }
        for o in Organ.allCases where !c[o].tuned && !c[o].locked { c[o].sound = sound(o, of: c) }
    }

    /// Which chord each bar sits on, shared by gut, lungs, throat and nerve so they agree.
    static func roots(_ c: Creature) -> [Int] {
        var d = Dice(c[.lungs].seed ^ 0xC0DE)
        let a = d.pick(walks), b = d.pick(walks)
        return (0..<c.bars).map { $0 % 4 < 2 ? a[$0 % 2] : b[$0 % 2] }
    }

    static func notes(_ o: Organ, of c: Creature, key: Key) -> [Note] {
        let f = c[o], w = f.blend, seed = f.seed, steps = c.bars * 16
        func fixed(_ salt: Int) -> Double { Dice.fixed(seed, salt) }
        /// The genre this organ leans to: steady for a seed, and drawn by the weights.
        let genre = fixed(9001) * 0.6 + 0.2 < w.house ? 0 : fixed(9001) * 0.6 + 0.2 < w.house + w.dubstep ? 1 : 2
        let roots = roots(c)
        var out: [Note] = []
        func add(_ step: Double, _ len: Double, _ pitch: Int, _ vel: Double, _ twist: Int = 0) {
            let start = Int((step * Double(stepTicks)).rounded())
            guard start >= 0, start < c.ticks else { return }
            out.append(Note(start: start, length: min(max(6, Int(len * Double(stepTicks))), c.ticks - start), pitch: pitch,
                            velocity: min(max(vel, 0.1), 1), twist: twist))
        }

        switch o {
        case .heart, .jaw, .teeth:
            let tables = hits[o.rawValue].map { Array($0.utf8).map { Double($0) - 48 } }
            for s in 0..<steps {
                let p = w.mix(tables[0][s % 32], tables[1][s % 32], tables[2][s % 32]) / 9
                // The backbone is certain; the rest depends on the seed, and `swarm` lets more of it through.
                let salt = c.bars > 2 && p < 0.5 ? s : s % 32
                guard fixed(salt) < p * (0.75 + c.swarm) + (p > 0.55 ? 0.5 : 0) else { continue }
                let accent = o == .teeth ? (s % 4 == 2 ? 0.85 : 0.45 + 0.25 * fixed(salt + 500)) : p > 0.45 ? 1 : 0.3 + 0.3 * fixed(salt + 500)
                let open = o == .teeth && ((s % 4 == 2 && fixed(salt % 16 + 700) < w.mix(0.95, 0.1, 0.25)) || fixed(salt + 800) < 0.05)
                add(Double(s), open ? 2 : 1, 60, accent, open ? 1 : 0)
            }
            // Rolls: the last half beat of the loop splits up when it panics; dubstep hats fall into triplets.
            if o != .heart, c.panic > 0.25, fixed(41) < c.panic + 0.15 {
                let n = o == .teeth && w.dubstep > 0.4 ? 6 : 4, from = Double(steps) - 2
                out.removeAll { $0.start >= Int(from) * stepTicks }
                for i in 0..<n { add(from + 2 * Double(i) / Double(n), 0.4, 60, 0.4 + 0.5 * Double(i) / Double(n)) }
            }
        case .ribs:
            guard w.jungle > 0.24 || (w.house > 0.4 && fixed(1) < 0.25 * c.swarm) else { break }
            let level = min(1, 0.55 + w.jungle * 0.5)
            for e in 0..<(steps / 2) {
                let salt = e % 4 == 3 ? e : e % 16, chance = 0.12 + c.panic * 0.55
                var slice = e % 16
                if fixed(salt) < chance { slice = [0, 2, 4, 6, 7, 10, 12, 14][Int(fixed(salt + 100) * 8)] }
                let trick = fixed(salt + 200)
                if e % 8 == 7, trick < 0.25 + c.panic * 0.5 {
                    let n = trick < 0.15 ? 4 : trick < 0.4 ? 3 : 2     // a stutter into the next bar
                    for i in 0..<n { add(Double(e * 2) + 2 * Double(i) / Double(n), 2 / Double(n), slice, level * (0.65 + 0.35 * Double(i + 1) / Double(n))) }
                } else if trick > 1 - c.panic * 0.22 {
                    add(Double(e * 2), 2, slice, level * 0.9, 1)
                } else if trick > 0.86 - c.swarm * 0.2 {
                    add(Double(e * 2), 1, slice, level); add(Double(e * 2) + 1, 1, slice, level * 0.75)
                } else {
                    add(Double(e * 2), 2, slice, level)
                }
            }
        case .gut:
            let lines = gutLines[genre], a = Int(fixed(1) * 3.999), b = fixed(2) < 0.6 ? a : Int(fixed(3) * 3.999)
            for bar in 0..<c.bars {
                for (s, l, deg) in lines[bar % 2 == 0 ? a : b] {
                    // Sits between F1 and E2, where a sub is both felt and heard.
                    var p = key.pitch(roots[bar] + deg, from: 24)
                    while p > 43 { p -= 12 }
                    while p < 28 { p += 12 }
                    add(Double(bar * 16 + s), Double(l) * (genre == 0 ? 0.85 : 0.97), p, 0.9)
                }
            }
        case .throat:
            let filthy = c.filth > 0.62
            guard w.dubstep > 0.3 || filthy else { break }
            if genre != 1 && w.dubstep < 0.45 {      // a long reese under the break, or an acid line over the four
                for bar in 0..<c.bars {
                    let root = key.pitch(roots[bar], from: 36)
                    if genre == 2 { add(Double(bar * 16), 15, root, 0.7, 1) } else {
                        for s in 0..<16 where fixed(s + 30) < 0.3 + c.swarm * 0.4 { add(Double(bar * 16 + s), 0.8, root + [0, 0, 12, 3, 7][Int(fixed(s + 60) * 4.99)], 0.5 + 0.3 * fixed(s + 90), 0) }
                    }
                }
                break
            }
            for half in 0..<(c.bars * 2) {
                // Question in one half bar, answer in the next; the phrase comes back changed only at the end.
                let cell = half % 4 == 3 ? 3 : half % 2
                guard half % 4 == 0 || fixed(cell + 10) < 0.55 + c.swarm * 0.4 else { continue }
                let phrase = growls[Int(fixed(cell + 20) * 6.999)], root = key.pitch(roots[half / 2], from: 36)
                for (i, (s, l)) in phrase.enumerated() {
                    let r = fixed(cell * 10 + i + 40), jump = fixed(cell * 10 + i + 80)
                    let twist = l <= 1 ? 0 : [2, 4, 5, 6, 4, 3, 7, 1][min(7, Int(r * (5 + c.panic * 3)))]
                    add(Double(half * 8 + s), Double(l) * 0.94, root + (jump < 0.6 ? 0 : jump < 0.75 ? 12 : jump < 0.88 ? key.scale.steps[1] : 3), 0.95, twist)
                }
            }
        case .lungs:
            guard fixed(1) < 0.94 else { break }
            var centre = 60
            let stab = stabs[Int(fixed(2) * 5.999)], tones = w.jungle > 0.3 || fixed(3) < 0.5 ? [0, 2, 4, 6, 8] : [0, 2, 4, 6]
            for bar in 0..<c.bars {
                // Each tone goes to the octave nearest the last chord, so chords glide rather than jump.
                let chord = tones.map { t -> Int in
                    var p = key.pitch(roots[bar] + t, from: 48)
                    while p > centre + 7 { p -= 12 }
                    while p < centre - 7 { p += 12 }
                    return p
                }
                let pitches = Array(Set(chord)).sorted()
                centre = min(max(pitches.reduce(0, +) / pitches.count, 57), 64)
                if genre == 0 {
                    for s in stab where s < 8 || fixed(s + 20 + bar % 2 * 16) < 0.85 { for p in pitches { add(Double(bar * 16 + s), 1.6, p, 0.8) } }
                } else {
                    for p in pitches { add(Double(bar * 16), 15.5, p, genre == 1 ? 0.6 : 0.7) }
                }
            }
        case .nerve:
            guard fixed(1) < w.mix(0.55, 0.45, 0.65) + c.swarm * 0.3 else { break }
            // One half-bar motif, said three times and answered once: what makes a tune sound meant.
            let rhythm = rhythms[Int(fixed(2) * 6.999)], five = [0, 2, 3, 4, 6]
            var at = Int(fixed(3) * 5)
            let motif = rhythm.enumerated().map { i, s -> (Int, Int) in
                at = min(max(at + Int((fixed(i + 10) * 4.99).rounded(.down)) - 2, 0), 8)
                return (s, five[at % 5] + at / 5 * 7)
            }
            for half in 0..<(c.bars * 2) {
                let answer = half % 4 == 3, rest = half % 4 == 1 && fixed(5) < 0.55 - c.swarm * 0.4
                guard !rest else { continue }
                for (i, (s, deg)) in motif.enumerated() {
                    let d = answer && i >= motif.count - 2 ? deg + (fixed(6) < 0.5 ? -2 : 2) : deg
                    let next = i + 1 < motif.count ? motif[i + 1].0 : 8
                    add(Double(half * 8 + s), Double(next - s) * 0.9, key.pitch(d, from: 65), 0.6 + 0.3 * fixed(i + 50))
                }
            }
        }
        return out
    }

    // Sound controls for house, dubstep and jungle: six knobs, reverb, echo.
    private static let sounds: [[[Double]]] = [
        [[0.45, 0.5, 0.42, 0.35, 0.4, 0.6, 0, 0], [0.4, 0.75, 0.5, 0.6, 0.5, 0.7, 0.03, 0], [0.6, 0.4, 0.25, 0.3, 0.55, 0.4, 0, 0]],
        [[0.5, 0.4, 0.4, 0.8, 0.3, 0.4, 0.22, 0.04], [0.45, 0.65, 0.6, 0.35, 0.65, 0.5, 0.3, 0.05], [0.65, 0.6, 0.35, 0.05, 0.4, 0.3, 0.14, 0]],
        [[0.55, 0.3, 0.45, 0.15, 0.4, 0.45, 0.06, 0.04], [0.7, 0.25, 0.6, 0.4, 0.5, 0.35, 0.1, 0.1], [0.6, 0.2, 0.5, 0.25, 0.5, 0.4, 0.1, 0]],
        [[0.5, 0.2, 0.5, 0.3, 0.5, 0.4, 0.08, 0], [0.4, 0.4, 0.5, 0.5, 0.5, 0.4, 0.1, 0], [0.55, 0.22, 0.28, 0.45, 0.6, 0.5, 0.1, 0]],
        [[0.45, 0.45, 0.6, 0.4, 0.1, 0.1, 0, 0], [0.12, 0.2, 0.1, 0.35, 0.2, 0, 0, 0], [0.25, 0.3, 0.15, 0.45, 0.4, 0.35, 0, 0]],
        [[0.5, 0.3, 0.2, 0.5, 0.2, 0.4, 0.05, 0.15], [0.9, 0.55, 0.55, 0.7, 0.4, 0.6, 0.08, 0.05], [0.5, 0.3, 0.2, 0.5, 0.75, 0.35, 0.1, 0]],
        [[0.45, 0.5, 0.02, 0.35, 0.35, 0.65, 0.35, 0.25], [0.75, 0.3, 0.45, 0.7, 0.6, 0.15, 0.6, 0.1], [0.6, 0.35, 0.35, 0.75, 0.5, 0.1, 0.6, 0.15]],
        [[0.4, 0.4, 0.35, 0.1, 0.5, 0.5, 0.3, 0.35], [0.6, 0.6, 0.55, 0.3, 0.45, 0.6, 0.5, 0.45], [0.3, 0.55, 0.45, 0.2, 0.55, 0.5, 0.45, 0.45]],
    ]
    // How far each knob follows filth (drive, grit) and depth (darker, wetter).
    private static let dirt: [[Double]] = [
        [0, 0.1, 0, 0.5, 0.1, 0, 0, 0], [0, 0, 0, 0, 0.5, 0, 0, 0], [0, 0, 0, 0.5, 0, 0, 0, 0], [0, 0.6, 0, 0.6, 0, 0, 0, 0],
        [0.2, 0.2, 0, 0.6, 0, 0.3, 0, 0], [0.1, 0, 0.5, 0.4, 0.2, 0.3, 0, 0], [0.2, 0.2, 0, 0, 0.3, 0, 0, 0], [0, 0, 0.4, 0, 0.1, 0, 0, 0],
    ]

    static func sound(_ o: Organ, of c: Creature) -> [Double] {
        let f = c[o], t = sounds[o.rawValue]
        return (0..<8).map { i in
            var v = f.blend.mix(t[0][i], t[1][i], t[2][i])
            v += (Dice.fixed(f.seed, 2000 + i) - 0.5) * (i < 6 ? 0.28 : 0.1) * (i >= 6 && v < 0.01 ? 0 : 1)
            v += (c.filth - 0.4) * dirt[o.rawValue][i]
            if i >= 6, v > 0.01 { v += (c.depth - 0.4) * 0.6 }
            if i == 1, o == .lungs || o == .gut { v -= (c.depth - 0.4) * 0.3 }
            return min(max(v, 0), 1)
        }
    }

    // MARK: Life

    static func hatch(_ seed: UInt64, blend: Blend, key: Key) -> Creature {
        var d = Dice(seed)
        var c = Creature(name: name(&d), seed: seed, blend: blend, organs: Organ.allCases.map { _ in Flesh(seed: d.seed(), blend: blend) })
        c.filth = 0.25 + d.unit() * 0.4; c.swarm = 0.3 + d.unit() * 0.4
        c.depth = 0.25 + d.unit() * 0.4; c.panic = 0.15 + d.unit() * 0.4
        grow(&c, key: key)
        return c
    }

    /// A child of `a` and, when given, `b`: each organ from one parent, some of them mutated.
    static func breed(_ a: Creature, _ b: Creature?, seed: UInt64, strength: Double, key: Key) -> Creature {
        var d = Dice(seed), c = a
        c.seed = seed; c.name = name(&d)
        c.bars = max(a.bars, b?.bars ?? 0)
        for o in Organ.allCases {
            c[o].notes = tiled(a[o].notes, from: a.bars, to: c.bars)
            if a[o].locked { continue }
            if let b, d.unit() < 0.5 { c[o] = b[o]; c[o].locked = false; c[o].notes = tiled(b[o].notes, from: b.bars, to: c.bars) }
            if d.unit() < strength { c[o].seed = d.seed(); c[o].edited = false; c[o].tuned = false }
        }
        if let b {
            c.filth = (a.filth + b.filth) / 2; c.swarm = (a.swarm + b.swarm) / 2
            c.depth = (a.depth + b.depth) / 2; c.panic = (a.panic + b.panic) / 2
            c.blend = Blend((a.blend.house + b.blend.house) / 2, (a.blend.dubstep + b.blend.dubstep) / 2, (a.blend.jungle + b.blend.jungle) / 2)
        }
        func nudge(_ v: Double) -> Double { min(max(v + (d.unit() - 0.5) * strength, 0), 1) }
        c.filth = nudge(c.filth); c.swarm = nudge(c.swarm); c.depth = nudge(c.depth); c.panic = nudge(c.panic)
        grow(&c, key: key)
        return c
    }

    /// The same notes over a loop of another length: repeated or cut.
    static func tiled(_ notes: [Note], from: Int, to: Int) -> [Note] {
        guard from < to else { return notes.filter { $0.start < to * barTicks }.map { var n = $0; n.length = min(n.length, to * barTicks - n.start); return n } }
        let once = notes.filter { $0.start < from * barTicks }
        return (0..<(to / from)).flatMap { k in once.map { var n = $0; n.start += k * from * barTicks; return n } }
    }

    static func name(_ d: inout Dice) -> String {
        let a = ["Gr", "M", "Sk", "Bl", "Th", "V", "Sn", "Kr", "D", "Sl", "Wr", "Ch", "Gl", "H", "Spl", "Z"]
        let b = ["u", "o", "a", "ee", "ou", "i", "oa", "ur", "or"], e = ["bb", "ck", "ng", "lt", "dge", "sk", "m", "rn", "th", "zz", "rg", "sh"]
        let t = ["", "", "le", "o", "us", "y", "et", "ula", "in"]
        return d.pick(a) + d.pick(b) + d.pick(e) + d.pick(t)
    }

    /// A whole track from one or more creatures, in the shape its genre expects.
    static func arrange(_ song: Song, lead: Int) -> [Section] {
        // Mood, bars, sleeping organs, and which creature: 0 the first, 1 the next.
        typealias Plan = (Mood, Int, [Organ], Int)
        let plans: [[Plan]] = [
            [(.intro, 8, [.jaw, .ribs, .gut, .throat, .lungs, .nerve], 0), (.groove, 16, [.throat, .nerve, .lungs], 0), (.groove, 8, [.nerve], 0),
             (.breakdown, 8, [.heart, .jaw, .gut, .throat, .ribs], 0), (.build, 4, [.heart, .gut, .throat], 0), (.drop, 16, [], 0),
             (.breakdown, 8, [.heart, .jaw, .teeth, .ribs, .throat], 1), (.build, 4, [.heart, .gut, .throat], 1), (.drop, 16, [], 1), (.outro, 8, [.gut, .throat, .lungs, .nerve], 0)],
            [(.intro, 8, [.heart, .jaw, .ribs, .gut, .throat], 0), (.build, 4, [.heart, .gut, .throat, .ribs], 0), (.drop, 16, [.nerve], 0),
             (.breakdown, 8, [.heart, .jaw, .ribs, .throat], 0), (.build, 4, [.heart, .gut, .throat, .ribs], 1), (.drop, 16, [], 1), (.outro, 8, [.heart, .jaw, .throat, .gut, .ribs], 0)],
            [(.intro, 8, [.heart, .jaw, .ribs, .gut, .throat], 0), (.groove, 8, [.heart, .gut, .throat, .nerve], 0), (.build, 2, [.heart, .gut, .throat], 0), (.drop, 16, [], 0),
             (.breakdown, 8, [.heart, .jaw, .ribs, .gut, .throat], 1), (.build, 4, [.heart, .gut, .throat], 1), (.drop, 16, [], 1), (.outro, 8, [.heart, .gut, .throat, .nerve], 0)],
        ]
        let other = song.creatures.indices.first { $0 != lead } ?? lead
        return plans[song.creatures[lead].blend.lead].enumerated().map { i, p in
            Section(id: i, creature: p.3 == 0 ? lead : other, mood: p.0, bars: p.1, awake: Organ.allCases.map { !p.2.contains($0) })
        }
    }
}
