//   swift run I2S                                                         opens the window
//   swift run I2S --screen main-empty --data /tmp/x --size 1240x780 --scale 2 --headless-render out.png
//   swift run I2S --list-screens
//   swift run I2S --self-test fixtures
import Polymer

@main
struct I2S: PolymerApplication {
    let fonts = UIFonts()
    let player = Player(tracks: ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))

    var windowConfig: WindowConfig {
        WindowConfig(id: "main", title: "i2s", initialSize: Size(width: 1240, height: 780))
    }

    func makeBody() -> some View { MainWindow(player: player, fonts: fonts) }

    func registerScreens(in screens: ScreenRegistry) {
        let fonts = fonts
        let size = windowConfig.initialSize
        screens.register(name: "main-empty", description: "Main window with an empty library", defaultSize: size) {
            MainWindow(player: Player(tracks: [], outputEnabled: false), fonts: fonts)
        }
        screens.register(name: "main-default", description: "Library of 72 songs, nothing playing", defaultSize: size) {
            MainWindow(player: Player(tracks: ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6), outputEnabled: false), fonts: fonts)
        }
        screens.register(name: "main-playing", description: "Library of 400 songs, the first playing at 0:02", defaultSize: size) {
            MainWindow(player: Player.preview(tracks: ScratchLibrary.library(), current: 0, position: 2, playing: true), fonts: fonts)
        }
    }

    var selfTests: [AppSelfTest] {
        MusicSelfTests.all + [AppSelfTest("fixtures", description: "Scratch library names are deterministic") {
            let tracks = ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3)
            let ok = tracks.count == 12 && tracks.first == FixtureTrack(artist: "Artist 1", album: "Record 1-1", title: "Echo 1 1 1", number: 1)
                && tracks.last?.title == "Echo 2 2 3"
            return ok ? [] : ["got \(tracks.count) tracks, first \(String(describing: tracks.first))"]
        },
        AppSelfTest("modes", description: "Shuffle, repeat and volume") { Player.modeChecks() },
        AppSelfTest("perf", description: "Frame costs of the playing main window; a position tick re-evaluates only what shows it") {
            Player.perfChecks(fonts: fonts)
        },
        AppSelfTest("player", description: "Playback advances, is audible, pauses, seeks and goes gapless to the next track") {
            let p = Player(tracks: ScratchLibrary.tracks(artists: 1, albumsPerArtist: 1, tracksPerAlbum: 3), outputEnabled: false)
            var problems: [String] = []
            p.play(0)
            var peak = 0.0
            for _ in 0..<250 { peak = max(peak, p.renderForTest(frames: 960)) }       // 5 s, callbacks as a device makes them
            if peak < 0.1 { problems.append("silent, peak \(peak)") }
            if p.current != 0 || abs(p.position - 5) > 0.2 { problems.append("after 5 s: track \(String(describing: p.current)) at \(p.position)") }
            p.toggle()
            let silent = p.renderForTest(frames: 960)
            if silent != 0 { problems.append("paused but peak \(silent)") }
            p.toggle(); p.seek(23)
            for _ in 0..<100 { _ = p.renderForTest(frames: 960) }                       // 2 s: crosses into track 2
            if p.current != 1 { problems.append("no gapless advance, track \(String(describing: p.current))") }
            p.next()
            if p.current != 2 { problems.append("next gave \(String(describing: p.current))") }
            return problems
        }]
    }
}
