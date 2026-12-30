import Polymer

/// Something the engine starts at a tick. Kinds past the organs are the effects between sections.
struct Event {
    var start: Double, length: Double
    var kind: Int32
    /// Which creature's sounds to use.
    var bank: Int32
    var pitch: Double, velocity: Double
    var twist: Int32
    static let riser: Int32 = 8, impact: Int32 = 9, strain: Int32 = 10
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

/// Every number the engine mixes and makes sound with, as one flat block:
/// eight sound controls per organ per creature, then the mixer.
struct Controls: @unchecked Sendable {
    static let perCreature = 64, mixer = perCreature * Song.maxCreatures, count = mixer + 32
    let values: UnsafeMutablePointer<Double>

    init(_ song: Song) {
        values = .allocate(capacity: Controls.count)
        values.initialize(repeating: 0, count: Controls.count)
        for (c, creature) in song.creatures.prefix(Song.maxCreatures).enumerated() {
            for o in 0..<8 { for k in 0..<8 { values[c * 64 + o * 8 + k] = creature.organs[o].sound[k] } }
        }
        let solo = song.channels.contains { $0.solo }
        for (o, ch) in song.channels.enumerated() {
            values[Controls.mixer + o] = ch.muted || (solo && !ch.solo) ? 0 : ch.level * ch.level * 1.78   // 0.75 is unity
            values[Controls.mixer + 8 + o] = ch.pan
        }
        values[Controls.mixer + 16] = song.tempo
        // House breathes hardest around the kick.
        values[Controls.mixer + 17] = song.creatures.first.map { $0.blend.mix(0.8, 0.55, 0.35) } ?? 0.6
    }
    func free() { values.deallocate() }
}

enum Compiler {
    static func swung(_ start: Int, _ swing: Double) -> Double {
        Double(start) + (start % 48 >= 24 ? swing * 12 : 0)
    }

    static func events(_ c: Creature, bank: Int, swing: Double, awake: [Bool]? = nil, from: Double = 0, length: Int) -> [Event] {
        var out: [Event] = []
        for o in Organ.allCases where awake?[o.rawValue] ?? true {
            for n in c[o].notes {
                var at = n.start
                while at < length {
                    out.append(Event(start: from + swung(at, swing), length: Double(min(n.length, length - at)), kind: Int32(o.rawValue), bank: Int32(bank),
                                     pitch: Double(n.pitch), velocity: n.velocity, twist: Int32(n.twist)))
                    at += c.ticks
                }
            }
        }
        return out
    }

    /// Two bars that pull everything tight: a snare roll that doubles, a riser, the lows drained away.
    static func build(_ bank: Int, from: Double, bars: Int) -> [Event] {
        let length = Double(bars * barTicks)
        var out = [Event(start: from, length: length, kind: Event.riser, bank: Int32(bank), pitch: 0, velocity: 1, twist: 0),
                   Event(start: from, length: length, kind: Event.strain, bank: Int32(bank), pitch: 0, velocity: 1, twist: 0)]
        var t = 0.0
        while t < length - 48 {     // the last half beat is left empty
            let p = t / length
            out.append(Event(start: from + t, length: 12, kind: 1, bank: Int32(bank), pitch: 60 + p * 12, velocity: 0.25 + 0.55 * p, twist: 0))
            t += p < 0.5 ? 96 : p < 0.75 ? 48 : p < 0.875 ? 24 : 12
        }
        return out
    }
    static func impact(_ bank: Int, at: Double) -> Event {
        Event(start: at, length: 384, kind: Event.impact, bank: Int32(bank), pitch: 0, velocity: 1, twist: 0)
    }

    /// One creature looping; `drop` puts a two-bar build before the loop.
    static func loop(_ song: Song, _ index: Int, drop: Bool = false) -> Score {
        let c = song.creatures[index], lead = drop ? Double(2 * barTicks) : 0
        var e = events(c, bank: index, swing: song.swing, from: lead, length: c.ticks)
        if drop {
            let awake = Organ.allCases.map { ![.heart, .jaw, .gut, .throat].contains($0) }
            e += events(c, bank: index, swing: song.swing, awake: awake, length: 2 * barTicks) + build(index, from: 0, bars: 2)
        }
        return Score(e, loopStart: lead, loopEnd: lead + Double(c.ticks))
    }

    static func track(_ song: Song) -> Score {
        var e: [Event] = [], at = 0
        for (i, s) in song.sections.enumerated() where song.creatures.indices.contains(s.creature) {
            let length = s.bars * barTicks
            e += events(song.creatures[s.creature], bank: s.creature, swing: song.swing, awake: s.awake, from: Double(at), length: length)
            if s.mood == .build { e += build(s.creature, from: Double(at), bars: s.bars) }
            if s.mood == .drop || (s.mood == .breakdown && i > 0) { e.append(impact(s.creature, at: Double(at))) }
            at += length
        }
        return Score(e, loopStart: 0, loopEnd: Double(max(at, barTicks)))
    }
}
