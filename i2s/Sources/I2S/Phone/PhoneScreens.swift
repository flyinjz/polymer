import Polymer

/// The desktop window or the phone screens: the one app, laid out for where it runs.
struct AppRoot: View {
    let phone: Bool
    let desktop: MainWindow
    let mobile: PhoneRoot
    var body: some View {
        if phone { mobile } else { desktop }
    }
}

/// The phone screens for headless captures (`--screen phone-library --size 393x852 --scale 3`),
/// with an iPhone's safe area (59 pt status bar and island, 34 pt home indicator).
@MainActor
enum PhoneScreens {
    static let size = Size(width: 393, height: 852)
    static let safeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)

    static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        func phone(page: PhonePage = .albums, nowPlaying: Bool = false, playing: Bool = true, theme: AppTheme = AppTheme()) -> some View {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            let player = Player.preview(library: library, current: 0, position: 74, playing: playing)
            let settings = AppSettings(), customize = CustomizeStore()
            if let style = theme.style {
                style.apply(to: &settings.data)
                IconTheme.shared.apply(settings.data)
                customize.setTokens { style.apply(to: &$0) }
            }
            let themes = ThemeManager(theme: theme)
            themes.ingestNow(key: player.current?.coverKey ?? library.ambientCoverKey)
            let browser = Browser(library: library)
            browser.settings = settings
            return PhoneRoot(player: player, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings,
                             page: page, nowPlaying: nowPlaying)
                .environment(\.safeAreaInsets, safeArea)
        }
        screens.register(name: "phone-library", description: "iPhone: the albums, a song playing", defaultSize: size) { phone() }
        screens.register(name: "phone-songs", description: "iPhone: the songs", defaultSize: size) { phone(page: .songs) }
        screens.register(name: "phone-album", description: "iPhone: an album", defaultSize: size) {
            let key = ScratchLibrary.musicLibrary(ScratchLibrary.library()).albums.first?.key ?? ""
            return phone(page: .album(key))
        }
        screens.register(name: "phone-now-playing", description: "iPhone: Now Playing", defaultSize: size) { phone(nowPlaying: true) }
        screens.register(name: "phone-now-playing-paused", description: "iPhone: Now Playing, paused", defaultSize: size) {
            phone(nowPlaying: true, playing: false)
        }
        for (k, preset) in AppTheme.presets.enumerated() {
            screens.register(name: "phone-preset-\(k)", description: "iPhone: Now Playing in the \(preset.name) theme", defaultSize: size) {
                phone(nowPlaying: true, theme: preset)
            }
        }
    }
}
