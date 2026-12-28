import Polymer

// Ported from meimei macOS/Views/Settings/SettingsView.swift: the Settings window (`AppWindows.settings`,
// 900×680, min 820×600): the section rail, one page per section, Reset to Defaults. Every control
// edits the one `AppSettings` the main window reads, so it changes the app at once and lands in
// settings.json. Differences (owner, 2026-12-09): the skins are gone, so Appearance's theme list
// is a Theme card on `AppTheme` (accent from the cover or fixed, the fixed accent, backdrop); the
// theme creator comes later in Customize (ThemeGeneratorSheet not ported). Wallpaper / surface /
// divider settings went with the skins. Sources keeps meimei's page; Soulseek needs networking
// (phase 2), so enabling it says so. The window-button glyph browser (WindowButtonsSheet) is the
// icon editor's role list (window.close / minimize / zoom).

enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case layout, panels, table, equalizer, behavior, sources
    var id: String { rawValue }

    var label: String {
        switch self {
        case .layout: "Layout"
        case .panels: "Panels"
        case .table: "Library Table"
        case .equalizer: "Equalizer"
        case .behavior: "Behavior"
        case .sources: "Sources"
        }
    }

    var icon: String {
        switch self {
        case .layout: "arrow.up.left.and.arrow.down.right"
        case .panels: "rectangle.3.group"
        case .table: "tablecells"
        case .equalizer: "slider.vertical.3"
        case .behavior: "switch.2"
        case .sources: "dot.radiowaves.up.forward"
        }
    }

    /// One line under the page title.
    var subtitle: String {
        switch self {
        case .layout: "How closely the library is packed, and how large covers are."
        case .panels: "Choose what the main window shows, and adjust each part."
        case .table: "Columns, grouping and row style in the track list."
        case .equalizer: "Where your music goes on its way to the speakers."
        case .behavior: "What clicks do, and what i2s remembers between launches."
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
            // Appearance lives in Customize: this opens it in the main window and closes Settings.
            SettingsNavRow(icon: "paintpalette", title: "Appearance", isSelected: false, id: "settings-nav-appearance") {
                models.customize.isCustomizing = true
                windowControl.close()
            }
            .help("Opens Customize in the main window")
            Spacer()
            Hairline(color: skin.hairline, inset: 4).padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            Button { settings.resetToDefaults() } label: {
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
            .polymerContextMenu { [.action("Reset All Settings", destructive: true) { settings.resetToDefaults() }] }
        }
        .padding(10)
    }

    @ViewBuilder
    private func page(_ section: SettingsSection) -> some View {
        switch section {
        case .layout: LayoutPage(settings: models.settings)
        case .panels: PanelsPage(settings: models.settings, customize: models.customize, ui: models.ui)
        case .table: TablePage(settings: models.settings)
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
    /// A pane of a secondary window, made like the main window's: dark at `tint` in a glass look,
    /// the surface colour in a solid one, nothing in a bare one; the look's line and corners.
    func frostedPane(_ skin: Skin, tint: Double = 0.26) -> some View {
        let bare = skin.pane == .bare
        return box(bare ? .clear : skin.pane == .solid ? skin.bgPanel : Color(white: 0, opacity: tint),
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

    func slider(_ title: String, _ key: WritableKeyPath<AppSettingsData, Double>, _ range: ClosedRange<Double>,
                _ format: @escaping (Double) -> String) -> SettingsSliderRow {
        SettingsSliderRow(title: title, value: settings.binding(key), range: range, reset: { settings.reset(key) }, format: format)
    }

    func segments<T: Hashable & CaseIterable>(_ id: String, _ key: WritableKeyPath<AppSettingsData, T>,
                                              _ label: @escaping (T) -> String) -> SettingsSegmented<T> where T.AllCases == [T] {
        SettingsSegmented(options: T.allCases, selection: settings.binding(key), label: label, id: id, reset: { settings.reset(key) })
    }
}

func pt(_ v: Double) -> String { "\(Int(v)) pt" }
func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

// MARK: - Layout page

private struct LayoutPage: View {
    let settings: AppSettings

    var body: some View {
        let r = SettingsRows(settings: settings), d = settings.data
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Density") {
                r.segments("density", \.density, \.label).padding(EdgeInsets(top: 6, leading: 0, bottom: 8, trailing: 0))
                DensityPreview(density: d.density).padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
            }
            SettingsCard(title: "Album and artist grids") {
                r.slider("Cover size", \.albumGridTileSize, 110...240, pt)
            }
            SettingsCard(title: "Library header") {
                r.toggle("Filter field", KeyShortcut.label("Narrows the list as you type. ⌘F focuses it, Esc clears it."), \.showSearchField)
                SettingsRowDivider()
                r.slider("Filter width", \.searchFieldWidth, 140...320, pt)
                    .opacity(d.showSearchField ? 1 : 0.4)
                    .allowsHitTesting(d.showSearchField)
            }
        }
    }
}

// MARK: - Panels page (nested master-detail)

enum PanelsState {
    static func isEnabled(_ panel: PanelKind, _ d: AppSettingsData, lyricsShown: Bool) -> Bool {
        switch panel {
        case .nowPlayingRail: d.showSidebar
        case .albumGrid: d.showAlbumGrid
        case .lyrics: lyricsShown
        case .statusBar: d.showStatusBar
        case .spectrum: d.showSpectrum
        case .transportButtons: true
        case .eqToggle: d.showEQToggle
        }
    }
}

private struct PanelsPage: View {
    let settings: AppSettings
    let customize: CustomizeStore
    let ui: AppUI

    var body: some View {
        let d = settings.data, lyricsShown = !customize.layout.hidden.contains(.lyrics), selected = ui.settingsPanel
        VStack(alignment: .leading, spacing: 22) {
            PanelLayoutDiagram(settings: d, lyricsShown: lyricsShown, highlighted: selected)
                .frame(maxWidth: .infinity)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 2) {
                    ForEach(PanelKind.allCases) { panel in
                        let on = PanelsState.isEnabled(panel, d, lyricsShown: lyricsShown)
                        SettingsNavRow(icon: panel.icon, title: panel.label, isSelected: panel == selected,
                                       trailingText: on ? "On" : "Off", trailingIsOn: on, id: "settings-panel-\(panel.rawValue)") {
                            ui.settingsPanel = panel
                        }
                    }
                }
                .frame(width: 176)
                SettingsCard(title: selected.label) { detail(selected, lyricsShown: lyricsShown) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func detail(_ panel: PanelKind, lyricsShown: Bool) -> some View {
        let r = SettingsRows(settings: settings), d = settings.data
        switch panel {
        case .nowPlayingRail:
            VStack(alignment: .leading, spacing: 2) {
                r.toggle("Show this panel", nil, \.showSidebar)
                SettingsRowDivider()
                SettingsSegmentRow(title: "Width", segments: r.segments("sidebar-width-mode", \.sidebarWidthMode, \.label))
                if d.sidebarWidthMode == .proportional {
                    r.slider("Proportion of window", \.sidebarProportionalPercent, 0.16...0.4) { "\(Int($0 * 100))%" }
                } else {
                    r.slider("Fixed width", \.sidebarFixedWidth, 220...480) { "\(Int($0)) pt" }
                }
                SettingsRowDivider()
                r.toggle("Format and quality strip", nil, \.showFormatStrip)
                r.toggle("Album and year", nil, \.showNowPlayingSubtitle)
            }
        case .lyrics:
            VStack(alignment: .leading, spacing: 2) {
                // i2s keeps meimei's `showLyrics` as the lyrics pane of the Customize layout.
                SettingsToggleRow(title: "Show lyrics panel", subtitle: "Shows the .lrc next to the playing file. Synced lyrics follow along.",
                                  isOn: Binding(get: { lyricsShown }, set: { on in if on != lyricsShown { customize.togglePane(.lyrics) } }),
                                  reset: { if !lyricsShown { customize.togglePane(.lyrics) } })
                SettingsRowDivider()
                r.slider("Timing offset", \.lyricsOffset, -5...5) { ($0 < 0 ? "-" : "+") + Format.decimal(abs($0), places: 1) + " s" }
            }
        case .albumGrid:
            VStack(alignment: .leading, spacing: 2) {
                r.toggle("Show this panel", nil, \.showAlbumGrid)
            }
        case .statusBar:
            VStack(alignment: .leading, spacing: 2) {
                r.toggle("Show this panel", nil, \.showStatusBar)
                SettingsRowDivider()
                r.toggle("Show selection count", nil, \.statusBarShowSelectionCount)
                r.toggle("Show scan progress", nil, \.statusBarShowScanProgress)
            }
        case .spectrum:
            VStack(alignment: .leading, spacing: 2) {
                r.toggle("Show this panel", nil, \.showSpectrum)
                SettingsRowDivider()
                SettingsSegmentRow(title: "Style", segments: r.segments("spectrum-style", \.spectrumStyle, \.label))
                SettingsSliderRow(title: "Bands", value: Binding(get: { Double(settings.data.spectrumBandCount) },
                                                                 set: { settings.data.spectrumBandCount = Int($0.rounded()) }),
                                  range: 8...64, reset: { settings.reset(\.spectrumBandCount) }) { "\(Int($0))" }
                r.slider("Bar spacing", \.spectrumBarSpacing, 0...5) { Format.decimal($0, places: 0) + " pt" }
                r.slider("Width", \.spectrumWidth, 60...240, pt)
                SettingsRowDivider()
                r.toggle("Peak caps", "A marker that holds each bar's recent peak, then falls.", \.spectrumShowPeaks)
            }
        case .transportButtons:
            VStack(alignment: .leading, spacing: 2) {
                SettingsSegmentRow(title: "Position", segments: r.segments("player-bar-position", \.playerBarPosition, \.label))
                SettingsSegmentRow(title: "Style", segments: r.segments("player-bar-style", \.playerBarStyle, \.label))
                SettingsRowDivider()
                r.toggle("Shuffle and repeat", nil, \.showShuffleRepeat)
                r.toggle("Lyrics button", nil, \.showLyricsButton)
                r.toggle("Up Next button", nil, \.showQueueButton)
                r.toggle("Equalizer button", nil, \.showEQToggle)
                r.toggle("Mini player button", nil, \.showMiniPlayerButton)
                r.toggle("Accent-coloured progress", nil, \.accentProgress)
                SettingsRowDivider()
                r.slider("Control size", \.transportButtonScale, 0.85...1.3) { Format.decimal($0, places: 2) + "×" }
                r.slider("Volume slider width", \.volumeSliderWidth, 50...160, pt)
            }
        case .eqToggle:
            VStack(alignment: .leading, spacing: 2) {
                r.toggle("Show equalizer button in transport bar", nil, \.showEQToggle)
            }
        }
    }
}

// MARK: - Library Table page

private struct TablePage: View {
    let settings: AppSettings

    var body: some View {
        let r = SettingsRows(settings: settings), d = settings.data
        VStack(alignment: .leading, spacing: 22) {
            TableColumnsPreview(settings: d)
            SettingsCard(title: "Grouping") {
                r.segments("group-by", \.groupBy, \.label).padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
            SettingsCard(title: "Visible columns") {
                let cols = TrackColumnKind.allCases, half = (cols.count + 1) / 2
                HStack(alignment: .top, spacing: 32) {
                    VStack(spacing: 0) { ForEach(0..<half) { columnRow(cols[$0]) } }
                    VStack(spacing: 0) { ForEach(half..<cols.count) { columnRow(cols[$0]) } }
                }
            }
            SettingsCard(title: "Row style") {
                r.toggle("Show vertical grid lines", nil, \.tableShowGridLines)
                SettingsRowDivider()
                r.toggle("Alternating row colors", nil, \.tableAlternatingRows)
                SettingsRowDivider()
                r.toggle("Hi-Res badge", "Icons in the Format column for lossless and hi-res files.", \.showHiResBadge)
            }
        }
    }

    private func columnRow(_ column: TrackColumnKind) -> some View {
        SettingsToggleRow(title: column.label,
                          isOn: Binding(get: { settings.data.visibleColumns.contains(column) }, set: { _ in settings.toggleColumn(column) }),
                          id: "column-\(column.rawValue)", reset: { settings.reset(\.visibleColumns) })
    }
}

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
                SettingsRowDivider()
                r.slider("Crossfade", \.crossfadeSeconds, 0...8) { $0 < 0.1 ? "Off" : Format.decimal($0, places: 1) + " s" }
            }
            SettingsCard(title: "Library") {
                r.toggle("Confirm before removing tracks from library", nil, \.confirmBeforeRemovingFromLibrary)
                SettingsRowDivider()
                r.toggle("Reopen the last list you were viewing", nil, \.rememberLastView)
                SettingsRowDivider()
                r.toggle("Resume where you left off", "Restores the queue and position at launch, paused.", \.resumeLastSession)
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

