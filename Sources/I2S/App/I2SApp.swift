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

    init() {
        library = MusicLibrary()
        customize = CustomizeStore(folder: Self.isHeadless ? nil : library.dataFolder)
        player = Player(library: library, outputEnabled: !Self.isHeadless)
        browser = Browser(library: library)
    }

    /// A headless run (render, tree, self-test): no audio device, no folder watch.
    static var isHeadless: Bool {
        (try? AppCommandLine.parse(Array(Platform.process.arguments.dropFirst())))?.isHeadless ?? false
    }

    var windowConfig: WindowConfig {
        WindowConfig(id: "main", title: "i2s", initialSize: Size(width: 1240, height: 780))
    }

    /// The live window: the saved library at once, then a rescan and the folder watch.
    func makeBody() -> some View {
        library.open(headless: Self.isHeadless)
        return MainWindow(player: player, browser: browser, fonts: fonts, customize: customize)
    }

    /// Fixture screens for headless captures; they never read or write a real folder.
    func registerScreens(in screens: ScreenRegistry) {
        let fonts = fonts
        let size = windowConfig.initialSize
        func window(_ library: MusicLibrary, _ player: Player? = nil, customize: CustomizeStore = CustomizeStore()) -> MainWindow {
            MainWindow(player: player ?? Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts,
                       customize: customize)
        }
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
        for (name, tab) in [("main-customize", InspectorTab.element), ("main-customize-element", .element), ("main-customize-layers", .layers),
                            ("main-customize-global", .global), ("main-customize-spaces", .spaces)] {
            screens.register(name: name, description: "Customize with the track title selected, inspector on \(tab.rawValue)", defaultSize: size) {
                window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), customize: CustomizeScreens.store(tab: tab))
            }
        }
        screens.register(name: "main-layout", description: "Four columns: now playing, browse, library, lyrics over playlists", defaultSize: size) {
            window(ScratchLibrary.musicLibrary(ScratchLibrary.library()), customize: CustomizeScreens.layoutStore())
        }
    }

    var selfTests: [AppSelfTest] {
        MusicSelfTests.all + [AppSelfTest("fixtures", description: "Scratch library names are deterministic") {
            let tracks = ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3)
            let ok = tracks.count == 12 && tracks.first == FixtureTrack(artist: "Artist 1", album: "Record 1-1", title: "Echo 1 1 1", number: 1)
                && tracks.last?.title == "Echo 2 2 3"
            return ok ? [] : ["got \(tracks.count) tracks, first \(String(describing: tracks.first))"]
        },
        AppSelfTest("perf", description: "Frame costs of the playing main window; a position tick re-evaluates only what shows it") {
            Player.perfChecks(fonts: fonts)
        }] + AppSelfTests.all(fonts: fonts) + CustomizeSelfTests.all(fonts: fonts)
    }
}
