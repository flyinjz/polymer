import Polymer

// Building blocks and instruments. All of it runs on the audio thread: plain values,
// no allocation. `n` frames at a time, at most `Engine.block`.

typealias Buffer = UnsafeMutablePointer<Double>

/// Sine of a phase in turns, good to about 1e-4: ample for oscillators, and cheap.
@inline(__always) func sine(_ phase: Double) -> Double {
    let x = phase - phase.rounded(.down)
    let y = x < 0.5 ? x : 1 - x                         // 0...0.5, sign handled below
    let z = 0.25 - abs(y - 0.25)                        // 0...0.25
    let t = z * 6.283185307179586, t2 = t * t
    let s = t * (1 - t2 * (0.16666666 - t2 * (0.00833333 - t2 * 0.000198)))
    return x < 0.5 ? s : -s
}
/// Soft saturation, close to tanh and exactly ±1 at the ends.
@inline(__always) func soft(_ x: Double) -> Double {
    let v = min(max(x, -3), 3)
    return v * (27 + v * v) / (27 + 9 * v * v)
}
@inline(__always) func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
/// 20 Hz ... 20 kHz over 0...1, even to the ear.
@inline(__always) func hertz(_ v: Double, _ low: Double, _ high: Double) -> Double { low * Math.exp(v * Math.log(high / low)) }
@inline(__always) func pitchHz(_ p: Double) -> Double { 440 * Math.exp((p - 69) * 0.057762265046662105) }
/// The per-sample factor that falls by 60 dB in `seconds`.
@inline(__always) func fall(_ seconds: Double, _ sr: Double) -> Double { Math.exp(-6.907755 / max(1, seconds * sr)) }

/// Noise that costs one multiply.
struct Noise {
    var s: UInt32 = 0x1234_5678
    @inline(__always) mutating func next() -> Double {
        s = s &* 1664525 &+ 1013904223
        return Double(Int32(bitPattern: s)) * 4.656612873077393e-10
    }
}

/// A saw without the harsh fold-back of a plain ramp (polyBLEP).
struct Saw {
    var p = 0.0
    @inline(__always) mutating func next(_ dt: Double) -> Double {
        p += dt; if p >= 1 { p -= 1 }
        var v = 2 * p - 1
        if p < dt { let t = p / dt; v -= t + t - t * t - 1 } else if p > 1 - dt { let t = (p - 1) / dt; v -= t * t + t + t + 1 }
        return v
    }
}

/// A state-variable filter that stays put while its cutoff moves.
struct Filter {
    var a = 0.0, b = 0.0
    var low = 0.0, band = 0.0, high = 0.0
    @inline(__always) static func g(_ hz: Double, _ sr: Double) -> Double {
        let x = 3.141592653589793 * min(hz / sr, 0.3), x2 = x * x
        return x * (1 + x2 * (0.333333 + x2 * (0.133333 + x2 * (0.0539683 + x2 * 0.0218695))))
    }
    /// `k` is damping: 2 is none of its own voice, 0.1 rings.
    @inline(__always) mutating func run(_ x: Double, _ g: Double, _ k: Double) {
        let d = 1 / (1 + g * (g + k))
        high = (x - (g + k) * a - b) * d
        band = g * high + a
        low = g * band + b
        a = g * high + band
        b = g * band + low
    }
}

struct Kick {
    var on = false, t = 0.0, phase = 0.0, amp = 0.0, noise = Noise(), sr = 48000.0
    var base = 45.0, bend = 0.0, knock = 0.0, bendFall = 0.0, knockFall = 0.0, ampFall = 0.0, hold = 0.0, drive = 1.0, click = 0.0, vel = 0.0, weight = 0.0, fade = 0.0, last = 0.0

    mutating func start(_ k: Buffer, _ velocity: Double, _ sr: Double) {
        self.sr = sr; on = true; t = 0; phase = 0; amp = 1; vel = velocity
        fade = last                                      // what was ringing ends in a few samples, not at once
        base = 42 + k[0] * 22
        bend = base * (1.5 + k[1] * 3); knock = 900 + k[4] * 2600
        bendFall = fall(0.09 + k[1] * 0.08, sr); knockFall = fall(0.018, sr)
        ampFall = fall(0.14 + k[2] * 0.75, sr); hold = (0.02 + k[2] * 0.05) * sr
        drive = 1 + k[3] * 5; click = k[4]; weight = k[5]
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int) {
        guard on else { return }
        let trim = 1 / soft(drive) * vel * 0.8
        for i in 0..<n {
            phase += (base + bend + knock * click) / sr
            bend *= bendFall; knock *= knockFall
            var v = sine(phase)
            v += weight * 0.25 * sine(phase * 2) * amp
            v = soft(v * drive * amp) * trim
            if t < 220 { v += noise.next() * click * 0.22 * (1 - t / 220) * vel }
            v += fade; fade *= 0.97
            t += 1
            if t > hold { amp *= ampFall }
            l[i] += v; r[i] += v; last = v
        }
        if amp < 0.0005 { on = false; last = 0 }
    }
}

struct Snare {
    var on = false, t = 0.0, p1 = 0.0, p2 = 0.0, tone = 0.0, snap = 0.0, clap = 0.0, bend = 0.0
    var toneFall = 0.0, snapFall = 0.0, clapFall = 0.0, f = 190.0, vel = 0.0, mixTone = 0.0, mixSnap = 0.0, mixClap = 0.0, drive = 1.0, width = 0.0, sr = 48000.0
    var nl = Noise(s: 7), nr = Noise(s: 99), hl = Filter(), hr = Filter(), cl = Filter(), cr = Filter(), g = 0.0, gc = 0.0

    mutating func start(_ k: Buffer, _ velocity: Double, _ pitch: Double, _ sr: Double) {
        self.sr = sr; on = true; t = 0; p1 = 0; p2 = 0; tone = 1; snap = 1; clap = 1; bend = 1.4
        vel = velocity * (0.55 + 0.45 * velocity)
        f = (150 + k[0] * 110) * Math.exp((pitch - 60) * 0.0577)
        let size = 0.35 + 0.65 * velocity
        toneFall = fall((0.1 + k[2] * 0.22) * size, sr); snapFall = fall((0.1 + k[2] * 0.45) * size, sr); clapFall = fall((0.12 + k[2] * 0.35) * size, sr)
        mixTone = 0.85 - k[3] * 0.4; mixSnap = 0.25 + k[1] * 0.55; mixClap = k[3] * 1.5
        drive = 1 + k[4] * 3.5; width = k[5]
        g = Filter.g(900 + k[1] * 2600, sr); gc = Filter.g(1150 + k[0] * 700, sr)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int) {
        guard on else { return }
        let ms = sr / 1000, trim = 0.8 / soft(drive) * vel
        for i in 0..<n {
            p1 += f * (1 + bend) / sr; p2 += f * 1.58 * (1 + bend * 0.5) / sr
            bend *= 0.996
            let body = (sine(p1) + 0.55 * sine(p2)) * tone * mixTone
            let a = nl.next(), b = nr.next(), c = lerp(a, b, width)
            hl.run(a, g, 1.2); hr.run(c, g, 1.2)
            // Hands never land together: three short bursts, then the room.
            let m = t / ms, burst = m < 9 ? 1 - m / 9 : m < 19 ? 1 - (m - 9) / 10 : clap
            if m >= 19 { clap *= clapFall }
            cl.run(a, gc, 0.55); cr.run(c, gc, 0.55)
            let hit = min(1, t / 20)
            l[i] += soft((body + (hl.high * snap * mixSnap + cl.band * burst * mixClap) * hit) * drive) * trim
            r[i] += soft((body + (hr.high * snap * mixSnap + cr.band * burst * mixClap) * hit) * drive) * trim
            tone *= toneFall; snap *= snapFall; t += 1
        }
        if tone < 0.0005, snap < 0.0005, clap < 0.0005 { on = false }
    }
}

struct Hat {
    var on = false, amp = 0.0, ampFall = 0.0, p = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0), f = 0.0, metal = 0.0, vel = 0.0, width = 0.0, grit = 1.0, sr = 48000.0, t = 0.0
    var n1 = Noise(s: 3), n2 = Noise(s: 5), a = Filter(), b = Filter(), g = 0.0

    mutating func start(_ k: Buffer, _ velocity: Double, open: Bool, _ sr: Double) {
        self.sr = sr; on = true; amp = 1; t = 0
        vel = velocity * 0.68
        ampFall = fall(open ? 0.16 + k[5] * 0.6 : (0.03 + k[1] * 0.14) * (0.6 + 0.4 * velocity), sr)
        f = 330 + k[0] * 260; metal = k[2]; width = k[4]; grit = 1 + k[3] * 5
        g = Filter.g(5200 + k[0] * 4200, sr)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int) {
        guard on else { return }
        let d = f / sr
        @inline(__always) func square(_ x: inout Double, _ k: Double) -> Double { x += d * k; if x >= 1 { x -= 1 }; return x < 0.5 ? 1 : -1 }
        for i in 0..<n {
            let one = square(&p.0, 2) + square(&p.1, 3.03) + square(&p.2, 4.16), two = square(&p.3, 5.43) + square(&p.4, 6.79) + square(&p.5, 8.21)
            let w1 = n1.next(), w2 = n2.next()
            a.run(lerp(w1, (one + two) * 0.22, metal), g, 0.9)
            b.run(lerp(lerp(w1, w2, width), (one - two * (width * 2 - 1)) * 0.22, metal), g, 0.9)
            let e = amp * vel * min(1, t / 12) * 1.5
            l[i] += soft(a.high * grit) / (1 + (grit - 1) * 0.4) * e
            r[i] += soft(b.high * grit) / (1 + (grit - 1) * 0.4) * e
            amp *= ampFall; t += 1
        }
        if amp < 0.0005 { on = false }
    }
}

/// Plays slices of a drum break, and always sounds like a record: pitch follows tempo.
struct Chopper {
    var on = false, at = 0.0, rate = 1.0, left = 0.0, gate = 0.0, vel = 0.0, drive = 1.0, hold = 0.0, heldL = 0.0, heldR = 0.0, step = 1.0, bits = 0.0, width = 0.5
    var hl = Filter(), hr = Filter(), g = 0.0, tail = 0.0, fadeL = 0.0, fadeR = 0.0, lastL = 0.0, lastR = 0.0

    mutating func start(_ k: Buffer, _ e: Event, samples: Double, breakFrames: Double, tempoRate: Double, _ sr: Double) {
        guard breakFrames > 64 else { return }
        fadeL = lastL; fadeR = lastR
        let slice = breakFrames / 16
        on = true; gate = 0; vel = e.velocity
        rate = tempoRate * Math.exp((k[0] - 0.5) * 14 * 0.0577622650)
        at = e.pitch.rounded() * slice
        if e.twist == 1 { at += slice - 2; rate = -rate }
        left = samples
        tail = 1 - 1 / (sr * (0.004 + k[4] * 0.09))
        step = 1 + k[1] * k[1] * 9; bits = k[1]
        g = Filter.g(30 + k[2] * k[2] * 900, sr); drive = 1 + k[3] * 4; width = k[5]; hold = 0
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ data: UnsafePointer<Double>, _ frames: Int) {
        guard on else { return }
        let trim = 0.95 / (0.55 + 0.45 * drive) * vel
        for i in 0..<n {
            hold -= 1
            if hold <= 0 {
                hold += step
                let x = at.rounded(.down), j = Int(x), f = at - x
                if j >= 0, j + 1 < frames {
                    heldL = lerp(data[j * 2], data[j * 2 + 2], f); heldR = lerp(data[j * 2 + 1], data[j * 2 + 3], f)
                } else { heldL = 0; heldR = 0; left = 0 }
                if bits > 0.35 { let q = 400 - bits * 380; heldL = (heldL * q).rounded() / q; heldR = (heldR * q).rounded() / q }
            }
            at += rate
            left -= 1
            if left > 0 { gate += (1 - gate) * 0.03 } else { gate *= tail }
            hl.run(heldL, g, 1.4); hr.run(heldR, g, 1.4)
            let m = (hl.high + hr.high) * 0.5, s = (hl.high - hr.high) * width
            let a = soft((m + s) * drive) * gate * trim + fadeL, b = soft((m - s) * drive) * gate * trim + fadeR
            fadeL *= 0.96; fadeR *= 0.96
            l[i] += a; r[i] += b; lastL = a; lastR = b
        }
        if left <= 0, gate < 0.0005 { on = false; lastL = 0; lastR = 0 }
    }
}

struct Sub {
    var on = false, f = 55.0, target = 55.0, slide = 0.0, left = 0.0, amp = 0.0, env = 0.0, envFall = 0.0, vel = 0.0, sr = 48000.0
    var p = 0.0, s1 = Saw(), s2 = Saw(p: 0.37), s3 = Saw(p: 0.71), fl = Filter(), fr = Filter(), hl = Filter(), hr = Filter()

    mutating func start(_ k: Buffer, _ e: Event, _ samples: Double, _ sr: Double) {
        self.sr = sr
        target = pitchHz(e.pitch); vel = e.velocity
        slide = 1 - fall(0.004 + k[4] * k[4] * 0.5, sr)
        if !on { f = target; p = 0 }                     // starts at zero, so there is no click
        on = true; left = samples; env = 1; envFall = fall(0.08 + (1 - k[2]) * 0.6, sr)
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer) {
        guard on else { return }
        let spread = 0.0015 + k[5] * 0.012, top = k[0], drive = 1 + k[3] * 5
        let open = hertz(k[1], 90, 5200), cut = Filter.g(open * (1 + env * k[2] * 5), sr), hp = Filter.g(110, sr)
        let trim = 0.62 / (0.6 + 0.4 * drive)
        for i in 0..<n {
            f += (target - f) * slide
            let d = f / sr
            p += d; if p >= 1 { p -= 1 }
            left -= 1
            amp += ((left > 0 ? 1 : 0) - amp) * (left > 0 ? 0.006 : 0.0025)
            env *= envFall
            let sub = soft(sine(p) * (1 + k[3] * 1.2)) * 0.95
            let c = s1.next(d), a = s2.next(d * (1 + spread)), b = s3.next(d * (1 - spread))
            fl.run((c + a * 1.2) * 0.55, cut, 1.1); fr.run((c + b * 1.2) * 0.55, cut, 1.1)
            // Only the middle and top may be wide; the sub stays one sine in the centre.
            hl.run(soft(fl.low * drive), hp, 1.4); hr.run(soft(fr.low * drive), hp, 1.4)
            let e = amp * vel
            l[i] += (sub * 0.42 + hl.high * top * trim) * e
            r[i] += (sub * 0.42 + hr.high * top * trim) * e
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

struct Growl {
    var on = false, f = 55.0, target = 55.0, left = 0.0, amp = 0.0, age = 0.0, rate = 0.0, vel = 0.0, sr = 48000.0, p = 0.0, m = 0.0
    var s1 = Saw(), s2 = Saw(p: 0.3), s3 = Saw(p: 0.6), a = Filter(), b = Filter(), v1 = Filter(), v2 = Filter(), v3 = Filter(), hp = Filter(), hq = Filter(), smooth = 0.0

    mutating func start(_ e: Event, _ samples: Double, _ sr: Double) {
        self.sr = sr; target = pitchHz(e.pitch); vel = e.velocity
        if !on { f = target; smooth = 0 }
        on = true; left = samples; age = 0; rate = Wobble.rates[min(max(Int(e.twist), 0), 7)]
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer, beats: Double) {
        guard on else { return }
        // Formants of ah, eh, oh and ee: the mouth moves between them with the wobble.
        let first = (730.0, 530.0, 400.0, 270.0), second = (1090.0, 1840.0, 800.0, 2290.0)
        @inline(__always) func mouth(_ t: (Double, Double, Double, Double), _ x: Double) -> Double {
            x < 1 ? lerp(t.0, t.1, x) : x < 2 ? lerp(t.1, t.2, x - 1) : lerp(t.2, t.3, min(x - 2, 1))
        }
        let drive = 1.5 + k[3] * 9, spread = k[4] * 0.014, high = hertz(k[5], 700, 9000), metal = k[2] * k[2] * 5, low = Filter.g(95, sr)
        var i = 0
        while i < n {                                   // the filters move every 16 samples
            let e = min(n, i + 16)
            let w = rate > 0 ? 0.5 + 0.5 * sine(age * rate + 0.25) : max(0.55, 1 - age * 1.2)
            smooth += (w - smooth) * 0.35
            let open = 1 - k[0] * (1 - smooth)
            let cut = Filter.g(hertz(open * open, 130, high), sr)
            let x = min(3, k[1] * 1.6 + smooth * (0.4 + k[0]) * 1.1)
            let g1 = Filter.g(mouth(first, x), sr), g2 = Filter.g(mouth(second, x), sr), g3 = Filter.g(2600 + 700 * smooth, sr)
            for j in i..<e {
                f += (target - f) * 0.004
                let d = f / sr
                m += d * 1.5; if m >= 1 { m -= 1 }
                p += d; if p >= 1 { p -= 1 }
                left -= 1
                amp += ((left > 0 ? 1 : 0) - amp) * 0.007
                let fm = sine(p + sine(m) * metal * (0.25 + smooth) * 0.3)
                let c = s1.next(d), u = s2.next(d * (1 + spread)), v = s3.next(d * (1 - spread))
                let core = fm * (0.6 + k[2]) + c * 0.5
                a.run(soft((core + u * 0.6) * 1.4), cut, 0.45); b.run(soft((core + v * 0.6) * 1.4), cut, 0.45)
                let mid = (a.low + b.low) * 0.5, side = (a.low - b.low) * 0.5
                v1.run(mid, g1, 0.22); v2.run(mid, g2, 0.18); v3.run(mid, g3, 0.25)
                let voice = mid * 0.55 + v1.band * 0.5 + v2.band * 0.42 + v3.band * 0.2
                hp.run(soft(voice * drive), low, 1.4); hq.run(side * 1.5, low, 1.4)
                let g = amp * vel * 0.3
                l[j] += (hp.high + hq.high) * g; r[j] += (hp.high - hq.high) * g
            }
            age += Double(e - i) * beats
            i = e
        }
        if left <= 0, amp < 0.0005 { on = false }
    }
}

struct Breath {
    var on = false, f = 0.0, left = 0.0, amp = 0.0, env = 0.0, vel = 0.0, age = 0.0, pan = 0.5, sr = 48000.0, p = 0.0
    var s1 = Saw(), s2 = Saw(), s3 = Saw(), fl = Filter(), fr = Filter()

    mutating func start(_ e: Event, _ samples: Double, _ sr: Double, seed: Double) {
        self.sr = sr; f = pitchHz(e.pitch); left = samples; vel = e.velocity; age = 0; amp = 0; env = 1; on = true
        s1.p = seed; s2.p = (seed * 7.3).truncatingRemainder(dividingBy: 1); s3.p = (seed * 3.7).truncatingRemainder(dividingBy: 1); p = 0
        fl = Filter(); fr = Filter()
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer) {
        guard on else { return }
        let up = 1 - fall(0.004 + k[2] * k[2] * 2.2, sr), down = fall(0.05 + k[3] * k[3] * 3, sr), envFall = fall(0.12 + (1 - k[5]) * 1.6, sr)
        let spread = 0.0008 + k[4] * 0.009, d = f / sr
        let cut = Filter.g(min(hertz(k[1], 260, 8000) * (1 + env * k[5] * 3), 15000), sr)
        for i in 0..<n {
            left -= 1
            if left > 0 { amp += (1.02 - amp) * up } else { amp *= down }
            env *= envFall
            p += d; if p >= 1 { p -= 1 }
            let c = s1.next(d), a = s2.next(d * (1 + spread)), b = s3.next(d * (1 - spread))
            let organ = sine(p) + 0.6 * sine(p * 2) + 0.35 * sine(p * 3)
            let x = lerp(organ * 0.7, (c + a) * 0.6, k[0]), y = lerp(organ * 0.7, (c + b) * 0.6, k[0])
            fl.run(x, cut, 0.9); fr.run(y, cut, 0.9)
            let g = min(amp, 1) * vel * 0.21
            l[i] += (fl.low + (b * 0.12 * k[0] * k[4])) * g; r[i] += (fr.low + (a * 0.12 * k[0] * k[4])) * g
        }
        if left <= 0, amp < 0.0004 { on = false }
    }
}

struct Spark {
    var on = false, f = 0.0, left = 0.0, amp = 0.0, bright = 0.0, vel = 0.0, age = 0.0, sr = 48000.0, p = 0.0, m = 0.0, q = 0.0, side = 0.5

    mutating func start(_ e: Event, _ samples: Double, _ sr: Double, side: Double) {
        self.sr = sr; f = pitchHz(e.pitch); left = samples; vel = e.velocity; age = 0; amp = 1; bright = 1; on = true; p = 0; m = 0; q = 0; self.side = side
    }
    mutating func render(_ l: Buffer, _ r: Buffer, _ n: Int, _ k: Buffer) {
        guard on else { return }
        let length = 0.18 + k[1] * k[1] * 2.6, ampFall = fall(length, sr), dull = fall(0.06 + k[4] * 0.7, sr), stop = fall(0.08 + k[1] * 0.4, sr)
        let ratio = k[2] < 0.33 ? 1.0 : k[2] < 0.66 ? 2.0 : 3.5, depth = 0.1 + k[4] * 0.55
        let gl = 0.5 + 0.5 * k[5] * (side - 0.5) * 2, gr = 1 - gl
        for i in 0..<n {
            left -= 1; age += 1
            let vib = 1 + sine(age / sr * 5.3) * k[3] * 0.012 * min(1, age / sr * 3), d = f * vib / sr
            p += d; m += d * ratio; q += d * 1.003
            let a = sine(p + sine(m) * depth * bright), b = sine(q)
            let body = lerp(a * 0.75 + b * 0.35, soft((a + sine(p * 3) * 0.33 + sine(p * 5) * 0.2 * bright) * 2) * 0.7, k[0])
            let e = amp * vel * min(1, age / 60) * 0.46
            l[i] += body * e * gl * 1.5; r[i] += body * e * gr * 1.5
            bright *= dull; amp *= left > 0 ? ampFall : min(ampFall, stop)
        }
        if amp < 0.0005 { on = false }
    }
}
