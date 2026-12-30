import Polymer

/// How a loop is drawn as a circle, and how a point on it maps back to a track and a moment.
/// Around the circle is time, clockwise from the top; outward is louder or higher.
struct Ring {
    let tracks: [Track], pattern: Pattern
    /// Inner and outer edge of each track, as fractions of the radius.
    let bands: [(Double, Double)]
    private let lobes: Double, shift: Double

    init(_ tracks: [Track], _ pattern: Pattern) {
        self.tracks = tracks; self.pattern = pattern
        lobes = Double(3 + pattern.id % 4); shift = Double(pattern.id) * 0.13
        // A kick that comes first is the middle; everything else shares the rest.
        let core = tracks.first?.kind == .kick, rest = core ? Array(tracks.dropFirst()) : tracks
        let weights = rest.map { $0.kind.isHit ? 0.75 : $0.kind == .breaks ? 1.2 : 1.1 }, total = max(weights.reduce(0, +), 5), from = core ? 0.17 : 0.1
        var out: [(Double, Double)] = core ? [(0.04, 0.145)] : [], at = from
        for w in weights { let size = w / total * (1 - from); out.append((at + 0.008, at + size - 0.008)); at += size }
        bands = out
    }

    struct Life {
        var phase = 0.0, time = 0.0
        var glow = [Double](repeating: 0, count: Song.maxTracks)
        var wave: [Double] = []
        var selected: Int?
        var quiet: [Int] = []
        var playing = false
    }

    /// The outline is not quite round, and differs from pattern to pattern.
    @inline(__always) private func warp(_ turn: Double, _ r: Double) -> Double {
        1 + (0.03 * sine(turn * lobes + shift) + 0.012 * sine(turn * (lobes * 2 + 1) + shift * 3)) * min(1, max(0, r - 0.17) * 1.6)
    }

    func hit(_ p: Point, center: Point, radius: Double) -> (track: Int, turn: Double, reach: Double)? {
        let dx = p.x - center.x, dy = p.y - center.y, flat = (dx * dx + dy * dy).squareRoot() / radius, r = flat / warp(Ring.turn(dx, dy), flat)
        guard r < 1.06, let last = bands.last, r < last.1 + 0.06 else { return nil }
        // Between two bands the nearer one wins.
        func gap(_ b: (Double, Double)) -> Double { r < b.0 ? b.0 - r : r > b.1 ? r - b.1 : 0 }
        let i = bands.indices.min { gap(bands[$0]) < gap(bands[$1]) }!
        return (i, Ring.turn(dx, dy), min(max((r - bands[i].0) / (bands[i].1 - bands[i].0), 0), 1))
    }
    func reach(_ p: Point, _ i: Int, center: Point, radius: Double) -> Double {
        let dx = p.x - center.x, dy = p.y - center.y, b = bands[i], flat = (dx * dx + dy * dy).squareRoot() / radius
        return min(max((flat / warp(Ring.turn(dx, dy), flat) - b.0) / (b.1 - b.0), 0), 1)
    }
    func point(_ i: Int, turn: Double, reach: Double, center: Point, radius: Double) -> Point {
        let r = bands[i].0 + (bands[i].1 - bands[i].0) * reach, q = r * warp(turn, r) * radius
        return Point(x: center.x + sine(turn) * q, y: center.y - sine(turn + 0.25) * q)
    }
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
    static func height(_ k: Kind, _ pitch: Int) -> Double { min(max(Double(pitch - k.low) / (Double(Kind.span) * 12 / 7), 0), 1) }

    func draw(_ g: inout GraphicsContext, center c: Point, radius R: Double, _ life: Life, fine: Bool) {
        let ticks = Double(pattern.ticks), now = life.phase * ticks, steps = pattern.bars * 16
        func at(_ turn: Double, _ r: Double) -> Point { let q = r * warp(turn, r) * R; return Point(x: c.x + sine(turn) * q, y: c.y - sine(turn + 0.25) * q) }
        func ring(_ r: Double) -> PolymerBase.Path {
            var p = Path()
            let n = fine ? 160 : 40
            for i in 0...n { let q = at(Double(i % n) / Double(n), r); if i == 0 { p.move(to: q) } else { p.line(to: q) } }
            return p
        }
        func lit(_ n: Note) -> Double {
            guard life.playing else { return 0 }
            var d = now - Double(n.start); if d < 0 { d += ticks }
            return d < Double(n.length) ? 1 : max(0, 1 - (d - Double(n.length)) / 44)
        }
        /// A line through `n` points between two turns.
        func trace(_ p: inout PolymerBase.Path, _ t0: Double, _ t1: Double, _ n: Int, _ r: (Double) -> Double) {
            for i in 0...n { let u = Double(i) / Double(n), q = at(lerp(t0, t1, u), r(u)); if i == 0 { p.move(to: q) } else { p.line(to: q) } }
        }
        let line = fine ? 1.0 : 0.7
        if fine {
            var hairs = Path()
            for b in 0..<(pattern.bars * 4) {
                let t = Double(b) / Double(pattern.bars * 4)
                hairs.move(to: at(t, b % 4 == 0 ? 0.15 : 0.985)); hairs.line(to: at(t, 1.01))
            }
            g.stroke(hairs, with: .color(Ink.bone.opacity(0.1)), lineWidth: 1)
        }

        for (index, track) in tracks.enumerated() {
            let kind = track.kind, notes = pattern[track.id], tint = Ink.of(kind), b = bands[index], glow = min(1, life.glow[track.slot] * 2.2)
            let dim = life.quiet.contains(track.id) ? 0.22 : 1.0, swell = glow * 0.008
            func r(_ v: Double) -> Double { b.0 + (b.1 - b.0) * v + swell }
            if fine {
                if life.selected == track.id {
                    for v in [b.0 - 0.005, b.1 + 0.005] { g.stroke(ring(v), with: .color(tint.opacity(0.5)), lineWidth: 1) }
                }
                // Where a note could go: a dot on every beat, a fainter one on every step of the selected track.
                var dots = Path()
                for s in 0..<steps where s % 4 == 0 || life.selected == track.id {
                    let p = at((Double(s) + 0.08) / Double(steps), r(0.06)), d = s % 4 == 0 ? 1.4 : 0.9
                    dots.move(to: p); dots.line(to: Point(x: p.x + d, y: p.y)); dots.line(to: Point(x: p.x + d, y: p.y + d)); dots.line(to: Point(x: p.x, y: p.y + d)); dots.close()
                }
                g.fill(dots, with: .color(tint.opacity(0.4 * dim)))
            }
            guard !notes.isEmpty else { continue }
            var calm = Path(), hot = Path()     // filled shapes, still and sounding
            var veins = Path(), pulse = Path()  // the same for lines
            func put(_ p: PolymerBase.Path, _ l: Double, filled: Bool) {
                if filled { if l > 0.02 { hot.elements += p.elements } else { calm.elements += p.elements } } else { if l > 0.02 { pulse.elements += p.elements } else { veins.elements += p.elements } }
            }
            var fill = 0.55, stroke = 0.75

            switch kind {
            case .kick where index == 0:
                // One closed shape that swells where the kick lands.
                let n = fine ? 144 : 60
                for k in 0..<(fine ? 4 : 2) {
                    let size = 1 - Double(k) * 0.24
                    var p = Path()
                    for i in 0...n {
                        let t = Double(i % n) / Double(n)
                        var v = 0.3 + glow * 0.22 + sine(t * 5 + life.time * 0.07) * 0.02
                        for note in notes {
                            var d = abs(t - Double(note.start) / ticks); if d > 0.5 { d = 1 - d }
                            let w = d / 0.045
                            if w < 1 { let s = 1 - w * w; v += s * s * note.velocity * 0.75 }
                        }
                        let q = at(t, (b.0 + (b.1 - b.0) * v) * size)
                        if i == 0 { p.move(to: q) } else { p.line(to: q) }
                    }
                    p.close()
                    if k == 0 { g.fill(p, with: .color(tint.opacity((0.2 + glow * 0.75) * dim))) }
                    g.stroke(p, with: .color((k == 0 ? tint : glow > 0.6 ? Ink.ground : tint).opacity((1 - Double(k) * 0.22) * dim)), lineWidth: k == 0 ? line * 1.4 : line)
                }
                continue
            case .kick, .snare, .clap:
                // Broad at the root, hooked at the tip.
                let w = 0.42 / Double(steps)
                for n in notes {
                    let t = (Double(n.start) + 2) / ticks, h = r(0.15 + 0.85 * n.velocity), l = lit(n)
                    for k in 0..<(kind == .clap && fine ? 3 : 1) {      // hands
                        let s = t + Double(k) * w * 0.9, thin = kind == .clap ? 0.4 : 1.0
                        var p = Path()
                        p.move(to: at(s - w * 1.4 * thin, r(0))); p.quad(to: at(s + w * (1.6 - l) * thin, h), control: at(s - w * 1.2 * thin, h)); p.quad(to: at(s + w * 1.4 * thin, r(0)), control: at(s + w * 0.5 * thin, r(0.5 * n.velocity))); p.close()
                        put(p, l, filled: true)
                    }
                }
                fill = 0.85
            case .hats:
                let w = 0.36 / Double(steps)
                for n in notes {
                    let t = (Double(n.start) + 2) / ticks, l = lit(n), open = n.style == 1, wide = min(w, Double(n.length) / ticks * 0.5) * (open ? 1.5 : 1)
                    var p = Path(); p.move(to: at(t - wide, r(1))); p.line(to: at(t + wide, r(1))); p.line(to: at(t, r(1 - 0.95 * n.velocity - l * 0.2))); p.close()
                    put(p, l, filled: !open || l > 0.02)
                }
            case .perc:
                // A drop, higher for a higher note.
                for n in notes {
                    let l = lit(n), q = at((Double(n.start) + 8) / ticks, r(0.12 + 0.76 * Ring.height(kind, n.pitch))), s = max(1.2, R * (0.006 + 0.008 * n.velocity) * (1 + l * 0.5))
                    put(Path(ellipseIn: Rect(x: q.x - s, y: q.y - s, width: s * 2, height: s * 2)), l, filled: true)
                    if fine { put(Path(ellipseIn: Rect(x: q.x - s * 1.9, y: q.y - s * 1.9, width: s * 3.8, height: s * 3.8)), l, filled: false) }
                }
                fill = 0.8; stroke = 0.35
            case .breaks:
                // Three ribs a slice: which slice it is bends them, reversed ones bend back.
                for n in notes {
                    let l = lit(n), t0 = (Double(n.start) + 3) / ticks, t1 = Double(n.end) / ticks, lean = (Double(n.pitch) / 15 - 0.35) * 0.035 * (n.style == 1 ? -1 : 1)
                    for k in 0..<(fine ? 3 : 1) {
                        let t = lerp(t0, t1, Double(k) * 0.24 + 0.08), out = r(0.35 + 0.65 * n.velocity * (1 - Double(k) * 0.2) + l * 0.1)
                        var p = Path(); p.move(to: at(t, r(0))); p.quad(to: at(t + lean, out), control: at(t - lean * 0.6, r(0.6)))
                        put(p, l, filled: false)
                    }
                }
            case .sub, .reese, .acid:
                // One tube, thick where it sounds.
                for n in notes {
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(max(n.start + 8, n.end - 3)) / ticks, m = max(4, Int((t1 - t0) * (fine ? 380 : 60)))
                    let mid = 0.14 + 0.72 * Ring.height(kind, n.pitch), fat = 0.1 + 0.08 * n.velocity + l * glow * 0.1
                    var up: [Point] = [], down: [Point] = []
                    for i in 0...m {
                        let u = Double(i) / Double(m), t = lerp(t0, t1, u), end = min(1, min(u, 1 - u) * (t1 - t0) * 90).squareRoot()
                        let wave = kind == .acid ? 0 : sine(t * Double(steps) * (kind == .reese ? 1.5 : 0.75) - life.time * 0.8) * 0.05 * (1 + l), f = fat * (0.25 + 0.75 * end)
                        up.append(at(t, r(mid + wave + f * (kind == .acid ? 1.9 * (1 - u) + 0.3 : 1)))); down.append(at(t, r(mid + wave - f)))
                    }
                    var p = Path(); p.move(to: up[0]); for q in up.dropFirst() { p.line(to: q) }; for q in down.reversed() { p.line(to: q) }; p.close()
                    put(p, l, filled: true)
                }
                fill = 0.5; veins = calm
            case .growl, .siren, .voice:
                // Strings that open and close the way the note does.
                for n in notes {
                    let l = lit(n), t0 = (Double(n.start) + 2) / ticks, t1 = Double(max(n.start + 10, n.end - 2)) / ticks, beats = Double(n.length) / Double(ppq)
                    let m = max(6, Int((t1 - t0) * (fine ? 420 : 80))), mid = 0.22 + 0.52 * Ring.height(kind, n.pitch), folds = fine ? (kind == .siren ? 2 : 5) : 2
                    for k in 0..<folds {
                        let side = Double(k) / Double(max(1, folds - 1)) * 2 - 1
                        var p = Path()
                        trace(&p, t0, t1, m) { u in
                            let pinch = min(1, min(u, 1 - u) * 12), open: Double, rise: Double
                            switch kind {
                            case .growl: let rate = Kind.wobbles[min(max(n.style, 0), 7)]; open = rate > 0 ? 0.5 + 0.5 * sine(u * beats * rate + 0.25) : 0.5; rise = 0
                            case .siren: open = 0.12; let x = u * beats * 2, y = x - x.rounded(.down); rise = (n.style == 1 ? y * 2 - 1 : n.style == 2 ? 1 - y * 2 : n.style == 3 ? (y * 4).rounded(.down) / 1.5 - 1 : sine(x)) * 0.2
                            default: open = n.style < 5 ? 0.6 : 0.25 + 0.75 * min(1, u * 2.5); rise = 0
                            }
                            return r(mid + rise + side * (0.04 + 0.28 * open * (1 + l * 0.35)) * pinch * n.velocity)
                        }
                        put(p, l, filled: false)
                    }
                }
            case .chords, .hoover:
                // A petal for every tone, one inside the other; long ones gather in scallops, one to a beat.
                for n in notes {
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(n.end) / ticks, tall = 0.2 + 0.8 * Ring.height(kind, n.pitch) + l * glow * 0.15
                    let folds = max(1, (Double(n.length) / Double(ppq)).rounded()), m = max(8, Int((t1 - t0) * (fine ? 340 : 70)))
                    var p = Path(); p.move(to: at(t0, r(0)))
                    for i in 1...m {
                        let u = Double(i) / Double(m), arch = max(0, 1 - (2 * u - 1) * (2 * u - 1)).squareRoot(), fold = abs(sine(u * folds * 0.5))
                        p.line(to: at(lerp(t0, t1, u), r(tall * (folds > 1 ? min(1, arch * 2.2) * (0.35 + 0.65 * fold) : arch))))
                    }
                    let back = max(1, m / 3)
                    for i in 1...back { p.line(to: at(lerp(t1, t0, Double(i) / Double(back)), r(0))) }
                    put(p, l, filled: true); put(p, l, filled: false)
                }
                g.fill(hot, with: .color(tint.opacity((0.16 + glow * 0.2) * dim))); hot = Path(); fill = 0.12
            case .grains:
                // A cloud of short strokes.
                for n in notes {
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(n.end) / ticks, mid = 0.15 + 0.7 * Ring.height(kind, n.pitch), m = max(2, Int((t1 - t0) * (fine ? 190 : 40)))
                    var dice = Dice(UInt64(n.start * 131 + n.pitch)), p = Path()
                    for _ in 0..<m {
                        let t = lerp(t0, t1, dice.unit()), h = mid + (dice.unit() - 0.5) * 0.3, long = 0.002 + dice.unit() * 0.004
                        p.move(to: at(t, r(h))); p.line(to: at(t + long, r(h + (dice.unit() - 0.5) * 0.12)))
                    }
                    put(p, l, filled: false)
                }
                stroke = 0.85
            case .lead, .string, .metal:
                // A stem with a head, as notes are written; a string shivers and metal rings.
                for n in notes {
                    let l = lit(n), t0 = (Double(n.start) + 2) / ticks, t1 = Double(n.end) / ticks, h = 0.15 + 0.8 * Ring.height(kind, n.pitch) + l * 0.1, tip = at(t0, r(h)), s = (fine ? 1.8 : 0.9) + (fine ? 2.4 : 1) * n.velocity * (0.5 + l * 0.8)
                    var p = Path(); p.move(to: at(t0, r(0))); p.line(to: tip)
                    let m = max(4, Int((t1 - t0) * (fine ? 520 : 60)))
                    switch kind {
                    case .string: trace(&p, t0, t1, m) { u in r(h + sine(u * (t1 - t0) * 140) * 0.11 * (1 - u) * (1 - u)) }
                    case .metal where fine: for k in 1...3 { let e = s + Double(k) * 2.4 * (1 + l * 0.5); p.elements += Path(ellipseIn: Rect(x: tip.x - e, y: tip.y - e, width: e * 2, height: e * 2)).elements }
                    default: trace(&p, t0, t1, m) { u in r(h * (1 - u * 0.25)) }
                    }
                    put(p, l, filled: false); put(Path(ellipseIn: Rect(x: tip.x - s, y: tip.y - s, width: s * 2, height: s * 2)), l, filled: true)
                }
                fill = 0.95; stroke = 0.5
            case .bounce:
                // The path of the ball.
                for n in notes {
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(n.end) / ticks, h = 0.45 + 0.5 * Ring.height(kind, n.pitch), count = fine ? 7 : 4
                    let sizes = (0..<count).map { Math.exp(-Double($0) * 0.38) }, total = sizes.reduce(0, +)
                    var p = Path(), x = 0.0
                    for s in n.style == 1 ? sizes.reversed() : sizes {
                        let a = x, w = s / total; x += w
                        trace(&p, lerp(t0, t1, a), lerp(t0, t1, a + w), max(4, Int(w * (t1 - t0) * (fine ? 600 : 80)))) { u in r(h * s * 4 * u * (1 - u)) }
                    }
                    put(p, l, filled: false)
                }
                stroke = 0.9
            case .chaos:
                // A line that cannot sit still.
                for n in notes {
                    let l = lit(n), t0 = Double(n.start) / ticks, t1 = Double(n.end) / ticks, mid = 0.2 + 0.6 * Ring.height(kind, n.pitch)
                    var dice = Dice(UInt64(n.start * 37 + n.pitch + (l > 0.02 ? Int(life.time * 20) * 997 : 0))), p = Path()
                    trace(&p, t0, t1, max(6, Int((t1 - t0) * (fine ? 640 : 80)))) { _ in r(min(max(mid + (dice.unit() - 0.5) * 0.7 * n.velocity, 0), 1.05)) }
                    put(p, l, filled: false)
                }
                stroke = 0.9
            }
            if !calm.isEmpty { g.fill(calm, with: .color(tint.opacity(fill * dim))) }
            if !veins.isEmpty { g.stroke(veins, with: .color(tint.opacity(stroke * dim)), lineWidth: line) }
            if !pulse.isEmpty { g.stroke(pulse, with: .color(Ink.bone.opacity(dim)), lineWidth: line * 1.7) }
            if !hot.isEmpty { g.fill(hot, with: .color(Ink.bone.opacity(dim))) }
        }

        // The rim is the sound itself; the mirror hides the seam.
        if fine {
            var p = Path()
            let n = 256, s = life.wave
            for i in 0...n {
                let j = i % n, v = s.isEmpty ? 0 : s[j < 128 ? j : 255 - j], q = at(Double(j) / Double(n), 1.035 + min(max(v, -0.9), 0.9) * 0.03)
                if i == 0 { p.move(to: q) } else { p.line(to: q) }
            }
            g.stroke(p, with: .color(Ink.bone.opacity(0.55)), lineWidth: 1)
            if life.playing {
                var hand = Path(); hand.move(to: at(life.phase, 0.15)); hand.line(to: at(life.phase, 1.02))
                g.stroke(hand, with: .color(Ink.bone.opacity(0.85)), lineWidth: 1)
            }
        }
    }
}

/// A still, small picture of a pattern.
struct Thumbnail: View, Equatable {
    let tracks: [Track], pattern: Pattern
    nonisolated static func == (a: Thumbnail, b: Thumbnail) -> Bool { a.pattern == b.pattern && a.tracks.map(\.id) == b.tracks.map(\.id) && a.tracks.map(\.kind) == b.tracks.map(\.kind) }
    var body: some View {
        Canvas { g, s in Ring(tracks, pattern).draw(&g, center: Point(x: s.width / 2, y: s.height / 2), radius: min(s.width, s.height) / 2 - 3, Ring.Life(), fine: false) }
    }
}
