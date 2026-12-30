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
    mutating func unit() -> Double { Double(next() >> 11) / 9007199254740992 }
}

/// A named sound.
struct Preset {
    let name: String, sound: [Double]
    var insert = Insert.none, amount = 0.5, movements: [Movement] = [], reverb = 0.0, echo = 0.0
    init(_ name: String, _ sound: [Double], _ insert: Insert = .none, _ amount: Double = 0.5, _ movements: [Movement] = [], reverb: Double = 0, echo: Double = 0) {
        self.name = name; self.sound = sound; self.insert = insert; self.amount = amount; self.movements = movements; self.reverb = reverb; self.echo = echo
    }
    func apply(to t: inout Track) {
        t.preset = name; t.sound = sound; t.insert = insert; t.amount = amount; t.movements = movements; t.reverb = reverb; t.echo = echo
    }

    private static func move(_ knob: Int, _ shape: Movement.Shape, _ speed: Int, _ depth: Double) -> Movement { Movement(knob: knob, shape: shape, speed: speed, depth: depth) }
    static func all(_ k: Kind) -> [Preset] { table[k]! }
    private static let table: [Kind: [Preset]] = [
        .kick: [Preset("House", [0.45, 0.5, 0.42, 0.35, 0.4, 0.6]), Preset("Dubstep", [0.4, 0.75, 0.5, 0.6, 0.5, 0.7]), Preset("Jungle", [0.6, 0.4, 0.25, 0.3, 0.55, 0.4]),
                Preset("808", [0.3, 0.25, 0.95, 0.3, 0.15, 0.2]), Preset("Distorted", [0.5, 0.9, 0.6, 1, 0.7, 0.8], .fold, 0.45), Preset("Rubber", [0.75, 1, 0.35, 0.15, 0, 0.9])],
        .snare: [Preset("House", [0.5, 0.4, 0.4, 0.8, 0.3, 0.4], reverb: 0.22), Preset("Dubstep", [0.45, 0.65, 0.6, 0.35, 0.65, 0.5], reverb: 0.3), Preset("Jungle", [0.65, 0.6, 0.35, 0.05, 0.4, 0.3], reverb: 0.14),
                 Preset("Rimshot", [1, 0.15, 0, 0, 0.7, 0.1], reverb: 0.2), Preset("Broken glass", [0.9, 1, 0.75, 0.3, 0.8, 1], .ring, 0.7, reverb: 0.3), Preset("Trash can", [0.3, 0.6, 0.6, 0.4, 0.9, 0.6], .comb, 0.75, reverb: 0.15)],
        .clap: [Preset("Tight", [0.55, 0.3, 0.25, 0.2, 0.6, 0.4], reverb: 0.25), Preset("Loose crowd", [0.4, 0.85, 0.5, 0.15, 1, 1], reverb: 0.45), Preset("Warehouse", [0.35, 0.45, 0.6, 0.7, 0.8, 0.6], reverb: 0.6),
                Preset("Finger snap", [0.95, 0.1, 0.08, 0.1, 0.2, 0], reverb: 0.4), Preset("Machine gun", [0.6, 0.6, 0.2, 0.8, 0.5, 1], .crush, 0.45)],
        .hats: [Preset("House", [0.55, 0.3, 0.45, 0.15, 0.4, 0.45], reverb: 0.06), Preset("Crisp", [0.7, 0.25, 0.6, 0.4, 0.5, 0.35], reverb: 0.1), Preset("Shuffle", [0.6, 0.2, 0.5, 0.25, 0.5, 0.4], reverb: 0.1),
                Preset("Ticking", [0.9, 0.18, 1, 0.2, 0.8, 0.3], .none, 0.5, [move(0, .steps, 0, 0.8)], echo: 0.2), Preset("Rust", [0.2, 0.45, 0.9, 1, 0.7, 0.7], .crush, 0.5), Preset("Air", [0.8, 0.6, 0, 0, 1, 0.9], reverb: 0.35)],
        .perc: [Preset("Bongo", [0.3, 0.3, 0.05, 0.12, 0.2, 0.5], reverb: 0.15), Preset("Wood block", [0.05, 0.12, 0.35, 0.05, 0.3, 0.6], reverb: 0.25), Preset("Laser", [1, 0.45, 0.2, 0, 0.4, 0.8], echo: 0.35),
                Preset("Cowbell", [0, 0.4, 0.8, 0, 0.7, 0.3], reverb: 0.1), Preset("Water drop", [0.6, 0.2, 0, 0, 0, 1], .none, 0.5, [move(0, .steps, 0, 0.8)], reverb: 0.5, echo: 0.4), Preset("Anvil", [0.1, 0.65, 1, 0.3, 0.6, 0.5], .ring, 0.55, reverb: 0.35)],
        .breaks: [Preset("Clean", [0.5, 0, 0.25, 0.2, 0.6, 0.5], reverb: 0.08), Preset("Jungle", [0.55, 0.22, 0.28, 0.45, 0.6, 0.5], reverb: 0.1), Preset("Sped up", [0.85, 0.15, 0.4, 0.4, 0.4, 0.7], reverb: 0.1),
                  Preset("Sampler", [0.4, 0.7, 0.2, 0.6, 0.3, 0.3]), Preset("Shredded", [0.5, 0.2, 0.3, 0.6, 0.3, 0.8], .smear, 0.6), Preset("Tunnel", [0.35, 0.1, 0.35, 0.5, 0.8, 0.8], .comb, 0.7, reverb: 0.3)],
        .sub: [Preset("Pure", [0.05, 0.2, 0, 0.1, 0.15, 0]), Preset("Warm", [0.25, 0.3, 0.15, 0.45, 0.4, 0.2]), Preset("House", [0.45, 0.45, 0.6, 0.4, 0.1, 0.1]), Preset("Growing", [0.5, 0.25, 0, 0.6, 0.2, 0.3], .none, 0.5, [move(1, .rise, 3, 0.8)]),
               Preset("Bouncing", [0.6, 0.4, 0.9, 0.7, 0.05, 0.2])],
        .reese: [Preset("Classic", [0.45, 0.4, 0.45, 0.35, 0.3, 0.5]), Preset("Dark", [0.3, 0.6, 0.2, 0.5, 0.4, 0.7]), Preset("Swarm", [1, 0.7, 0.65, 0.4, 0.2, 0.4]), Preset("Tearing", [0.6, 0.8, 0.8, 0.95, 0.15, 0.5], .fold, 0.6),
                 Preset("Rolling", [0.5, 0.6, 0.35, 0.6, 0.1, 0.5], .none, 0.5, [move(2, .wave, 1, 0.72)])],
        .acid: [Preset("Classic", [0.2, 0.75, 0.55, 0.35, 0.35, 0]), Preset("Square", [0.15, 0.8, 0.6, 0.3, 0.3, 1]), Preset("Screaming", [0.35, 1, 0.6, 0.5, 0.9, 0.2], echo: 0.25), Preset("Rubber", [0.1, 0.5, 0.45, 0.15, 0.1, 0.6]),
                Preset("Opening up", [0.3, 0.85, 0.4, 0.4, 0.5, 0], .none, 0.5, [move(0, .wave, 6, 0.8)], echo: 0.3)],
        .growl: [Preset("Wobble", [0.9, 0.4, 0.25, 0.5, 0.4, 0.5]), Preset("Talking", [0.7, 0.75, 0.5, 0.7, 0.3, 0.65]), Preset("Machine", [0.9, 0.55, 0.9, 0.8, 0.4, 0.75]), Preset("Screech", [0.6, 1, 0.8, 1, 0.8, 1], .ring, 0.6),
                 Preset("Swallowed", [1, 0.2, 0.6, 0.9, 0.2, 0.35], .comb, 0.65), Preset("Broken radio", [0.8, 0.9, 0.7, 0.8, 0.5, 0.8], .smear, 0.5, [move(1, .steps, 1, 0.9)])],
        .chords: [Preset("Stab", [0.45, 0.5, 0.02, 0.35, 0.35, 0.65], reverb: 0.35, echo: 0.25), Preset("Organ", [0, 0.6, 0, 0.1, 0.1, 0], reverb: 0.2), Preset("Pad", [0.7, 0.3, 0.6, 0.75, 0.6, 0.1], reverb: 0.6), Preset("Rave", [1, 0.85, 0, 0.2, 0.8, 0.4], reverb: 0.3, echo: 0.2),
                  Preset("Chopped pad", [0.8, 0.5, 0.3, 0.5, 0.6, 0], .gate, 1, reverb: 0.4), Preset("Seasick", [0.7, 0.45, 0.3, 0.6, 0.7, 0.2], .none, 0.5, [move(4, .wave, 3, 1), move(1, .wave, 4, 0.7)], reverb: 0.5)],
        .lead: [Preset("Bell", [0.15, 0.6, 0.45, 0.1, 0.5, 0.5], reverb: 0.45, echo: 0.4), Preset("Glass", [0, 0.75, 1, 0.2, 0.6, 0.8], reverb: 0.55, echo: 0.35), Preset("Reed", [0.9, 0.5, 0, 0.45, 0.6, 0.2], reverb: 0.3, echo: 0.3), Preset("Music box", [0.05, 0.35, 0.9, 0.05, 0.3, 0.9], reverb: 0.5),
                Preset("Toy", [0.6, 0.4, 0.5, 0.7, 0.8, 0.4], .crush, 0.6, echo: 0.4)],
        .hoover: [Preset("Rave", [0.6, 0.6, 0.75, 0.7, 0.02, 0.6], reverb: 0.3), Preset("Dive", [0.7, 1, 0.8, 0.8, 0, 0.5], reverb: 0.35, echo: 0.2), Preset("Choir of saws", [1, 0.15, 0.55, 1, 0.5, 0.3], reverb: 0.55), Preset("Alarm", [0.4, 0.8, 1, 0.5, 0, 0.8], .gate, 0.9, reverb: 0.2)],
        .string: [Preset("Harp", [0.6, 0.6, 0.05, 0.05, 0.4, 0], reverb: 0.4), Preset("Muted", [0.35, 0.15, 0.1, 0.1, 0.7, 0.2], reverb: 0.15), Preset("Loose cable", [0.8, 0.7, 0.85, 1, 0.6, 0.35], reverb: 0.4), Preset("Prepared piano", [0.9, 0.45, 0.7, 0.05, 0.9, 0.3], .ring, 0.4, reverb: 0.3),
                  Preset("Distorted", [1, 0.9, 0, 0.1, 0.5, 1], reverb: 0.2, echo: 0.2), Preset("Rubber band", [0.5, 0.3, 0.3, 0.8, 1, 0.4])],
        .siren: [Preset("Dub", [0.45, 0.7, 0.3, 0.5, 0.2, 0.2], reverb: 0.4, echo: 0.75), Preset("Police", [0.15, 0.6, 0.6, 0.7, 0.1, 0.3], reverb: 0.3, echo: 0.4), Preset("Bird", [0.95, 1, 0, 0.9, 0, 0], reverb: 0.6, echo: 0.6), Preset("Game over", [0.6, 1, 1, 0.8, 0, 0.6], .crush, 0.6, echo: 0.4)],
        .voice: [Preset("Choir", [0.5, 0.3, 0.3, 0.4, 0.7, 0.45], reverb: 0.65), Preset("Robot", [0.4, 0.8, 0, 0, 0.1, 0], .comb, 0.5, reverb: 0.2), Preset("Giant", [1, 0.2, 0.15, 0.2, 0.5, 0.2], reverb: 0.4), Preset("Chipmunk", [0, 0.85, 0.1, 0.3, 0.1, 0], echo: 0.4),
                 Preset("Whisper", [0.5, 0.5, 1, 0, 0.3, 0.2], reverb: 0.5, echo: 0.3), Preset("Chopped", [0.35, 0.7, 0.1, 0.3, 0.4, 0], .gate, 0.95, reverb: 0.35, echo: 0.3)],
        .grains: [Preset("Drum choir", [0.05, 0, 0, 0.35, 0, 0.6], reverb: 0.5), Preset("Cloud", [0.3, 0.95, 0.7, 0.2, 0.4, 0.6], reverb: 0.7), Preset("Insects", [0.55, 0.3, 0.5, 0.6, 0.3, 0.95], reverb: 0.4, echo: 0.3), Preset("Frozen", [0.12, 0.3, 0, 0, 0, 0.5], reverb: 0.6),
                  Preset("Scrubbed", [0.5, 0.15, 0, 0, 0, 0.7], .none, 0.5, [move(0, .steps, 1, 1)], reverb: 0.3), Preset("Backwards", [0.6, 0.85, 0.3, 0.5, 1, 0.55], reverb: 0.6)],
        .metal: [Preset("Kalimba", [0.35, 0.35, 0.3, 0, 0, 0.4], reverb: 0.35), Preset("Bell", [0.67, 0.6, 0.75, 0.05, 0, 0.7], reverb: 0.5), Preset("Sheet of steel", [1, 0.95, 0.65, 1, 0, 1], reverb: 0.5), Preset("Bowed", [0.7, 0.5, 0.4, 0.3, 1, 0.8], reverb: 0.7),
                 Preset("Gong", [0.95, 0.7, 1, 0.6, 0.1, 0.9], reverb: 0.6), Preset("Glitch bell", [0.6, 0.8, 0.45, 0.2, 0, 1], .smear, 0.7, reverb: 0.4)],
        .bounce: [Preset("Marble", [0.5, 0.6, 0.35, 0.5, 0.15, 0.7], reverb: 0.4), Preset("Rubber ball", [0.8, 0.75, 0.05, 0.4, 0.4, 0.4], reverb: 0.2), Preset("Zip", [0.2, 0.7, 0.2, 0.9, 0.1, 1], echo: 0.3), Preset("Falling down stairs", [0.6, 0.95, 0.6, 0.15, 0.25, 0.9], reverb: 0.35),
                  Preset("Ping-pong", [0.95, 0.5, 0, 0.5, 0.2, 1], echo: 0.5)],
        .chaos: [Preset("Edge", [0.55, 0.3, 0.3, 0.6, 0.3, 0.2]), Preset("Storm", [1, 0.8, 0.6, 0.7, 0.9, 0.3], reverb: 0.3), Preset("Tractor", [0.75, 0, 0.5, 0.4, 0.2, 0.1]), Preset("Flutter", [0.6, 0.45, 0.4, 0.65, 0.4, 0.1], .none, 0.5, [move(0, .steps, 0, 0.85)]),
                 Preset("Dial-up", [0.7, 0.85, 0.7, 0.9, 0.5, 0], .none, 0.5, [move(1, .steps, 1, 1), move(3, .wave, 2, 0.8)], echo: 0.25)],
    ]
}

/// Starting points: tracks with sounds and one loop, all written by hand.
enum Kit: String, CaseIterable {
    case empty, house, dubstep, jungle
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    static func track(_ kind: Kind, _ id: Int, slot: Int, preset: String? = nil) -> Track {
        var t = Track(id: id, kind: kind, name: kind.name, slot: slot, preset: "", sound: Array(repeating: 0.5, count: 6), duck: kind.duck)
        (Preset.all(kind).first { $0.name == preset } ?? Preset.all(kind)[0]).apply(to: &t)
        return t
    }

    var song: Song {
        var s = Song()
        /// `notes` are (step, length in steps, scale degree or slice, style); hits come from a string of 0...9 per 16th.
        func add(_ kind: Kind, _ preset: String, level: Double = 0.75, pan: Double = 0.5, hits: String = "", _ notes: [(Double, Double, Int, Int)] = [], from: Int? = nil, velocity: Double = 0.85) {
            let id = s.tracks.count
            var t = Kit.track(kind, id, slot: id, preset: preset)
            t.level = level; t.pan = pan
            s.tracks.append(t)
            var out = hits.utf8.enumerated().compactMap { i, c -> Note? in c == 45 ? nil : Note(start: i * stepTicks, length: stepTicks, pitch: kind == .breaks ? i / 2 % 16 : 60, velocity: Double(c == 111 ? 8 : c - 48) / 9, style: c == 111 ? 1 : 0) }
            out += notes.map { Note(start: Int($0.0 * 24), length: max(4, Int($0.1 * 24)), pitch: kind == .breaks ? $0.2 : s.key.pitch($0.2, from: from ?? kind.low), velocity: velocity, style: $0.3) }
            s.patterns[0][id] = out
        }
        switch self {
        case .empty:
            s.tempo = 130
        case .house:
            s.tempo = 126; s.swing = 0.22; s.key = Key(root: 9, scale: .minor)
            add(.kick, "House", hits: "9---9---9---9---9---9---9---9--4")
            add(.clap, "Tight", level: 0.7, hits: "----8-------8-------8-------8--5")
            add(.hats, "House", hits: "5-o35-o35-o35-o45-o35-o35-o35-o4")
            add(.perc, "Water drop", level: 0.62, [(3, 1, 7, 0), (6, 1, 4, 0), (11, 1, 9, 0), (14, 1, 7, 0), (19, 1, 7, 0), (22, 1, 11, 0), (27, 1, 4, 0)])
            add(.acid, "Opening up", level: 0.7, [(0, 1, 0, 0), (2, 1, 7, 0), (3, 1, 0, 0), (5, 1, 2, 0), (6, 2, 4, 1), (8, 1, 0, 0), (10, 1, 7, 0), (11, 2, 8, 1), (13, 1, 0, 0), (14, 1, 3, 0),
                                                 (16, 1, 0, 0), (18, 1, 7, 0), (19, 1, 0, 0), (21, 1, 2, 0), (22, 2, 9, 1), (24, 1, 0, 0), (26, 1, 7, 0), (27, 1, 5, 0), (29, 2, 3, 1), (31, 1, 1, 0)])
            add(.sub, "House", level: 0.72, [(2, 1.8, 0, 0), (6, 1.8, 0, 0), (10, 1.8, 0, 0), (14, 1.8, 2, 0), (18, 1.8, 0, 0), (22, 1.8, 0, 0), (26, 1.8, -2, 0), (30, 1.8, -1, 0)])
            add(.chords, "Stab", level: 0.66, [0, 2, 4, 6].flatMap { d in [(3.0, 1.5, d, 0), (6, 1.5, d, 0), (19, 1.5, d, 0), (22, 1.5, d + 1, 0), (27, 1.5, d + 1, 0)] })
            add(.voice, "Chopped", level: 0.7, [(10, 5, 4, 5), (26, 3, 7, 6), (29, 3, 5, 4)])
        case .dubstep:
            s.tempo = 140; s.swing = 0.04; s.key = Key(root: 5, scale: .phrygian)
            add(.kick, "Dubstep", hits: "9---------7-----9--6------7-----")
            add(.snare, "Dubstep", hits: "--------9---------------9-----23")
            add(.hats, "Ticking", level: 0.78, hits: "6-3-6-3-6-366-3-6-3-6-3-6-3-4567")
            add(.sub, "Pure", level: 0.72, [(0, 6, 0, 0), (10, 5, 0, 0), (16, 7, 0, 0), (26, 3, 1, 0), (29, 3, -1, 0)])
            add(.growl, "Talking", level: 0.72, [(0, 3, 0, 4), (3, 3, 0, 5), (6, 2, 7, 6), (10, 4, 0, 2), (16, 4, 0, 4), (20, 2, 1, 7), (22, 2, 0, 6), (26, 5, 0, 3)])
            add(.chaos, "Flutter", level: 0.6, [(14, 2, 7, 0), (30, 2, 8, 0)])
            add(.metal, "Glitch bell", level: 0.62, [(4, 2, 7, 0), (11, 2, 11, 0), (20, 2, 8, 0), (27, 2, 9, 0)])
            add(.bounce, "Marble", level: 0.72, [(12, 4, 4, 0), (24, 8, 7, 0)])
            add(.siren, "Dub", level: 0.65, [(0, 3, 4, 1)])
        case .jungle:
            s.tempo = 168; s.swing = 0.12; s.key = Key(root: 7, scale: .minor)
            add(.breaks, "Jungle", [(0, 2, 0, 0), (2, 2, 1, 0), (4, 2, 2, 0), (6, 2, 3, 0), (8, 1, 0, 0), (9, 1, 0, 0), (10, 2, 5, 0), (12, 2, 2, 0), (14, 1, 7, 0), (15, 1, 7, 1),
                                    (16, 2, 0, 0), (18, 2, 1, 0), (20, 2, 10, 0), (22, 2, 11, 0), (24, 2, 13, 1), (26, 2, 5, 0), (28, 1, 2, 0), (29, 1, 2, 0), (30, 0.66, 2, 0), (30.67, 0.66, 2, 0), (31.33, 0.66, 2, 0)], velocity: 0.95)
            add(.kick, "Jungle", level: 0.75, hits: "9---------8-----9---------8-----")
            add(.hats, "Shuffle", level: 0.72, hits: "6-4-6-4-6-4-6-4o6-4-6-4-6-4-6-45")
            add(.reese, "Dark", level: 0.72, [(0, 6, 0, 0), (6, 4, 0, 0), (10, 6, 4, 0), (16, 10, 2, 0), (26, 3, 1, 0), (29, 3, -1, 0)])
            add(.grains, "Drum choir", level: 0.66, [0, 2, 4, 8].flatMap { d in [(0.0, 15.5, d, 0), (16, 15.5, d - 2, 0)] })
            add(.string, "Harp", level: 0.7, [(2, 2, 7, 0), (5, 2, 9, 0), (7, 3, 11, 0), (13, 2, 8, 0), (18, 2, 7, 0), (21, 2, 9, 0), (23, 3, 13, 0), (29, 2, 11, 0)])
            add(.bounce, "Zip", level: 0.7, [(14, 2, 7, 1), (28, 4, 4, 0)])
            add(.siren, "Bird", level: 0.62, [(8, 1, 7, 0), (25, 1, 9, 2)])
        }
        return s
    }
}
