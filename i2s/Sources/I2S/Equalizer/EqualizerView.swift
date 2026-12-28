// The Equalizer window (meimei's EqualizerView, as a ten-band graphic EQ): window square and
// drag strip; toolbar (on/off, presets, save, reset, band count, range, spectrum); the response
// graph (grid, live spectrum, curve, band nodes; drag on it to set the nearest band); the
// preamp column; the ten band sliders. Ids: `eq-*`.
import Polymer

struct EqualizerView: View {
    static let size = Size(width: 1020, height: 640)
    let eq: Equalizer
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            WindowDragArea {
                HStack(spacing: 0) {
                    WindowSquares(prefix: "eq")
                    Spacer()
                }
                .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0, opacity: 0.0001))
            }
            .frame(height: 40)
            .accessibilityIdentifier("eq-drag")
            EqualizerToolbar(eq: eq, fonts: fonts).element(.eqToolbar).frame(height: 30)
            HStack(spacing: 28) {
                PanelBox(.eqGraph) { EqualizerGraph(eq: eq, fonts: fonts) }
                PanelBox(.eqPanels) { PreampColumn(eq: eq, fonts: fonts) }.frame(width: 76)
            }
            .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            .frame(maxHeight: .infinity)
            PanelBox(.eqPanels) { BandSliders(eq: eq, fonts: fonts) }
                .frame(height: 150)
                .padding(EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0))
        }
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 6, trailing: 6))
        .background(theme.colors.background)
    }
}

/// On/off, presets, save, reset; band count, range and the spectrum switch on the right.
private struct EqualizerToolbar: View {
    let eq: Equalizer
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ToolButton(title: eq.enabled ? "On" : "Off", on: eq.enabled, font: fonts.mono) { eq.setEnabled(!eq.enabled) }
                .accessibilityIdentifier("eq-power")
                .help(eq.enabled ? "Turn the equalizer off" : "Turn the equalizer on")
            PolymerMenu(eq.activeName, width: 220, entries: presetEntries)
                .accessibilityIdentifier("eq-presets")
                .help("Presets")
            ToolButton(title: "Save", font: fonts.mono) { eq.saveProfile() }.accessibilityIdentifier("eq-save").help("Save as a preset")
            ToolButton(title: "Reset", font: fonts.mono) { eq.reset() }.accessibilityIdentifier("eq-reset").help("All bands to 0 dB")
            ToolButton(title: eq.slot.rawValue, on: eq.slot == .b, font: fonts.mono) { eq.toggleAB() }
                .accessibilityIdentifier("eq-ab")
                .help("Compare A / B curves")
            ToolButton(title: "Undo", font: fonts.mono) { eq.undo() }
                .disabled(!eq.canUndo)
                .accessibilityIdentifier("eq-undo")
                .help("Undo EQ edit")
            Spacer()
            PeakMeter(analyzer: eq.analyzer, font: fonts.time)
            Text("[\(Equalizer.bandCount) bands]").styledFont(fonts.mono).foregroundStyle(theme.colors.textMuted).element(.eqLabels)
            Text("±\(Int(Equalizer.range)) dB").font(fonts.mono).foregroundStyle(theme.colors.textSecondary)
                .padding(horizontal: 10).frame(height: 26).ring(theme.colors.border, width: 1)
            ToolButton(title: "Spectrum", on: eq.showAnalyzer, font: fonts.mono) { eq.setShowAnalyzer(!eq.showAnalyzer) }
                .accessibilityIdentifier("eq-spectrum")
                .help("Analyzer")
            PolymerMenu("…", width: 200, entries: [
                .header("Bands"),
                .action("Invert Gains") { eq.invertGains() },
                .action("Halve Gains") { eq.scaleGains(by: 0.5) },
                .action("Copy \(eq.slot.rawValue) to \(eq.slot == .a ? "B" : "A")") { eq.copyToOtherSlot() },
                .action("Clear Solo", enabled: eq.soloBand != nil) { eq.toggleSolo(nil) },
                .divider,
                .header("Equalizer APO"),
                .action("Import APO…") {
                    Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Equalizer APO", filters: [FileTypeFilter("Equalizer APO", extensions: ["txt"])])) { paths in
                        if let path = paths.first, let text = try? Platform.files.readText(path) { _ = eq.importAPO(text) }
                    }
                },
                .action("Export APO…") {
                    Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Equalizer APO", filters: [FileTypeFilter("Equalizer APO", extensions: ["txt"])], suggestedName: "\(eq.activeName).txt")) { path in
                        if let path { try? Platform.files.write(Array(eq.exportAPO().utf8), to: path) }
                    }
                },
                .divider,
                .action("Reset to Flat", destructive: true) { eq.reset() },
            ])
            .accessibilityIdentifier("eq-more")
        }
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
    }

    private var presetEntries: [MenuEntry] {
        let active = eq.activeProfileID
        var entries: [MenuEntry] = [.header("Built-in")]
        entries += EQProfile.builtIns.map { p in .action(p.name, checked: p.id == active) { eq.apply(p.id) } }
        if !eq.userProfiles.isEmpty {
            entries += [.divider, .header("Yours")]
            entries += eq.userProfiles.map { p in .action(p.name, checked: p.id == active) { eq.apply(p.id) } }
            entries += [.submenu("Delete", eq.userProfiles.map { p in .action(p.name) { eq.deleteProfile(p.id) } })]
        }
        entries += [.divider, .action("Save as New Preset") { eq.saveProfile() }]
        if let id = active, let p = eq.userProfiles.first(where: { $0.id == id }) {
            entries.append(.action("Delete \u{201C}\(p.name)\u{201D}", destructive: true) { eq.deleteProfile(p.id) })
        }
        return entries
    }
}

/// A bordered toolbar button; accent-filled while `on`.
struct ToolButton: View {
    let title: String
    var on = false
    let font: Font
    let action: @MainActor () -> Void
    @Environment(\.theme) private var theme
    @State private var hovered = false

    var body: some View {
        let bg = on ? theme.colors.accent : (hovered ? theme.colors.lift(0.08) : Color(white: 0, opacity: 0.0001))
        let fg = on ? theme.colors.accentText : (hovered ? theme.colors.textPrimary : theme.colors.textSecondary)
        let bd = on ? theme.colors.accent : (hovered ? theme.colors.textMuted : theme.colors.border)
        Button(action: action) {
            Text(title).font(font).foregroundStyle(fg)
                .animation(.easeOut(duration: 0.10), value: on)
                .animation(Motion.hover, value: hovered)
                .padding(horizontal: 12).frame(height: 26)
                .box(bg, line: bd)
                .animation(.easeOut(duration: 0.10), value: on)
                .animation(Motion.hover, value: hovered)
        }
        .onHover { hovered = $0 }
    }
}

/// Compact live output peak meter in the EQ toolbar (-48…0 dBFS, red on clip).
private struct PeakMeter: View {
    let analyzer: SpectrumAnalyzer
    let font: Font
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let _ = analyzer.refresh()
            let db = analyzer.peakDB
            let frac = min(max((db + 48) / 48, 0), 1)
            let clip = db >= -0.3
            HStack(spacing: 6) {
                ZStack(alignment: .leading) {
                    theme.colors.lift(0.08).frame(width: 48, height: 4)
                    (clip ? Color(hex: 0xE05555) : theme.colors.accent).frame(width: 48 * frac, height: 4)
                }
                .frame(width: 48, height: 4)
                Text(db <= -59 ? "-∞" : Format.decimal(db, places: 1))
                    .font(font).monospacedDigit()
                    .foregroundStyle(clip ? Color(hex: 0xE05555) : theme.colors.textMuted)
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(horizontal: 8).frame(height: 26).ring(theme.colors.border, width: 1)
        }
    }
}

/// Grid, spectrum, response curve and band nodes. A press or drag sets the band nearest the
/// pointer to the gain under it.
private struct EqualizerGraph: View {
    let eq: Equalizer
    let fonts: UIFonts
    @State private var anchor = FrameAnchor()
    @Environment(\.theme) private var theme

    static let gridHz: [Double] = [50, 100, 200, 500, 1000, 2000, 5000, 10000]

    var body: some View {
        let gains = eq.gains, preamp = eq.preamp, on = eq.enabled
        let c = theme.colors, radius = min(theme.radii.small, 9)
        let analyzing = eq.showAnalyzer && eq.player.isPlaying
        ZStack {
            Canvas { g, size in Self.drawGrid(&g, size, c) }
            if eq.showAnalyzer {
                SpectrumLayer(analyzer: eq.analyzer, paused: !analyzing, color: c.textMuted.opacity(0.35))
            }
            Canvas { g, size in Self.drawCurve(&g, size, gains: gains, preamp: preamp, on: on, c, radius: radius) }
            Text("Response").styledFont(Font(fonts.mono.face, size: 11)).foregroundStyle(c.textMuted).element(.eqLabels)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(EdgeInsets(top: 8, leading: 26, bottom: 0, trailing: 0))
                .allowsHitTesting(false)
        }
        .font(Font(fonts.mono.face, size: 9.5))
        .foregroundStyle(c.textMuted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0, opacity: 0.0001))
        .frameAnchor(anchor)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            guard let f = anchor.frame, f.width > 0, f.height > 0 else { return }
            let t = (drag.location.x - f.minX) / f.width
            let band = Self.nearestBand(t)
            eq.setGain(band, Self.db(atY: drag.location.y - f.minY, height: f.height))
        })
        .accessibilityIdentifier("eq-graph")
    }

    static func x(_ hz: Double, _ w: Double) -> Double { SpectrumAnalyzer.position(hz) * w }
    static func y(_ db: Double, _ h: Double) -> Double { h / 2 - db / Equalizer.range * (h / 2 - 24) }
    static func db(atY y: Double, height h: Double) -> Double { (h / 2 - y) / (h / 2 - 24) * Equalizer.range }
    static func nearestBand(_ t: Double) -> Int {
        var best = 0, dist = Double.infinity
        for (i, f) in EQProfile.graphicFrequencies.enumerated() where abs(SpectrumAnalyzer.position(f) - t) < dist {
            best = i; dist = abs(SpectrumAnalyzer.position(f) - t)
        }
        return best
    }

    static func drawGrid(_ g: inout GraphicsContext, _ size: Size, _ c: ThemeColors) {
        let line = c.lift(0.06)
        for hz in gridHz {
            let x = x(hz, size.width).rounded()
            g.fill(Path(rect: Rect(x: x, y: 0, width: 1, height: size.height)), with: .color(line))
            g.draw(Text(hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))"), at: Point(x: x, y: size.height - 10))
        }
        for db in stride(from: -9.0, through: 9.0, by: 3.0) where db != 0 {
            let y = y(db, size.height).rounded()
            g.fill(Path(rect: Rect(x: 0, y: y, width: size.width, height: 1)), with: .color(line))
            g.draw(Text(db > 0 ? "+\(Int(db))" : "\(Int(db))"), at: Point(x: 6, y: y - 7), anchor: .leading)
        }
        let zero = y(0, size.height).rounded()
        g.fill(Path(rect: Rect(x: 0, y: zero, width: size.width, height: 1)), with: .color(c.lift(0.14)))
        g.draw(Text("0"), at: Point(x: 6, y: zero - 7), anchor: .leading)
    }

    static func drawCurve(_ g: inout GraphicsContext, _ size: Size, gains: [Double], preamp: Double, on: Bool, _ c: ThemeColors, radius: Double) {
        let w = size.width, h = size.height
        var path = Path()
        let steps = max(Int(w / 3), 2)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let db = on ? preamp + EqualizerResponse.graphicGain(atHz: SpectrumAnalyzer.frequency(t), gains: gains) : 0
            let p = Point(x: t * w, y: min(max(y(db, h), 1), h - 1))
            if i == 0 { path.move(to: p) } else { path.line(to: p) }
        }
        g.stroke(path, with: .color(on ? c.textPrimary.opacity(0.85) : c.textSecondary.opacity(0.6)), lineWidth: 1.5)
        for (i, f) in EQProfile.graphicFrequencies.enumerated() {
            let center = Point(x: x(f, w), y: y(gains[i], h))
            let box = Rect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
            let lit = on && gains[i] != 0
            g.fill(Path(roundedRect: box, cornerRadius: radius), with: .color(c.surfaceElevated))
            g.stroke(Path(roundedRect: box, cornerRadius: radius), with: .color(lit ? c.accent : c.border), lineWidth: 1)
            g.draw(Text("\(i + 1)"), at: center)
        }
    }
}

/// The live spectrum: redrawn each display frame while playing, its own pixels only.
private struct SpectrumLayer: View {
    let analyzer: SpectrumAnalyzer
    let paused: Bool
    let color: Color

    var body: some View {
        TimelineView(.animation(paused: paused)) { _ in
            Canvas { g, size in
                analyzer.refresh()
                let levels = analyzer.levels, n = levels.count
                var path = Path()
                path.move(to: Point(x: 0, y: size.height))
                for i in 0..<n {
                    let t = (Double(i) + 0.5) / Double(n)
                    let v = min(max((levels[i] + 90) / 90, 0), 1)
                    path.line(to: Point(x: t * size.width, y: size.height - v * size.height * 0.85))
                }
                path.line(to: Point(x: size.width, y: size.height))
                path.close()
                g.fill(path, with: .color(color))
            }
        }
        .allowsHitTesting(false)
    }
}

/// "input": the preamp as a vertical bar with its value; drag or arrow keys.
private struct PreampColumn: View {
    let eq: Equalizer
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            Text("Preamp").styledFont(fonts.mono).foregroundStyle(theme.colors.textSecondary).element(.eqLabels)
            GainBar(value: eq.preamp, active: eq.enabled, id: "eq-preamp") { eq.setPreamp($0) }
                .frame(maxHeight: .infinity)
            Text(Self.db(eq.preamp)).font(fonts.mono).foregroundStyle(theme.colors.textPrimary)
        }
        .padding(EdgeInsets(top: 14, leading: 0, bottom: 14, trailing: 0))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func db(_ v: Double) -> String { (v >= 0 ? "+" : "") + Format.decimal(v, places: 1) + " dB" }
}

/// The ten bands: gain, slider, frequency.
private struct BandSliders: View {
    let eq: Equalizer
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<Equalizer.bandCount, id: \.self) { i in
                VStack(spacing: 6) {
                    Text(PreampColumn.db(eq.gains[i])).font(Font(fonts.mono.face, size: 10.5)).foregroundStyle(theme.colors.textSecondary)
                    GainBar(value: eq.gains[i], active: eq.enabled, id: "eq-band-\(i)") { eq.setGain(i, $0) }
                        .frame(maxHeight: .infinity)
                    Text(Self.label(EQProfile.graphicFrequencies[i])).styledFont(fonts.mono).foregroundStyle(theme.colors.textMuted)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .element(.eqLabels)
        .padding(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func label(_ hz: Double) -> String { hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))" }
}

/// A vertical bar from the 0 dB middle to the value (±`Equalizer.range`); press or drag sets it,
/// Up/Down step 0.5 dB, a double-click sets 0.
private struct GainBar: View {
    let value: Double
    let active: Bool
    let id: String
    let set: @MainActor (Double) -> Void
    @State private var anchor = FrameAnchor()
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { proxy in
            let h = proxy.size.height, mid = h / 2
            let len = abs(value) / Equalizer.range * mid
            ZStack(alignment: .top) {
                theme.colors.lift(0.10).frame(width: 3, height: h)
                theme.colors.lift(0.3).frame(width: 11, height: 1).offset(y: mid)
                (active ? theme.colors.accent : theme.colors.lift(0.55)).frame(width: 3, height: max(len, 1))
                    .offset(y: value >= 0 ? mid - len : mid)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 28)
        .background(Color(white: 0, opacity: 0.0001))
        .frameAnchor(anchor)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            guard let f = anchor.frame, f.height > 0 else { return }
            let t = 1 - min(max((drag.location.y - f.minY) / f.height, 0), 1)
            set((t * 2 - 1) * Equalizer.range)
        })
        .onClick { click in if click.count == 2 { set(0) } }
        .focusable()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            set(value + (press.key == .upArrow ? 0.5 : -0.5))
            return .handled
        }
        .accessibilityIdentifier(id)
    }
}

/// The equalizer's and the mini player's icons.
@MainActor
enum EQGlyph {
    static var power: String { IconTheme.shared.glyph("power", 0xF0425) }
    static var pin: String { IconTheme.shared.glyph("pin", 0xF0403) }
    static var pinOff: String { IconTheme.shared.glyph("pin.slash", 0xF0404) }
}
