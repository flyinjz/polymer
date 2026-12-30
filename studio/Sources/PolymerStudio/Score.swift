import Polymer

/// Something the engine starts at a tick: a note on a slot, or an effect between sections.
struct Event {
    var start: Double, length: Double
    /// The track's slot, or one of the numbers below.
    var kind: Int32
    var pitch: Double, velocity: Double
    var style: Int32
    static let riser: Int32 = 100, impact: Int32 = 101, strain: Int32 = 102
}

/// Events sorted by start, in memory the audio thread can read. The main actor makes it and,
/// once the engine has handed it back, frees it.
struct Score: @unchecked Sendable {
    let events: UnsafeMutablePointer<Event>
    let count: Int
    let loopStart: Double, loopEnd: Double

    init(_ list: [Event], loopStart: Double, loopEnd: Double) {
        let sorted = list.sorted { ($0.start, $0.kind, $0.pitch) < ($1.start, $1.kind, $1.pitch) }
        events = .allocate(capacity: max(1, sorted.count))
        events.initialize(from: sorted, count: sorted.count)
        count = sorted.count
        self.loopStart = loopStart; self.loopEnd = max(loopEnd, loopStart + 24)
    }
    func free() { events.deallocate() }

    /// The first event at or after `tick`.
    func index(at tick: Double) -> Int {
        var lo = 0, hi = count
        while lo < hi { let m = (lo + hi) / 2; if events[m].start < tick { lo = m + 1 } else { hi = m } }
        return lo
    }
}

/// Every number the engine makes sound with, as one flat block: 32 per slot, then the tempo.
struct Controls: @unchecked Sendable {
    /// Per slot: six knobs, then six movements of (depth, length in beats, shape), then the mix.
    static let perSlot = 32, gain = 24, pan = 25, reverb = 26, echo = 27, duck = 28, insert = 29, amount = 30, isKick = 31
    static let tempo = perSlot * Song.maxTracks, root = tempo + 1, count = tempo + 2
    let values: UnsafeMutablePointer<Double>

    init(_ song: Song) {
        values = .allocate(capacity: Controls.count)
        values.initialize(repeating: 0, count: Controls.count)
        let solo = song.tracks.contains { $0.solo }
        for t in song.tracks {
            let v = values + t.slot * Controls.perSlot
            for k in 0..<6 { v[k] = t.sound[k] }
            for m in t.movements { v[6 + m.knob * 3] = m.depth * 2 - 1; v[7 + m.knob * 3] = Movement.lengths[m.speed]; v[8 + m.knob * 3] = Double(m.shape.rawValue) }
            v[Controls.gain] = t.muted || (solo && !t.solo) ? 0 : t.level * t.level * 1.78      // 0.75 is unity
            v[Controls.pan] = t.pan; v[Controls.reverb] = t.reverb * t.reverb * 0.9; v[Controls.echo] = t.echo * t.echo * 0.9
            v[Controls.duck] = t.duck; v[Controls.insert] = Double(t.insert.rawValue); v[Controls.amount] = t.amount; v[Controls.isKick] = t.kind == .kick ? 1 : 0
        }
        values[Controls.tempo] = song.tempo; values[Controls.root] = Double(song.key.root)
    }
    func free() { values.deallocate() }
}

enum Compiler {
    static func swung(_ start: Int, _ swing: Double) -> Double {
        Double(start) + (start % 48 >= 24 ? swing * 12 : 0)
    }

    static func events(_ p: Pattern, _ song: Song, off: [Int] = [], from: Double = 0, length: Int) -> [Event] {
        var out: [Event] = []
        for t in song.tracks where !off.contains(t.id) {
            for n in p[t.id] {
                var at = n.start
                while at < length {
                    out.append(Event(start: from + swung(at, song.swing), length: Double(min(n.length, length - at)), kind: Int32(t.slot),
                                     pitch: Double(n.pitch), velocity: n.velocity, style: Int32(n.style)))
                    at += p.ticks
                }
            }
        }
        return out
    }

    /// Pulls everything tight: a snare roll that doubles, a riser, the lows drained away.
    static func build(_ song: Song, from: Double, bars: Int) -> [Event] {
        let length = Double(bars * barTicks)
        var out = [Event(start: from, length: length, kind: Event.riser, pitch: 0, velocity: 1, style: 0),
                   Event(start: from, length: length, kind: Event.strain, pitch: 0, velocity: 1, style: 0)]
        guard let roll = song.tracks.first(where: { $0.kind == .snare }) ?? song.tracks.first(where: { $0.kind == .clap }) else { return out }
        var t = 0.0
        while t < length - 48 {     // the last half beat is left empty
            let p = t / length
            out.append(Event(start: from + t, length: 12, kind: Int32(roll.slot), pitch: 60 + p * 12, velocity: 0.25 + 0.55 * p, style: 0))
            t += p < 0.5 ? 96 : p < 0.75 ? 48 : p < 0.875 ? 24 : 12
        }
        return out
    }
    static func impact(at: Double) -> Event { Event(start: at, length: 384, kind: Event.impact, pitch: 0, velocity: 1, style: 0) }

    /// One pattern looping; `drop` puts a two-bar build before the loop.
    static func loop(_ song: Song, _ index: Int, drop: Bool = false) -> Score {
        let p = song.patterns[index], lead = drop ? Double(2 * barTicks) : 0
        var e = events(p, song, from: lead, length: p.ticks)
        if drop {
            let off = song.tracks.filter { [.kick, .snare, .clap].contains($0.kind) || $0.kind.isBass }.map(\.id)
            e += events(p, song, off: off, length: 2 * barTicks) + build(song, from: 0, bars: 2) + [impact(at: lead)]
        }
        return Score(e, loopStart: lead, loopEnd: lead + Double(p.ticks))
    }

    static func arrangement(_ song: Song) -> Score {
        var e: [Event] = [], at = 0
        for (i, s) in song.sections.enumerated() {
            guard let p = song.patterns.first(where: { $0.id == s.pattern }) else { continue }
            let length = s.bars * barTicks
            e += events(p, song, off: s.off, from: Double(at), length: length)
            if s.part == .build { e += build(song, from: Double(at), bars: s.bars) }
            if s.part == .drop || (s.part == .breakdown && i > 0) { e.append(impact(at: Double(at))) }
            at += length
        }
        return Score(e, loopStart: 0, loopEnd: Double(max(at, barTicks)))
    }
}
