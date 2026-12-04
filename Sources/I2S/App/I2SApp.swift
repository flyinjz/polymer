//   swift run I2S                                                         opens the window
//   swift run I2S --screen main-empty --data /tmp/x --size 1240x780 --scale 2 --headless-render out.png
//   swift run I2S --list-screens
//   swift run I2S --self-test fixtures
import Polymer

@main
struct I2S: PolymerApplication {
    let font: Font

    init() {
        font = Font(Fonts.face("Geist-Regular.otf"), size: 13)
    }

    var windowConfig: WindowConfig {
        WindowConfig(id: "main", title: "i2s", initialSize: Size(width: 1240, height: 780))
    }

    func makeBody() -> some View { MainWindow(font: font) }

    func registerScreens(in screens: ScreenRegistry) {
        let font = font
        screens.register(name: "main-empty", description: "Main window with an empty library", defaultSize: windowConfig.initialSize) {
            MainWindow(font: font)
        }
    }

    var selfTests: [AppSelfTest] {
        [AppSelfTest("fixtures", description: "Scratch library names are deterministic") {
            let tracks = ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3)
            let ok = tracks.count == 12 && tracks.first == FixtureTrack(artist: "Artist 1", album: "Record 1-1", title: "Echo 1 1 1", number: 1)
                && tracks.last?.title == "Echo 2 2 3"
            return ok ? [] : ["got \(tracks.count) tracks, first \(String(describing: tracks.first))"]
        }]
    }
}

/// Placeholder shell until the main window package lands.
struct MainWindow: View {
    let font: Font

    var body: some View {
        Text("No music yet")
            .foregroundStyle(Color(white: 0.6))
            .font(font)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.08))
    }
}
