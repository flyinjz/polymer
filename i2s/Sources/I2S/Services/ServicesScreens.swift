// The screens `services-*`: invented songs, a stand-in for each service, nothing signed in.
import Polymer

enum ServicesScreens {
    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts, size: Size) {
        screens.register(name: "services-spotify", description: "Spotify connected and showing, 72 songs, the second playing", defaultSize: size) {
            let (hub, player, browser) = connected()
            hub.show(.spotify)
            let songs = player.library.tracks
            player.play(songs[1], in: songs)
            return MainWindow(player: player, browser: browser, fonts: fonts)
        }
        screens.register(name: "services-files", description: "Both services connected, the user's own files showing", defaultSize: size) {
            let (_, player, browser) = connected()
            return MainWindow(player: player, browser: browser, fonts: fonts)
        }
        screens.register(name: "services-empty", description: "Apple Music showing, nothing read yet", defaultSize: size) {
            let (hub, player, browser) = connected()
            hub.show(.appleMusic)
            return MainWindow(player: player, browser: browser, fonts: fonts)
        }
        screens.register(name: "services-settings", description: "Settings on Services, both connected", defaultSize: SettingsView.size) {
            let (hub, _, _) = connected()
            var m = SettingsScreens.models()
            m.services = hub
            m.ui.settingsSection = .services
            let models = m
            return WindowRoot(customize: models.customize, fonts: fonts, themes: models.themes) { SettingsView(models: models) }
        }
    }

    @MainActor static func connected() -> (ServiceHub, Player, Browser) {
        let fixtures = ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6)
        let own = ScratchLibrary.musicLibrary(fixtures)
        try? own.files.createDirectory(own.dataFolder)
        try? own.files.write(Array(#"{"connected":["appleMusic","spotify"],"spotifyClient":"fixture"}"#.utf8), to: Path.join(own.dataFolder, ServiceHub.fileName))
        Platform.installServices(systemMusic: HeadlessSystemMusic(library: SystemMusicLibrary(songs: [], playlists: [])))
        let player = Player(library: own, outputEnabled: false), browser = Browser(library: own)
        let hub = ServiceHub(library: own, player: player, browser: browser)
        let songs = own.tracks.enumerated().map { i, t in
            var s = MusicTrack.streamed("spotify:track:\(i)", kind: .spotify, folder: "/s", title: t.title, artist: t.artist, album: t.album,
                                        albumArtist: t.albumArtist, duration: t.duration, coverKey: t.coverKey)
            s.trackNumber = t.trackNumber; s.year = t.year; s.liked = i % 5 == 0
            return s
        }
        hub.library(for: .spotify).show(songs, playlists: [MusicPlaylist(id: UUID(), name: "Morning", trackIDs: songs.prefix(12).map(\.id))])
        return (hub, player, browser)
    }
}
