import Polymer

/// Ticks per quarter note; a 16th step is 24 ticks, a bar 384.
let ppq = 96, stepTicks = 24, barTicks = 384

/// The instruments a track can be.
enum Kind: String, CaseIterable, Codable, Sendable {
    case kick, snare, clap, hats, perc, breaks
    case sub, reese, acid, growl
    case chords, lead, hoover, string, siren
    case voice, grains, metal, bounce, chaos

    enum Input { case hit, slice, tonal }
    static let families: [(String, [Kind])] = [
        ("Drums", [.kick, .snare, .clap, .hats, .perc, .breaks]), ("Bass", [.sub, .reese, .acid, .growl]),
        ("Synths", [.chords, .lead, .hoover, .string, .siren]), ("Unusual", [.voice, .grains, .metal, .bounce, .chaos]),
    ]
    private static let table: [Kind: (name: String, help: String, knobs: [String], low: Int, duck: Double)] = [
        .kick: ("Kick", "Bass drum", ["Tune", "Punch", "Length", "Drive", "Click", "Weight"], 60, 0),
        .snare: ("Snare", "Snare drum, with a clap to blend in", ["Tune", "Snap", "Length", "Clap", "Drive", "Width"], 60, 0),
        .clap: ("Clap", "Two to six hands, tight or loose", ["Tone", "Spread", "Length", "Drive", "Width", "Hands"], 60, 0),
        .hats: ("Hats", "Closed and open hats", ["Tone", "Length", "Metal", "Grit", "Width", "Open length"], 60, 0),
        .perc: ("Perc", "Tuned percussion, from wood block to laser", ["Bend", "Length", "Metal", "Noise", "Drive", "Width"], 48, 0),
        .breaks: ("Break", "A drum loop cut into 16 slices. Drop an audio file on the window to use your own", ["Pitch", "Crush", "Low cut", "Drive", "Tail", "Width"], 0, 0.25),
        .sub: ("Sub", "Deep bass, one note at a time", ["Harmonics", "Brightness", "Pluck", "Drive", "Glide", "Detune"], 24, 0.95),
        .reese: ("Reese", "Detuned saws that phase against each other", ["Detune", "Phase", "Brightness", "Drive", "Glide", "Sub"], 24, 0.7),
        .acid: ("Acid", "A squelching filter. Notes can slide into each other", ["Cutoff", "Resonance", "Envelope", "Decay", "Drive", "Shape"], 36, 0.5),
        .growl: ("Growl", "Talking wobble bass. Each note has its own speed", ["Wobble", "Vowel", "Metal", "Drive", "Detune", "Brightness"], 36, 0.6),
        .chords: ("Chords", "Stabs, organs and pads", ["Shape", "Brightness", "Attack", "Release", "Detune", "Pluck"], 48, 0.6),
        .lead: ("Lead", "Bells and FM leads", ["Shape", "Length", "Glass", "Vibrato", "Tone", "Width"], 60, 0.4),
        .hoover: ("Hoover", "The rave synth that swoops into every note", ["Detune", "Swoop", "Brightness", "Width", "Attack", "Sub"], 48, 0.4),
        .string: ("String", "A plucked string, from harp to loose cable", ["Pick", "Ring", "Stiffness", "Slack", "Body", "Drive"], 48, 0.3),
        .siren: ("Siren", "A dub siren. Each note has its own sweep", ["Speed", "Depth", "Shape", "Tone", "Glide", "Drive"], 60, 0.2),
        .voice: ("Voice", "Sings. Each note has its own vowel", ["Size", "Speed", "Breath", "Vibrato", "Unison", "Attack"], 48, 0.5),
        .grains: ("Grains", "Plays a drum loop as if it were a synth: tiny pieces of it, tuned to your notes", ["Position", "Size", "Spray", "Scan", "Reverse", "Brightness"], 48, 0.5),
        .metal: ("Metal", "Strike or bow a bar, a bell or a sheet of steel", ["Material", "Hardness", "Ring", "Warp", "Bow", "Width"], 48, 0.3),
        .bounce: ("Bounce", "Every note drops a ball that bounces faster and faster until it ends", ["Height", "Spring", "Tone", "Climb", "Length", "Width"], 60, 0.2),
        .chaos: ("Chaos", "Two oscillators wrecking each other, from pure tone to a storm", ["Chaos", "Ratio", "Fold", "Tone", "Drift", "Glide"], 36, 0.5),
    ]
    private var row: (name: String, help: String, knobs: [String], low: Int, duck: Double) { Kind.table[self]! }
    var name: String { row.name }
    var help: String { row.help }
    var knobs: [String] { row.knobs }
    /// How far the kick pushes it down, on a new track.
    var duck: Double { row.duck }
    /// The lowest pitch in the circle, which spans two octaves.
    var low: Int { row.low }
    static let span = 14

    var input: Input {
        switch self { case .kick, .snare, .clap, .hats: .hit; case .breaks: .slice; default: .tonal }
    }
    var isTonal: Bool { input == .tonal }
    var isHit: Bool { input == .hit }
    /// Notes overlap freely; otherwise a new one ends the last.
    var isPoly: Bool { [.perc, .chords, .lead, .hoover, .string, .voice, .grains, .metal, .bounce].contains(self) }
    var isBass: Bool { [.sub, .reese, .acid, .growl].contains(self) }
    var usesSample: Bool { self == .breaks || self == .grains }
    /// What each note can choose besides pitch, and the choice a new one starts with.
    var styles: (title: String, names: [String], first: Int)? {
        switch self {
        case .hats: ("Hat", ["Closed", "Open"], 0)
        case .breaks: ("Direction", ["Forward", "Reversed"], 0)
        case .acid: ("Start", ["New", "Slide"], 0)
        case .growl: ("Wobble", ["Still", "1/2", "1/4", "1/4T", "1/8", "1/8T", "1/16", "1/16T"], 4)
        case .siren: ("Sweep", ["Wave", "Rise", "Fall", "Steps"], 0)
        case .voice: ("Vowel", ["Ah", "Eh", "Ee", "Oh", "Oo", "Yai", "Wow", "Oy"], 5)
        case .bounce: ("Ball", ["Falling", "Rising"], 0)
        default: nil
        }
    }
    static let wobbles = [0, 0.5, 1, 1.5, 2, 3, 4, 6]
}

struct Note: Codable, Hashable, Sendable {
    var start: Int
    var length: Int
    /// MIDI pitch; a slice 0...15 for a break; unused for hits.
    var pitch: Int
    var velocity: Double
    /// An index into the instrument's `styles`.
    var style = 0
    var end: Int { start + length }
}

/// A knob that moves by itself, in time with the song.
struct Movement: Codable, Hashable, Sendable {
    enum Shape: Int, CaseIterable, Codable, Sendable {
        case wave, rise, fall, steps
        var title: String { ["Wave", "Rise", "Fall", "Random steps"][rawValue] }
    }
    var knob: Int
    var shape = Shape.wave
    /// An index into `lengths`.
    var speed = 4
    /// How far, both ways: 0.5 is not at all.
    var depth = 0.75
    static let lengths = [0.25, 0.5, 1, 2, 4, 8, 16]
    static let names = ["1/16", "1/8", "1/4", "1/2", "1 bar", "2 bars", "4 bars"]
}

/// One effect on one track.
enum Insert: Int, CaseIterable, Codable, Sendable {
    case none, fold, ring, comb, crush, gate, smear
    var title: String { ["None", "Fold", "Ring", "Comb", "Crush", "Gate", "Smear"][rawValue] }
    var help: String {
        ["", "Bends the wave back on itself", "Multiplies it by a tone in the song's key", "A short tuned echo that rings", "Fewer bits and samples", "Chops it into 16ths", "Repeats little pieces of it out of order"][rawValue]
    }
}

struct Track: Codable, Hashable, Sendable {
    var id: Int
    var kind: Kind
    var name: String
    /// Its place in the engine, for as long as it exists.
    var slot: Int
    var preset: String
    var sound: [Double]
    var movements: [Movement] = []
    var insert = Insert.none
    var amount = 0.5
    var level = 0.75, pan = 0.5, reverb = 0.0, echo = 0.0, duck = 0.0
    var muted = false, solo = false
    /// An audio file in place of the built-in break, and how many bars it lasts.
    var sample: String?
    var sampleBars = 2
}

/// A loop: the notes of every track.
struct Pattern: Codable, Hashable, Sendable {
    struct Part: Codable, Hashable, Sendable { var track: Int; var notes: [Note] }
    var id: Int
    var name: String
    var bars = 2
    var parts: [Part] = []
    var ticks: Int { bars * barTicks }
    subscript(_ track: Int) -> [Note] {
        get { parts.first { $0.track == track }?.notes ?? [] }
        set {
            if let i = parts.firstIndex(where: { $0.track == track }) { if newValue.isEmpty { parts.remove(at: i) } else { parts[i].notes = newValue } }
            else if !newValue.isEmpty { parts.append(Part(track: track, notes: newValue)); parts.sort { $0.track < $1.track } }
        }
    }
    /// The same notes over another length: repeated or cut.
    mutating func resize(_ to: Int) {
        for i in parts.indices {
            let old = parts[i].notes
            if bars < to { parts[i].notes = (0..<(to / bars)).flatMap { k in old.map { var n = $0; n.start += k * ticks; return n } } }
            else { parts[i].notes = old.filter { $0.start < to * barTicks }.map { var n = $0; n.length = min(n.length, to * barTicks - n.start); return n } }
        }
        bars = to
    }
}

enum Part: String, CaseIterable, Codable, Sendable {
    case intro, verse, build, drop, breakdown, outro
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// A stretch of the arrangement: which pattern, how long, and which tracks are silent.
struct Section: Codable, Hashable, Sendable {
    var id: Int
    var pattern: Int
    var part: Part
    var bars: Int
    var off: [Int] = []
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
    var tracks: [Track] = []
    var patterns = [Pattern(id: 0, name: "A")]
    var sections: [Section] = []
    var key = Key()
    var tempo = 140.0
    var swing = 0.1
    static let maxTracks = 16, maxPatterns = 12

    func track(_ id: Int) -> Track? { tracks.first { $0.id == id } }
    var freeSlot: Int? { (0..<Song.maxTracks).first { s in !tracks.contains { $0.slot == s } } }

    /// Whether a file that was read makes sense, so nothing later has to ask.
    var isSound: Bool {
        !patterns.isEmpty && patterns.count <= Song.maxPatterns && tracks.count <= Song.maxTracks && (20...400).contains(tempo) && (0..<12).contains(key.root) && (0...1).contains(swing)
            && Set(tracks.map(\.slot)).count == tracks.count && Set(tracks.map(\.id)).count == tracks.count && Set(patterns.map(\.id)).count == patterns.count
            && tracks.allSatisfy { t in (0..<Song.maxTracks).contains(t.slot) && t.sound.count == 6 && t.sampleBars > 0 && t.movements.allSatisfy { (0..<6).contains($0.knob) && Movement.lengths.indices.contains($0.speed) } }
            && patterns.allSatisfy { p in (1...8).contains(p.bars) && p.parts.allSatisfy { $0.notes.allSatisfy { $0.start >= 0 && $0.length > 0 && $0.end <= p.ticks && (0..<128).contains($0.pitch) } } }
            && sections.allSatisfy { s in (1...256).contains(s.bars) && patterns.contains { $0.id == s.pattern } }
    }
}
