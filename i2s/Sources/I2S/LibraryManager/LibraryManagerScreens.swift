// Headless screens of the Library window and the metadata sheets (references in
// Tests/Reference: library-window-*, sheets-sheet-get-info, sheets-sheet-duplicates) and the
// self-test that drives the window: every section draws, folders are added from the dialog,
// Get Info and the duplicate review open over the main window. Fixture libraries only.
import Polymer

enum LibraryManagerScreens {
    @MainActor static func fixture() -> LibraryManager {
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        return LibraryManager(library: library, dataFolder: nil)
    }

    /// Four generated songs in two folders, one paused, after a scan that found a file gone.
    @MainActor static func scanned() -> LibraryManager {
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        AppSelfTests.put(fs, folder: "/fixtures/Music", seconds: 0.3)
        try? fs.createDirectory("/fixtures/Live recordings")
        let manager = LibraryManager(library: lib, dataFolder: nil)
        manager.folders.addFolders(["/fixtures/Music", "/fixtures/Live recordings"])
        manager.folders.scanImmediately()
        try? fs.remove("/fixtures/Music/Band/First/2.wav")
        manager.folders.scanImmediately()
        if let last = manager.folders.folders.last { manager.folders.setIncluded(last.id, false) }
        return manager
    }

    @MainActor static func window(_ manager: LibraryManager, fonts: UIFonts, section: LibraryManagerSection = .overview) -> some View {
        window(manager, Player(library: manager.library, outputEnabled: false), Browser(library: manager.library), fonts: fonts, section: section)
    }

    @MainActor static func window(_ manager: LibraryManager, _ player: Player, _ browser: Browser, fonts: UIFonts,
                                  section: LibraryManagerSection = .overview) -> some View {
        WindowRoot(customize: CustomizeStore(), fonts: fonts) { LibraryManagerView(manager: manager, player: player, browser: browser, fonts: fonts, section: section) }
    }

    /// A library someone has lived with: 400 songs that came in over time, played, left alone, in three formats.
    @MainActor static func lived() -> LibraryManager {
        let library = ScratchLibrary.musicLibrary([]), now = MusicLibrary.now()
        var tracks = ScratchLibrary.musicTracks(ScratchLibrary.library())
        for i in tracks.indices {
            let album = Int(tracks[i].coverKey?.dropFirst(4) ?? "") ?? 0
            tracks[i].added = now.addingTimeInterval(-Double((album * 37) % 400) * 86_400)
            tracks[i].year = [1968, 1974, 1977, 1983, 1991, 1994, 1997, 2003, 2008, 2016, 2021][album % 11]
            tracks[i].genre = i % 40 == 7 ? "" : ScratchLibrary.genres[min(6, (album * album) % 11)]
            tracks[i].size = 24_000_000 + i * 31_000
            if tracks[i].plays > 0 { tracks[i].lastPlayed = now.addingTimeInterval(-Double((i * 53) % 300) * 86_400) }
            if album % 9 == 4 { tracks[i].format = "MP3"; tracks[i].bitDepth = 0 }
            if album % 7 == 3 { tracks[i].bitDepth = 24; tracks[i].sampleRate = 96_000 }
        }
        library.preview(tracks: tracks)
        let manager = LibraryManager(library: library, dataFolder: nil)
        manager.folders.options.scanOnLaunch = false
        return manager
    }

    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        for section in LibraryManagerSection.allCases where section != .metadata {
            screens.register(name: "library-window-library-\(section.rawValue)", description: "Library window on \(section.title)",
                             defaultSize: LibraryManagerView.size) { window(fixture(), fonts: fonts, section: section) }
        }
        for mode in MetadataMode.allCases {
            let name = mode == .artists ? "artists" : mode == .cleanup ? "cleanup" : mode.rawValue
            screens.register(name: "library-window-library-metadata-\(name)", description: "Library → Metadata → \(mode.label)",
                             defaultSize: LibraryManagerView.size) {
                let m = fixture()
                m.show("metadata", metadataMode: mode.rawValue)
                return window(m, fonts: fonts, section: .metadata)
            }
        }
        for section in [LibraryManagerSection.overview, .folders, .missing] {
            screens.register(name: "library-window-scanned-\(section.rawValue)", description: "Library window on \(section.title): two scanned folders, one file missing",
                             defaultSize: LibraryManagerView.size) { window(scanned(), fonts: fonts, section: section) }
        }
        screens.register(name: "library-window-lived-overview", description: "Library window on Overview: 400 songs played over a year",
                         defaultSize: Size(width: 1000, height: 1180)) { window(lived(), fonts: fonts) }
        screens.register(name: "library-window-empty-overview", description: "Library window on Overview, no music yet", defaultSize: LibraryManagerView.size) {
            window(LibraryManager(library: ScratchLibrary.musicLibrary([]), dataFolder: nil), fonts: fonts)
        }
        screens.register(name: "sheets-sheet-get-info", description: "Get Info over the main window", defaultSize: Size(width: 1240, height: 780)) {
            mainWindow(fonts) { $0.showInfo($0.library.tracks.first?.id) }
        }
        screens.register(name: "sheets-sheet-duplicates", description: "The duplicate review over the main window",
                         defaultSize: Size(width: 1240, height: 780)) {
            mainWindow(fonts) { $0.detectDuplicatesNow(filesExist: true) }
        }
    }

    /// The main window over a fixture library with two copies of one song; `setup` opens a sheet.
    @MainActor static func mainWindow(_ fonts: UIFonts, _ setup: (LibraryManager) -> Void) -> MainWindow {
        var fixtures = ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6)
        if let first = fixtures.first { fixtures.append(first) }
        let library = ScratchLibrary.musicLibrary(fixtures)
        let manager = LibraryManager(library: library, dataFolder: nil)
        LibraryManager.shared = manager
        setup(manager)
        return MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts)
    }

    @MainActor static func selfTests(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("library-overview", description: "The overview's lists, shares and decades; songs and albums play and open from it") { overview(fonts) },
         AppSelfTest("library-window", description: "Every Library window section draws with ids; Add Folder adds and scans; Get Info and duplicates open") {
            run(fonts)
        }]
    }

    @MainActor static func overview(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let manager = lived(), lib = manager.library
        let m = OverviewModel.of(lib)
        p.expect(m.most.count == 5 && zip(m.most, m.most.dropFirst()).allSatisfy { $0.plays >= $1.plays }, "most played: \(m.most.map(\.plays))")
        let old = MusicLibrary.now().addingTimeInterval(-59 * 86_400)
        p.expect(m.quietKind == .forgotten && m.quiet.count == 5 && m.quiet.allSatisfy { $0.lastPlayed! < old }, "been a while: \(m.quiet.map(\.title))")
        p.expect(Set(m.quiet.map(\.id)).isDisjoint(with: m.most.map(\.id)), "a song is in both lists")
        p.expect(m.newest.count == 12 && zip(m.newest, m.newest.dropFirst()).allSatisfy { $0.added >= $1.added }, "new albums out of order")
        p.expect(m.decades.map(\.name) == ["1960s", "1970s", "1980s", "1990s", "2000s", "2010s", "2020s"], "decades: \(m.decades.map(\.name))")
        p.expect(m.decades.reduce(0) { $0 + $1.count } == 400 && m.formats.reduce(0) { $0 + $1.count } == 400, "shares do not add up")
        p.expect(m.genreless == lib.tracks.filter(\.genre.isEmpty).count && !m.genres.contains { $0.name.isEmpty }, "songs without a genre: \(m.genreless)")
        p.expect(OverviewPage.longDuration(60) == "1 minute" && OverviewPage.longDuration(3 * 3600 + 720) == "3 hours and 12 minutes"
                 && OverviewPage.longDuration(86_400) == "1 day", "lengths")
        // From the page: a number opens its section, a song plays among its list, Shuffle All plays.
        let player = Player(library: lib, outputEnabled: false), browser = Browser(library: lib)
        let tree = SettingsSelfTests.tree(window(manager, player, browser, fonts: fonts), Size(width: 1000, height: 1400))
        p.expect(tree.click(id: "library-stat-albums") && browser.section == .albums, "Albums does not open: \(browser.section)")
        p.expect(tree.click(id: "overview-most-song") && player.current?.id == m.most[0].id && player.queue.count == 5, "the top song does not play")
        p.expect(tree.click(id: "overview-genre-0") && browser.section == .genre(m.genres[0].name), "a genre does not open")
        p.expect(tree.click(id: "open-" + m.newest[0].id) && browser.section == .album(m.newest[0].id), "a cover does not open its album")
        p.expect(tree.click(id: "settings-overview-shuffle") && player.shuffle && player.queue.count == 400, "Shuffle All does not play everything")
        // New to the library: one song from each album to try.
        let fresh = OverviewModel.of(fixture().library)
        p.expect(fresh.most.isEmpty && fresh.quietKind == .unplayed && Set(fresh.quiet.map(\.albumKey)).count == 5, "not played yet: \(fresh.quiet.map(\.album))")
        // Nothing yet: only the invitation.
        let none = SettingsSelfTests.tree(window(LibraryManager(library: ScratchLibrary.musicLibrary([]), dataFolder: nil), fonts: fonts), LibraryManagerView.size)
        p.expect(none.point(ofID: "settings-library-add-folder") != nil && none.point(ofID: "library-stat-tracks") == nil, "the empty overview")
        return p.list
    }

    @MainActor static func run(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        AppSelfTests.put(fs, folder: "/scratch/Other", seconds: 0.3)
        let manager = LibraryManager(library: lib, dataFolder: nil)
        let tree = SettingsSelfTests.tree(window(manager, fonts: fonts), LibraryManagerView.size)
        let marks: [(LibraryManagerSection, String)] = [(.overview, "settings-library-add-folder"), (.folders, "settings-library-add-folder"),
            (.metadata, "settings-library-metadata-mode"), (.missing, "library-missing-none"), (.scanning, "settings-library-scan-on-launch"),
            (.maintenance, "settings-library-maintenance-refresh")]
        for (section, id) in marks {
            p.expect(tree.click(id: "library-nav-\(section.rawValue)"), "rail row \(section.rawValue) cannot be clicked")
            tree.update()
            p.expect(tree.point(ofID: id) != nil, "\(section.rawValue): \(id) not drawn")
        }
        p.expect(tree.point(ofID: "library-close") != nil && tree.point(ofID: "library-status") != nil, "no close square or status")
        // Add Folder… asks for a folder and adds it.
        guard let dialogs = Platform.fileDialogs as? HeadlessFileDialogs else { return p.list + ["file dialogs are not headless"] }
        _ = tree.click(id: "library-nav-folders")
        tree.update()
        dialogs.respond(with: ["/scratch/Other"])
        p.expect(tree.click(id: "settings-library-add-folder"), "Add Folder… cannot be clicked")
        p.expect(manager.folders.folders.map(\.path) == ["/scratch/Other"], "folders: \(manager.folders.folders.map(\.path))")
        manager.folders.scanImmediately()
        tree.update()
        p.expect(lib.tracks.count == 4 && tree.point(ofID: "library-folder-Other") != nil, "folder row or scan: \(lib.tracks.count) tracks")
        // Scanning options edit the store.
        _ = tree.click(id: "library-nav-scanning")
        tree.update()
        p.expect(tree.click(id: "settings-library-detect-moves"), "Follow moved files cannot be clicked")
        p.expect(!manager.folders.options.detectMoves && !lib.detectMoves, "the switch did not reach the scans")
        // Metadata: the album list is built off the main actor; the editor's Save is there.
        _ = tree.click(id: "library-nav-metadata")
        tree.update()
        p.expect(tree.point(ofID: "settings-library-metadata-mode-0") != nil, "metadata modes not drawn")
        // Get Info and the duplicate review open over the main window.
        let info = SettingsSelfTests.tree(mainWindow(fonts) { $0.showInfo($0.library.tracks.first?.id) }, Size(width: 1240, height: 780))
        p.expect(info.point(ofID: "info-title") != nil && info.point(ofID: "info-lyrics") != nil, "Get Info not drawn")
        let dup = SettingsSelfTests.tree(mainWindow(fonts) { $0.detectDuplicatesNow(filesExist: true) }, Size(width: 1240, height: 780))
        p.expect(dup.point(ofID: "duplicates-row") != nil, "duplicate review not drawn")
        LibraryManager.shared = nil
        return p.list
    }
}
