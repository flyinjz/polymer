import Polymer

// Ported from meimei macOS/Views/Settings/SettingsPreviews.swift: small live samples drawn from
// the current settings, so a change shows at once. Differences: no gradients in the pgr look, so
// the sample cover is the dim accent; the EQ curve is the ten-band graphic EQ's response.

/// The equalizer's response on a log-frequency axis, 20 Hz–20 kHz.
struct EQCurvePreview: View {
    var settings: EqualizerSettings
    var height = 64.0
    @Environment(\.skin) private var skin

    var body: some View {
        let range = Equalizer.range, s = settings, accent = skin.accent, hair = skin.hairline
        Canvas { context, size in
            let midY = size.height / 2
            func y(_ db: Double) -> Double { midY - max(-range, min(range, db)) / range * (size.height / 2 - 4) }
            func x(_ hz: Double) -> Double { size.width * Self.log10(hz / 20) / 3 }
            var grid = Path()
            for hz in [100.0, 1000, 10000] { grid.move(to: Point(x: x(hz), y: 0)); grid.line(to: Point(x: x(hz), y: size.height)) }
            for db in [-range / 2, range / 2] { grid.move(to: Point(x: 0, y: y(db))); grid.line(to: Point(x: size.width, y: y(db))) }
            context.stroke(grid, with: .color(hair.opacity(0.6)), lineWidth: 0.5)
            var zero = Path()
            zero.move(to: Point(x: 0, y: midY)); zero.line(to: Point(x: size.width, y: midY))
            context.stroke(zero, with: .color(hair), lineWidth: 1)
            let steps = max(2, Int(size.width / 2))
            var line = Path(), fill = Path()
            fill.move(to: Point(x: 0, y: midY))
            for i in 0...steps {
                let hz = 20 * Self.pow1000(Double(i) / Double(steps))
                let p = Point(x: x(hz), y: y(EqualizerResponse.gain(atHz: hz, settings: s)))
                if i == 0 { line.move(to: p) } else { line.line(to: p) }
                fill.line(to: p)
            }
            fill.line(to: Point(x: size.width, y: midY))
            fill.close()
            context.fill(fill, with: .color(accent.opacity(0.2)))
            context.stroke(line, with: .color(accent), lineWidth: 1.6)
        }
        .frame(height: height)
        .box(skin.lcdBackground.opacity(0.7), line: skin.hairline)
        .opacity(settings.enabled ? 1 : 0.45)
        .accessibilityIdentifier("settings-eq-curve")
    }

    static func log10(_ v: Double) -> Double { Math.log(v) / Math.log(10) }
    static func pow1000(_ t: Double) -> Double { Math.exp(t * Math.log(1000)) }
}

/// Live diagram of the playback graph (meimei `SignalPathView`): file → player → EQ → output.
struct SignalPathView: View {
    var equalizerEnabled: Bool
    var preamp: Double
    var volume: Double
    var sampleRate: Int?
    var bitDepth: Int?
    var fileFormat: String?
    var isPlaying: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 0) {
            node("File", title: fileFormat ?? "File", subtitle: formatLine, lit: fileFormat != nil)
            wire
            node("Player", title: "Player", subtitle: isPlaying ? "Running" : "Idle", lit: isPlaying)
            wire
            node("EQ", title: "EQ", subtitle: equalizerEnabled ? Self.signedDB(preamp) : "bypass", lit: equalizerEnabled)
            wire
            node("Output", title: "Output", subtitle: "\(Int((volume * 100).rounded()))%", lit: true)
        }
        .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .accessibilityIdentifier("settings-signal-path")
    }

    static func signedDB(_ v: Double) -> String { (v < 0 ? "-" : "+") + Format.decimal(abs(v), places: 1) + " dB" }

    private var formatLine: String {
        guard let sampleRate, let bitDepth, sampleRate > 0 else { return "—" }
        let rate = sampleRate % 1000 == 0 ? "\(sampleRate / 1000) kHz" : Format.decimal(Double(sampleRate) / 1000, places: 1) + " kHz"
        return "\(rate) · \(bitDepth)-bit"
    }

    private func node(_ id: String, title: String, subtitle: String, lit: Bool) -> some View {
        VStack(spacing: 4) {
            Text(title).styledFont(SettingsType.font(8.5, bold: true)).foregroundStyle(lit ? skin.accent : skin.textTertiary)
            Text(subtitle).styledFont(SettingsType.font(8.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0))
        .box(lit ? skin.accentDim.opacity(0.22) : skin.textPrimary.opacity(0.04), line: lit ? skin.accent.opacity(0.55) : skin.hairline)
    }

    private var wire: some View { skin.accent.opacity(0.4).frame(width: 18, height: 1) }
}
