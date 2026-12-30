import Polymer

/// How a creature is drawn, and how a point on it maps back to an organ and a moment.
/// Around the circle is time, clockwise from the top; outward is louder or higher.
enum Anatomy {
    /// Inner and outer edge of each organ, as fractions of the radius.
    static let bands: [(Double, Double)] = [(0.03, 0.14), (0.165, 0.25), (0.265, 0.325), (0.345, 0.47), (0.49, 0.585), (0.6, 0.705), (0.72, 0.865), (0.9, 1.0)]

    struct Life {
        var phase = 0.0, time = 0.0
        var glow: [Double] = Array(repeating: 0, count: 8)
        var skin: [Double] = []
        var picked: Organ?
        var quiet: [Bool] = Array(repeating: false, count: 8)
        var playing = false
    }

    /// The outline of this one creature: how many lobes it has and how far they stand out.
    struct Plan {
        let lobes: Double, swell: Double, shift: Double, second: Double
        init(_ c: Creature) {
            var d = Dice(c.seed ^ 0xB0D1)
            lobes = Double(d.pick([2, 3, 3, 4, 5, 5, 6, 7])); shift = d.unit(); second = d.unit()
            swell = (0.018 + 0.05 * c.panic + 0.02 * c.filth) * (lobes > 4 ? 0.7 : 1)
        }
        /// How much the radius grows at a moment around the circle; the middle stays round.
        @inline(__always) func warp(_ turn: Double, _ r: Double) -> Double {
            1 + (swell * sine(turn * lobes + shift) + swell * 0.45 * sine(turn * (lobes * 2 + 1) + second)) * min(1, max(0, r - 0.15) * 1.6)
        }
    }

    static func hit(_ p: Point, center: Point, radius: Double, _ c: Creature) -> (organ: Organ, turn: Double, reach: Double)? {
        let dx = p.x - center.x, dy = p.y - center.y, flat = (dx * dx + dy * dy).squareRoot() / radius, r = flat / Plan(c).warp(turn(dx, dy), flat)
        guard r < 1.06 else { return nil }
        // Between two bands the nearer one wins.
        let i = bands.indices.min { gap(r, bands[$0]) < gap(r, bands[$1]) }!
        return (Organ(rawValue: i)!, turn(dx, dy), min(max((r - bands[i].0) / (bands[i].1 - bands[i].0), 0), 1))
    }
    static func reach(_ p: Point, _ o: Organ, center: Point, radius: Double, _ c: Creature) -> Double {
        let dx = p.x - center.x, dy = p.y - center.y, b = bands[o.rawValue], flat = (dx * dx + dy * dy).squareRoot() / radius
        return min(max((flat / Plan(c).warp(turn(dx, dy), flat) - b.0) / (b.1 - b.0), 0), 1)
    }
    private static func gap(_ r: Double, _ b: (Double, Double)) -> Double { r < b.0 ? b.0 - r : r > b.1 ? r - b.1 : 0 }
    /// Turns clockwise from the top, 0..<1.
    static func turn(_ dx: Double, _ dy: Double) -> Double {
        // atan2 by bisection on the sine: exact enough for a pointer.
        let r = max((dx * dx + dy * dy).squareRoot(), 1e-9), s = abs(dx) / r
        var lo = 0.0, hi = 0.25
        for _ in 0..<20 { let m = (lo + hi) / 2; if sine(m) < s { lo = m } else { hi = m } }
        let q = dy <= 0 ? lo : 0.5 - lo
        return dx >= 0 ? q : (1 - q).truncatingRemainder(dividingBy: 1)
    }

    /// Fraction of the band a pitch sits at.
    static func height(_ o: Organ, _ pitch: Int) -> Double {
        let r = o.reach
        return min(max(Double(pitch - r.low) / (Double(r.steps) * 12 / 7), 0), 1)
    }

    static func draw(_ g: inout GraphicsContext, center c: Point, radius R: Double, _ creature: Creature, _ life: Life, fine: Bool) {
        let ticks = Double(creature.ticks), now = life.phase * ticks, steps = creature.bars * 16, plan = Plan(creature)
        func at(_ turn: Double, _ r: Double) -> Point { let q = r * plan.warp(turn, r) * R; return Point(x: c.x + sine(turn) * q, y: c.y - sine(turn + 0.25) * q) }
        func ring(_ r: Double) -> PolymerBase.Path {
            var p = Path()
            let n = fine ? 160 : 48
            for i in 0...n { let q = at(Double(i % n) / Double(n), r); if i == 0 { p.move(to: q) } else { p.line(to: q) } }
            return p
        }
        func lit(_ n: Note) -> Double {
            guard life.playing else { return 0 }
            var d = now - Double(n.start); if d < 0 { d += ticks }
            return d < Double(n.length) ? 1 : max(0, 1 - (d - Double(n.length)) / 44)
        }
        let breath = fine ? sine(life.time * 0.11) * 0.006 : 0

        if fine {
            // Beats as hairs, the first of them longer; the band under the hand a shade lighter.
            var hairs = Path()
            for b in 0..<(creature.bars * 4) {
                let t = Double(b) / Double(creature.bars * 4), long = b % 4 == 0
                hairs.move(to: at(t, long ? 0.15 : 0.255)); hairs.line(to: at(t, long ? 1.02 : 0.262))
            }
            g.stroke(hairs, with: .color(Ink.bone.opacity(0.07)), lineWidth: 1)
            if let p = life.picked {
                let b = bands[p.rawValue]
                for r in [b.0 - 0.006, b.1 + 0.006] { g.stroke(ring(r), with: .color(Ink.bone.opacity(0.22)), lineWidth: 1) }
            }
        }

        for o in Organ.allCases {
            let f = creature[o], tint = Ink.flesh(f.blend), b = bands[o.rawValue], glow = min(1, life.glow[o.rawValue] * 2.2)
            let dim = life.quiet[o.rawValue] ? 0.2 : 1.0, line = fine ? 1.0 : 0.7
            let swell = breath + glow * 0.012
            func r(_ v: Double) -> Double { b.0 + (b.1 - b.0) * v + swell }
            if f.notes.isEmpty {
                // Asleep: a row of pores where it would grow.
                var pores = Path()
                let n = fine ? steps : 16
                for s in 0..<n { let p = at((Double(s)) / Double(n), r(0.1)); pores.move(to: p); pores.line(to: Point(x: p.x + 1.2, y: p.y)); pores.line(to: Point(x: p.x + 1.2, y: p.y + 1.2)); pores.line(to: Point(x: p.x, y: p.y + 1.2)); pores.close() }
                g.fill(pores, with: .color(Ink.bone.opacity(0.25 * dim)))
                continue
            }
            var calm = Path(), hot = Path()     // filled shapes, still and sounding
            var veins = Path(), pulse = Path()  // the same for lines

            switch o {
            case .heart:
                let n = fine ? 144 : 60
                for k in 0..<4 {
                    let size = 1 - Double(k) * 0.24
                    var p = Path()
                    for i in 0...n {
                        let t = Double(i % n) / Double(n)
                        var v = 0.3 + glow * 0.22 + sine(t * 5 + life.time * 0.07) * 0.02
                        for note in f.notes {
                            var d = abs(t - Double(note.start) / ticks); if d > 0.5 { d = 1 - d }
                            let w = d / 0.045
                            if w < 1 { let s = 1 - w * w; v += s * s * note.velocity * 0.75 }
                        }
                        let q = at(t, (b.0 + (b.1 - b.0) * v) * size)
                        if i == 0 { p.move(to: q) } else { p.line(to: q) }
                    }
                    p.close()
                    if k == 0 { g.fill(p, with: .color(tint.opacity((0.16 + glow * 0.8) * dim))) }
                    g.stroke(p, with: .color((k == 0 ? tint : glow > 0.6 ? Ink.ground : tint).opacity((1 - Double(k) * 0.22) * dim)), lineWidth: k == 0 ? line * 1.4 : line)
                }
            case .jaw:
                // Mandibles: broad at the root, hooked at the tip.
                let w = 0.42 / Double(steps)
                for n in f.notes {
                    let t = (Double(n.start) + 2) / ticks, h = r(0.15 + 0.85 * n.velocity), l = lit(n)
                    let tip = at(t + w * (1.7 - l), h)
                    var p = Path()
                    p.move(to: at(t - w * 1.5, r(0))); p.quad(to: tip, control: at(t - w * 1.3, h)); p.quad(to: at(t + w * 1.5, r(0)), control: at(t + w * 0.5, r(0.5 * n.velocity)))
                    p.close()
                    if l > 0.02 { hot.elements += p.elements } else { calm.elements += p.elements }
                }
                g.fill(calm, with: .color(Ink.bone.opacity(0.82 * dim)))
                veins = ring(r(-0.05))
            case .teeth:
                let w = 0.36 / Double(steps)
                for n in f.notes {
                    let t = (Double(n.start) + 2) / ticks, l = lit(n), open = n.twist == 1
                    let wide = min(w, Double(n.length) / ticks * 0.5) * (open ? 1.5 : 1)
                    var p = Path()
                    p.move(to: at(t - wide, r(1))); p.line(to: at(t + wide, r(1))); p.line(to: at(t, r(1 - 0.95 * n.velocity - l * 0.2))); p.close()
                    if l > 0.02 { hot.elements += p.elements } else if open { veins.elements += p.elements } else { calm.elements += p.elements }
                }
                g.fill(calm, with: .color(tint.opacity(0.6 * dim)))
                veins.elements += ring(r(1.04)).elements
            case .ribs:
                // A rib per slice: which slice it is bends it, reversed ones bend back.
                for n in f.notes {
                    let l = lit(n), t0 = (Double(n.start) + 3) / ticks, t1 = Double(n.end) / ticks, lean = (Double(n.pitch) / 15 - 0.35) * 0.035 * (n.twist == 1 ? -1 : 1)
                    for k in 0..<(fine ? 3 : 1) {
                        let t = lerp(t0, t1, Double(k) * 0.24 + 0.08), out = r(0.35 + 0.65 * n.velocity * (1 - Double(k) * 0.2) + l * 0.1)
                        var p = Path(); p.move(to: at(t, r(0))); p.quad(to: at(t + lean, out), control: at(t - lean * 0.6, r(0.6)))
                        if l > 0.02 { pulse.elements += p.elements } else { veins.elements += p.elements }
                    }
                }
                veins.elements += ring(r(0)).elements
            case .gut:
                // One tube, thick where it sounds; it squirms as it plays.
                for n in f.notes {
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(max(n.start + 8, n.end - 3)) / ticks, m = max(4, Int((t1 - t0) * (fine ? 420 : 60)))
                    let mid = 0.12 + 0.74 * height(o, n.pitch), fat = 0.1 + 0.1 * n.velocity + l * glow * 0.12
                    var up: [Point] = [], down: [Point] = []
                    for i in 0...m {
                        let u = Double(i) / Double(m), t = lerp(t0, t1, u), end = min(1, min(u, 1 - u) * (t1 - t0) * 90).squareRoot()
                        let wave = sine(t * Double(steps) * 0.75 - life.time * 0.8) * 0.05 * (1 + l)
                        up.append(at(t, r(mid + wave + fat * (0.25 + 0.75 * end)))); down.append(at(t, r(mid + wave - fat * (0.25 + 0.75 * end))))
                    }
                    var p = Path(); p.move(to: up[0]); for q in up.dropFirst() { p.line(to: q) }; for q in down.reversed() { p.line(to: q) }; p.close()
                    if l > 0.02 { hot.elements += p.elements } else { calm.elements += p.elements }
                }
                g.fill(calm, with: .color(tint.opacity(0.42 * dim)))
                veins.elements += calm.elements
            case .throat:
                // Vocal folds: strings that ripple at the speed of the wobble you hear.
                for n in f.notes {
                    let l = lit(n), t0 = (Double(n.start) + 2) / ticks, t1 = Double(max(n.start + 10, n.end - 2)) / ticks, rate = Wobble.rates[min(max(n.twist, 0), 7)]
                    let beats = Double(n.length) / Double(ppq), m = max(6, Int((t1 - t0) * (fine ? 420 : 90))), mid = 0.24 + 0.45 * height(o, n.pitch)
                    let folds = fine ? 5 : 2
                    for k in 0..<folds {
                        let side = Double(k) / Double(max(1, folds - 1)) * 2 - 1
                        for i in 0...m {
                            let u = Double(i) / Double(m), open = rate > 0 ? 0.5 + 0.5 * sine(u * beats * rate + 0.25) : 0.5, pinch = min(1, min(u, 1 - u) * 12)
                            let q = at(lerp(t0, t1, u), r(mid + side * (0.05 + 0.33 * open * (1 + l * 0.35)) * pinch * n.velocity))
                            if l > 0.02 { if i == 0 { pulse.move(to: q) } else { pulse.line(to: q) } } else { if i == 0 { veins.move(to: q) } else { veins.line(to: q) } }
                        }
                    }
                }
            case .lungs:
                // A petal for every tone of a chord, one inside the other.
                for n in f.notes {
                    // Long breaths gather in scallops, one to a beat, so a pad reads as a frill rather than a slab.
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(n.end) / ticks, tall = 0.2 + 0.8 * min(max(Double(n.pitch - 50) / 22, 0), 1) + l * glow * 0.15
                    let folds = max(1, (Double(n.length) / Double(ppq)).rounded()), m = max(8, Int((t1 - t0) * (fine ? 340 : 70)))
                    var p = Path(); p.move(to: at(t0, r(0)))
                    for i in 1...m {
                        let u = Double(i) / Double(m), arch = max(0, 1 - (2 * u - 1) * (2 * u - 1)).squareRoot(), fold = abs(sine(u * folds * 0.5))
                        p.line(to: at(lerp(t0, t1, u), r(tall * (folds > 1 ? min(1, arch * 2.2) * (0.35 + 0.65 * fold) : arch))))
                    }
                    let back = max(1, m / 3)
                    for i in 1...back { p.line(to: at(lerp(t1, t0, Double(i) / Double(back)), r(0))) }
                    if l > 0.02 { hot.elements += p.elements; pulse.elements += p.elements } else { calm.elements += p.elements; veins.elements += p.elements }
                }
                g.fill(calm, with: .color(tint.opacity(0.07 * dim)))
                g.fill(hot, with: .color(tint.opacity((0.12 + glow * 0.16) * dim)))
                hot = Path()
            case .nerve:
                // Dendrites that sway, with a bulb at the end of each note.
                for n in f.notes {
                    let l = lit(n), t0 = (Double(n.start) + 2) / ticks, t1 = Double(n.end) / ticks, h = r(0.15 + 0.85 * height(o, n.pitch) + l * 0.12)
                    let sway = fine ? sine(life.time * 0.13 + t0 * 3) * 0.004 : 0, tip = at(lerp(t0, t1, 0.35) + sway, h), root = at(t0, r(0))
                    var p = Path(); p.move(to: root); p.quad(to: tip, control: at(t0 - 0.004, r(0.5)))
                    if fine {        // two twigs, leaning away from each other
                        let fork = at(t0 + 0.001, r(0.15 + 0.4 * height(o, n.pitch)))
                        for side in [-1.0, 1.0] { p.move(to: fork); p.quad(to: at(t0 + side * 0.011 + sway, h * 0.985), control: at(t0 + side * 0.009, r(0.4))) }
                    }
                    let s = (fine ? 1.6 : 0.9) + (fine ? 2.6 : 1) * n.velocity * (0.5 + l * 0.8), dot = Path(ellipseIn: Rect(x: tip.x - s, y: tip.y - s, width: s * 2, height: s * 2))
                    if l > 0.02 { pulse.elements += p.elements; hot.elements += dot.elements } else { veins.elements += p.elements; calm.elements += dot.elements }
                }
                g.fill(calm, with: .color(Ink.bone.opacity(0.8 * dim)))
            }
            if !veins.isEmpty { g.stroke(veins, with: .color(tint.opacity((o == .throat || o == .ribs ? 0.72 : 0.55) * dim)), lineWidth: line) }
            if !pulse.isEmpty { g.stroke(pulse, with: .color(Ink.bone.opacity(dim)), lineWidth: line * 1.7) }
            if !hot.isEmpty { g.fill(hot, with: .color(Ink.bone.opacity(dim))) }
        }

        // The skin carries the sound itself; the mirror hides the seam.
        if fine {
            var p = Path()
            let n = 256, s = life.skin
            for i in 0...n {
                let j = i % n, v = s.isEmpty ? 0 : s[j < 128 ? j : 255 - j]
                let q = at(Double(j) / Double(n), 0.88 + breath + min(max(v, -0.9), 0.9) * 0.02)
                if i == 0 { p.move(to: q) } else { p.line(to: q) }
            }
            g.stroke(p, with: .color(Ink.bone.opacity(0.5)), lineWidth: 1)
            var hairs = Path()
            for i in 0..<192 {
                let t = Double(i) / 192, j = i * 4 / 3, v = s.isEmpty ? 0 : abs(s[min(127, j < 128 ? j : 255 - j)])
                hairs.move(to: at(t, 0.884 + breath)); hairs.line(to: at(t + 0.0025 * sine(life.time * 0.16 + t * 6), 0.893 + breath + min(v, 1) * 0.045))
            }
            g.stroke(hairs, with: .color(Ink.bone.opacity(0.3)), lineWidth: 1)
            if life.playing {
                var hand = Path(); hand.move(to: at(life.phase, 0.15)); hand.line(to: at(life.phase, 1.04))
                g.stroke(hand, with: .color(Ink.bone.opacity(0.85)), lineWidth: 1)
            }
        }
    }
}

/// A still, small portrait.
struct Portrait: View, Equatable {
    let creature: Creature
    nonisolated static func == (a: Portrait, b: Portrait) -> Bool { a.creature == b.creature }
    var body: some View {
        Canvas { g, s in Anatomy.draw(&g, center: Point(x: s.width / 2, y: s.height / 2), radius: min(s.width, s.height) / 2 - 3, creature, Anatomy.Life(), fine: false) }
    }
}
