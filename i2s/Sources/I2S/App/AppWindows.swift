// The app's windows besides the main one (`I2S.windows`): Equalizer, Mini Player and Settings. They
// share the one `Player`, `Equalizer`, `CustomizeStore` and `AppSettings`, so a change in one shows
// in every open window.
import Polymer

@MainActor
enum AppWindows {
    static let equalizer = "equalizer", mini = "mini", settings = "settings", library = "library", downloads = "downloads", legal = "soulseek-legal"

    /// The Library window (title bar's library icon, ⇧⌘L): folders, scanning, missing files, metadata, upkeep.
    static func libraryWindow(_ manager: LibraryManager, settings: AppSettings, themes: ThemeManager, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Library", id: library, defaultSize: LibraryManagerView.size, minSize: LibraryManagerView.minSize,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts, themes: themes) { LibraryManagerView(manager: manager, settings: settings) }
        }
    }

    /// The Downloads window (title bar's download icon, the palette, ⇧⌘D): while Soulseek is off,
    /// Settings → Sources instead, which explains it (meimei MainWindowView `.downloads`). Reads the
    /// store only when asked, so the main window never follows it.
    static func openDownloads(ui: AppUI?, openWindow: OpenWindowAction) {
        if SoulseekStore.shared?.settings.enabled == true { openWindow(id: downloads) } else { ui?.openSettings(.sources) }
    }

    static func downloadsWindow(_ store: SoulseekStore, settings: AppSettings, themes: ThemeManager, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Downloads", id: downloads, defaultSize: DownloadsView.size, minSize: DownloadsView.size,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts, themes: themes) { DownloadsView(store: store, settings: settings) }
        }
    }

    static func legalWindow(settings: AppSettings, themes: ThemeManager, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Legal and Compliance", id: legal, defaultSize: SoulseekLegalView.size, minSize: Size(width: 620, height: 520),
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts, themes: themes) { SoulseekLegalView(settings: settings) }
        }
    }

    static func equalizerWindow(_ eq: Equalizer, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Equalizer", id: equalizer, defaultSize: EqualizerView.size, minSize: Size(width: 760, height: 520),
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts) { EqualizerView(eq: eq, fonts: fonts) }
        }
    }

    static func miniWindow(_ player: Player, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Mini Player", id: mini, defaultSize: MiniPlayerView.size, resizable: false, floating: true,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts) { MiniPlayerView(player: player, fonts: fonts) }
        }
    }

    /// Settings (⌘,): the seven pages over the live preferences, theme and Customize store.
    static func settingsWindow(_ models: SettingsModels, fonts: UIFonts) -> Window {
        Window("Settings", id: settings, defaultSize: SettingsView.size, minSize: SettingsView.minSize,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: models.customize, fonts: fonts, themes: models.themes) { SettingsView(models: models) }
        }
    }
}

/// What every i2s window sets up: theme (with the Customize accent), type, Customize; with
/// `themes`, the cover-derived skin as the main window has it.
struct WindowRoot<Content: View>: View {
    let customize: CustomizeStore
    let fonts: UIFonts
    var themes: ThemeManager? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let t = customize.tokens
        let skin = themes?.skin(tokens: t)
        let theme = skin.map { Theme.i2s($0) } ?? t.accent.map { Theme.i2s.withAccent(Color(hex: $0)) } ?? Theme.i2s
        ZStack(alignment: .topLeading) {
            content()
            if customize.isCustomizing {
                CustomizeSnapGuides(state: customize.engine)
            }
        }
            .environment(\.skin, skin ?? .stock)
            .background(skin.map { $0.bgVoid } ?? Color.clear)
            .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface))
            .customizeState(customize.engine)
            .environment(\.customizeStore, customize)
            .font(Font(fonts.mono.face, size: 12))
            .foregroundStyle(theme.colors.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .theme(theme)
    }
}

/// The app's own window buttons: grey squares for close, minimise and (optionally) zoom, or close alone.
struct WindowSquares: View {
    var zoom = false
    var closeOnly = false
    /// Prefix of the squares' ids (`<prefix>-close`, `-minimize`, `-zoom`).
    let prefix: String
    @Environment(\.windowControl) private var window
    @Environment(\.appSettings) private var settings
    @Environment(\.theme) private var theme

    var body: some View {
        let d = settings?.data
        let spacing = d?.windowControlSpacing ?? 6.5
        let side = d?.windowControlSide ?? 12.5
        let shape = d?.windowControlShape ?? .square
        let rest = d?.windowControlRestOpacity ?? 0.65
        HStack(spacing: spacing) {
            WindowSquareButton(id: "\(prefix)-close", help: "Close", side: side, shape: shape, restOpacity: rest,
                               hoverColor: Color(hex: 0xE05555)) { window.close() }
            if !closeOnly {
                WindowSquareButton(id: "\(prefix)-minimize", help: "Minimize", side: side, shape: shape, restOpacity: rest,
                                   hoverColor: Color(hex: 0xD8A24A)) { window.minimize() }
            }
            if zoom, !closeOnly {
                WindowSquareButton(id: "\(prefix)-zoom", help: "Zoom", side: side, shape: shape, restOpacity: rest,
                                   hoverColor: theme.colors.accent) { window.zoom() }
            }
        }
        .element(.windowControls)
    }
}

private struct WindowSquareButton: View {
    let id: String
    let help: String
    let side: Double
    let shape: WindowControlShape
    let restOpacity: Double
    let hoverColor: Color
    let action: @MainActor () -> Void
    @State private var hovered = false

    var body: some View {
        let fill = hovered ? hoverColor.opacity(0.85) : Color(hex: 0x2A2A2A).opacity(restOpacity)
        let border = hovered ? hoverColor : Color(hex: 0x636363).opacity(restOpacity)
        Button(action: action) {
            ZStack {
                if shape == .circle {
                    Circle().foregroundStyle(fill)
                        .animation(.easeOut(duration: 0.12), value: hovered)
                        .frame(width: side, height: side)
                } else {
                    fill.frame(width: side, height: side)
                        .border(border, width: 1)
                        .animation(.easeOut(duration: 0.12), value: hovered)
                        .clipShape(RoundedRectangle(cornerRadius: shape == .rounded ? side * 0.28 : 0))
                }
            }
            .frame(width: max(16, side + 4), height: max(16, side + 4))
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .accessibilityIdentifier(id)
        .help(help)
    }
}
