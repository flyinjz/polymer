// What the equalizer stores, in meimei's shape (Core/EqualizerData.swift) so its JSON reads
// unchanged: bands, profiles and the live settings. i2s runs a ten-band graphic EQ (bells at
// `EQProfile.graphicFrequencies`, Q √2); parametric bands from meimei (shelves, cuts, built-in
// presets) are fitted to the ten gains by `EQProfile.graphicGains(fitting:)`.
import Polymer

enum EQFilterType: String, Codable, Sendable { case bell, lowShelf, highShelf, lowCut, highCut, notch, bandPass }

/// One band of meimei's parametric EQ.
struct EQBand: Codable, Equatable, Sendable {
    var id = UUID()
    var type: EQFilterType = .bell
    /// Centre or corner frequency, in Hz.
    var frequency: Double
    var gain = 0.0
    var q = 0.71
    /// Roll-off of the cut filters, in dB/octave (a multiple of 12).
    var slope = 12
    var enabled = true

    init(type: EQFilterType = .bell, frequency: Double, gain: Double = 0, q: Double = 0.71, slope: Int = 12) {
        self.type = type; self.frequency = frequency; self.gain = gain; self.q = q; self.slope = slope
    }

    private enum Keys: String, CodingKey { case id, type, frequency, gain, q, slope, enabled }

    /// Lenient: missing keys take their defaults.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        type = (try? c.decodeIfPresent(EQFilterType.self, forKey: .type)) ?? .bell
        frequency = try c.decode(Double.self, forKey: .frequency)
        gain = (try? c.decodeIfPresent(Double.self, forKey: .gain)) ?? 0
        q = (try? c.decodeIfPresent(Double.self, forKey: .q)) ?? 0.71
        slope = (try? c.decodeIfPresent(Int.self, forKey: .slope)) ?? 12
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }

    /// Engine slots this band needs: cuts cascade one 12 dB/oct filter per step.
    var slotCount: Int { type == .lowCut || type == .highCut ? max(1, slope / 12) : 1 }

    /// Bandwidth in octaves to Q.
    static func q(fromOctaves bw: Double) -> Double {
        let x = Math.log(2) / 2 * bw
        return 1 / (Math.exp(x) - Math.exp(-x))
    }
}

/// A named EQ curve: a built-in starting point (read-only) or one the user saved.
struct EQProfile: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var bands: [EQBand]
    var preampGain: Double
    var isBuiltIn: Bool

    init(id: UUID = UUID(), name: String, bands: [EQBand], preampGain: Double = 0, isBuiltIn: Bool = false) {
        self.id = id; self.name = name; self.bands = bands; self.preampGain = preampGain; self.isBuiltIn = isBuiltIn
    }

    private enum Keys: String, CodingKey { case id, name, bands, preampGain, isBuiltIn, bandGains, bandBypass, bandwidth }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        preampGain = (try? c.decodeIfPresent(Double.self, forKey: .preampGain)) ?? 0
        isBuiltIn = (try? c.decodeIfPresent(Bool.self, forKey: .isBuiltIn)) ?? false
        if let bands = try? c.decodeIfPresent([EQBand].self, forKey: .bands) {
            self.bands = bands
        } else {
            // Profiles saved by meimei's older ten-band graphic EQ.
            let gains = (try? c.decodeIfPresent([Double].self, forKey: .bandGains)) ?? []
            let bypass = (try? c.decodeIfPresent([Bool].self, forKey: .bandBypass)) ?? []
            let octaves = (try? c.decodeIfPresent(Double.self, forKey: .bandwidth)) ?? 1
            bands = Self.graphic(gains: gains, q: EQBand.q(fromOctaves: octaves)).enumerated().map { i, b in
                var b = b; b.enabled = !(bypass.indices.contains(i) && bypass[i]); return b
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(bands, forKey: .bands)
        try c.encode(preampGain, forKey: .preampGain)
        try c.encode(isBuiltIn, forKey: .isBuiltIn)
    }

    /// Centre frequencies of the ten-band graphic EQ.
    static let graphicFrequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    /// Q of the graphic bells.
    static let graphicQ = 2.0.squareRoot()

    /// Ten bells at the graphic frequencies.
    static func graphic(gains: [Double], q: Double = graphicQ) -> [EQBand] {
        graphicFrequencies.enumerated().map { i, f in EQBand(frequency: f, gain: gains.indices.contains(i) ? gains[i] : 0, q: q) }
    }

    /// The ten graphic gains: read directly when `bands` are the ten graphic bells, otherwise
    /// fitted so the graphic EQ's response matches theirs at the ten frequencies (clamped to ±`limit`).
    static func graphicGains(fitting bands: [EQBand], limit: Double = 12) -> [Double] {
        if bands.count == 10, zip(bands, graphicFrequencies).allSatisfy({ $0.type == .bell && $0.frequency == $1 && abs($0.q - graphicQ) < 1e-9 }) {
            return bands.map { $0.enabled ? min(max($0.gain, -limit), limit) : 0 }
        }
        let target = graphicFrequencies.map { f in bands.reduce(0.0) { $0 + ($1.enabled ? EqualizerResponse.gain(atHz: f, band: $1) : 0) } }
        var g = target.map { min(max($0, -limit), limit) }
        for _ in 0..<60 {
            let now = graphicFrequencies.map { EqualizerResponse.graphicGain(atHz: $0, gains: g) }
            for i in 0..<10 { g[i] = min(max(g[i] + 0.6 * (target[i] - now[i]), -limit), limit) }
        }
        return g.map { ($0 * 10).rounded() / 10 }
    }
}

extension EQProfile {
    static let flatID = builtInID(1)

    private static func builtInID(_ n: Int) -> UUID {
        let digits = String(n)
        return UUID(uuidString: "9E5B0000-0000-4000-8000-" + String(repeating: "0", count: 12 - digits.count) + digits)!
    }

    private static func builtIn(_ n: Int, _ name: String, preamp: Double = 0, _ bands: [EQBand]) -> EQProfile {
        EQProfile(id: builtInID(n), name: name, bands: bands, preampGain: preamp, isBuiltIn: true)
    }

    /// meimei's built-in profiles (same ids, names and bands).
    static let builtIns: [EQProfile] = [
        builtIn(1, "Flat", []),
        builtIn(2, "Bass Boost", preamp: -5, [EQBand(type: .lowShelf, frequency: 105, gain: 6), EQBand(frequency: 60, gain: 1.5, q: 1)]),
        builtIn(3, "Treble Boost", preamp: -5, [EQBand(type: .highShelf, frequency: 4500, gain: 5.5)]),
        builtIn(4, "Vocal", preamp: -3, [EQBand(type: .lowCut, frequency: 90, slope: 12), EQBand(frequency: 250, gain: -2, q: 1.2),
                                         EQBand(frequency: 2800, gain: 3, q: 0.9), EQBand(type: .highShelf, frequency: 9000, gain: -1.5)]),
        builtIn(5, "Rock", preamp: -4, [EQBand(type: .lowShelf, frequency: 90, gain: 4), EQBand(frequency: 700, gain: -2, q: 0.8),
                                        EQBand(type: .highShelf, frequency: 5000, gain: 3.5)]),
        builtIn(6, "Pop", preamp: -3, [EQBand(frequency: 120, gain: 2, q: 0.9), EQBand(frequency: 400, gain: 2.5, q: 0.8),
                                       EQBand(type: .highShelf, frequency: 8000, gain: -1)]),
        builtIn(7, "Classical", preamp: -3, [EQBand(type: .lowShelf, frequency: 120, gain: 2.5), EQBand(type: .highShelf, frequency: 6000, gain: 2.5)]),
        builtIn(8, "Electronic", preamp: -5, [EQBand(type: .lowShelf, frequency: 80, gain: 5), EQBand(frequency: 500, gain: -1.5, q: 0.9),
                                              EQBand(type: .highShelf, frequency: 7000, gain: 4)]),
        builtIn(9, "Loudness", preamp: -5, [EQBand(type: .lowShelf, frequency: 100, gain: 5), EQBand(frequency: 3000, gain: -1, q: 0.7),
                                            EQBand(type: .highShelf, frequency: 10000, gain: 4)]),
        builtIn(10, "Hip-Hop", preamp: -6, [EQBand(frequency: 55, gain: 6, q: 0.9), EQBand(frequency: 300, gain: -2, q: 1),
                                            EQBand(frequency: 3500, gain: 1.5, q: 1)]),
        builtIn(11, "Acoustic", preamp: -2, [EQBand(frequency: 200, gain: 1.5, q: 0.8), EQBand(frequency: 2500, gain: 2, q: 0.9),
                                             EQBand(type: .highShelf, frequency: 9000, gain: 1.5)]),
        builtIn(12, "Spoken Word", preamp: -3, [EQBand(type: .lowCut, frequency: 100, slope: 24), EQBand(frequency: 3000, gain: 3, q: 0.8),
                                                EQBand(type: .highCut, frequency: 12000, slope: 12)]),
        builtIn(13, "Late Night", preamp: -1, [EQBand(type: .lowShelf, frequency: 120, gain: -4), EQBand(frequency: 2500, gain: 1.5, q: 0.8),
                                               EQBand(type: .highShelf, frequency: 7000, gain: -3)]),
        builtIn(14, "Warm", preamp: -2, [EQBand(type: .lowShelf, frequency: 200, gain: 2), EQBand(type: .highShelf, frequency: 6000, gain: -2.5)]),
        builtIn(15, "Bright", preamp: -3, [EQBand(frequency: 300, gain: -1.5, q: 0.7), EQBand(type: .highShelf, frequency: 3500, gain: 3)]),
    ]
}

/// The live equalizer state, saved as `<data>/equalizer.json`: meimei's `EqualizerSettingsData`
/// keys, plus `customProfiles` (meimei kept those in a second defaults key).
struct EqualizerSettings: Codable, Equatable, Sendable {
    var enabled = false
    /// Gain before the filters (headroom for boosts), in dB.
    var preampGain = 0.0
    var bands: [EQBand] = []
    var autoPreamp = false
    var gainRange = 12.0
    var activeProfileID: UUID? = EQProfile.flatID
    var showAnalyzer = true
    var customProfiles: [EQProfile] = []

    init() {}

    private enum Keys: String, CodingKey { case enabled, preampGain, bands, autoPreamp, gainRange, activeProfileID, showAnalyzer, customProfiles, bandGains, bandBypass, bandwidth }

    /// Lenient: every key is optional; meimei's legacy `bandGains` files read as graphic bands.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        preampGain = (try? c.decodeIfPresent(Double.self, forKey: .preampGain)) ?? 0
        autoPreamp = (try? c.decodeIfPresent(Bool.self, forKey: .autoPreamp)) ?? false
        gainRange = (try? c.decodeIfPresent(Double.self, forKey: .gainRange)) ?? 12
        activeProfileID = try? c.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        showAnalyzer = (try? c.decodeIfPresent(Bool.self, forKey: .showAnalyzer)) ?? true
        customProfiles = (try? c.decodeIfPresent([EQProfile].self, forKey: .customProfiles)) ?? []
        if let bands = try? c.decodeIfPresent([EQBand].self, forKey: .bands) {
            self.bands = bands
        } else if let gains = try? c.decodeIfPresent([Double].self, forKey: .bandGains) {
            bands = EQProfile.graphic(gains: gains)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(preampGain, forKey: .preampGain)
        try c.encode(bands, forKey: .bands)
        try c.encode(autoPreamp, forKey: .autoPreamp)
        try c.encode(gainRange, forKey: .gainRange)
        try c.encodeIfPresent(activeProfileID, forKey: .activeProfileID)
        try c.encode(showAnalyzer, forKey: .showAnalyzer)
        try c.encode(customProfiles, forKey: .customProfiles)
    }
}

/// Magnitude response of the EQ in dB: RBJ biquads as the engine runs them, at 48 kHz
/// (meimei's `EqualizerResponse`, the reference the self-test checks the engine against).
enum EqualizerResponse {
    static let sampleRate = 48_000.0

    static func gain(atHz hz: Double, settings: EqualizerSettings) -> Double {
        settings.bands.reduce(settings.preampGain) { $0 + ($1.enabled ? gain(atHz: hz, band: $1) : 0) }
    }

    /// The graphic EQ (bells at the ten frequencies, Q √2) without preamp; allocates nothing.
    static func graphicGain(atHz hz: Double, gains: [Double]) -> Double {
        var sum = 0.0
        for i in 0..<min(gains.count, 10) {
            sum += gain(atHz: hz, type: .bell, frequency: EQProfile.graphicFrequencies[i], gain: gains[i], q: EQProfile.graphicQ, slots: 1)
        }
        return sum
    }

    static func gain(atHz hz: Double, band: EQBand) -> Double {
        gain(atHz: hz, type: band.type, frequency: band.frequency, gain: band.gain, q: band.q, slots: band.slotCount)
    }

    static func gain(atHz hz: Double, type: EQFilterType, frequency: Double, gain: Double, q: Double, slots: Int) -> Double {
        let w = 2 * Double.pi * hz / sampleRate
        let w0 = 2 * Double.pi * min(frequency, sampleRate * 0.49) / sampleRate
        let cw = Math.cos(w0), sw = Math.sin(w0)
        let a = AudioMath.pow10(gain / 40)
        let c: (Double, Double, Double, Double, Double, Double)
        var repeats = 1.0
        switch type {
        case .bell:
            guard abs(gain) > 0.001 else { return 0 }
            let alpha = sw / (2 * q)
            c = (1 + alpha * a, -2 * cw, 1 - alpha * a, 1 + alpha / a, -2 * cw, 1 - alpha / a)
        case .lowShelf, .highShelf:
            guard abs(gain) > 0.001 else { return 0 }
            let alpha = sw / 2 * 2.0.squareRoot()
            let s = 2 * a.squareRoot() * alpha
            if type == .lowShelf {
                c = (a * ((a + 1) - (a - 1) * cw + s), 2 * a * ((a - 1) - (a + 1) * cw), a * ((a + 1) - (a - 1) * cw - s),
                     (a + 1) + (a - 1) * cw + s, -2 * ((a - 1) + (a + 1) * cw), (a + 1) + (a - 1) * cw - s)
            } else {
                c = (a * ((a + 1) + (a - 1) * cw + s), -2 * a * ((a - 1) + (a + 1) * cw), a * ((a + 1) + (a - 1) * cw - s),
                     (a + 1) - (a - 1) * cw + s, 2 * ((a - 1) - (a + 1) * cw), (a + 1) - (a - 1) * cw - s)
            }
        case .lowCut, .highCut:
            let alpha = sw / (2 * 0.5.squareRoot())
            repeats = Double(slots)
            c = type == .lowCut ? ((1 + cw) / 2, -(1 + cw), (1 + cw) / 2, 1 + alpha, -2 * cw, 1 - alpha)
                                : ((1 - cw) / 2, 1 - cw, (1 - cw) / 2, 1 + alpha, -2 * cw, 1 - alpha)
        case .notch:
            let alpha = sw / (2 * q)
            c = (1, -2 * cw, 1, 1 + alpha, -2 * cw, 1 - alpha)
        case .bandPass:
            let alpha = sw / (2 * q)
            c = (alpha, 0, -alpha, 1 + alpha, -2 * cw, 1 - alpha)
        }
        let db = 20 * AudioMath.log10(magnitude(c.0, c.1, c.2, w) / magnitude(c.3, c.4, c.5, w))
        return max(-120, db * repeats)
    }

    private static func magnitude(_ c0: Double, _ c1: Double, _ c2: Double, _ w: Double) -> Double {
        let re = c0 + c1 * Math.cos(w) + c2 * Math.cos(2 * w)
        let im = -(c1 * Math.sin(w) + c2 * Math.sin(2 * w))
        return max(1e-12, (re * re + im * im).squareRoot())
    }
}
