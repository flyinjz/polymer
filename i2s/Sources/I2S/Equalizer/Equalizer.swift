// The equalizer: ten graphic gains and a preamp, presets (meimei's built-ins fitted to the ten
// bands, plus the user's), on/off; pushed to the player's preamp and `ParametricEQ` through
// `Player.setEqualizer` (lock-free `setBandsLive`), saved 0.4 s after a change to
// `<data>/equalizer.json`. The spectrum reads the player's tap.
import Polymer

@MainActor
@Observable
final class Equalizer {
    static let fileName = "equalizer.json"
    static let bandCount = 10
    /// Gain limit of a band and the graph's vertical scale, in dB.
    static let range = 12.0
    /// Built-in profiles' graphic gains, fitted once.
    static let builtInGains: [UUID: [Double]] = Dictionary(uniqueKeysWithValues: EQProfile.builtIns.map {
        ($0.id, EQProfile.graphicGains(fitting: $0.bands, limit: range))
    })

    private(set) var enabled = false
    private(set) var gains = [Double](repeating: 0, count: bandCount)
    /// Preamp, in dB.
    private(set) var preamp = 0.0
    /// The profile the gains came from; nil once a band is edited.
    private(set) var activeProfileID: UUID? = EQProfile.flatID
    private(set) var userProfiles: [EQProfile] = []
    private(set) var showAnalyzer = true
    /// A/B comparison slot and band solo state (DAW-style auditioning).
    enum Slot: String { case a = "A", b = "B" }
    struct Snapshot: Equatable {
        var gains: [Double]
        var preamp: Double
        var activeProfileID: UUID?
    }
    private(set) var slot: Slot = .a
    private(set) var soloBand: Int?
    @ObservationIgnored private var otherSlot = Snapshot(gains: [Double](repeating: 0, count: bandCount), preamp: 0, activeProfileID: EQProfile.flatID)
    @ObservationIgnored private var undoStack: [Snapshot] = []
    @ObservationIgnored private var redoStack: [Snapshot] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    @ObservationIgnored let player: Player
    @ObservationIgnored let analyzer: SpectrumAnalyzer
    @ObservationIgnored let file: String?
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// `folder` nil: nothing is read or written.
    init(player: Player, folder: String? = nil, files: any FileSystem = Platform.files) {
        self.player = player
        analyzer = player.analyzer
        file = folder.map { Path.join($0, Self.fileName) }
        self.files = files
        load()
        push(save: false)
        player.equalizer = self
    }

    var profiles: [EQProfile] { EQProfile.builtIns + userProfiles }
    var activeName: String { activeProfileID.flatMap { id in profiles.first { $0.id == id }?.name } ?? "Custom" }
    var isFlat: Bool { preamp == 0 && gains.allSatisfy { $0 == 0 } }

    /// The response in dB at `hz`: what the curve draws (0 when off).
    func response(atHz hz: Double) -> Double {
        enabled ? preamp + EqualizerResponse.graphicGain(atHz: hz, gains: effectiveGains) : 0
    }

    /// Gains pushed to the audio engine (when a band is soloed, all other bands are zeroed).
    var effectiveGains: [Double] {
        guard let solo = soloBand, gains.indices.contains(solo) else { return gains }
        var out = [Double](repeating: 0, count: gains.count)
        out[solo] = gains[solo]
        return out
    }

    private var currentSnapshot: Snapshot {
        Snapshot(gains: gains, preamp: preamp, activeProfileID: activeProfileID)
    }

    private func recordUndo() {
        let snap = currentSnapshot
        if undoStack.last != snap {
            undoStack.append(snap)
            if undoStack.count > 32 { undoStack.removeFirst() }
            redoStack.removeAll(keepingCapacity: true)
        }
    }

    // MARK: Editing

    func setEnabled(_ on: Bool) { enabled = on; push() }

    func setGain(_ band: Int, _ db: Double) {
        guard gains.indices.contains(band) else { return }
        let v = Self.clamp(db)
        guard v != gains[band] else { return }
        recordUndo()
        gains[band] = v
        activeProfileID = nil
        push()
    }

    func setPreamp(_ db: Double) {
        let v = Self.clamp(db)
        guard v != preamp else { return }
        recordUndo()
        preamp = v
        push()
    }

    func setShowAnalyzer(_ on: Bool) { showAnalyzer = on; changed() }

    /// Loads a profile's gains and preamp (turning the EQ on).
    func apply(_ id: UUID) {
        guard let p = profiles.first(where: { $0.id == id }) else { return }
        recordUndo()
        gains = Self.builtInGains[id] ?? EQProfile.graphicGains(fitting: p.bands, limit: Self.range)
        preamp = Self.clamp(p.preampGain)
        activeProfileID = id
        enabled = true
        push()
    }

    /// Every gain negated (meimei "Invert Gains").
    func invertGains() { setGains(gains.map { -$0 }) }

    /// Every gain times `factor` (meimei "Halve Gains": 0.5).
    func scaleGains(by factor: Double) { setGains(gains.map { $0 * factor }) }

    private func setGains(_ new: [Double]) {
        let v = new.map(Self.clamp)
        guard v != gains else { return }
        recordUndo()
        gains = v
        activeProfileID = nil
        push()
    }

    /// Every band and the preamp to 0 dB (the Flat profile).
    func reset() {
        recordUndo()
        gains = [Double](repeating: 0, count: Self.bandCount)
        preamp = 0
        soloBand = nil
        activeProfileID = EQProfile.flatID
        push()
    }

    /// Toggles solo on one band so you can audition its contribution in isolation.
    func toggleSolo(_ band: Int?) {
        if let band, gains.indices.contains(band) {
            soloBand = (soloBand == band) ? nil : band
        } else {
            soloBand = nil
        }
        push(save: false)
    }

    /// Swaps between A and B curves without losing either.
    func toggleAB() {
        let prev = currentSnapshot
        gains = otherSlot.gains
        preamp = otherSlot.preamp
        activeProfileID = otherSlot.activeProfileID
        otherSlot = prev
        slot = (slot == .a) ? .b : .a
        push()
    }

    /// Copies the active A/B curve into the inactive slot.
    func copyToOtherSlot() {
        otherSlot = currentSnapshot
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(currentSnapshot)
        gains = prev.gains; preamp = prev.preamp; activeProfileID = prev.activeProfileID
        push()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(currentSnapshot)
        gains = next.gains; preamp = next.preamp; activeProfileID = next.activeProfileID
        push()
    }

    /// Exports the current curve in Equalizer APO / AutoEQ text format.
    func exportAPO() -> String {
        var lines = ["Preamp: \(Format.decimal(preamp, places: 1)) dB"]
        for i in 0..<gains.count {
            let hz = Int(EQProfile.graphicFrequencies[i].rounded())
            lines.append("Filter \(i + 1): ON PK Fc \(hz) Hz Gain \(Format.decimal(gains[i], places: 1)) dB Q \(Format.decimal(EQProfile.graphicQ, places: 2))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Imports Equalizer APO / AutoEQ text (`Preamp:` + `Filter N: ON PK/LSC/HSC Fc ... Hz Gain ... dB Q ...`).
    @discardableResult
    func importAPO(_ text: String) -> Bool {
        var parsedPreamp = 0.0
        var bands: [EQBand] = []
        for rawLine in text.split(separator: "\n") {
            let line = String(rawLine).trimmingSpaces
            if line.isEmpty || line.hasPrefix("#") { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("preamp:") {
                let rest = String(line.dropFirst(7)).trimmingSpaces
                if let token = rest.split(separator: " ").first, let v = Double(token) { parsedPreamp = v }
                continue
            }
            guard lower.hasPrefix("filter") else { continue }
            let tokens = line.split(separator: " ").map(String.init)
            guard let onIdx = tokens.firstIndex(where: { $0.uppercased() == "ON" }), onIdx + 1 < tokens.count else { continue }
            let code = tokens[onIdx + 1].uppercased()
            let type: EQFilterType
            switch code {
            case "PK", "PEQ": type = .bell
            case "LS", "LSC": type = .lowShelf
            case "HS", "HSC": type = .highShelf
            case "LP", "LPQ": type = .highCut
            case "HP", "HPQ": type = .lowCut
            case "NO": type = .notch
            case "BP": type = .bandPass
            default: continue
            }
            func value(after key: String) -> Double? {
                let k = key.lowercased()
                guard let idx = tokens.firstIndex(where: { $0.lowercased() == k }), idx + 1 < tokens.count else { return nil }
                return Double(tokens[idx + 1])
            }
            guard let fc = value(after: "Fc"), fc > 10, fc < 24000 else { continue }
            let gain = value(after: "Gain") ?? 0
            let q = value(after: "Q") ?? EQProfile.graphicQ
            bands.append(EQBand(type: type, frequency: fc, gain: gain, q: max(0.1, q)))
        }
        guard !bands.isEmpty else { return false }
        recordUndo()
        gains = EQProfile.graphicGains(fitting: bands, limit: Self.range)
        preamp = Self.clamp(parsedPreamp)
        activeProfileID = nil
        enabled = true
        push()
        return true
    }

    /// Saves the current curve as a user profile; a free name ("Custom 2"…) when `name` is nil.
    @discardableResult
    func saveProfile(named name: String? = nil) -> UUID {
        let taken = Set(profiles.map(\.name))
        var n = userProfiles.count + 1
        while taken.contains("Custom \(n)") { n += 1 }
        let p = EQProfile(name: name ?? "Custom \(n)", bands: EQProfile.graphic(gains: gains), preampGain: preamp)
        userProfiles.append(p)
        activeProfileID = p.id
        changed()
        return p.id
    }

    func deleteProfile(_ id: UUID) {
        userProfiles.removeAll { $0.id == id }
        if activeProfileID == id { activeProfileID = nil }
        changed()
    }

    static func clamp(_ db: Double) -> Double { min(max((db * 10).rounded() / 10, -range), range) }

    private func push(save: Bool = true) {
        player.setEqualizer(gains: effectiveGains, preampDB: preamp, enabled: enabled)
        if save { changed() }
    }

    // MARK: Persistence

    var settings: EqualizerSettings {
        var s = EqualizerSettings()
        s.enabled = enabled; s.preampGain = preamp; s.bands = EQProfile.graphic(gains: gains)
        s.gainRange = Self.range; s.activeProfileID = activeProfileID; s.showAnalyzer = showAnalyzer
        s.customProfiles = userProfiles
        return s
    }

    private func load() {
        guard let file, let bytes = try? files.read(file), let s = try? JSONDecoder().decode(EqualizerSettings.self, from: bytes) else { return }
        enabled = s.enabled
        preamp = Self.clamp(s.preampGain)
        gains = EQProfile.graphicGains(fitting: s.bands, limit: Self.range)
        activeProfileID = s.activeProfileID
        showAnalyzer = s.showAnalyzer
        userProfiles = s.customProfiles.filter { !$0.isBuiltIn }
    }

    private func changed() {
        guard file != nil else { return }
        saving?.cancel()
        saving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Before quitting: writes a change still waiting its 0.4 s.
    func finishSaving() { if let saving, !saving.isCancelled { saveNow() } }

    func saveNow() {
        saving?.cancel()
        guard let file else { return }
        var enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let bytes = try? enc.encode(settings) else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(bytes, to: file)
    }
}

/// The last block of output (mono), for the spectrum. Runs on the audio thread after the EQ:
/// copies its input through and writes the mono mix into a lock-free ring; drops samples when
/// nobody reads (the analyzer only reads while the equalizer window draws).
final class SpectrumTap: AudioNode {
    let name = "Spectrum tap"
    var isBypassed = false
    let ring = SPSCRingBuffer<Double>(minimumCapacity: 8192)
    private var mono = UnsafeMutableBufferPointer<Double>(start: nil, count: 0)

    func prepare(sampleRate: Double, channelCount: Int, maxFrames: Int) {
        mono.deallocate()
        mono = .allocate(capacity: maxFrames)
        mono.initialize(repeating: 0)
    }

    deinit { mono.deallocate() }

    func process(input: AudioBufferView, output: AudioBufferView, frameCount: Int, sampleRate: Double) {
        if input.samples.baseAddress != output.samples.baseAddress { output.copy(from: input, frameCount: frameCount) }
        let ch = input.channelCount, n = min(frameCount, mono.count)
        guard n > 0, ch > 0, let src = input.samples.baseAddress, let dst = mono.baseAddress else { return }
        let k = 1 / Double(ch)
        for f in 0..<n {
            var s = 0.0
            for c in 0..<ch { s += src[f * ch + c] }
            dst[f] = s * k
        }
        _ = ring.write(from: UnsafeBufferPointer(start: dst, count: n))
    }

    func reset() {}
}

/// Turns the tap's samples into `levels`: `columns` log-spaced bands from 20 Hz to 20 kHz, in dB,
/// smoothed (fast attack, slow fall). `update()` allocates nothing.
@MainActor
final class SpectrumAnalyzer {
    static let size = 4096, columns = 96
    let tap: SpectrumTap
    /// Per column, dB (about -90…0).
    private(set) var levels = [Double](repeating: -120, count: columns)
    private let fft = FFT(size: size)
    private var history = [Double](repeating: 0, count: size)
    private var chunk = [Double](repeating: 0, count: 8192)
    private var mags = [Double](repeating: 0, count: size / 2)
    private var write = 0
    private var ordered = [Double](repeating: 0, count: size)

    /// The player bar's bars (meimei's analyzer): 0…1 per band.
    private(set) var bands: [Double] = []
    /// Smoothed output peak in dBFS (-60…+3) for the EQ toolbar peak meter.
    private(set) var peakDB: Double = -60
    private var lastRefresh: Duration?

    init(tap: SpectrumTap) { self.tap = tap }

    /// The rate the tapped audio runs at (the output's; it follows the track in bit-perfect mode).
    var sampleRate = Player.sampleRate

    /// `update()` at most once per display frame, for views sharing the analyzer (the equalizer
    /// graph and the player bar's spectrum both draw from it).
    func refresh() {
        let now = Platform.clock.uptime
        if let last = lastRefresh, now - last < .milliseconds(4) { return }
        lastRefresh = now
        update()
    }

    /// meimei's bar bands from the last `update()`: `count` log-spaced bands from 30 Hz to 16 kHz,
    /// the peak bin of each, +3 dB/octave tilt, -78…-12 dB scaled to 0…1. Allocates only when
    /// `count` changes.
    func barLevels(count: Int, sampleRate rate: Double? = nil) -> [Double] {
        let sampleRate = rate ?? self.sampleRate
        if bands.count != count { bands = [Double](repeating: 0, count: count) }
        let binHz = sampleRate / Double(Self.size), low = 30.0, high = min(16_000, sampleRate / 2)
        let ratio = Math.log(high / low)
        var lastHi = 0
        for b in 0..<count {
            var lo = max(1, min(Self.size / 2 - 1, Int((low * Math.exp(ratio * Double(b) / Double(count)) / binHz).rounded())))
            var hi = max(1, min(Self.size / 2 - 1, Int((low * Math.exp(ratio * Double(b + 1) / Double(count)) / binHz).rounded())))
            lo = max(lo, lastHi); hi = max(hi, lo + 1); lastHi = hi
            var peak = 0.0
            for k in lo..<min(hi, mags.count) where mags[k] > peak { peak = mags[k] }
            let center = low * Math.exp(ratio * (Double(b) + 0.5) / Double(count))
            let db = (peak > 0 ? AudioMath.linearToDB(peak) : -120) + 3 * Math.log(center / 1000) / Math.log(2)
            bands[b] = min(max((db + 78) / 66, 0), 1)
        }
        return bands
    }

    /// Reads what the tap wrote since the last call (keeping the last `size` samples) and
    /// recomputes the levels.
    func update(sampleRate rate: Double? = nil) {
        let sampleRate = rate ?? self.sampleRate
        let n = chunk.withUnsafeMutableBufferPointer { tap.ring.read(into: $0) }
        if n == 0 {
            peakDB = max(-60, peakDB - 2.5)
        } else {
            var peak = 0.0
            for i in 0..<n {
                let a = abs(chunk[i])
                if a > peak { peak = a }
            }
            let db = peak > 1e-6 ? AudioMath.linearToDB(peak) : -60
            peakDB = db > peakDB ? db : max(-60, peakDB - 1.5)
        }
        for i in 0..<n {
            history[write] = chunk[i]
            write = (write + 1) % Self.size
        }
        for i in 0..<Self.size { ordered[i] = history[(write + i) % Self.size] }
        ordered.withUnsafeBufferPointer { s in mags.withUnsafeMutableBufferPointer { fft.magnitudes(of: s, into: $0) } }
        let binHz = sampleRate / Double(Self.size)
        for c in 0..<Self.columns {
            let lo = Self.frequency(Double(c) / Double(Self.columns)), hi = Self.frequency(Double(c + 1) / Double(Self.columns))
            var peak = 0.0
            var k = max(1, Int(lo / binHz))
            repeat { peak = max(peak, mags[min(k, mags.count - 1)]); k += 1 } while Double(k) * binHz < hi
            // `FFT.magnitudes` reads 1 for a full-scale sine: 0 dB.
            let db = peak > 0 ? AudioMath.linearToDB(peak) : -120
            levels[c] = db > levels[c] ? db : max(db, levels[c] - 1.5)
        }
    }

    /// Frequency at `t` (0…1) of a log axis from 20 Hz to 20 kHz.
    static func frequency(_ t: Double) -> Double { 20 * Math.exp(t * Math.log(1000)) }
    /// Where `hz` sits on that axis (0…1).
    static func position(_ hz: Double) -> Double { Math.log(hz / 20) / Math.log(1000) }
}
