import Polymer

/// What an instrument can see while it plays.
struct Context {
    var sr: Double, tempo: Double
    var sample: Break?
    /// Differs from voice to voice, so they never line up.
    var seed = 0.05
}

/// One sounding note.
protocol Sounding {
    init()
    var on: Bool { get }
    /// Samples until the note is let go.
    var left: Double { get set }
    /// Memory it needs, taken before it reaches the audio thread and given back after.
    mutating func prepare(_ sr: Double)
    mutating func free()
    mutating func start(_ k: Buffer, _ e: Event, _ samples: Double, _ c: Context)
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context)
}
extension Sounding {
    var left: Double { get { 0 } set {} }
    mutating func prepare(_ sr: Double) {}
    mutating func free() {}
}

/// The sound of one track. Made and freed by the main actor, played by the audio thread.
class Instrument: @unchecked Sendable {
    func start(_ k: Buffer, _ e: Event, _ samples: Double, _ c: Context) {}
    func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {}
    /// Lets one pitch go, or all of them.
    func lift(_ pitch: Double?) {}

    static func make(_ kind: Kind, _ sr: Double) -> Instrument {
        switch kind {
        case .kick: Bank<Kick>(1, sr)
        case .snare: Bank<Snare>(1, sr)
        case .clap: Bank<Clap>(1, sr)
        case .hats: Bank<Hat>(1, sr)
        case .perc: Bank<Perc>(4, sr)
        case .breaks: Bank<Chopper>(1, sr)
        case .sub: Bank<Sub>(1, sr)
        case .reese: Bank<Reese>(1, sr)
        case .acid: Bank<Acid>(1, sr)
        case .growl: Bank<Growl>(1, sr)
        case .chords: Bank<Chord>(12, sr)
        case .lead: Bank<Bell>(8, sr)
        case .hoover: Bank<Hoover>(6, sr)
        case .string: Bank<Pluck>(8, sr)
        case .siren: Bank<Siren>(1, sr)
        case .voice: Bank<Singer>(6, sr)
        case .grains: Bank<Grains>(6, sr)
        case .metal: Bank<Metal>(6, sr)
        case .bounce: Bank<Bounce>(5, sr)
        case .chaos: Bank<Chaos>(1, sr)
        }
    }
}

/// A fixed number of voices of one sort; a new note takes a free one, or the one nearest its end.
final class Bank<V: Sounding>: Instrument, @unchecked Sendable {
    private let voices: UnsafeMutablePointer<V>, pitches: UnsafeMutablePointer<Double>, count: Int
    init(_ count: Int, _ sr: Double) {
        self.count = count
        voices = .allocate(capacity: count); voices.initialize(repeating: V(), count: count)
        pitches = .allocate(capacity: count); pitches.initialize(repeating: -1, count: count)
        for i in 0..<count { voices[i].prepare(sr) }
    }
    deinit { for i in 0..<count { voices[i].free() }; voices.deinitialize(count: count); voices.deallocate(); pitches.deallocate() }

    override func start(_ k: Buffer, _ e: Event, _ samples: Double, _ c: Context) {
        var best = 0
        for i in 0..<count { if !voices[i].on { best = i; break }; if voices[i].left < voices[best].left { best = i } }
        var c = c; c.seed = Double(best) * 0.137 + 0.05
        pitches[best] = e.pitch
        voices[best].start(k, e, samples, c)
    }
    override func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        for i in 0..<count where voices[i].on { voices[i].render(l, r, n, k, c) }
    }
    override func lift(_ pitch: Double?) {
        for i in 0..<count where voices[i].on && (pitch == nil || pitches[i] == pitch) { voices[i].left = min(voices[i].left, 1) }
    }
}

// The first instruments, fitted to the rack.
extension Kick: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(k, e.velocity, c.sr) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n) }
}
extension Snare: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(k, e.velocity, e.pitch, c.sr) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n) }
}
extension Hat: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(k, e.velocity, open: e.style == 1, c.sr) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n) }
}
extension Chopper: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        guard let b = c.sample else { return }
        start(k, e, samples: s, breakFrames: Double(b.frames), tempoRate: c.tempo / (60 * b.beats * c.sr / Double(b.frames)), c.sr)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        guard let b = c.sample else { on = false; return }
        render(l, r, n, b.data, b.frames)
    }
}
extension Sub: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(k, e, s, c.sr) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n, k) }
}
extension Growl: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(e, s, c.sr) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n, k, beats: c.tempo / 60 / c.sr) }
}
extension Chord: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(e, s, c.sr, seed: c.seed) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n, k) }
}
extension Bell: Sounding {
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) { start(e, s, c.sr, side: Int(c.seed * 7.3) & 1 == 0 ? 0 : 1) }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) { render(l, r, n, k) }
}

/// Hands: short bursts of noise that never land together, then the room.
struct Clap: Sounding {
    var on = false, t = 0.0, tail = 0.0, gap = 0.0, hands = 4, vel = 0.0, tailFall = 0.0, drive = 1.0, width = 0.0, g = 0.0
    var a = Noise(s: 31), b = Noise(s: 77), fl = Filter(), fr = Filter()
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        on = true; t = 0; tail = 1; vel = e.velocity
        gap = (0.004 + k[1] * k[1] * 0.045) * c.sr; hands = 2 + Int(k[5] * 4.99)
        tailFall = fall(0.07 + k[2] * k[2] * 0.9, c.sr); drive = 1 + k[3] * 5; width = k[4]
        g = Filter.g(hertz(k[0], 600, 3200) * Math.exp((e.pitch - 60) * 0.03), c.sr)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let last = gap * Double(hands - 1), trim = 2.4 / (0.5 + 0.5 * drive) * vel
        for i in 0..<n {
            let x = a.next(), y = b.next()
            // The gaps shrink a little, as real hands gather.
            let h = t < last ? (t / gap) : 0, w = t < last ? 1 - (h - h.rounded(.down)) : tail
            if t >= last { tail *= tailFall }
            fl.run(x, g, 0.6); fr.run(lerp(x, y, width), g, 0.6)
            let v = w * w * min(1, t / 12)
            l[i] += soft((fl.band + fl.high * 0.12) * v * drive) * trim; r[i] += soft((fr.band + fr.high * 0.12) * v * drive) * trim
            t += 1
        }
        if tail < 0.0005 { on = false }
    }
}

/// Tuned percussion: a falling tone, bent by another, with a puff of noise.
struct Perc: Sounding {
    var on = false, left = 0.0, p = 0.0, m = 0.0, f = 0.0, bend = 0.0, bendFall = 0.0, amp = 0.0, ampFall = 0.0, puff = 0.0, vel = 0.0, t = 0.0, side = 0.5, noise = Noise(s: 5), filter = Filter()
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        on = true; left = s; p = 0; m = 0; t = 0; amp = 1; puff = 1; vel = e.velocity; f = pitchHz(e.pitch)
        bend = k[0] * k[0] * 9; bendFall = fall(0.03 + k[0] * 0.14, c.sr); ampFall = fall(0.05 + k[1] * k[1] * 1.3, c.sr)
        side = 0.5 + (Int(c.seed * 100) & 1 == 0 ? 0.42 : -0.42) * k[5]; noise.s = UInt32(c.seed * 90000) | 1
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let depth = k[2] * k[2] * 1.4, drive = 1 + k[4] * 5, trim = vel * 0.8 / soft(drive * 0.8), g = Filter.g(min(f * 6, 9000), c.sr), noisy = k[3] * 1.4, puffFall = fall(0.05 + k[1] * 0.1, c.sr)
        for i in 0..<n {
            let d = f * (1 + bend) / c.sr; bend *= bendFall
            p += d; m += d * 1.414; t += 1
            filter.run(noise.next(), g, 0.8)
            let x = soft((sine(p + sine(m) * depth * amp) * amp + filter.band * noisy * puff) * drive) * trim * min(1, t / 16)
            amp *= ampFall; puff *= puffFall
            l[i] += x * (1 - side) * 1.6; r[i] += x * side * 1.6
        }
        if amp < 0.0005 { on = false }
    }
}

/// Four detuned saws through a phaser: the bass under every jungle record.
struct Reese: Sounding {
    var on = false, left = 0.0, f = 55.0, target = 55.0, amp = 0.0, vel = 0.0, p = 0.0, sweep = 0.0
    var a = Saw(p: 0.1), b = Saw(p: 0.43), c = Saw(p: 0.67), d = Saw(p: 0.9), fl = Filter(), fr = Filter(), hl = Filter(), hr = Filter(), x = SIMD8<Double>(repeating: 0)
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        target = pitchHz(e.pitch); vel = e.velocity; if !on { f = target; p = 0 }; on = true; left = s
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ ctx: Context) {
        let sr = ctx.sr, slide = 1 - fall(0.004 + k[4] * k[4] * 0.6, sr), spread = 0.002 + k[0] * k[0] * 0.03, drive = 1 + k[3] * 6
        let cut = Filter.g(hertz(k[2], 160, 7000), sr), low = Filter.g(95, sr), trim = 0.5 / (0.6 + 0.4 * drive), wet = k[1]
        sweep += Double(n) / sr * (0.07 + k[1] * 0.35)
        // One coefficient a block for each side of the phaser; the sides move apart.
        func coefficient(_ s: Double) -> Double { let g = Filter.g(hertz(0.5 + 0.5 * sine(s), 180, 3600), sr); return (g - 1) / (g + 1) }
        let ka = coefficient(sweep), kb = coefficient(sweep + 0.3)
        for i in 0..<n {
            f += (target - f) * slide
            let u = f / sr
            p += u; left -= 1
            amp += ((left > 0 ? 1 : 0) - amp) * (left > 0 ? 0.004 : 0.002)
            let mid = a.next(u) + d.next(u * 0.5) * 0.5, y = b.next(u * (1 + spread)), z = c.next(u * (1 - spread))
            fl.run((mid * 0.6 + y) * 0.5, cut, 0.9); fr.run((mid * 0.6 + z) * 0.5, cut, 0.9)
            var s = fl.low, t = fr.low
            for j in 0..<4 { let v = ka * s + x[j]; x[j] = s - ka * v; s = v }
            for j in 4..<8 { let v = kb * t + x[j]; x[j] = t - kb * v; t = v }
            hl.run(soft((fl.low - s * wet) * drive), low, 1.4); hr.run(soft((fr.low - t * wet) * drive), low, 1.4)
            let e = amp * vel, deep = soft(sine(p) * 1.3) * k[5] * 0.5
            l[i] += (deep + hl.high * trim) * e; r[i] += (deep + hr.high * trim) * e
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// One oscillator, a filter that screams, and notes that slide.
struct Acid: Sounding {
    var on = false, left = 0.0, f = 110.0, target = 110.0, slide = 1.0, amp = 0.0, env = 0.0, envFall = 0.0, vel = 0.0, saw = Saw(), p = 0.0, a = Filter(), b = Filter(), hp = Filter()
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        let sliding = e.style == 1 && on
        target = pitchHz(e.pitch); slide = sliding ? 1 - fall(0.09, c.sr) : 0.05
        if !sliding { env = 0.55 + 0.45 * e.velocity; envFall = fall((0.08 + k[3] * k[3] * 1.8) * (1.3 - 0.5 * e.velocity), c.sr) }
        if !on { f = target }
        vel = 0.5 + 0.5 * e.velocity; on = true; left = s + (sliding ? 0 : 0.006 * c.sr)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let ring = 1.25 - k[1] * 1.17, drive = 1 + k[4] * k[4] * 12, trim = 0.27 / (0.6 + 0.4 * soft(drive)), low = Filter.g(60, c.sr)
        var i = 0
        while i < n {
            let e = min(n, i + 16), g = Filter.g(min(hertz(min(k[0] * 0.75 + env * k[2] * 0.75, 1.1), 90, 9000), 14000), c.sr)
            for j in i..<e {
                f += (target - f) * slide; left -= 1; env *= envFall
                amp += ((left > 0 ? 1 : 0) - amp) * 0.012
                let d = f / c.sr
                p += d; if p >= 1 { p -= 1 }
                // The square is a saw minus itself half a turn later.
                let s = saw.next(d), x = lerp(s, soft((p < 0.5 ? 1 : -1) - s * 0.15), k[5])
                a.run(x * 0.7, g, 1.1); b.run(soft(a.low * 1.2), g, ring)
                hp.run(soft(b.low * drive), low, 1.4)
                let v = hp.high * amp * vel * trim
                l[j] += v; r[j] += v
            }
            i = e
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// Pulses and saws an octave apart that fall into the note from above and never sit still.
struct Hoover: Sounding {
    var on = false, left = 0.0, f = 0.0, bend = 0.0, amp = 0.0, vel = 0.0, t = 0.0, a = Saw(), b = Saw(), c = Saw(), d = Saw(), q = 0.0, fl = Filter(), fr = Filter()
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ ctx: Context) {
        on = true; left = s; f = pitchHz(e.pitch); vel = e.velocity; bend = k[1]; amp = 0; t = 0
        a.p = ctx.seed; b.p = (ctx.seed * 3.1).truncatingRemainder(dividingBy: 1); c.p = (ctx.seed * 5.7).truncatingRemainder(dividingBy: 1); d.p = 0.3; q = ctx.seed
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ ctx: Context) {
        let sr = ctx.sr, up = 1 - fall(0.005 + k[4] * k[4] * 1.2, sr), down = fall(0.18, sr), spread = 0.003 + k[0] * 0.02, back = fall(0.12 + k[1] * 0.45, sr), cut = Filter.g(hertz(k[2], 500, 13000), sr)
        // The pulse: two copies of one saw, their distance swept by a slow wave.
        let lfo = sine(t / sr * 3.1 + q), swing = 1 + lfo * 0.006 * (0.3 + k[0])
        for i in 0..<n {
            bend *= back; left -= 1; t += 1
            if left > 0 { amp += (1.02 - amp) * up } else { amp *= down }
            let u = f * swing * Math.exp(bend * 1.1) / sr
            let s = a.next(u), v = b.next(u * (1 + spread)), w = c.next(u * (1 - spread * 0.8)), x = d.next(u * 0.5)
            let pulse = s - v, deep = x * k[5] * 0.9
            fl.run(pulse * 0.55 + w * 0.35 + deep * 0.6, cut, 0.8); fr.run(pulse * 0.55 * (1 - k[3] * 1.6) + (w * (1 - k[3]) + s * k[3]) * 0.35 + deep * 0.6, cut, 0.8)
            let g = min(amp, 1) * vel * 0.27
            l[i] += soft(fl.low * 1.5) * g; r[i] += soft(fr.low * 1.5) * g
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// A string: a burst of noise running around a loop as long as its pitch.
struct Pluck: Sounding {
    private static let size = 8192
    var on = false, left = 0.0, line: Buffer?, at = 0, length = 100.0, slack = 0.0, dull = 0.0, vel = 0.0, stiff = SIMD4<Double>(repeating: 0), burst = 0.0, tone = 0.0, level = 0.0, noise = Noise(), dc = 0.0, body1 = Filter(), body2 = Filter(), pan = 0.5
    mutating func prepare(_ sr: Double) { line = .allocate(capacity: Self.size); line!.initialize(repeating: 0, count: Self.size) }
    mutating func free() { line?.deallocate() }
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        length = min(c.sr / pitchHz(e.pitch), Double(Self.size - 8)); burst = length; left = s; vel = e.velocity; slack = k[3]; level = 1; on = true
        noise.s = UInt32(c.seed * 50000) | 1; tone = 0; pan = 0.35 + 0.3 * (c.seed * 5).truncatingRemainder(dividingBy: 1)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        guard let line else { return }
        let ring = left > 0 ? 0.2 + k[1] * k[1] * 9 : 0.25, loss = Math.exp(-6.9 * length / (ring * c.sr)), damp = 0.25 + k[0] * 0.72
        let stiffness = -k[2] * 0.82, own = length - 1 - (1 - damp) / damp - 4 * (1 - stiffness) / (1 + stiffness)
        // Above a certain stiffness high notes have no room left for it.
        let real = own > 4, wait = real ? own : length - 1 - (1 - damp) / damp, a = real ? stiffness : 0
        let g1 = Filter.g(210, c.sr), g2 = Filter.g(480, c.sr), drive = 1 + k[5] * 6, trim = 1.35 / (0.5 + 0.5 * drive)
        var top = 0.0
        for i in 0..<n {
            slack *= 0.99994; left -= 1
            var back = Double(at) - wait * (1 - slack * 0.06 * (1 + sine(Double(at) / Double(Self.size)))); while back < 0 { back += Double(Self.size) }
            let j = Int(back), f = back - Double(j)
            var x = lerp(line[j & (Self.size - 1)], line[(j + 1) & (Self.size - 1)], f)
            dull += (x - dull) * damp; x = dull
            if real { for q in 0..<4 { let v = a * x + stiff[q]; stiff[q] = x - a * v; x = v } }
            x *= loss
            if burst > 0 { burst -= 1; tone += (noise.next() - tone) * (0.12 + 0.88 * k[0] * vel); x += tone * vel }
            line[at] = x + 1e-18; at = (at + 1) & (Self.size - 1)
            dc += (x - dc) * 0.002; x -= dc
            body1.run(x, g1, 0.3); body2.run(x, g2, 0.3)
            let y = soft((x + (body1.band + body2.band) * k[4] * 0.7) * drive) * trim
            l[i] += y * (1 - pan) * 1.6; r[i] += y * pan * 1.6; top = max(top, abs(x))
        }
        level = top
        if burst <= 0, level < 0.0004 { on = false; line.update(repeating: 0, count: Self.size); dull = 0; stiff = .init(repeating: 0) }
    }
}

/// A dub siren: one loud wave and the hand that sweeps it.
struct Siren: Sounding {
    var on = false, left = 0.0, f = 0.0, target = 0.0, p = 0.0, age = 0.0, amp = 0.0, vel = 0.0, style = 0, filter = Filter()
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        target = pitchHz(e.pitch); if !on { f = target; p = 0 }; vel = e.velocity; style = Int(e.style); age = 0; on = true; left = s
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let rate = [0.5, 1, 2, 3, 4, 6, 8, 12][Int(k[0] * 7.99)] * c.tempo / 60 / c.sr, slide = 1 - fall(0.004 + k[4] * 0.5, c.sr), cut = Filter.g(hertz(k[3], 500, 11000), c.sr), drive = 1 + k[5] * 6, trim = 0.21 / (0.6 + 0.4 * soft(drive))
        for i in 0..<n {
            f += (target - f) * slide; left -= 1; age += rate
            amp += ((left > 0 ? 1 : 0) - amp) * 0.006
            let u = age - age.rounded(.down)
            let w = switch style { case 1: u * 2 - 1; case 2: 1 - u * 2; case 3: (u * 4).rounded(.down) / 1.5 - 1; default: sine(age) }
            p += f * (1 + w * k[1] * 0.75) / c.sr; if p >= 1 { p -= 1 }
            let round = sine(p), square = soft(round * 9)
            filter.run(lerp(round, square, k[2]), cut, 0.5)
            let v = soft(filter.low * drive) * amp * vel * trim
            l[i] += v; r[i] += v
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// A throat with five resonances that glide from one vowel to another.
struct Singer: Sounding {
    var on = false, left = 0.0, f = 0.0, amp = 0.0, vel = 0.0, age = 0.0, from = 0, to = 0, q = 0.0, a = Saw(), b = Saw(), c = Saw(), noise = Noise(), tilt = 0.0, tilt2 = 0.0
    var f1 = Filter(), f2 = Filter(), f3 = Filter(), f4 = Filter(), pan = 0.5
    //                         ah                   eh                   ee                   oh                   oo
    private static let first = (730.0, 530.0, 280.0, 480.0, 310.0), second = (1130.0, 1840.0, 2400.0, 850.0, 760.0), third = (2500.0, 2550.0, 3100.0, 2500.0, 2300.0)
    @inline(__always) private static func at(_ t: (Double, Double, Double, Double, Double), _ i: Int) -> Double { switch i { case 0: t.0; case 1: t.1; case 2: t.2; case 3: t.3; default: t.4 } }
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ ctx: Context) {
        on = true; left = s; f = pitchHz(e.pitch); vel = e.velocity; amp = 0; age = 0; q = ctx.seed; pan = 0.5 + (ctx.seed - 0.4) * 0.6 * k[4]
        switch e.style { case 0: (from, to) = (0, 0); case 1: (from, to) = (1, 1); case 2: (from, to) = (2, 2); case 3: (from, to) = (3, 3); case 4: (from, to) = (4, 4); case 5: (from, to) = (2, 0); case 6: (from, to) = (4, 0); default: (from, to) = (3, 2) }
        a.p = q; b.p = (q * 4.7).truncatingRemainder(dividingBy: 1); c.p = (q * 2.9).truncatingRemainder(dividingBy: 1); noise.s = UInt32(q * 70000) | 1
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ ctx: Context) {
        let sr = ctx.sr, up = 1 - fall(0.008 + k[5] * k[5] * 1.8, sr), down = fall(0.16, sr), size = Math.exp((0.5 - k[0]) * 0.9), spread = 0.001 + k[4] * 0.009
        let u = 1 - fall(0.04 + (1 - k[1]) * 0.9, sr / Double(n))
        age += (1 - age) * u                             // the mouth arrives quickly, then settles
        func g(_ t: (Double, Double, Double, Double, Double)) -> Double { Filter.g(lerp(Self.at(t, from), Self.at(t, to), age) * size, sr) }
        let g1 = g(Self.first), g2 = g(Self.second), g3 = g(Self.third), g4 = Filter.g(min(3700 * size, 12000), sr), breath = k[2] * k[2] * 1.3
        q += Double(n) / sr * 5.4
        let vib = 1 + sine(q) * k[3] * 0.014, d = f * vib / sr
        for i in 0..<n {
            left -= 1
            if left > 0 { amp += (1.02 - amp) * up } else { amp *= down }
            let s = a.next(d) + (b.next(d * (1 + spread)) + c.next(d * (1 - spread))) * k[4]
            tilt += (s - tilt) * 0.3; tilt2 += (tilt - tilt2) * 0.5
            let x = tilt2 * (1 - k[2] * 0.6) * 0.6 + noise.next() * breath * 0.35
            f1.run(x, g1, 0.11); f2.run(x, g2, 0.08); f3.run(x, g3, 0.07); f4.run(x, g4, 0.09)
            let v = soft((f1.band + f2.band * 0.75 + f3.band * 0.42 + f4.band * 0.25) * 1.1) * min(amp, 1) * vel * 0.31
            l[i] += v * (1 - pan) * 2; r[i] += v * pan * 2
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// Pieces of a recording, started at the speed of the note's own pitch. Small pieces fuse into
/// a tone with the colour of the drums in it; large ones become a cloud.
struct Grains: Sounding {
    struct Grain { var on = false, at = 0.0, rate = 1.0, t = 0.0, length = 1.0, pan = 0.5 }
    var on = false, left = 0.0, f = 0.0, amp = 0.0, vel = 0.0, clock = 1.0, age = 0.0, dice = Noise(), g = (Grain(), Grain(), Grain(), Grain()), next = 0, fl = Filter(), fr = Filter(), loud = 0.0, restL = 0.0, restR = 0.0
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        loud = 0.02; restL = 0; restR = 0; on = true; left = s; f = pitchHz(e.pitch); vel = e.velocity; amp = 0; clock = 1; age = 0; dice.s = UInt32(c.seed * 60000) | 1; g = (Grain(), Grain(), Grain(), Grain())
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        guard let b = c.sample, b.frames > 4096 else { on = false; return }
        // Halving the speed keeps the note: the pieces stay in step with its pitch.
        let octaves = Int(k[1] * 6.99), every = f / Double(1 << octaves) / c.sr, length = 2 / every
        var rate = f / 261.63; while rate > 1.6 { rate /= 2 }; while rate < 0.6 { rate *= 2 }
        let cut = Filter.g(hertz(k[5], 400, 15000), c.sr), frames = Double(b.frames), down = fall(0.25, c.sr), settle = min(f / c.sr, 0.1)
        @inline(__always) func play(_ x: inout Grain, _ a: inout Double, _ d: inout Double) {
            guard x.on else { return }
            let w = sine(x.t / x.length * 0.5), j = Int(x.at), h = x.at - Double(j)
            if j >= 0, j + 1 < b.frames {
                let e = w * w
                a += lerp(b.data[j * 2], b.data[j * 2 + 2], h) * e * (1 - x.pan); d += lerp(b.data[j * 2 + 1], b.data[j * 2 + 3], h) * e * x.pan
            }
            x.at += x.rate; x.t += 1; if x.t >= x.length { x.on = false }
        }
        for i in 0..<n {
            left -= 1; age += 1
            if left > 0 { amp += (1 - amp) * 0.0012 } else { amp *= down }
            clock += every
            if clock >= 1 {
                clock -= 1
                let spray = dice.next() * k[2] * k[2] * k[2] * 0.2, side = 0.5 + dice.next() * 0.45 * k[2], turned = abs(dice.next()) < k[4]
                var at = (k[0] * 0.95 + age / c.sr * k[3] * k[3] * 0.12 + spray).truncatingRemainder(dividingBy: 0.96); if at < 0 { at += 0.96 }
                let x = Grain(on: true, at: at * frames + (turned ? length * rate : 0), rate: turned ? -rate : rate, t: 0, length: length, pan: side)
                switch next { case 0: g.0 = x; case 1: g.1 = x; case 2: g.2 = x; default: g.3 = x }
                next = (next + 1) & 3
            }
            var a = 0.0, d = 0.0
            play(&g.0, &a, &d); play(&g.1, &a, &d); play(&g.2, &a, &d); play(&g.3, &a, &d)
            fl.run(a, cut, 1); fr.run(d, cut, 1)
            // A quiet corner of the recording is brought up, so every position is playable.
            // A piece this small is often mostly offset, which would be brought up instead of the sound.
            restL += (fl.low - restL) * settle; restR += (fr.low - restR) * settle
            let x = fl.low - restL, y = fr.low - restR
            loud += (x * x + y * y - loud) * 0.0006
            let v = amp * vel * 0.36, lift = min(0.42 / (loud + 1e-10).squareRoot(), 160)
            l[i] += soft(x * lift) * v; r[i] += soft(y * lift) * v
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// Eight resonances struck or bowed. The material moves them from a harp to a bell to a sheet of steel.
struct Metal: Sounding {
    var on = false, left = 0.0, f = 0.0, vel = 0.0, t = 0.0, phase = SIMD8<Double>(repeating: 0), level = SIMD8<Double>(repeating: 0), falls = SIMD8<Double>(repeating: 0), ratio = SIMD8<Double>(repeating: 1), bow = 0.0, rub = Noise(), slow = 0.0, warp = 0.0
    private static let sets: [SIMD8<Double>] = [
        SIMD8(1, 2, 3, 4, 5, 6, 7, 8), SIMD8(1, 2.76, 5.4, 8.93, 13.34, 18.6, 24.8, 31.9), SIMD8(0.5, 1, 1.19, 1.5, 2, 2.51, 3.01, 4.17), SIMD8(1, 1.41, 1.73, 2.33, 2.91, 3.67, 4.31, 5.19),
    ]
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        on = true; left = s; f = pitchHz(e.pitch); vel = e.velocity; t = 0; bow = 0; warp = k[3]; rub.s = UInt32(c.seed * 40000) | 1
        let x = k[0] * 2.999, i = Int(x), h = x - Double(i)
        ratio = Metal.sets[i] * (1 - h) + Metal.sets[i + 1] * h
        for j in 0..<8 {
            let hard = Math.exp(-Double(j) * (1.5 - k[1] * 1.4))
            level[j] = f * ratio[j] < c.sr * 0.42 ? hard : 0; phase[j] = 0
            falls[j] = fall((0.15 + k[2] * k[2] * 9) / (1 + Double(j) * 0.35), c.sr)
        }
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let stop = left > 0 || k[2] > 0.6 ? 1.0 : fall(0.5, c.sr), width = k[5] * 0.5, bowed = k[4]
        warp *= fall(1.2, c.sr / Double(n)); slow += Double(n) / c.sr
        var step = SIMD8<Double>(repeating: 0)
        // Warping bends every resonance its own way, then lets it swing back.
        for j in 0..<8 { step[j] = f * ratio[j] * (1 + sine(slow * (1.3 + Double(j) * 0.37)) * warp * 0.09 * (j & 1 == 0 ? 1 : -1)) / c.sr }
        for i in 0..<n {
            left -= 1; t += 1
            bow += ((left > 0 ? bowed : 0) - bow) * 0.00012
            var a = 0.0, b = 0.0
            for j in 0..<8 {
                phase[j] += step[j]; if phase[j] >= 1 { phase[j] -= 1 }
                let v = sine(phase[j]) * (level[j] * (1 - bowed * 0.6) + bow * 0.35 / (1 + Double(j) * 0.6))
                level[j] *= falls[j] * stop
                let side = j & 1 == 0 ? width : -width
                a += v * (0.5 - side); b += v * (0.5 + side)
            }
            let grit = 1 + rub.next() * bow * 0.35, e = vel * min(1, t / 10) * 0.55
            l[i] += soft(a * grit) * e; r[i] += soft(b * grit) * e
        }
        if left <= 0, bow < 0.0005, level.max() < 0.0005 { on = false }
    }
}

/// A ball let go when the note starts. Falling, it bounces ever faster; rising, the film runs backwards.
struct Bounce: Sounding {
    var on = false, left = 0.0, f = 0.0, vel = 0.0, wait = 0.0, gap = 0.0, hit = 0, p = 0.0, m = 0.0, amp = 0.0, loud = 0.0, side = 0.5, rising = false, top = 0.0, noise = Noise(s: 9)
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        on = true; left = s; f = pitchHz(e.pitch); vel = e.velocity; hit = 0; wait = 0; amp = 0; rising = e.style == 1
        let high = 60 / c.tempo * c.sr * [0.25, 0.375, 0.5, 0.75, 1, 1.5][Int(k[0] * 5.99)]
        gap = rising ? max(high * 0.056, 0.0045 * c.sr) : high; top = high
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let keep = 0.55 + k[1] * 0.4, tone = k[2] * k[2] * 1.2, ampFall = fall(0.03 + k[4] * k[4] * 0.7, c.sr), least = 0.0045 * c.sr
        for i in 0..<n {
            if left > 0 {
                wait -= 1
                if wait <= 0 {
                    // Lower bounces are quieter, and each one can climb.
                    loud = rising ? min(1, 0.2 + Double(hit) * 0.05) : max(0.25, 1 - Double(hit) * 0.045)
                    f *= Math.exp((k[3] - 0.5) * 0.14); if f > 7000 || f < 30 { f = min(max(f, 30), 7000) }
                    p = 0; m = 0; amp = 1; wait = gap; gap = rising ? min(gap / keep, top) : max(gap * keep, least); hit += 1
                    side = 0.5 + (hit & 1 == 0 ? 0.45 : -0.45) * k[5]
                }
            }
            left -= 1
            p += f * (1 + amp * amp * 0.5) / c.sr; m += f * 2.41 / c.sr
            let v = (sine(p + sine(m) * tone * amp) + noise.next() * amp * amp * 0.12) * amp * loud * vel * 1.05
            amp *= ampFall
            l[i] += v * (1 - side) * 1.6; r[i] += v * side * 1.6
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// Two oscillators, each bending the other. Somewhere along the first knob they stop agreeing.
struct Chaos: Sounding {
    var on = false, left = 0.0, f = 0.0, target = 0.0, p = 0.0, q = 0.0, x = 0.0, y = 0.0, amp = 0.0, vel = 0.0, age = 0.0, fl = Filter(), fr = Filter(), hl = Filter(), hr = Filter()
    mutating func start(_ k: Buffer, _ e: Event, _ s: Double, _ c: Context) {
        target = pitchHz(e.pitch); vel = e.velocity; if !on { f = target; p = 0; q = 0 }; on = true; left = s
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, _ c: Context) {
        let ratios = [0.5, 1, 1.5, 2, 3, 3.5, 5, 7.03], slide = 1 - fall(0.004 + k[5] * k[5] * 0.6, c.sr), cut = Filter.g(hertz(k[3], 250, 14000), c.sr), low = Filter.g(70, c.sr)
        age += Double(n) / c.sr
        let u = k[1] * 6.999, ratio = lerp(ratios[Int(u)], ratios[Int(u) + 1], max(0, (u - Double(Int(u)) - 0.7) / 0.3))
        let wander = 1 + k[4] * 0.6 * sine(age * 0.7) * sine(age * 1.13 + 0.2), bend = k[0] * k[0] * 0.95 * wander, fold = 1 + k[2] * k[2] * 5
        for i in 0..<n {
            f += (target - f) * slide; left -= 1
            amp += ((left > 0 ? 1 : 0) - amp) * 0.005
            let d = f / c.sr
            p += d; if p >= 1 { p -= 1 }
            q += d * ratio; if q >= 1 { q -= 1 }
            // Averaging with the last sample keeps the loop from ringing at the sample rate.
            let a = sine(p + y * bend), b = sine(q + (a + x) * 0.5 * bend * 1.3)
            y = (y + b) * 0.5; x = a
            fl.run(sine((a + b * 0.4) * 0.25 * fold), cut, 0.7); fr.run(sine((a - b * 0.4) * 0.25 * fold), cut, 0.7)
            hl.run(fl.low, low, 1.4); hr.run(fr.low, low, 1.4)
            let e = amp * vel * 0.34
            l[i] += hl.high * e; r[i] += hr.high * e
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

/// The insert effect of one slot.
struct Mangler {
    private static let size = 16384
    var phase = 0.0, hold = 0.0, heldL = 0.0, heldR = 0.0, at = 0, dampL = 0.0, dampR = 0.0, gate = 1.0, jump = 0, piece = 0, dice = Noise(s: 71), dcL = 0.0, dcR = 0.0
    let left: Buffer, right: Buffer
    init() { left = .allocate(capacity: Self.size); right = .allocate(capacity: Self.size); left.initialize(repeating: 0, count: Self.size); right.initialize(repeating: 0, count: Self.size) }
    func free() { left.deallocate(); right.deallocate() }

    mutating func run(_ l: Buffer, _ r: Buffer, _ n: Int, _ kind: Int, _ amount: Double, beat: Double, tempo: Double, root: Double, _ sr: Double) {
        switch Insert(rawValue: kind) ?? .none {
        case .none: break
        case .fold:
            let g = 0.25 + amount * amount * 2.2, trim = 0.55 / (0.6 + amount * 0.7)
            for i in 0..<n { l[i] = sine(l[i] * g) * trim; r[i] = sine(r[i] * g) * trim }
        case .ring:
            let d = pitchHz(36 + root + (amount * 4).rounded(.down) * 12 + (amount * 4 - (amount * 4).rounded(.down)) * 12) / sr
            for i in 0..<n { phase += d; if phase >= 1 { phase -= 1 }; let m = sine(phase) * 1.25; l[i] *= m; r[i] *= m }
        case .comb:
            let time = min(sr / pitchHz(36 + root), Double(Self.size - 4)), back = 0.4 + amount * 0.55, wait = Int(time)
            for i in 0..<n {
                let j = (at - wait) & (Self.size - 1)
                dampL += (left[j] - dampL) * 0.55; dampR += (right[j] - dampR) * 0.55
                let a = l[i] + dampL * back, b = r[i] + dampR * back
                left[at] = soft(a * 0.8) * 1.25 + 1e-18; right[at] = soft(b * 0.8) * 1.25 + 1e-18; at = (at + 1) & (Self.size - 1)
                l[i] = a * (1 - amount * 0.45); r[i] = b * (1 - amount * 0.45)
            }
        case .crush:
            let step = 1 + amount * amount * 30, q = Math.exp((1 - amount) * 6.2) + 2
            for i in 0..<n {
                hold -= 1
                if hold <= 0 { hold += step; heldL = (l[i] * q).rounded() / q; heldR = (r[i] * q).rounded() / q }
                l[i] = heldL; r[i] = heldR
            }
        case .gate:
            let perSample = tempo / 60 / sr * 4, open = 0.85 - amount * 0.45
            for i in 0..<n {
                let u = beat * 4 + Double(i) * perSample, x = u - u.rounded(.down)
                gate += ((x < open ? 1 : 1 - amount) - gate) * 0.006
                l[i] *= gate; r[i] *= gate
            }
        case .smear:
            let grain = Int(sr * 60 / tempo / 8), most = Self.size / max(1, grain)
            for i in 0..<n {
                left[at] = l[i]; right[at] = r[i]
                if piece <= 0 { piece = grain; jump = abs(dice.next()) < amount ? min(most - 1, 1 + Int(abs(dice.next()) * 3)) * grain : 0 }
                piece -= 1
                if jump > 0 {
                    let edge = min(1, Double(min(piece, grain - piece)) / 120), j = (at - jump) & (Self.size - 1)
                    l[i] = left[j] * edge; r[i] = right[j] * edge
                }
                at = (at + 1) & (Self.size - 1)
            }
        }
        // Lopsided waves push the speaker to one side; this lets it back.
        for i in 0..<n { dcL += (l[i] - dcL) * 0.0009; dcR += (r[i] - dcR) * 0.0009; l[i] -= dcL; r[i] -= dcR }
    }
}
