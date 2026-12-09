// The app's windows besides the main one (`I2S.windows`): Equalizer and Mini Player. They share
// the one `Player`, `Equalizer` and `CustomizeStore`, so playback goes on whichever windows are open.
import Polymer

@MainActor
enum AppWindows {
    static let equalizer = "equalizer", mini = "mini"

    static func equalizerWindow(_ eq: Equalizer, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Equalizer", id: equalizer, defaultSize: EqualizerView.size, minSize: Size(width: 760, height: 520),
               titleBarHidden: true, windowButtonsHidden: true) {
            WindowRoot(customize: customize, fonts: fonts) { EqualizerView(eq: eq, fonts: fonts) }
        }
    }

    static func miniWindow(_ player: Player, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Mini Player", id: mini, defaultSize: MiniPlayerView.size, resizable: false, floating: true,
               titleBarHidden: true, windowButtonsHidden: true) {
            WindowRoot(customize: customize, fonts: fonts) { MiniPlayerView(player: player, fonts: fonts) }
        }
    }
}

/// What every i2s window sets up: theme (with the Customize accent), type, Customize.
struct WindowRoot<Content: View>: View {
    let customize: CustomizeStore
    let fonts: UIFonts
    @ViewBuilder let content: () -> Content

    var body: some View {
        let t = customize.tokens
        let theme = t.accent.map { Theme.i2s.withAccent(Color(hex: $0)) } ?? Theme.i2s
        content()
            .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface))
            .customizeState(customize.engine)
            .environment(\.customizeStore, customize)
            .font(Font(fonts.mono.face, size: 12))
            .foregroundStyle(theme.colors.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .theme(theme)
    }
}

/// The app's own window buttons: grey squares for close, minimise and (optionally) zoom.
struct WindowSquares: View {
    var zoom = false
    /// Prefix of the squares' ids (`<prefix>-close`, `-minimize`, `-zoom`).
    let prefix: String
    @Environment(\.windowControl) private var window

    var body: some View {
        HStack(spacing: 6.5) {
            square("close", "Close") { window.close() }
            square("minimize", "Minimize") { window.minimize() }
            if zoom { square("zoom", "Zoom") { window.zoom() } }
        }
        .element(.windowControls)
    }

    private func square(_ id: String, _ help: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Color(hex: 0x2A2A2A).frame(width: 12.5, height: 12.5).border(Color(hex: 0x636363), width: 1)
                .frame(width: 16, height: 16)
        }
        .accessibilityIdentifier("\(prefix)-\(id)")
        .help(help)
    }
}

/// The player bar's EQ icon: opens the Equalizer; its right-click menu also opens the Mini Player.
struct WindowsButton: View {
    let font: Font
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        IconButton(glyph: Glyph.equalizer, font: font) { openWindow(id: AppWindows.equalizer) }
            .accessibilityIdentifier("open-equalizer")
            .polymerContextMenu {
                [.action("Equalizer") { openWindow(id: AppWindows.equalizer) },
                 .action("Mini Player") { openWindow(id: AppWindows.mini) }]
            }
    }
}
