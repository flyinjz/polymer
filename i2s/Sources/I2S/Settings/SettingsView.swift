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
    case layout, panels, table, equalizer, appearance, behavior, sources
    var id: String { rawValue }

    var label: String {
        switch self {
        case .layout: "Layout"
        case .panels: "Panels"
        case .table: "Library Table"
        case .equalizer: "Equalizer"
        case .appearance: "Appearance"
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
        case .appearance: "paintpalette"
        case .behavior: "switch.2"
        case .sources: "dot.radiowaves.up.forward"
        }
    }

    var subtitle: String {
        switch self {
        case .layout: "Density, rail width, and cover size"
        case .panels: "Show, size, and tune each piece of chrome individually"
        case .table: "Columns, grouping, and row styling"
        case .equalizer: "Parametric EQ and signal path"
        case .appearance: "Accent, backdrop, controls, icons, and type"
        case .behavior: "Click, crossfade, fetch, and memory"
        case .sources: "Soulseek network"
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

    var body: some View {
        let ui = models.ui
        HStack(spacing: Corners.inset) {
            nav(ui.settingsSection)
                .frame(width: 196)
                .frame(maxHeight: .infinity)
                .frostedPane(skin, tint: 0.08)
                .element(.settingsNav)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    page(ui.settingsSection)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped()
            .frostedPane(skin, tint: 0.14)
            .element(.settingsPage)
        }
        .padding(EdgeInsets(top: TitleBand.height, leading: Corners.inset, bottom: Corners.inset, trailing: Corners.inset))
        .overlay(VStack(spacing: 0) {
            WindowDragArea {
                HStack(spacing: 12) {
                    if !models.settings.data.systemWindowFrame { WindowSquares(closeOnly: true, prefix: "settings") }
                    Text("settings").styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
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
        case .appearance: AppearancePage(models: models)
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
    /// A pane of a glass window: black at `tint`, a white hairline, the corner ticks (meimei `frostedPane`).
    func frostedPane(_ skin: Skin, tint: Double = 0.26) -> some View {
        background(Color(white: 0, opacity: tint))
            .border(Color(white: 1, opacity: 0.11), width: 1)
            .fuiCorners(skin)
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
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: "Density") {
                r.segments("density", \.density, \.label)
                SettingsNote(text: "Row height, bar height, and type size.", top: 8)
            }
            SettingsCard(title: "Preview") { DensityPreview(density: d.density) }
            SettingsCard(title: "Album & Artist Grids") {
                r.slider("Cover size", \.albumGridTileSize, 110...240, pt)
            }
            SettingsCard(title: "Library Header") {
                r.toggle("Filter field", "Narrows the list as you type. ⌘F focuses it, Esc clears it.", \.showSearchField)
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
        VStack(alignment: .leading, spacing: 14) {
            PanelLayoutDiagram(settings: d, lyricsShown: lyricsShown, highlighted: selected)
                .frame(maxWidth: .infinity)
            HStack(alignment: .top, spacing: 14) {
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
                r.segments("sidebar-width-mode", \.sidebarWidthMode, \.label)
                if d.sidebarWidthMode == .proportional {
                    r.slider("Proportion of window", \.sidebarProportionalPercent, 0.16...0.4) { "\(Int($0 * 100))%" }
                } else {
                    r.slider("Fixed width", \.sidebarFixedWidth, 220...480) { "\(Int($0))px" }
                }
                SettingsRowDivider()
                r.toggle("Show format/technical info strip", nil, \.showFormatStrip)
                r.toggle("Show album / year subtitle", nil, \.showNowPlayingSubtitle)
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
                r.toggle("Show this panel", "Your playlists and account, on the right.", \.showAlbumGrid)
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
                r.segments("spectrum-style", \.spectrumStyle, \.label)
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
                SettingsLabel(text: "Position").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                r.segments("player-bar-position", \.playerBarPosition, \.label)
                SettingsRowDivider()
                SettingsLabel(text: "Style").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                r.segments("player-bar-style", \.playerBarStyle, \.label)
                SettingsNote(text: "Comfy shows the artist and both times; Compact fits everything on one line.", top: 4)
                SettingsRowDivider()
                r.toggle("Shuffle and repeat", nil, \.showShuffleRepeat)
                r.toggle("Lyrics button", nil, \.showLyricsButton)
                r.toggle("Up Next button", nil, \.showQueueButton)
                r.toggle("Equalizer button", nil, \.showEQToggle)
                r.toggle("Mini player button", nil, \.showMiniPlayerButton)
                r.toggle("Accent-colored progress", "Otherwise the progress line uses the text color.", \.accentProgress)
                SettingsRowDivider()
                r.slider("Control size", \.transportButtonScale, 0.85...1.3) { Format.decimal($0, places: 2) + "×" }
                r.slider("Volume slider width", \.volumeSliderWidth, 50...160, pt)
            }
        case .eqToggle:
            VStack(alignment: .leading, spacing: 2) {
                r.toggle("Show equalizer button in transport bar", "Opens the quick EQ rack; it lights up while the EQ is on.", \.showEQToggle)
            }
        }
    }
}

// MARK: - Library Table page

private struct TablePage: View {
    let settings: AppSettings

    var body: some View {
        let r = SettingsRows(settings: settings), d = settings.data
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: "Preview") { TableColumnsPreview(settings: d) }
            SettingsCard(title: "Grouping") {
                r.segments("group-by", \.groupBy, \.label)
                SettingsNote(text: "Groups are sorted by name; tracks keep the list's order inside each group.", top: 8)
            }
            SettingsCard(title: "Visible Columns") {
                SettingsNote(text: "Title is always shown.").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                let cols = TrackColumnKind.allCases
                ForEach(0..<cols.count) { index in
                    let column = cols[index]
                    if index > 0 { SettingsRowDivider() }
                    SettingsToggleRow(title: column.label,
                                      isOn: Binding(get: { settings.data.visibleColumns.contains(column) }, set: { _ in settings.toggleColumn(column) }),
                                      id: "column-\(column.rawValue)", reset: { settings.reset(\.visibleColumns) })
                }
            }
            SettingsCard(title: "Row Style") {
                r.toggle("Show vertical grid lines", nil, \.tableShowGridLines)
                SettingsRowDivider()
                r.toggle("Alternating row colors", nil, \.tableAlternatingRows)
                SettingsRowDivider()
                r.toggle("Hi-Res badge", "Icons in the Format column for lossless and hi-res files.", \.showHiResBadge)
            }
        }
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
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: "Signal Path") {
                SignalPathView(equalizerEnabled: s.enabled, preamp: s.preampGain, volume: player?.volume ?? 1,
                               sampleRate: track?.sampleRate, bitDepth: track?.bitDepth, fileFormat: track?.format,
                               isPlaying: player?.isPlaying ?? false)
            }
            SettingsCard {
                SettingsToggleRow(title: "Enable Equalizer", subtitle: "Bypassed entirely when off: zero effect on sound.",
                                  isOn: Binding(get: { equalizer?.enabled ?? false }, set: { equalizer?.setEnabled($0) }),
                                  reset: { equalizer?.setEnabled(false) })
            }
            SettingsCard(title: "\(equalizer?.activeName ?? "Flat") · \(Equalizer.bandCount) bands") {
                EQCurvePreview(settings: s, height: 96)
                HStack {
                    SettingsNote(text: "Ten bands with a preamp, presets, and live response.")
                    Spacer(minLength: 12)
                    PillButton(title: "Open Equalizer", prominent: true) { openWindow(id: AppWindows.equalizer) }
                }
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            }
        }
    }
}

// MARK: - Appearance page

private struct AppearancePage: View {
    let models: SettingsModels

    var body: some View {
        let settings = models.settings, themes = models.themes, r = SettingsRows(settings: settings)
        let theme = themes.theme, fromCover = theme.accentMode == .cover
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: "Preview") { AppearancePreviewCard() }
            SettingsCard(title: "Theme") {
                SettingsLabel(text: "Accent").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                SettingsSegmented(options: [AppTheme.AccentMode.cover, .fixed], selection: Binding(get: { themes.theme.accentMode },
                                  set: { themes.theme.accentMode = $0 }), label: { $0 == .cover ? "From Cover" : "Fixed" },
                                  id: "accent-mode", reset: { themes.theme.accentMode = AppTheme().accentMode })
                SettingsNote(text: fromCover ? "The playing cover's most vivid color; the color below until one plays."
                                             : "Always the color below.", top: 4)
                ColorFieldRow(label: "Accent color", hex: Binding(get: { themes.theme.colors.accent.hex }, set: { themes.theme.colors.accent.hex = $0 }),
                              id: "accent-color")
                    .polymerContextMenu { [.action("Reset to Default") { themes.theme.colors.accent = AppTheme().colors.accent }] }
                SettingsRowDivider()
                SettingsLabel(text: "Backdrop").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                SettingsSegmented(options: [AppTheme.BackdropMode.art, .solid], selection: Binding(get: { themes.theme.backdrop },
                                  set: { themes.theme.backdrop = $0 }), label: { $0 == .art ? "Album Art" : "Solid" },
                                  id: "backdrop", reset: { themes.theme.backdrop = AppTheme().backdrop })
                SettingsNote(text: "Album Art blurs the playing cover behind everything; Solid is plain.", top: 4)
                SettingsNote(text: "Every theme colour, the glass and the backdrop are in Customize → Theme.", top: 8)
            }
            SettingsCard(title: "Window") {
                r.toggle("Use the system window frame", "Rounded corners and the system's window buttons.", \.systemWindowFrame)
            }
            SettingsCard(title: "Controls & Type") {
                SettingsLabel(text: "Slider style").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                r.segments("slider-style", \.sliderStyle, \.label)
            }
            SettingsCard(title: "Buttons") { ButtonSettingsEditor(settings: settings) }
            SettingsCard(title: "Window Controls") { WindowControlSettingsEditor(settings: settings) }
            SettingsCard(title: "Icons") { IconSettingsEditor(settings: settings) }
            SettingsCard(title: "Typeface") {
                FontMenu(selection: settings.data.fontFamily, id: "settings-typeface") { family in
                    settings.data.fontFamily = family
                    // The app's type is the Customize typeface token: one source for every window.
                    models.customize.setTokens { $0.typeface = family == .plexSans ? nil : family }
                }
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
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: "Playback") {
                r.toggle("Play on single click", "Instead of double click", \.playOnSingleClick)
                SettingsRowDivider()
                r.slider("Crossfade", \.crossfadeSeconds, 0...8) { $0 < 0.1 ? "Off (gapless)" : Format.decimal($0, places: 1) + " s" }
                SettingsNote(text: "Overlaps the end of each track with the next. Off: gapless.", top: 4)
            }
            SettingsCard(title: "Library") {
                r.toggle("Confirm before removing tracks from library", nil, \.confirmBeforeRemovingFromLibrary)
                SettingsRowDivider()
                r.toggle("Reopen the last list you were viewing", nil, \.rememberLastView)
                SettingsRowDivider()
                r.toggle("Resume where you left off", "Restores the queue and position at launch, paused.", \.resumeLastSession)
            }
            SettingsCard(title: "Metadata & artwork") {
                HStack(spacing: 10) {
                    Text("Metadata, covers, lyrics, and online sources are in Library → Metadata.")
                        .styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
                    Spacer()
                    PillButton(title: "Open", compact: true, enabled: false, id: "open-library") {}
                }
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
        return VStack(alignment: .leading, spacing: 16) {
            if !enabled { offNotice }
            SettingsCard(title: "Soulseek") {
                SettingsToggleRow(title: "Soulseek", subtitle: "Search and download from the Soulseek peer-to-peer network.",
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
                Text("Soulseek is disabled").styledFont(SettingsType.font(13, bold: true)).foregroundStyle(skin.textPrimary)
                Text("Enable Soulseek to search and download from the network.").styledFont(SettingsType.font(11)).foregroundStyle(skin.textSecondary)
            }
            Spacer(minLength: 12)
            PillButton(title: "Enable Soulseek", prominent: true) { enable() }
        }
        .padding(14)
        .background(prompted ? skin.accent.opacity(0.1) : skin.textPrimary.opacity(0.03))
        .border(prompted ? skin.accent.opacity(0.6) : skin.textPrimary.opacity(0.12), width: 1)
        .fuiCorners(skin)
        .accessibilityIdentifier("settings-soulseek-notice")
    }
}

// MARK: - Buttons and window controls

struct ButtonSettingsEditor: View {
    let settings: AppSettings

    var body: some View {
        let r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PillButton(title: "Play", glyph: "play.fill", prominent: true, id: "button-sample-play") {}
                PillButton(title: "Shuffle", glyph: "shuffle", id: "button-sample-shuffle") {}
                PillButton(title: "Grouped", glyph: "rectangle.3.group", isActive: true, id: "button-sample-grouped") {}
            }
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
            labeled("Fill") { r.segments("button-fill", \.buttonFill, \.label) }
            labeled("Shows") { r.segments("button-content", \.buttonContent, \.label) }
            labeled("Size") { r.segments("button-size", \.buttonSize, \.label) }
            r.toggle("Primary actions in the accent", "Play and Save use the accent color.", \.buttonAccentPrimary)
        }
    }
}

/// Window buttons' look: every option inline (meimei `WindowControlSettingsEditor`).
struct WindowControlSettingsEditor: View {
    let settings: AppSettings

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

    static func reset(_ settings: AppSettings) {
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

    var body: some View {
        let d = settings.data, r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                WindowSquares(zoom: true, prefix: "settings-preview")
                WindowSquares(closeOnly: true, prefix: "settings-preview-single")
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            labeled("Style") { r.segments("window-control-style", \.windowControlStyle, \.label) }
            if d.windowControlStyle != .bare {
                labeled("Shape") { r.segments("window-control-shape", \.windowControlShape, \.label) }
                labeled("Icons in the buttons") { r.segments("window-control-glyphs", \.windowControlGlyphs, \.label) }
            }
            r.slider("Size", \.windowControlSide, 9...24, pt)
            r.slider("Icon size", \.windowControlIconScale, 0.4...1, percent)
            r.slider("Spacing", \.windowControlSpacing, 2...16, pt)
            if d.windowControlStyle == .outline {
                r.slider("Border", \.windowControlBorder, 0.5...3) { Format.decimal($0, places: 1) + " pt" }
            }
            r.slider("Strength at rest", \.windowControlRestOpacity, 0.2...1, percent)
            labeled("Color") { r.segments("window-control-coloring", \.windowControlColoring, \.label) }
            if d.windowControlColoring == .custom {
                ForEach(["close", "minimize", "zoom"], id: \.self) { kind in
                    HStack(spacing: 8) {
                        SettingsLabel(text: kind.capitalizedFirst, size: 11, secondary: true).frame(width: 70, alignment: .leading)
                        ColorWell(value: Binding(get: { settings.data.windowControlColors[kind] }, set: { settings.data.windowControlColors[kind] = $0 }),
                                  noneLabel: "theme", id: "window-control-color-\(kind)")
                    }
                }
            }
            labeled("Under the pointer") { r.segments("window-control-hover", \.windowControlHover, \.label) }
            r.toggle("Close last", "Close at the far end instead of first.", \.windowControlCloseLast)
            PillButton(title: "Reset Window Buttons", compact: true, enabled: Self.isCustomized(d)) { Self.reset(settings) }
            if d.systemWindowFrame { SettingsNote(text: "Hidden while the system window frame is on.") }
        }
    }
}

/// A small label over a control (meimei's `row(_:)` in the editors).
@MainActor
private func labeled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        SettingsLabel(text: title, size: 11, secondary: true)
        content()
    }
}
