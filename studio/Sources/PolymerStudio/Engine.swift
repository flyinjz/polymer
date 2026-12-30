import Polymer

/// Interleaved stereo audio a break or a grain cloud plays. Freed by the main actor after the engine hands it back.
struct Break: @unchecked Sendable {
    let data: UnsafeMutablePointer<Double>
    let frames: Int
    /// Quarter notes in it, to match it to the tempo.
    let beats: Double

    init(_ samples: [Double], beats: Double) {
        frames = samples.count / 2; self.beats = beats
        data = .allocate(capacity: max(2, samples.count))
        data.initialize(repeating: 0, count: max(2, samples.count))
        for i in 0..<(frames * 2) { data[i] = samples[i] }
    }
    func free() { data.deallocate() }
}

/// Held effects on the whole mix.
enum HeldEffect: Int, CaseIterable, Sendable {
    case stutter, crush, filter, reverse, wash, tape
    var title: String { ["Stutter", "Crush", "Filter", "Reverse", "Wash", "Tape stop"][rawValue] }
}

/// What the main actor tells the audio thread.
enum Order: Sendable {
    /// `cue` waits for the next bar line, then starts the score from its beginning.
    case score(Score, cue: Bool)
    case controls(Controls)
    /// Puts an instrument in a slot; nil empties it.
    case fit(Int, Instrument?)
    case sample(Int, Break)
    case play(Bool)
    case seek(Double)
    case hold(Int, Bool)
    /// Plays one note now, over whatever is going on.
    case touch(Event)
    /// Lets a note played by hand go.
    case lift(Int, Double)
}

/// What the audio thread tells the main actor, once per callback.
struct Pulse: Sendable {
    var tick = 0.0
    var playing = false
    var levels = SIMD16<Double>(repeating: 0)
    var peak = 0.0
}

/// The sequencer, instruments and mixer. `render` runs on the audio thread and
/// never allocates, locks or waits; everything reaches it through `orders`.
final class Engine: @unchecked Sendable {
    static let block = 128
    let sr: Double
    let orders = SPSCRingBuffer<Order>(minimumCapacity: 512)
    /// Blocks the engine is done with, for the main actor to free.
    let spent = SPSCRingBuffer<Order>(minimumCapacity: 1024)
    let pulses = SPSCRingBuffer<Pulse>(minimumCapacity: 64)
    /// The mix, one sample in 32, for the wave around the circle.
    let trace = SPSCRingBuffer<Float>(minimumCapacity: 4096)

    // Owned by the audio thread.
    private var score: Score?, cued: Score?
    private var controls: Controls?
    private var tick = 0.0, cursor = 0, playing = false
    private static let slots = Song.maxTracks
    private var rack: [Instrument?] = Array(repeating: nil, count: Engine.slots), samples: [Break?] = Array(repeating: nil, count: Engine.slots), manglers = (0..<Engine.slots).map { _ in Mangler() }
    /// Knobs after their movements, eight apart.
    private let knobs: Buffer
    /// Beats, also while stopped, so movements never freeze.
    private var beat = 0.0
    private let bus: Buffer                                 // slots × 2 channels × block
    private let mix: Buffer, room: Buffer, echo: Buffer     // 2 × block each
    private let gains: Buffer                               // smoothed left and right per slot
    private var duck = 0.0
    private var levels = SIMD16<Double>(repeating: 0)
    private var riser = (on: false, at: 0.0, length: 1.0), strain = (on: false, at: 0.0, length: 1.0), boom = (on: false, t: 0.0, p: 0.0)
    private var riseNoise = Noise(s: 21), riseL = Filter(), riseR = Filter(), strainL = Filter(), strainR = Filter(), chokeL = Filter(), chokeR = Filter()
    private var reverb: Reverb, delay: Delay
    private let tape: Buffer, tapeFrames: Int               // the last seconds of the mix, for stutter, reverse and tape stop
    private var tapeAt = 0
    private var isHeld = [Bool](repeating: false, count: 6), heldAmount = [Double](repeating: 0, count: 6)
    private var stutterFrom = 0, stutterLength = 1, stutterAt = 0.0, reverseAt = 0, stopAt = 0.0, stopRate = 1.0
    private var crushL = 0.0, crushR = 0.0, crushCount = 0.0
    private let limiter: TruePeakLimiter
    private var traceCount = 0

    init(sampleRate: Double) {
        sr = sampleRate
        func buffer(_ n: Int) -> Buffer { let b = Buffer.allocate(capacity: n); b.initialize(repeating: 0, count: n); return b }
        bus = buffer(Self.slots * 2 * Self.block); knobs = buffer(Self.slots * 8); mix = buffer(2 * Self.block); room = buffer(2 * Self.block); echo = buffer(2 * Self.block); gains = buffer(Self.slots * 2)
        reverb = Reverb(sampleRate); delay = Delay(sampleRate)
        tapeFrames = Int(sampleRate * 8); tape = buffer(tapeFrames * 2)
        limiter = TruePeakLimiter(ceilingDB: -0.8, lookaheadMs: 3, releaseMs: 90, sampleRate: sampleRate, channelCount: 2)
    }
    deinit {
        for m in manglers { m.free() }
        for b in [knobs, bus, mix, room, echo, gains, tape] { b.deallocate() }
        reverb.free(); delay.free()
        score?.free(); cued?.free(); controls?.free()
        for b in samples { b?.free() }
        for ring in [orders, spent] { while let o = ring.pop() { Engine.release(o) } }
    }

    static func release(_ o: Order) {
        switch o {
        case .score(let s, _): s.free()
        case .controls(let c): c.free()
        case .sample(_, let b): b.free()
        default: break
        }
    }

    private func obey() {
        while let o = orders.pop() {
            switch o {
            case .score(let s, let cue):
                if let c = cued { spent.push(.score(c, cue: false)); cued = nil }
                if cue, playing { cued = s } else { take(s, restart: cue) }
            case .controls(let c):
                if let old = controls { spent.push(.controls(old)) }
                controls = c
            case .fit(let i, let new):
                if let old = rack[i] { spent.push(.fit(i, old)) }
                rack[i] = new; gains[i * 2] = 0; gains[i * 2 + 1] = 0; levels[i] = 0
            case .sample(let i, let b):
                rack[i]?.lift(nil)
                if let old = samples[i] { spent.push(.sample(i, old)) }
                samples[i] = b
            case .play(let on):
                playing = on
                if !on { riser.on = false; strain.on = false; hush() }
                if let s = score { cursor = s.index(at: tick) }
            case .seek(let t):
                hush(); riser.on = false; strain.on = false
                tick = max(0, t)
                if let s = score { cursor = s.index(at: tick) }
            case .hold(let i, let on): hold(i, on)
            case .touch(let e): move(); start(e)
            case .lift(let i, let p): rack[i]?.lift(p)
            }
        }
    }
    /// Lets held notes go; nothing stops with a click.
    private func hush() {
        for i in 0..<Self.slots { rack[i]?.lift(nil) }
    }
    private func take(_ s: Score, restart: Bool) {
        if let old = score {
            // Keep the place in the loop, also when one score has a build before it and the other not.
            if !restart, tick >= old.loopStart || s.loopStart == 0 {
                let into = max(0, tick - old.loopStart)
                tick = s.loopStart + into.truncatingRemainder(dividingBy: s.loopEnd - s.loopStart)
            }
            spent.push(.score(old, cue: false))
        }
        if restart { tick = 0; riser.on = false; strain.on = false }
        score = s
        cursor = s.index(at: tick)
    }
    private func hold(_ i: Int, _ on: Bool) {
        guard (0..<6).contains(i), isHeld[i] != on else { return }
        isHeld[i] = on
        guard on, let w = HeldEffect(rawValue: i) else { return }
        let sixteenth = max(64, Int(sr * 60 / tempo / 4))
        switch w {
        case .stutter: stutterLength = min(sixteenth, tapeFrames / 2); stutterFrom = (tapeAt - stutterLength + tapeFrames) % tapeFrames; stutterAt = 0
        case .reverse: reverseAt = tapeAt
        case .tape: stopAt = Double(tapeAt); stopRate = 1
        default: break
        }
    }

    private var tempo: Double { controls.map { $0.values[Controls.tempo] } ?? 126 }
    private func context(_ i: Int) -> Context { Context(sr: sr, tempo: tempo, sample: samples[i]) }

    /// Works out where every knob is now.
    private func move() {
        guard let controls else { return }
        for i in 0..<Self.slots where rack[i] != nil {
            let v = controls.values + i * Controls.perSlot, k = knobs + i * 8
            for j in 0..<6 {
                let depth = v[6 + j * 3]
                guard depth != 0 else { k[j] = v[j]; continue }
                let u = beat / v[7 + j * 3], whole = u.rounded(.down), x = u - whole
                let w: Double
                switch Int(v[8 + j * 3]) {
                case 1: w = x * 2 - 1
                case 2: w = 1 - x * 2
                case 3: var d = Noise(s: UInt32(truncatingIfNeeded: Int(whole) &* 7919 &+ j &* 131 &+ i &* 17 &+ 3)); _ = d.next(); w = d.next()
                default: w = sine(u)
                }
                k[j] = min(max(v[j] + w * depth * 0.5, 0), 1)
            }
        }
    }

    private func start(_ e: Event) {
        guard let controls else { return }
        let samples = e.length / Double(ppq) * 60 / tempo * sr
        switch e.kind {
        case Event.riser: riser = (true, 0, samples)
        case Event.strain: strain = (true, 0, samples)
        case Event.impact: boom = (true, 0, 0); strain.on = false; riser.on = false
        case 0..<Int32(Self.slots):
            let i = Int(e.kind), v = controls.values + i * Controls.perSlot
            if v[Controls.isKick] > 0, v[Controls.gain] > 0 { duck = max(duck, e.velocity) }
            rack[i]?.start(knobs + i * 8, e, samples, context(i))
        default: break
        }
    }

    /// Fills interleaved stereo.
    func render(_ out: UnsafeMutableBufferPointer<Double>, _ frames: Int, _ channels: Int) {
        guard let base = out.baseAddress else { return }
        obey()
        var done = 0
        while done < frames {
            var n = min(Self.block, frames - done)
            if playing, let s = score {
                let perSample = tempo * Double(ppq) / 60 / sr
                if cued != nil {
                    let into = (tick - s.loopStart).truncatingRemainder(dividingBy: Double(barTicks))
                    let bar = ((into < 0 ? 0 : Double(barTicks)) - into) / perSample
                    if bar <= 1 { let c = cued!; cued = nil; take(c, restart: true); continue }
                    n = min(n, max(1, Int(bar)))
                }
                beat = (tick - s.loopStart) / Double(ppq); move()
                while cursor < s.count, s.events[cursor].start <= tick + perSample * 0.5 { start(s.events[cursor]); cursor += 1 }
                let next = min(cursor < s.count ? s.events[cursor].start : .infinity, s.loopEnd)
                n = min(n, max(1, Int(((next - tick) / perSample).rounded(.up))))
                chunk(base + done * channels, n, channels)
                tick += Double(n) * perSample
                if tick >= s.loopEnd - perSample * 0.5 {
                    tick = s.loopStart + max(0, tick - s.loopEnd)
                    cursor = s.index(at: tick - perSample)
                }
            } else {
                if let c = cued { cued = nil; take(c, restart: true) }
                beat += Double(n) * tempo / 60 / sr; move()
                chunk(base + done * channels, n, channels)
            }
            done += n
        }
        pulses.push(Pulse(tick: tick, playing: playing, levels: levels, peak: limiterPeak))
    }
    private var limiterPeak = 0.0

    private func chunk(_ out: Buffer, _ n: Int, _ channels: Int) {
        let B = Self.block
                for b in [0, B] { (mix + b).update(repeating: 0, count: n); (room + b).update(repeating: 0, count: n); (echo + b).update(repeating: 0, count: n) }
        guard let controls else { for i in 0..<(n * channels) { out[i] = 0 }; return }
        let release = fall(60 / tempo * 0.95, sr), root = controls.values[Controls.root]
        for o in 0..<Self.slots {
            guard let instrument = rack[o] else { continue }
            let x = bus + o * 2 * B, y = x + B, v = controls.values + o * Controls.perSlot
            x.update(repeating: 0, count: n); y.update(repeating: 0, count: n)
            instrument.render(x, y, n, knobs + o * 8, context(o))
            manglers[o].run(x, y, n, Int(v[Controls.insert]), v[Controls.amount], beat: beat, tempo: tempo, root: root, sr)
            let level = v[Controls.gain], pan = v[Controls.pan], goL = level * min(1, 2 - 2 * pan), goR = level * min(1, 2 * pan)
            let toRoom = v[Controls.reverb], toEcho = v[Controls.echo], depth = v[Controls.duck]
            var a = gains[o * 2], b = gains[o * 2 + 1], d = duck, peak = 0.0
            for i in 0..<n {
                a += (goL - a) * 0.003; b += (goR - b) * 0.003
                let g = 1 - depth * min(1, d * 1.6); d *= release
                let p = x[i] * a * g, q = y[i] * b * g
                mix[i] += p; mix[B + i] += q
                room[i] += p * toRoom; room[B + i] += q * toRoom
                echo[i] += p * toEcho; echo[B + i] += q * toEcho
                peak = max(peak, abs(p) + abs(q))
            }
            gains[o * 2] = a; gains[o * 2 + 1] = b
            levels[o] = max(peak * 0.5, levels[o] * (1 - Double(n) / (sr * 0.11)))
        }
        for _ in 0..<n { duck *= release }
        if duck < 1e-6 { duck = 0 }

        delay.run(echo, echo + B, n, tempo: tempo, into: mix, mix + B, room, room + B)
        between(n)
        let wash = heldAmount[4]
        if isHeld[4] || wash > 0.001 {
            for i in 0..<n {
                room[i] += mix[i] * wash * 0.5; room[B + i] += mix[B + i] * wash * 0.5
                mix[i] *= 1 - wash * 0.92; mix[B + i] *= 1 - wash * 0.92
            }
        }
        reverb.run(room, room + B, n, into: mix, mix + B)
        hold(n)

        // Glue: a little of the mix leans on itself, then the limiter holds the top.
        limiterPeak = 0
        for i in 0..<n {
            let a = soft(mix[i] * 0.95) * 1.02, b = soft(mix[B + i] * 0.95) * 1.02
            tape[tapeAt * 2] = a; tape[tapeAt * 2 + 1] = b
            tapeAt += 1; if tapeAt == tapeFrames { tapeAt = 0 }
            let (u, v) = affected(a, b)
            mix[i] = u; mix[B + i] = v
            limiterPeak = max(limiterPeak, abs(u), abs(v))
            traceCount += 1
            if traceCount == 32 { traceCount = 0; trace.push(Float((u + v) * 0.5)) }
        }
        for i in 0..<n {
            out[i * channels] = mix[i]
            if channels > 1 { out[i * channels + 1] = mix[B + i] }
            if channels > 2 { for c in 2..<channels { out[i * channels + c] = 0 } }
        }
        if channels == 2 {
            let v = AudioBufferView(samples: UnsafeMutableBufferPointer(start: out, count: n * 2), channelCount: 2, frameCapacity: n)
            limiter.process(input: v, output: v, frameCount: n, sampleRate: sr)
        }
    }

    /// The riser, the draining of the lows, and the hit that ends them.
    private func between(_ n: Int) {
        let B = Self.block
        if riser.on {
            let t = riser.at / riser.length, g = Filter.g(hertz(t, 300, 9000), sr), loud = t * t * 0.2
            for i in 0..<n { let w = riseNoise.next(), v = riseNoise.next(); riseL.run(w, g, 0.5); riseR.run(v, g, 0.5); mix[i] += riseL.band * loud; mix[B + i] += riseR.band * loud }
            riser.at += Double(n); if riser.at >= riser.length { riser.on = false }
        }
        if strain.on {
            let t = strain.at / strain.length, g = Filter.g(20 + t * t * 700, sr)
            for i in 0..<n { strainL.run(mix[i], g, 1.2); strainR.run(mix[B + i], g, 1.2); mix[i] = strainL.high; mix[B + i] = strainR.high }
            strain.at += Double(n); if strain.at >= strain.length { strain.on = false }
        }
        if boom.on {
            let g = Filter.g(2600, sr)
            for i in 0..<n {
                let t = (boom.t + Double(i)) / sr, e = max(0, 1 - t / 1.6)
                boom.p += (32 + 60 * e * e * e * e) / sr
                let w = riseNoise.next(), v = riseNoise.next(); riseL.run(w, g, 1.4); riseR.run(v, g, 1.4)
                let deep = sine(boom.p) * e * e * 0.28, wash = e * e * e * 0.16
                mix[i] += deep + riseL.high * wash; mix[B + i] += deep + riseR.high * wash
                room[i] += riseL.high * wash * 0.6; room[B + i] += riseR.high * wash * 0.6
            }
            boom.t += Double(n); if boom.t > sr * 1.6 { boom.on = false }
        }
    }

    /// Filter: closes over the mix. Also moves every held effect in or out.
    private func hold(_ n: Int) {
        let B = Self.block, ease = Double(n) / (sr * 0.006)
        for i in 0..<6 { let slow = i == 2 ? 0.02 : 1; heldAmount[i] += ((isHeld[i] ? 1 : 0) - heldAmount[i]) * min(1, ease * slow) }
        let c = heldAmount[2]
        guard c > 0.001 else { chokeL = Filter(); chokeR = Filter(); return }
        let g = Filter.g(hertz(1 - c, 190, 16000), sr)
        for i in 0..<n { chokeL.run(mix[i], g, 0.35); chokeR.run(mix[B + i], g, 0.35); mix[i] = chokeL.low; mix[B + i] = chokeR.low }
    }

    @inline(__always) private func affected(_ a: Double, _ b: Double) -> (Double, Double) {
        var u = a, v = b
        func read(_ i: Int) -> (Double, Double) { let j = ((i % tapeFrames) + tapeFrames) % tapeFrames; return (tape[j * 2], tape[j * 2 + 1]) }
        let s = heldAmount[0], rv = heldAmount[3], ts = heldAmount[5], cr = heldAmount[1]
        if s > 0.001 {
            let i = Int(stutterAt) % stutterLength
            let (x, y) = read(stutterFrom + i), edge = min(1, Double(min(i, stutterLength - i)) / 90)
            u = lerp(u, x * edge, s); v = lerp(v, y * edge, s); stutterAt += 1
        }
        if rv > 0.001 { reverseAt -= 1; let (x, y) = read(reverseAt); u = lerp(u, x, rv); v = lerp(v, y, rv) }
        if ts > 0.001 {
            stopRate = max(0, stopRate - 1 / (sr * 0.9)); stopAt += stopRate * stopRate
            let f = stopAt - stopAt.rounded(.down), (x0, y0) = read(Int(stopAt)), (x1, y1) = read(Int(stopAt) + 1)
            let g = min(1, stopRate * 6)
            u = lerp(u, lerp(x0, x1, f) * g, ts); v = lerp(v, lerp(y0, y1, f) * g, ts)
        }
        if cr > 0.001 {
            crushCount += 1
            if crushCount >= 11 { crushCount = 0; crushL = (soft(u * 2.5) * 9).rounded() / 9; crushR = (soft(v * 2.5) * 9).rounded() / 9 }
            u = lerp(u, crushL * 0.8, cr); v = lerp(v, crushR * 0.8, cr)
        }
        return (u, v)
    }

    // MARK: Off the audio thread

    /// Renders a score of `song` from its start, as fast as the machine can.
    static func bounce(_ song: Song, _ score: Score, samples: [Int: Break], sampleRate: Double, frames: Int, held: [HeldEffect] = []) -> [Double] {
        let e = Engine(sampleRate: sampleRate)
        for t in song.tracks {
            e.orders.push(.fit(t.slot, Instrument.make(t.kind, sampleRate)))
            if t.kind.usesSample { e.orders.push(.sample(t.slot, samples[t.id] ?? Drummer.copy(sampleRate))) }
        }
        e.orders.push(.controls(Controls(song))); e.orders.push(.score(score, cue: false)); e.orders.push(.play(true))
        for w in held { e.orders.push(.hold(w.rawValue, true)) }
        var out = [Double](repeating: 0, count: frames * 2)
        out.withUnsafeMutableBufferPointer { p in
            var at = 0
            while at < frames {
                let n = min(512, frames - at)
                e.render(UnsafeMutableBufferPointer(rebasing: p[(at * 2)..<((at + n) * 2)]), n, 2)
                while e.pulses.pop() != nil {}
                while e.trace.pop() != nil {}
                at += n
            }
        }
        return out
    }
}

/// Eight delay lines feeding each other: a dense, dark room.
struct Reverb {
    private let lines: Buffer, size = 8192, lengths: UnsafeMutablePointer<Int>, damp: Buffer
    private var at = 0, hpL = 0.0, hpR = 0.0
    private let feed: Double

    init(_ sr: Double) {
        lines = .allocate(capacity: 8 * size); lines.initialize(repeating: 0, count: 8 * size)
        damp = .allocate(capacity: 8); damp.initialize(repeating: 0, count: 8)
        lengths = .allocate(capacity: 8)
        for (i, ms) in [29.7, 37.1, 41.1, 43.7, 53.3, 61.7, 71.9, 79.3].enumerated() { lengths[i] = min(size - 1, Int(ms / 1000 * sr)) }
        feed = 0.86
    }
    func free() { lines.deallocate(); damp.deallocate(); lengths.deallocate() }

    mutating func run(_ l: Buffer, _ r: Buffer, _ n: Int, into outL: Buffer, _ outR: Buffer) {
        for i in 0..<n {
            hpL += (l[i] - hpL) * 0.035; hpR += (r[i] - hpR) * 0.035      // no lows in the room
            let a = l[i] - hpL, b = r[i] - hpR
            var sum = 0.0, x = SIMD8<Double>(repeating: 0)
            for k in 0..<8 {
                let v = lines[k * size + ((at - lengths[k]) & (size - 1))]
                damp[k] += (v - damp[k]) * 0.42
                x[k] = damp[k] * feed; sum += x[k]
            }
            sum *= 0.25
            for k in 0..<8 { lines[k * size + at] = x[k] - sum + (k & 1 == 0 ? a : b) * 0.5 + 1e-18 }
            at = (at + 1) & (size - 1)
            outL[i] += (x[0] - x[2] + x[4] - x[6]) * 0.75
            outR[i] += (x[1] - x[3] + x[5] - x[7]) * 0.75
        }
    }
}

/// A dotted-eighth echo that crosses sides and darkens as it repeats.
struct Delay {
    private let left: Buffer, right: Buffer, size: Int
    private var at = 0, time = 0.0, toneL = 0.0, toneR = 0.0, thinL = 0.0, thinR = 0.0
    private let sr: Double

    init(_ sr: Double) {
        self.sr = sr; size = Int(sr * 2)
        left = .allocate(capacity: size); left.initialize(repeating: 0, count: size)
        right = .allocate(capacity: size); right.initialize(repeating: 0, count: size)
    }
    func free() { left.deallocate(); right.deallocate() }

    mutating func run(_ l: Buffer, _ r: Buffer, _ n: Int, tempo: Double, into outL: Buffer, _ outR: Buffer, _ roomL: Buffer, _ roomR: Buffer) {
        let goal = min(Double(size - 4), 45 / tempo * sr)
        if time == 0 { time = goal }
        for i in 0..<n {
            time += (goal - time) * 0.0004
            var p = Double(at) - time; if p < 0 { p += Double(size) }
            let j = Int(p), f = p - Double(j), k = j + 1 == size ? 0 : j + 1
            let a = lerp(left[j], left[k], f), b = lerp(right[j], right[k], f)
            toneL += (a - toneL) * 0.3; toneR += (b - toneR) * 0.3
            thinL += (toneL - thinL) * 0.03; thinR += (toneR - thinR) * 0.03
            let x = toneL - thinL, y = toneR - thinR
            left[at] = l[i] + soft(y * 0.52) + 1e-18; right[at] = r[i] * 0.4 + soft(x * 0.52) + 1e-18
            at += 1; if at == size { at = 0 }
            outL[i] += x; outR[i] += y; roomL[i] += x * 0.12; roomR[i] += y * 0.12
        }
    }
}

/// The built-in break: two bars of a drummer who does not exist, played by the kick, snare
/// and hat models with a loose hand, recorded in a small room and pushed hard into tape.
enum Drummer {
    private static let usual = play(sampleRate: 48_000)
    /// Every track that plays the break has its own copy.
    static func copy(_ sr: Double) -> Break { Break(sr == 48_000 ? usual : play(sampleRate: sr), beats: 8) }
    static func play(sampleRate sr: Double) -> [Double] {
        let bpm = 165.0, step = 15 / bpm * sr, frames = Int(step * 32), extra = Int(sr * 0.4), B = Engine.block
        // Velocities 0...9 on each 16th.
        let kicks = Array("90800000008900009080000000900000".utf8), snares = Array("00009003030090030000900303000093".utf8), rides = Array("80507050805070508050705080507060".utf8)
        var kick = Kick(), snare = Snare(), ride = Hat(), dice = Dice(0xB4EA)
        var tuneK: [Double] = [0.95, 0.12, 0.18, 0.45, 0.35, 0.5], tuneS: [Double] = [0.85, 0.7, 0.3, 0, 0.45, 0.25], tuneR: [Double] = [0.25, 0.75, 0.45, 0.15, 0.3, 0.1]
        var l = [Double](repeating: 0, count: frames + extra), r = l
        var hits: [(at: Int, which: Int, vel: Double)] = []
        for s in 0..<32 {
            let late = (s % 2 == 1 ? 0.12 : 0) * step + (dice.unit() - 0.5) * 0.003 * sr
            for (w, row) in [kicks, snares, rides].enumerated() where row[s] > 48 {
                hits.append((max(0, Int(Double(s) * step + late)), w, min(1, Double(row[s] - 48) / 9 * (0.92 + dice.unit() * 0.12))))
            }
        }
        hits.sort { $0.at < $1.at }
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var at = 0, i = 0
            while at < frames + extra {
                while i < hits.count, hits[i].at <= at {
                    let h = hits[i]; i += 1
                    switch h.which {
                    case 0: tuneK.withUnsafeMutableBufferPointer { kick.start($0.baseAddress!, h.vel * 0.85, sr) }
                    case 1: tuneS.withUnsafeMutableBufferPointer { snare.start($0.baseAddress!, h.vel, 60 + h.vel, sr) }
                    default: tuneR.withUnsafeMutableBufferPointer { ride.start($0.baseAddress!, h.vel * 0.8, open: false, sr) }
                    }
                }
                let n = min(B, frames + extra - at, i < hits.count ? hits[i].at - at : B)
                kick.render(lp.baseAddress! + at, rp.baseAddress! + at, n)
                snare.render(lp.baseAddress! + at, rp.baseAddress! + at, n)
                ride.render(lp.baseAddress! + at, rp.baseAddress! + at, n)
                at += n
            }
        } }
        // The room: early reflections, different on each side, wrapped so the loop has no seam.
        let taps = (0..<14).map { i -> (Int, Int, Double) in
            let k = Double(i), a = 0.004 + k * 0.0061 + dice.unit() * 0.004, b = 0.005 + k * 0.0067 + dice.unit() * 0.004
            return (Int(a * sr), Int(b * sr), 0.3 * Math.exp(-k * 0.24))
        }
        for i in 0..<extra { l[i] += l[frames + i]; r[i] += r[frames + i] }
        var out = [Double](repeating: 0, count: frames * 2), top = 0.0, softL = 0.0, softR = 0.0
        for i in 0..<frames {
            var a = l[i], b = r[i]
            for t in taps { a += l[(i - t.0 + frames) % frames] * t.2; b += r[(i - t.1 + frames) % frames] * t.2 }
            softL += (soft(a * 1.9) - softL) * 0.72; softR += (soft(b * 1.9) - softR) * 0.72
            out[i * 2] = softL; out[i * 2 + 1] = softR
            top = max(top, abs(softL), abs(softR))
        }
        for i in out.indices { out[i] *= 0.9 / max(top, 1e-9) }
        return out
    }
}
