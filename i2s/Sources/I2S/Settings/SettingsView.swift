import Polymer

// Ported from meimei macOS/Views/Settings/SettingsView.swift: the Settings window (`AppWindows.settings`,
// 900×680, min 820×600): the section rail, one page per section. It holds what the app does; how
// it looks (themes, layout, player, table, controls) is all in Customize, one click away here.
// Every control edits the one `AppSettings` the main window reads, so it changes the app at once
// and lands in settings.json.

enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general, playback, sound, library, services, shortcuts, privacy, about
    var id: String { rawValue }
    var label: String { rawValue.capitalizedFirst }

    var icon: String {
        switch self {
        case .general: "switch.2"
        case .playback: "playpause.fill"
        case .sound: "slider.vertical.3"
        case .library: "music.note.list"
        case .services: "play.circle.fill"
        case .shortcuts: "text.alignleft"
        case .privacy: "shield.check"
        case .about: "info.circle"
        }
    }

    /// One line under the page title.
    var subtitle: String {
        switch self {
        case .general: "What happens when i2s opens and when you click."
        case .playback: "How one song follows another, and how the music stops."
        case .sound: "Where your music goes on its way to the speakers."
        case .library: "Where your music lives, how it is sorted and when a song counts as played."
        case .services: "Apple Music or Spotify, with i2s as the window onto it."
        case .shortcuts: "Everything the keyboard can do."
        case .privacy: "What i2s remembers and what leaves this computer."
        case .about: "What this is, who made its parts, and the small print."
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
    /// The app's commands, for the list of shortcuts.
    var commands: CommandRegistry? = nil
    /// The library's folders and scanning.
    var manager: LibraryManager? = nil
    var history: ListenHistory? = nil
    var services: ServiceHub? = nil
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
        .privacySheets(ui, library: models.manager?.library ?? models.player?.library, history: models.history, skin: skin)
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
        case .general: GeneralPage(settings: models.settings)
        case .playback: PlaybackPage(settings: models.settings, player: models.player)
        case .sound: SoundPage(settings: models.settings, equalizer: models.equalizer, player: models.player)
        case .services: if let hub = models.services { ServicesPage(hub: hub) }
        case .shortcuts: ShortcutsPage(commands: models.commands?.allCommands ?? [])
        case .library: LibrarySettingsPage(settings: models.settings, manager: models.manager)
        case .privacy: PrivacyPage(settings: models.settings, library: models.manager?.library ?? models.player?.library, history: models.history)
        case .about: AboutPage(player: models.player)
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

    func slider(_ title: String, _ subtitle: String? = nil, _ key: WritableKeyPath<AppSettingsData, Double>, _ range: ClosedRange<Double>,
                step: Double, text: @escaping (Double) -> String) -> SettingsSliderRow {
        SettingsSliderRow(title: title, subtitle: subtitle, value: settings.binding(key), range: range, step: step, text: text,
                          reset: { settings.reset(key) })
    }

    func choice<T: Hashable>(_ title: String, _ subtitle: String? = nil, _ options: [T], _ key: WritableKeyPath<AppSettingsData, T>,
                             label: @escaping (T) -> String) -> SettingsChoiceRow<T> {
        SettingsChoiceRow(title: title, subtitle: subtitle, options: options, selection: settings.binding(key), label: label,
                          reset: { settings.reset(key) })
    }
}

func pt(_ v: Double) -> String { "\(Int(v)) pt" }
func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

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

