import Polymer

// Ported from meimei macOS/Views/Settings/SettingsPreviews.swift: small live samples drawn from
// the current settings, so a change shows at once. Differences: no gradients in the pgr look, so
// the sample cover is the dim accent; the EQ curve is the ten-band graphic EQ's response.

/// A miniature now-playing card: accent, slider, dividers, type.
struct AppearancePreviewCard: View {
    @State private var demoValue = 0.62
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 12) {
            skin.accentDim.frame(width: 54, height: 54)
                .overlay(Text(Glyph.role("waveform")).font(SettingsType.icon(16)).foregroundStyle(skin.textTertiary))
            VStack(alignment: .leading, spacing: 5) {
                Text("Sample Track Title").styledFont(SettingsType.font(13, bold: true)).foregroundStyle(skin.textPrimary)
                Text("Artist Name").styledFont(SettingsType.font(11)).foregroundStyle(skin.textSecondary)
                HStack(spacing: 8) {
                    Text(Glyph.play).font(SettingsType.icon(9)).foregroundStyle(skin.accent)
                    GeometryReader { p in BarSlider(value: demoValue, range: 0...1, width: max(p.size.width, 1)) { demoValue = $0 } }
                        .frame(height: 14)
                    Text("1:24").styledFont(SettingsType.font(9.5)).foregroundStyle(skin.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(skin.bgPanel)
        .border(skin.hairline, width: 1)
        .accessibilityIdentifier("settings-appearance-preview")
    }
}

/// A schematic of the window with the selected panel highlighted and hidden panels dimmed.
struct PanelLayoutDiagram: View {
    var settings: AppSettingsData
    var lyricsShown: Bool
    var highlighted: PanelKind
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(spacing: 3) {
            if settings.playerBarPosition == .top { rect(.transportButtons, w: 240, h: 16) }
            HStack(spacing: 3) {
                rect(.nowPlayingRail, w: 46, h: 84)
                rect(nil, w: lyricsShown ? 96 : 138, h: 84)
                if lyricsShown { rect(.lyrics, w: 38, h: 84) }
                rect(.albumGrid, w: 46, h: 84)
            }
            if settings.playerBarPosition == .bottom { rect(.transportButtons, w: 240, h: 16) }
            rect(.statusBar, w: 240, h: 12)
        }
        .padding(12)
        .background(skin.bgVoid)
        .border(skin.hairline, width: 1)
        .accessibilityIdentifier("settings-panel-diagram")
    }

    private func rect(_ panel: PanelKind?, w: Double, h: Double) -> some View {
        let lit = panel == highlighted
        let shown = panel.map { PanelsState.isEnabled($0, settings, lyricsShown: lyricsShown) } ?? true
        return (lit ? skin.accent.opacity(0.4) : skin.bgRaised)
            .border(lit ? skin.accent : skin.hairline, width: lit ? 1.5 : 1)
            .overlay(Group {
                if panel == nil { Text(Glyph.role("tablecells")).font(SettingsType.icon(10)).foregroundStyle(skin.textTertiary.opacity(0.6)) }
            })
            .frame(width: w, height: h)
            .opacity(shown ? 1 : 0.28)
    }
}

/// Three sample rows at the selected density.
struct DensityPreview: View {
    var density: LayoutDensity
    @Environment(\.skin) private var skin

    private static let sample = [("Dead Flowers", "Bubble Tea and Cigarettes"), ("Plane Crash", "Bubble Tea and Cigarettes"),
                                 ("Envelope", "Bubble Tea and Cigarettes")]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<Self.sample.count, id: \.self) { i in
                HStack {
                    Text(Self.sample[i].0).styledFont(SettingsType.font(density.rowFontSize)).foregroundStyle(skin.textPrimary)
                    Spacer()
                    Text(Self.sample[i].1).styledFont(SettingsType.font(density.rowFontSize)).foregroundStyle(skin.textSecondary)
                }
                .padding(horizontal: 10)
                .frame(height: density.rowHeight)
                .background(i % 2 == 1 ? skin.bgRowAlt : skin.bgRow)
            }
        }
        .clipped()
        .border(skin.hairline, width: 1)
        .accessibilityIdentifier("settings-density-preview")
    }
}

/// Two sample rows with the selected columns, grid lines and striping.
struct TableColumnsPreview: View {
    var settings: AppSettingsData
    @Environment(\.skin) private var skin

    private static let rows: [[TrackColumnKind: String]] = [
        [.track: "1", .artist: "Bubble Tea and Cigarettes", .album: "we should've killed each other", .year: "2024",
         .time: "2:29", .genre: "Indie", .plays: "12", .format: "FLAC", .quality: "24/48"],
        [.track: "2", .artist: "Bubble Tea and Cigarettes", .album: "we should've killed each other", .year: "2024",
         .time: "3:02", .genre: "Indie", .plays: "7", .format: "FLAC", .quality: "24/48"],
    ]
    private static let titles = ["Dead Flowers", "Plane Crash"]
    private static let numeric: Set<TrackColumnKind> = [.track, .year, .plays, .time]

    static func width(_ c: TrackColumnKind) -> Double {
        switch c {
        case .track, .year, .plays, .time: 30
        case .format, .quality: 40
        case .genre: 48
        case .artist, .album: 90
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { index in
                HStack(spacing: 8) {
                    if settings.visibleColumns.contains(.track) { cell(.track, index) }
                    Text(Self.titles[index]).styledFont(SettingsType.font(10.5, bold: true)).foregroundStyle(skin.textPrimary)
                        .frame(width: 84, alignment: .leading)
                    ForEach(TrackColumnKind.allCases.filter { $0 != .track && settings.visibleColumns.contains($0) }, id: \.self) { column in
                        if settings.tableShowGridLines { skin.hairline.frame(width: 1) }
                        cell(column, index)
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .padding(horizontal: 10)
                .frame(height: 26)
                .background(settings.tableAlternatingRows && index % 2 == 1 ? skin.bgRowAlt : skin.bgRow)
            }
        }
        .clipped()
        .border(skin.hairline, width: 1)
        .accessibilityIdentifier("settings-table-preview")
    }

    private func cell(_ column: TrackColumnKind, _ row: Int) -> some View {
        Text(Self.rows[row][column] ?? "").styledFont(SettingsType.font(10)).foregroundStyle(skin.textSecondary)
            .frame(width: Self.width(column), alignment: Self.numeric.contains(column) ? .trailing : .leading)
    }
}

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
        .background(skin.lcdBackground.opacity(0.7))
        .border(skin.hairline, width: 1)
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
            node("Player", title: "Player", subtitle: isPlaying ? "running" : "idle", lit: isPlaying)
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
        .background(lit ? skin.accentDim.opacity(0.22) : skin.bgVoid.opacity(0.55))
        .border(lit ? skin.accent.opacity(0.55) : skin.hairline, width: 1)
    }

    private var wire: some View { skin.accent.opacity(0.4).frame(width: 18, height: 1) }
}
