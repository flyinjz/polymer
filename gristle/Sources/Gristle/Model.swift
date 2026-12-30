import Polymer

/// Ticks per quarter note; a 16th step is 24 ticks, a bar 384.
let ppq = 96, stepTicks = 24, barTicks = 384

/// The eight instruments, from the middle of the creature outward.
enum Organ: Int, CaseIterable, Codable, Sendable {
    case heart, jaw, teeth, ribs, gut, throat, lungs, nerve

    var name: String { ["Heart", "Jaw", "Teeth", "Ribs", "Gut", "Throat", "Lungs", "Nerve"][rawValue] }
    /// The same organ in producer's words.
    var plain: String { ["kick", "snare", "hats", "breakbeat", "sub bass", "growl", "chords", "lead"][rawValue] }
    var help: String {
        ["Beats. The kick drum everything else hangs off.",
         "Snaps shut. Snare and clap.",
         "Chatters. Closed and open hats.",
         "A drum break cut into 16 slices. Drop an audio file on the creature to replace it.",
         "The low end you feel. One note at a time.",
         "Growls and wobbles. Each note has its own wobble speed.",
         "Breathes chords, from stabs to pads.",
         "Twitches. The tune on top."][rawValue]
    }
    /// Notes have pitches, rather than hits.
    var isTonal: Bool { rawValue >= Organ.gut.rawValue }
    var isHit: Bool { rawValue < Organ.ribs.rawValue }
    /// Lowest pitch reached by pulling on the body, and how many scale steps it spans.
    var reach: (low: Int, steps: Int) {
        switch self {
        case .gut: (24, 14)
        case .throat: (36, 10)
        case .lungs: (48, 14)
        default: (60, 14)
        }
    }
    /// The six sound controls, in the order the engine reads them.
    var knobs: [String] {
        switch self {
        case .heart: ["Tune", "Punch", "Length", "Drive", "Click", "Weight"]
        case .jaw: ["Tone", "Snap", "Length", "Clap", "Drive", "Width"]
        case .teeth: ["Tone", "Length", "Metal", "Grit", "Width", "Open length"]
        case .ribs: ["Pitch", "Grit", "Thin out", "Drive", "Tail", "Width"]
        case .gut: ["Shape", "Brightness", "Pluck", "Drive", "Slide", "Reese"]
        case .throat: ["Wobble", "Vowel", "Metal", "Drive", "Detune", "Brightness"]
        case .lungs: ["Shape", "Brightness", "Attack", "Release", "Detune", "Pluck"]
        case .nerve: ["Shape", "Length", "Glass", "Vibrato", "Tone", "Width"]
        }
    }
}

struct Note: Codable, Hashable, Sendable {
    var start: Int
    var length: Int
    /// MIDI pitch; a slice 0...15 for the ribs; unused for hits.
    var pitch: Int
    var velocity: Double
    /// Throat: wobble speed (`Wobble`). Teeth: 1 is open. Ribs: 1 is reversed.
    var twist = 0
    var end: Int { start + length }
}

/// Throat wobble speeds, in cycles per beat.
enum Wobble {
    static let rates = [0, 0.5, 1, 1.5, 2, 3, 4, 6]
    static let names = ["Still", "1/2", "1/4", "1/4T", "1/8", "1/8T", "1/16", "1/16T"]
}

/// Where a creature lives between the three genres; the weights add up to 1.
struct Blend: Codable, Hashable, Sendable {
    var house: Double, dubstep: Double, jungle: Double

    init(_ h: Double, _ d: Double, _ j: Double) {
        let a = max(h, 0), b = max(d, 0), c = max(j, 0), s = max(a + b + c, 1e-6)
        house = a / s; dubstep = b / s; jungle = c / s
    }
    func mix(_ h: Double, _ d: Double, _ j: Double) -> Double { house * h + dubstep * d + jungle * j }
    var tempo: Double { mix(126, 140, 172).rounded() }
    var swing: Double { mix(0.22, 0.05, 0.16) }
    /// The strongest genre: 0 house, 1 dubstep, 2 jungle.
    var lead: Int { house >= dubstep && house >= jungle ? 0 : dubstep >= jungle ? 1 : 2 }
    static let names = ["House", "Dubstep", "Jungle"]
    var title: String {
        let w = [house, dubstep, jungle], order = [0, 1, 2].sorted { w[$0] > w[$1] }
        if w[order[0]] > 0.78 { return Blend.names[order[0]] }
        if w[order[2]] > 0.22 { return "All three" }
        return "\(Blend.names[order[0]]) × \(Blend.names[order[1]].lowercased())"
    }
}

/// One instrument of one creature: how it grew, what it plays and how it sounds.
struct Flesh: Codable, Hashable, Sendable {
    var seed: UInt64
    var blend: Blend
    var notes: [Note] = []
    /// Six sound controls, then the reverb and echo sends, all 0...1.
    var sound: [Double] = Array(repeating: 0.5, count: 8)
    /// Changed by hand: growing again leaves the notes alone.
    var edited = false
    /// The same for the sound.
    var tuned = false
    /// Kept as it is when the creature mutates or breeds.
    var locked = false
}

/// A loop: eight organs and the temperament they grew under.
struct Creature: Codable, Hashable, Sendable {
    var name: String
    var seed: UInt64
    var blend: Blend
    var bars = 2
    var filth = 0.4, swarm = 0.45, depth = 0.4, panic = 0.3
    var organs: [Flesh]
    var ticks: Int { bars * barTicks }
    subscript(_ o: Organ) -> Flesh { get { organs[o.rawValue] } set { organs[o.rawValue] = newValue } }
}

enum Mood: String, CaseIterable, Codable, Sendable {
    case intro, groove, build, drop, breakdown, outro
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// A stretch of the finished track: which creature, how long, which organs are awake.
struct Section: Codable, Hashable, Sendable {
    var id: Int
    var creature: Int
    var mood: Mood
    var bars: Int
    var awake: [Bool]
}

struct Channel: Codable, Hashable, Sendable {
    var level = 0.75, pan = 0.5
    var muted = false, solo = false
}

enum Scale: String, CaseIterable, Codable, Sendable {
    case minor, dorian, phrygian, harmonic, major
    var steps: [Int] {
        switch self {
        case .minor: [0, 2, 3, 5, 7, 8, 10]
        case .dorian: [0, 2, 3, 5, 7, 9, 10]
        case .phrygian: [0, 1, 3, 5, 7, 8, 10]
        case .harmonic: [0, 2, 3, 5, 7, 8, 11]
        case .major: [0, 2, 4, 5, 7, 9, 11]
        }
    }
    var title: String { self == .harmonic ? "harmonic minor" : rawValue }
}

struct Key: Codable, Hashable, Sendable {
    var root = 5
    var scale = Scale.minor
    static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    var title: String { "\(Key.names[root]) \(scale.title)" }
    /// The pitch `degree` scale steps above the first root at or above `low`.
    func pitch(_ degree: Int, from low: Int) -> Int {
        let base = low + ((root - low) % 12 + 12) % 12
        let o = Int((Double(degree) / 7).rounded(.down))
        return base + o * 12 + scale.steps[degree - o * 7]
    }
    func contains(_ pitch: Int) -> Bool { scale.steps.contains(((pitch - root) % 12 + 12) % 12) }
    static func name(_ pitch: Int) -> String { "\(names[(pitch % 12 + 12) % 12])\(pitch / 12 - 1)" }
}

/// The whole document.
struct Song: Codable, Hashable, Sendable {
    var creatures: [Creature]
    var sections: [Section] = []
    var key = Key()
    var tempo = 126.0
    /// Set by hand: moving between genres leaves it alone.
    var tempoPinned = false
    var swing = 0.2
    var channels = Array(repeating: Channel(), count: 8)
    /// A dropped file the ribs play instead of the built-in break.
    var breakPath: String?
    /// Bars of the dropped break, so it lands on the beat.
    var breakBars = 2
    static let maxCreatures = 6
}
