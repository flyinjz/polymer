//   swift run I2S                                                         opens the window
//   swift run I2S --screen main-empty --data /tmp/x --size 1240x780 --scale 2 --headless-render out.png
//   swift run I2S --list-screens
//   swift run I2S --self-test fixtures
import Polymer

@main
struct I2S: PolymerApplication {
    let fonts = UIFonts()
    /// The user's music (`--music` / `--data` point it at scratch folders).
    let library: MusicLibrary
    let player: Player
    let browser: Browser
    /// Customize styles, tokens, layout and workspaces, saved beside the library (`--data` moves both).
    let customize: CustomizeStore
    /// Equalizer settings and presets, saved beside the library (`<data>/equalizer.json`).
    let equalizer: Equalizer
    /// The theme (`<data>/theme.json`) and the playing cover's accent and backdrop.
    let themes: ThemeManager
    /// Preferences (`<data>/settings.json`, meimei's `AppSettingsData`).
    let settings: AppSettings
    /// Menu commands and their shortcuts (Playback; the media keys; ⌘K palette, ⌘, Settings).
    let commands = CommandRegistry()
    /// The command palette and the Settings page shown.
    let ui = AppUI()
    /// The listening history (`<data>/History/listens.jsonl`; in memory in headless runs).
    let history = ListenHistory()
    /// Library folders, metadata saving, duplicates, Get Info (`<data>/library-folders.json`).
    let manager: LibraryManager
    /// Brings back the queue, the level and the page (`<data>/session.json`, `queue.json`).
    let session: SessionKeeper
    /// Apple Music and Spotify (`<data>/services.json`).
    let services: ServiceHub

    init() {
        library = MusicLibrary()
        customize = CustomizeStore(folder: Self.isHeadless ? nil : library.dataFolder)
        player = Player(library: library, outputEnabled: !Self.isHeadless)
        browser = Browser(library: library)
        equalizer = Equalizer(player: player, folder: Self.isHeadless ? nil : library.dataFolder)
        themes = ThemeManager(folder: Self.isHeadless ? nil : library.dataFolder)
        settings = AppSettings(folder: Self.isHeadless ? nil : library.dataFolder)
        browser.settings = settings
        browser.history = history
        player.tracker = ListenTracker(history: history)
        if !Self.isHeadless { history.open(dataFolder: library.dataFolder) }
        manager = LibraryManager(library: library, dataFolder: Self.isHeadless ? nil : library.dataFolder)
        LibraryManager.shared = manager
        session = SessionKeeper(player: player, browser: browser, settings: settings, folder: library.dataFolder)
        services = ServiceHub(library: library, player: player, browser: browser)
        let keeper = session
        services.onLeaveFiles = { keeper.save() }
        services.onReturnToFiles = { keeper.restore() }
        let player = player
        PlayerCommands.register(in: commands, player: player) { player.sleep.usual }
        LibraryCommands.register(in: commands, browser: browser, ui: ui)
        ui.register(in: commands)
        customize.register(in: commands)
        customize.link(themes: themes, settings: settings)
        IconTheme.shared.apply(settings.data)
        Motion.apply(settings.data)
        let library = library, history = history
        func apply(_ d: AppSettingsData) {
            history.records = d.keepHistory
            if SortNames.ignoresArticles != d.ignoreArticles {
                SortNames.ignoresArticles = d.ignoreArticles
                library.resort()
            }
            player.apply(PlayerOptions(d))
            player.sleep.fade = d.sleepFade
            player.sleep.usual = Int(d.sleepMinutes)
            OnlineLookup.allowed = d.onlineLookups
        }
        apply(settings.data)
        settings.onChange = { IconTheme.shared.apply($0); Motion.apply($0); apply($0) }
        let covers = ServiceHub.coverStores(library.artwork), themes = themes
        // A service's cover arrives after its song started: the theme takes it then.
        services.onCover = { [weak player] in themes.coverArrived($0, playing: player?.current?.coverKey) }
        themes.coverSource = { key in BackdropArtwork.fixtureCover(key) ?? covers.lazy.compactMap { $0.load(key) }.first.flatMap { try? RenderImage.decodeImage($0).thumbnail(maxPixel: 256) } }
    }

    /// Equalizer (the player bar's EQ icon), Mini Player (its right-click menu) and Settings (⌘,).
    var windows: [Window] {
        [AppWindows.equalizerWindow(equalizer, fonts: fonts, customize: customize, themes: themes),
         AppWindows.miniWindow(player, fonts: fonts, customize: customize, themes: themes),
         AppWindows.settingsWindow(SettingsModels(settings: settings, themes: themes, customize: customize, equalizer: equalizer,
                                                  player: player, ui: ui, commands: commands, manager: manager, history: history, services: services), fonts: fonts),
         AppWindows.libraryWindow(manager, player: player, browser: browser, settings: settings, themes: themes, fonts: fonts, customize: customize)]
    }

    /// A headless run (render, tree, self-test): no audio device, no folder watch.
    static var isHeadless: Bool {
        (try? AppCommandLine.parse(Array(Platform.process.arguments.dropFirst())))?.isHeadless ?? false
    }

    var windowConfig: WindowConfig {
        WindowConfig(
            id: "main",
            title: "i2s",
            initialSize: Size(width: 1240, height: 780),
            titleBarHidden: true,
            windowButtonsHidden: true,
            cornerStyle: settings.data.systemWindowFrame ? .system : .square
        )
    }

    /// The live window: the saved library at once, then a rescan and the folder watch.
    func makeBody() -> some View {
        library.open(headless: Self.isHeadless)
        if !Self.isHeadless {
            session.start()
            services.resume()
            player.followDevices()
            let themes = themes, settings = settings
            SystemLook.shared.follow { if settings.data.matchSystemAppearance { themes.setLight($0.colorScheme == .light, undoable: false) } }
        }
        // On iPhone and iPad the same app shows its phone screens (Phone/).
        return AppRoot(phone: Platform.operatingSystem == .iOS,
                       desktop: MainWindow(player: player, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings, ui: ui),
                       mobile: PhoneRoot(player: player, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings),
                       showcase: Platform.operatingSystem == .iOS && Platform.process.environment("I2S_SHOWCASE") != nil
                           ? PhoneScreens.make(fonts: fonts).view : nil)
    }

    /// Everything still waiting to be written is written before the app ends.
    func willQuit() {
        session.finishSaving()
        settings.finishSaving()
        customize.finishSaving()
        themes.finishSaving()
        equalizer.finishSaving()
        library.finishSaving()
        services.finishSaving()
    }

    /// Fixture screens for headless captures; they never read or write a real folder.
    func registerScreens(in screens: ScreenRegistry) {
        let fonts = fonts
        let size = windowConfig.initialSize
        func window(_ library: MusicLibrary, _ player: Player? = nil, customize: CustomizeStore = CustomizeStore(),
                    theme: AppTheme = AppTheme(), cover: (@Sendable (String) -> Bitmap?)? = nil, ui: AppUI = AppUI()) -> MainWindow {
            // A look is shown whole: its colours with its type, spacing and controls.
            let settings = AppSettings()
            if let style = theme.style {
                style.apply(to: &settings.data)
                IconTheme.shared.apply(settings.data)
                customize.setTokens { style.apply(to: &$0) }
                customize.setLayout(style.layout)
            }
            let player = player ?? Player(library: library, outputEnabled: false)
            // A screen is one frame: the cover's accent and backdrop are derived at once.
            let themes = ThemeManager(theme: theme)
            if let cover { themes.coverSource = cover }
            themes.ingestNow(key: player.current?.coverKey ?? library.ambientCoverKey)
            // The browser follows the settings, as in the app: a look's grouping shows.
            let browser = Browser(library: library)
            browser.settings = settings
            return MainWindow(player: player, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings, ui: ui)
        }
        PhoneScreens.register(in: screens, fonts: fonts)
        ServicesScreens.register(in: screens, fonts: fonts, size: size)
        screens.register(name: "main-empty", description: "Main window with an empty library", defaultSize: size) {
            window(ScratchLibrary.musicLibrary([]))
        }
        screens.register(name: "main-default", description: "Library of 72 songs, nothing playing", defaultSize: size) {
            window(ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6)))
        }
        screens.register(name: "main-playing", description: "Library of 400 songs, the first playing at 0:02", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return window(library, Player.preview(library: library, current: 0, position: 2, playing: true))
        }
        for (k, preset) in AppTheme.presets.enumerated() {
            screens.register(name: "main-preset-\(k)", description: "As main-playing in the \(preset.name) theme", defaultSize: size) {
                let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
                return window(library, Player.preview(library: library, current: 0, position: 2, playing: true), theme: preset)
            }
        }
        // The flavours on two themes: glass over the cover, and solid cards.
        for flavor in Flavor.allCases where flavor != .album {
            for k in [0, 2] {
                screens.register(name: "main-flavor-\(flavor.rawValue)-\(k)", description: "\(AppTheme.presets[k].name) in \(flavor.title)", defaultSize: size) {
                    let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
                    return window(library, Player.preview(library: library, current: 0, position: 2, playing: true), theme: AppTheme.presets[k].flavored(flavor))
                }
            }
        }
        // Light: every theme, and the flavours on the same two.
        for (k, preset) in AppTheme.presets.enumerated() {
            screens.register(name: "main-light-\(k)", description: "\(preset.name), light", defaultSize: size) {
                let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
                return window(library, Player.preview(library: library, current: 0, position: 2, playing: true), theme: preset.lit(true))
            }
        }
        for flavor in Flavor.allCases where flavor != .album {
            screens.register(name: "main-light-\(flavor.rawValue)", description: "i2s in \(flavor.title), light", defaultSize: size) {
                let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
                return window(library, Player.preview(library: library, current: 0, position: 2, playing: true), theme: AppTheme.presets[0].flavored(flavor, light: true))
            }
        }
        screens.register(name: "main-light-bright-cover", description: "Gallery, light, over a near-white cover", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return window(library, Player.preview(library: library, current: 0, position: 2, playing: true),
                          theme: AppTheme.presets[1].lit(true), cover: { _ in BackdropArtwork.brightFixtureCover() })
        }
        // Every other surface in each look but the default, and in two light ones: a look must hold everywhere.
        let looks = AppTheme.presets.enumerated().dropFirst().map { ("look-\($0.offset)", $0.element) }
            + [("look-light-0", AppTheme.presets[0].lit(true)), ("look-light-2", AppTheme.presets[2].lit(true))]
        for (k, look) in looks {
            func themed(_ content: @escaping (CustomizeStore, ThemeManager, Player) -> some View) -> some View {
                let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
                let player = Player.preview(library: library, current: 0, position: 2, playing: true)
                let customize = CustomizeStore(), themes = ThemeManager(theme: look)
                if let style = look.style {
                    var d = AppSettingsData()
                    style.apply(to: &d)
                    IconTheme.shared.apply(d)
                    customize.setTokens { style.apply(to: &$0) }
                }
                themes.ingestNow(key: player.current?.coverKey)
                return WindowRoot(customize: customize, fonts: fonts, themes: themes) { content(customize, themes, player) }
            }
            screens.register(name: "\(k)-settings", description: "Settings in the \(look.name) theme", defaultSize: SettingsView.size) {
                themed { customize, themes, _ in SettingsView(models: SettingsScreens.models(customize: customize, themes: themes)) }
            }
            screens.register(name: "\(k)-equalizer", description: "Equalizer in the \(look.name) theme", defaultSize: EqualizerView.size) {
                themed { _, _, player in EqualizerView(eq: Equalizer(player: player), fonts: fonts) }
            }
            screens.register(name: "\(k)-mini", description: "Mini Player in the \(look.name) theme", defaultSize: MiniPlayerView.size) {
                themed { _, _, player in MiniPlayerView(player: player, fonts: fonts) }
            }
            screens.register(name: "\(k)-customize", description: "Customize in the \(look.name) theme, a part selected", defaultSize: size) {
                window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), customize: CustomizeScreens.store(selected: true), theme: look)
            }
            screens.register(name: "\(k)-palette", description: "Command palette in the \(look.name) theme", defaultSize: size) {
                let ui = AppUI()
                ui.palette.synchronous = true
                ui.paletteOpen = true
                return window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), theme: look, ui: ui)
            }
        }
        for (name, width) in [("main-sleep", size.width), ("main-sleep-narrow", 930.0)] {
            screens.register(name: name, description: "As main-playing, the sleep timer running", defaultSize: Size(width: width, height: size.height)) {
                let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
                let player = Player.preview(library: library, current: 0, position: 2, playing: true)
                player.sleep.set(.minutes(45))
                return window(library, player)
            }
        }
        screens.register(name: "main-artbackdrop", description: "As main-playing: the art backdrop, cover accent", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return window(library, Player.preview(library: library, current: 0, position: 2, playing: true))
        }
        screens.register(name: "main-bright-cover", description: "As main-playing: Gallery (glass) over a near-white cover", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return window(library, Player.preview(library: library, current: 0, position: 2, playing: true),
                          theme: AppTheme.presets[1], cover: { _ in BackdropArtwork.brightFixtureCover() })
        }
        screens.register(name: "main-solid",description: "As main-playing with the solid backdrop", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            var theme = AppTheme()
            theme.backdrop = .solid
            return window(library, Player.preview(library: library, current: 0, position: 2, playing: true), theme: theme)
        }
        for (name, selected, about) in [("main-customize", true, "the track title selected: its controls in the panel and the quick bar"),
                                        ("main-customize-none", false, "nothing selected: Themes")] {
            screens.register(name: name, description: "Customize with \(about)", defaultSize: size) {
                window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), customize: CustomizeScreens.store(selected: selected))
            }
        }
        screens.register(name: "main-customize-drag", description: "The playlists held while customizing: every pane a blank shape", defaultSize: size) {
            let model = PaneDragModel(), area = Size(width: size.width - 12, height: size.height - 12)
            let info = NowPlayingPanel.infoHeight(playing: true)
            model.lift(.playlists, layout: .standard, frames: PaneGeometry.frames(.standard, size: area, gap: 6, info: info))
            model.aim(.newColumn(index: 1))
            return WindowRoot(customize: CustomizeStore(), fonts: fonts) {
                PaneShapes(model: model, gap: 6, info: info, size: area).padding(6)
            }
        }
        screens.register(name: "window:equalizer", description: "Equalizer window, Rock preset, on", defaultSize: EqualizerView.size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            let eq = Equalizer(player: Player.preview(library: library, current: 0, position: 2, playing: false))
            eq.apply(EQProfile.builtIns[4].id)
            return WindowRoot(customize: CustomizeStore(), fonts: fonts) { EqualizerView(eq: eq, fonts: fonts) }
        }
        screens.register(name: "window:mini", description: "Mini Player, the first of 400 songs playing at 0:02", defaultSize: MiniPlayerView.size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            let player = Player.preview(library: library, current: 0, position: 2, playing: true)
            return WindowRoot(customize: CustomizeStore(), fonts: fonts) { MiniPlayerView(player: player, fonts: fonts) }
        }
        PlayerScreens.register(in: screens, fonts: fonts)
        LibraryScreens.register(in: screens, fonts: fonts, size: size)
        PageScreens.register(in: screens, fonts: fonts, size: size)
        SettingsScreens.register(in: screens, fonts: fonts)
        LibraryManagerScreens.register(in: screens, fonts: fonts)
        screens.register(name: "main-layout", description: "Four columns: now playing, browse, library, lyrics over playlists", defaultSize: size) {
            window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), customize: CustomizeScreens.layoutStore())
        }
        screens.register(name: "main-gap-zero", description: "Main window with gap 0: panes touch and share one even hairline grid", defaultSize: size) {
            let store = CustomizeStore()
            store.setTokens { $0.gap = 0 }
            return window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), customize: store)
        }
    }

    var selfTests: [AppSelfTest] {
        MusicSelfTests.all + [AppSelfTest("fixtures", description: "Scratch library names are deterministic") {
            let tracks = ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3)
            let ok = tracks.count == 12 && tracks.first == FixtureTrack(artist: "Artist 1", album: "Record 1-1", title: "Echo 1 1 1", number: 1)
                && tracks.last?.title == "Echo 2 2 3"
            return ok ? [] : ["got \(tracks.count) tracks, first \(String(describing: tracks.first))"]
        },
        AppSelfTest("phone-perf", description: "Frame costs of the iPhone app: a tick, scrolling, Now Playing's spring, lyrics") {
            PhonePerf.run(fonts: fonts)
        },
        AppSelfTest("phone-gestures", description: "iPhone: edge swipe back, sideways swipes on the mini player and the cover skip") {
            PhoneGestures.run(fonts: fonts)
        },
        AppSelfTest("phone-queue", description: "iPhone Up next: swipe a row left to remove it, drag its grip to move it, scroll past it") {
            PhoneQueueGestures.run(fonts: fonts)
        },
        AppSelfTest("perf", description: "Frame costs of the playing main window; a position tick re-evaluates only what shows it") {
            PerfSelfTests.main(fonts: fonts)
        }] + AppSelfTests.all(fonts: fonts) + PlayerFeatureSelfTests.all(fonts: fonts) + TableSelfTests.all(fonts: fonts) + LibrarySelfTests.all(fonts: fonts) + CustomizeSelfTests.all(fonts: fonts)
            + EqualizerSelfTests.all(fonts: fonts) + ThemeSelfTests.all(fonts: fonts) + LookSelfTests.all(fonts: fonts) + PlayerSelfTests.all(fonts: fonts)
            + SettingsSelfTests.all(fonts: fonts) + LibraryManagerSelfTests.all(fonts: fonts) + ProfileSelfTests.all(fonts: fonts)
            + FeelSelfTests.all(fonts: fonts) + TypefaceSelfTests.all(fonts: fonts) + UsabilitySelfTests.all(fonts: fonts)
            + ServicesSelfTests.all(fonts: fonts)
            + MonkeySelfTests.all { let r = ScreenRegistry(); registerScreens(in: r); return r }
    }
}
