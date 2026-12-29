import Polymer

/// The desktop window or the phone screens: the one app, laid out for where it runs.
/// `I2S_SHOWCASE=1` on iOS shows the showcase library in place of the real one (the Simulator
/// run's touch demo uses it, so its frames have covers, glass and long lists to draw).
struct AppRoot<Showcase: View>: View {
    let phone: Bool
    let desktop: MainWindow
    let mobile: PhoneRoot
    var showcase: Showcase?
    var body: some View {
        if phone {
            if let showcase { showcase } else { mobile }
        } else {
            desktop
        }
    }
}

/// The phone screens for headless captures (`--screen phone-library --size 393x852 --scale 3`),
/// with an iPhone's safe area (59 pt status bar and island, 34 pt home indicator).
@MainActor
enum PhoneScreens {
    static let size = Size(width: 393, height: 852)
    static let safeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)

    /// The phone app on the showcase library, as a screen draws it, and its player.
    static func make(_ start: PhoneStart = PhoneStart(), playing: Bool = true, theme: AppTheme = AppTheme(),
                     fonts: UIFonts) -> (view: some View, player: Player) {
        let library = PhoneShowcase.library()
        let ferry = library.tracks.firstIndex { $0.title == "Night Ferry" } ?? 0
        let player = Player.preview(library: library, current: ferry, position: 47.4, playing: playing)
        player.lyrics.apply(PhoneShowcase.lyrics, label: "Showcase")
        player.lyrics.sync(position: 47.4)
        let settings = AppSettings(), customize = CustomizeStore()
        if let style = theme.style {
            style.apply(to: &settings.data)
            IconTheme.shared.apply(settings.data)
            customize.setTokens { style.apply(to: &$0) }
        }
        let themes = ThemeManager(theme: theme)
        let artwork = library.artwork
        themes.coverSource = { key in artwork.load(key).flatMap { try? RenderImage.decodeImage($0).thumbnail(maxPixel: 256) } }
        themes.ingestNow(key: player.current?.coverKey ?? library.ambientCoverKey)
        let browser = Browser(library: library)
        browser.settings = settings
        let view = PhoneRoot(player: player, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings,
                             start: start)
            .environment(\.safeAreaInsets, safeArea)
        return (view, player)
    }

    static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        func phone(_ start: PhoneStart = PhoneStart(), playing: Bool = true, theme: AppTheme = AppTheme()) -> some View {
            make(start, playing: playing, theme: theme, fonts: fonts).view
        }
        func first(_ pick: (MusicLibrary) -> String?) -> String { pick(PhoneShowcase.library()) ?? "" }
        let pages: [(String, String, PhoneStart)] = [
            ("phone-library", "iPhone: the library, a song playing", PhoneStart()),
            ("phone-songs", "iPhone: the songs", PhoneStart(view: .songs)),
            ("phone-artists", "iPhone: the artists", PhoneStart(view: .artists)),
            ("phone-playlists", "iPhone: the playlists", PhoneStart(tab: .playlists)),
            ("phone-search", "iPhone: search, before typing", PhoneStart(tab: .search)),
            ("phone-search-results", "iPhone: search results", PhoneStart(tab: .search, query: "ni")),
            ("phone-now-playing", "iPhone: Now Playing", PhoneStart(nowPlaying: true)),
            ("phone-lyrics", "iPhone: Now Playing, the lyrics", PhoneStart(nowPlaying: true, mode: .lyrics)),
            ("phone-queue", "iPhone: Now Playing, up next", PhoneStart(nowPlaying: true, mode: .queue)),
        ]
        for (name, description, start) in pages {
            screens.register(name: name, description: description, defaultSize: size) { phone(start) }
        }
        screens.register(name: "phone-album", description: "iPhone: an album", defaultSize: size) {
            phone(PhoneStart(route: .album(first { $0.albums.first?.key })))
        }
        screens.register(name: "phone-artist", description: "iPhone: an artist", defaultSize: size) {
            phone(PhoneStart(route: .artist(first { $0.artists.first?.name })))
        }
        screens.register(name: "phone-now-playing-paused", description: "iPhone: Now Playing, paused", defaultSize: size) {
            phone(PhoneStart(nowPlaying: true), playing: false)
        }
        for (k, preset) in AppTheme.presets.enumerated() {
            screens.register(name: "phone-preset-\(k)", description: "iPhone: Now Playing in the \(preset.name) theme", defaultSize: size) {
                phone(PhoneStart(nowPlaying: true), theme: preset)
            }
        }
    }
}
