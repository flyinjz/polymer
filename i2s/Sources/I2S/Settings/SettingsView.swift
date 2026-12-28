import Polymer

// Ported from meimei macOS/Views/Settings/SettingsView.swift: the Settings window (`AppWindows.settings`,
// 900×680, min 820×600): the section rail, one page per section. It holds what the app does; how
// it looks (themes, layout, player, table, controls) is all in Customize, one click away here.
// Every control edits the one `AppSettings` the main window reads, so it changes the app at once
// and lands in settings.json.

enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case behavior, equalizer, sources
    var id: String { rawValue }

    var label: String {
        switch self {
        case .equalizer: "Equalizer"
        case .behavior: "Behavior"
        case .sources: "Sources"
        }
    }

    var icon: String {
        switch self {
        case .equalizer: "slider.vertical.3"
        case .behavior: "switch.2"
        case .sources: "dot.radiowaves.up.forward"
        }
    }

    /// One line under the page title.
    var subtitle: String {
        switch self {
        case .equalizer: "Where your music goes on its way to the speakers."
        case .behavior: "What clicks do, and when i2s asks first."
        case .sources: "Where music comes from besides your own folders."
        }
    }
}

/// What the Settings window edits: the preferences, the theme, the Customize store (typeface,
/// lyrics pane), the equalizer and the player (signal path).
struct SettingsModels {
    let settings: AppSettings
    let themes: ThemeManager
    let customize: CustomizeStore
    let equalizer: Equalizer?
    let player: Player?
    let ui: AppUI
}

struct SettingsView: View {
    static let size = Size(width: 900, height: 680)
    static let minSize = Size(width: 820, height: 600)
    let models: SettingsModels
    @Environment(\.skin) private var skin
    @Environment(\.windowControl) private var windowControl

    var body: some View {
        let ui = models.ui
        HStack(spacing: Corners.inset) {
            nav(ui.settingsSection)
                .frame(width: 196)
                .frame(maxHeight: .infinity)
                .frostedPane(skin, tint: 0.08)
                .element(.settingsNav)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ui.settingsSection.label).styledFont(SettingsType.font(20, bold: true)).foregroundStyle(skin.textPrimary)
                        Text(ui.settingsSection.subtitle).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
                    }
                    page(ui.settingsSection)
                }
                .padding(24)
                // Rows stay short enough to follow from the label to its control.
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(ui.settingsSection.rawValue)
            .clipped()
            .frostedPane(skin, tint: 0.14)
            .element(.settingsPage)
        }
        .padding(EdgeInsets(top: TitleBand.height, leading: Corners.inset, bottom: Corners.inset, trailing: Corners.inset))
        .overlay(VStack(spacing: 0) {
            WindowDragArea {
                HStack(spacing: 12) {
                    if !models.settings.data.systemWindowFrame { WindowSquares(closeOnly: true, prefix: "settings") }
                    Text("Settings").styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
                    Spacer()
                }
                .padding(EdgeInsets(top: 0, leading: TitleBand.controlsLeading, bottom: 0, trailing: 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0, opacity: 0.0001))
            }
            .frame(height: TitleBand.height)
            .accessibilityIdentifier("settings-drag")
            Spacer()
        })
        .environment(\.appSettings, models.settings)
    }

    private func nav(_ current: SettingsSection) -> some View {
        let settings = models.settings, ui = models.ui
        return VStack(spacing: 2) {
            ForEach(SettingsSection.allCases) { s in
                SettingsNavRow(icon: s.icon, title: s.label, isSelected: s == current, id: "settings-nav-\(s.rawValue)") {
                    ui.settingsSection = s
                }
                .polymerContextMenu { [.action("Show \(s.label)") { ui.settingsSection = s }] }
            }
            // How the app looks is Customize's: this opens it in the main window and closes Settings.
            SettingsNavRow(icon: "paintpalette", title: "Customize", isSelected: false, id: "settings-nav-customize") {
                models.customize.isCustomizing = true
                windowControl.close()
            }
            .help("Opens Customize in the main window")
            Spacer()
            Hairline(color: skin.hairline, inset: 4).padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            Button { settings.resetPreferences() } label: {
                HStack(spacing: 6) {
                    Text(Glyph.role("arrow.counterclockwise")).font(SettingsType.icon(10.5))
                    Text("Reset to Defaults").styledFont(SettingsType.font(11))
                }
                .foregroundStyle(skin.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 6, leading: 9, bottom: 6, trailing: 9))
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings-reset-all")
            .polymerContextMenu { [.action("Reset Settings", destructive: true) { settings.resetPreferences() }] }
        }
        .padding(10)
    }

    @ViewBuilder
    private func page(_ section: SettingsSection) -> some View {
        switch section {
        case .equalizer: EqualizerPage(equalizer: models.equalizer, player: models.player)
        case .behavior: BehaviorPage(settings: models.settings)
        case .sources: SourcesSettingsPage(ui: models.ui)
        }
    }
}

/// The secondary windows' title band (meimei `TitleBand`).
enum TitleBand {
    static let height = 46.0
    static let controlsLeading = 14.0
}

extension View {
    /// A pane of a secondary window, made like the main window's: dark at `tint` in a glass look (white in a light one),
    /// the surface colour in a solid one, nothing in a bare one; the look's line and corners.
    func frostedPane(_ skin: Skin, tint: Double = 0.26) -> some View {
        let bare = skin.pane == .bare
        return box(bare ? .clear : skin.pane == .solid ? skin.bgPanel : skin.isLight ? Color(white: 1, opacity: 0.4 + tint) : skin.sink(tint),
                   line: bare || skin.borderWidth == 0 ? nil : skin.hairline, radius: skin.radius)
    }
}

// MARK: - Row helpers

/// Rows bound to one setting, with its id and Reset to Default.
@MainActor
struct SettingsRows {
    let settings: AppSettings

    func toggle(_ title: String, _ subtitle: String? = nil, _ key: WritableKeyPath<AppSettingsData, Bool>) -> SettingsToggleRow {
        SettingsToggleRow(title: title, subtitle: subtitle, isOn: settings.binding(key), reset: { settings.reset(key) })
    }
}

func pt(_ v: Double) -> String { "\(Int(v)) pt" }
func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

// MARK: - Equalizer page

/// The EQ itself lives in its own window; this page shows where the signal goes and opens it.
private struct EqualizerPage: View {
    let equalizer: Equalizer?
    let player: Player?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = equalizer?.settings ?? EqualizerSettings(), track = player?.current
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Signal path") {
                SignalPathView(equalizerEnabled: s.enabled, preamp: s.preampGain, volume: player?.volume ?? 1,
                               sampleRate: track?.sampleRate, bitDepth: track?.bitDepth, fileFormat: track?.format,
                               isPlaying: player?.isPlaying ?? false)
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
            SettingsCard(title: "\(equalizer?.activeName ?? "Flat") · \(Equalizer.bandCount) bands") {
                SettingsToggleRow(title: "Enable equalizer", subtitle: "Bypassed entirely when off: zero effect on sound.",
                                  isOn: Binding(get: { equalizer?.enabled ?? false }, set: { equalizer?.setEnabled($0) }),
                                  reset: { equalizer?.setEnabled(false) })
                EQCurvePreview(settings: s, height: 96)
                HStack {
                    Spacer(minLength: 12)
                    PillButton(title: "Open Equalizer", prominent: true) { openWindow(id: AppWindows.equalizer) }
                }
                .padding(EdgeInsets(top: 10, leading: 0, bottom: 6, trailing: 0))
            }
        }
    }
}

// MARK: - Behavior page

private struct BehaviorPage: View {
    let settings: AppSettings
    @Environment(\.skin) private var skin

    var body: some View {
        let r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Playback") {
                r.toggle("Play on single click", nil, \.playOnSingleClick)
            }
            SettingsCard(title: "Library") {
                r.toggle("Confirm before removing tracks from library", nil, \.confirmBeforeRemovingFromLibrary)
            }
        }
    }
}

// MARK: - Sources page

struct SourcesSettingsPage: View {
    let ui: AppUI
    /// The Soulseek store (the app's; screens pass their own).
    var store: SoulseekStore? = SoulseekStore.shared
    @State private var devFirstRun = false
    @Environment(\.skin) private var skin
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let enabled = store?.settings.enabled == true
        return VStack(alignment: .leading, spacing: 22) {
            if !enabled { offNotice }
            SettingsCard(title: "Soulseek") {
                SettingsToggleRow(title: "Soulseek", subtitle: nil,
                                  isOn: Binding(get: { enabled }, set: { on in
                                      if on { enable() } else { store?.turnOff() }
                                  }))
                if enabled, let store {
                    SettingsRowDivider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.settings.setupComplete ? store.settings.username : "Setup incomplete")
                                .styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                            Text(store.settings.setupComplete ? "Status: \(store.status.label)" : "Complete setup in the Downloads window.")
                                .styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
                        }
                        Spacer()
                        PillButton(title: "Open Downloads", compact: true, id: "open-downloads") { openWindow(id: AppWindows.downloads) }
                    }
                    .accessibilityIdentifier("settings-soulseek-account")
                    .polymerContextMenu { [.action("Open Downloads") { openWindow(id: AppWindows.downloads) },
                                           .action("Disable Soulseek", destructive: true) { store.turnOff() }] }
                }
            }
            SettingsCard(title: "Developer") {
                SettingsToggleRow(title: "Reset Soulseek at launch",
                                  subtitle: "Clears the account and setup state each time i2s opens. Downloaded files are kept.",
                                  isOn: $devFirstRun)
            }
        }
    }

    private func enable() {
        store?.settings.enabled = true
        openWindow(id: AppWindows.downloads)
    }

    /// Shown while Soulseek is off; in the accent when the Downloads button sent the user here.
    private var offNotice: some View {
        let prompted = ui.soulseekPrompted
        return HStack(alignment: .center, spacing: 14) {
            Text(Glyph.role("downloads")).font(SettingsType.icon(16)).foregroundStyle(prompted ? skin.accent : skin.textTertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Soulseek is off").styledFont(SettingsType.font(13, bold: true)).foregroundStyle(skin.textPrimary)
            }
            Spacer(minLength: 12)
            PillButton(title: "Enable Soulseek", prominent: true) { enable() }
        }
        .padding(14)
        .box(prompted ? skin.accent.opacity(0.1) : skin.textPrimary.opacity(0.045), line: prompted ? skin.accent.opacity(0.6) : nil,
             radius: min(14, skin.radius))
        .accessibilityIdentifier("settings-soulseek-notice")
    }
}

// MARK: - Buttons and window controls

/// The window buttons' settings as one group: whether any differs from the design, and a reset.
enum WindowControlSettingsEditor {
    static func isCustomized(_ d: AppSettingsData) -> Bool {
        let f = AppSettingsData()
        return d.windowControlStyle != f.windowControlStyle || d.windowControlGlyphs != f.windowControlGlyphs
            || d.windowControlAccent || d.windowControlShape != f.windowControlShape
            || d.windowControlSide != f.windowControlSide || d.windowControlSpacing != f.windowControlSpacing
            || d.windowControlIconScale != f.windowControlIconScale || d.windowControlBorder != f.windowControlBorder
            || d.windowControlColoring != f.windowControlColoring || !d.windowControlColors.isEmpty
            || d.windowControlHover != f.windowControlHover || d.windowControlRestOpacity != f.windowControlRestOpacity
            || d.windowControlCloseLast || ["window.close", "window.minimize", "window.zoom"].contains { d.iconOverrides[$0] != nil }
    }

    @MainActor static func reset(_ settings: AppSettings) {
        let f = AppSettingsData()
        var d = settings.data
        d.windowControlStyle = f.windowControlStyle
        d.windowControlGlyphs = f.windowControlGlyphs
        d.windowControlAccent = false
        d.windowControlShape = f.windowControlShape
        d.windowControlSide = f.windowControlSide
        d.windowControlSpacing = f.windowControlSpacing
        d.windowControlIconScale = f.windowControlIconScale
        d.windowControlBorder = f.windowControlBorder
        d.windowControlColoring = f.windowControlColoring
        d.windowControlColors = [:]
        d.windowControlHover = f.windowControlHover
        d.windowControlRestOpacity = f.windowControlRestOpacity
        d.windowControlCloseLast = false
        for role in ["window.close", "window.minimize", "window.zoom"] { d.iconOverrides[role] = nil }
        settings.data = d
    }
}

