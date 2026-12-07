import Polymer

struct UIFonts {
    let ui: Font, small: Font, mono: Font, icon: Font
    /// Player bar title, search field, player times, status bar.
    let title: Font, search: Font, time: Font, status: Font
    /// The search field's magnifier and repeat; previous / next; play / pause.
    let iconSmall: Font, step: Font, iconLarge: Font

    init() {
        ui = Font(Fonts.face("Geist-Regular.otf"), size: 13)
        small = Font(Fonts.face("Geist-Regular.otf"), size: 11)
        let mono = Fonts.face("GeistMono-Regular.otf"), icons = Fonts.face("SymbolsNerdFont-Regular.ttf")
        self.mono = Font(mono, size: 12)
        title = Font(mono, size: 13)
        search = Font(mono, size: 11.5)
        time = Font(mono, size: 10)
        status = Font(mono, size: 11)
        icon = Font(icons, size: 15)
        iconSmall = Font(icons, size: 12)
        step = Font(icons, size: 20)
        iconLarge = Font(icons, size: 26)
    }
}

/// The main window: top strip, player bar, the three columns and the status bar, 6 pt apart.
struct MainWindow: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    @State private var sidebarVisible = true

    var body: some View {
        VStack(spacing: 6) {
            TopBar(fonts: fonts, sidebarVisible: $sidebarVisible)
            PlayerBar(player: player, fonts: fonts)
            HStack(spacing: 6) {
                if sidebarVisible { SidebarPanel(player: player, browser: browser, fonts: fonts).frame(width: 307) }
                LibraryPanel(player: player, browser: browser, fonts: fonts).frame(maxWidth: .infinity)
                RightPanel(browser: browser, fonts: fonts).frame(width: 250)
            }
            .frame(maxHeight: .infinity)
            StatusBar(browser: browser, fonts: fonts)
        }
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 6, trailing: 6))
        .foregroundStyle(Theme.i2s.colors.textPrimary)
        .background(ArtBackdrop(player: player, fonts: fonts))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .theme(.i2s)
    }
}

/// Behind the panels: the window colour, tinted by the playing track's cover, blurred and faded
/// to half strength so it shows only as a soft wash through the panels.
private struct ArtBackdrop: View {
    let player: Player
    let fonts: UIFonts

    var body: some View {
        ZStack {
            Theme.i2s.colors.background
            if let track = player.current {
                CoverView(library: player.library, key: track.coverKey, size: 1240, type: PanelType(fonts: fonts), pixels: 256)
                    .opacity(0.55)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                BackdropBlur(radius: 120).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}
