import Polymer

/// The Albums, Artists, album and profile pages: navigation with its slide, sections in the
/// Customize order, menus, and that big libraries build only what is in view.
enum PagesSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("pages", description: "Albums / Artists / album / profile pages: open, back, forward slide; sections follow Customize; menus") { pages(fonts) },
            AppSelfTest("pages-5k", description: "5,000 albums and 500 artists: the pages build only the rows and cards in view, also after scrolling") { big(fonts) },
        ]
    }

    @MainActor static func window(_ library: MusicLibrary, _ fonts: UIFonts, history: ListenHistory? = nil,
                                  customize: CustomizeStore = CustomizeStore()) -> (ViewTree, Browser, Player) {
        let player = Player(library: library, outputEnabled: false), browser = Browser(library: library)
        browser.history = history
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(MainWindow(player: player, browser: browser, fonts: fonts, customize: customize), environment: env)
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        _ = tree.render(background: Theme.i2s.colors.background)
        return (tree, browser, player)
    }

    @MainActor static func settle(_ tree: ViewTree) {
        var n = 0
        tree.update()
        while tree.hasActiveAnimations, n < 120 { _ = tree.tick(1.0 / 60); n += 1 }
        tree.update()
        _ = tree.render(background: Theme.i2s.colors.background)
    }

    @MainActor static func pages(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let store = CustomizeStore()
        let (tree, browser, player) = window(library, fonts, customize: store)

        browser.open(.albums)
        tree.update()
        p.expect(!tree.hasActiveAnimations, "opening a page shows it at once")
        settle(tree)
        p.expect(tree.point(ofText: "Recently added") != nil && tree.point(ofText: "Albums") != nil, "the Albums page shows its sections")
        let first = LibraryPagesModel.of(library).sorted(.added)[0]
        p.expect(tree.point(ofText: "All \(first.tracks.count) tracks") != nil || first.tracks.count <= 8, "the latest addition links to its whole tracklist")

        // Sections follow the Customize order and hide.
        func y(_ e: CustomElement) -> Double? { tree.point(ofID: "section-" + e.rawValue)?.y }
        let before = (y(.albumsRecent) ?? 0, y(.albumsList) ?? 0)
        store.engine.moveSection(CustomElement.albumsList.rawValue, in: PageID.albums.rawValue, defaults: PageID.albums.sections.map(\.rawValue), to: 0)
        tree.update(); _ = tree.render(background: Theme.i2s.colors.background)
        let after = (y(.albumsRecent) ?? 0, y(.albumsList) ?? 0)
        p.expect(before.1 > before.0 && after.1 < after.0, "moving the album list first puts it above the shelf (\(before) → \(after))")
        store.hide(.albumsRecent)
        tree.update(); _ = tree.render(background: Theme.i2s.colors.background)
        p.expect(y(.albumsRecent) == nil && y(.albumsLatest) != nil, "a hidden section is left out")

        // An album row folds its tracklist; its menu opens the album (the list alone now: the latest
        // addition shows the same tracks).
        store.hide(.albumsLatest)
        tree.update(); _ = tree.render(background: Theme.i2s.colors.background)
        let row = "album-row-" + first.group.key
        let lineTrack = first.tracks[min(1, first.tracks.count - 1)]
        p.expect(tree.click(id: row), "an album row can be clicked")
        tree.update(); _ = tree.render(background: Theme.i2s.colors.background)
        p.expect(browser.section == .albums && tree.point(ofID: "line-" + lineTrack.id.uuidString) == nil,
                 "clicking a row folds its tracklist, it does not navigate (\(browser.section.key), line at \(String(describing: tree.point(ofID: "line-" + lineTrack.id.uuidString))), row at \(String(describing: tree.point(ofID: row))))")
        p.expect(tree.rightClick(id: row) && tree.point(ofText: "Open Album") != nil, "an album row has the album menu")
        tree.dismissContextMenu()
        tree.update()
        _ = tree.click(id: row)                                    // open it again
        tree.update(); _ = tree.render(background: Theme.i2s.colors.background)
        p.expect(tree.click(id: "line-" + lineTrack.id.uuidString, count: 2) && player.current?.id == lineTrack.id, "double-clicking a tracklist line plays it")
        store.resetAll()
        tree.update(); _ = tree.render(background: Theme.i2s.colors.background)

        browser.open(.album(first.group.key))
        tree.update()
        p.expect(browser.navigationMove == 0, "opening an album is a new visit")
        settle(tree)
        p.expect(tree.point(ofID: "album-header") != nil, "an open album shows its header over the tracks")
        p.expect(tree.click(id: "album-back"), "the album header's Back button")
        tree.update()
        p.expect(browser.section == .albums && browser.navigationMove == -1 && browser.canGoForward && tree.hasActiveAnimations,
                 "Back returns to the Albums page, sliding back")
        settle(tree)
        browser.goForward()
        tree.update()
        p.expect(browser.section == .album(first.group.key) && browser.navigationMove == 1 && tree.hasActiveAnimations, "Forward goes to the album again, sliding forward")
        settle(tree)

        // Artists: covers, then the artist's page and the table of their songs.
        browser.open(.artists)
        settle(tree)
        let artist = library.artists[0].name
        p.expect(tree.point(ofID: "artists-top") != nil, "the most played artist does not lead the page")
        store.hide(.artistsTop)
        settle(tree)
        p.expect(tree.point(ofID: "artist-card-" + artist) != nil, "the Artists page shows its artists")
        p.expect(tree.rightClick(id: "artist-card-" + artist) && tree.point(ofText: "Show Artist") != nil, "an artist card has the artist menu")
        tree.dismissContextMenu()
        tree.update()
        _ = tree.click(text: artist)
        settle(tree)
        p.expect(browser.section == .artist(artist) && tree.point(ofID: "artist-albums") != nil, "a cover opens the artist with their albums")
        p.expect(tree.point(ofID: "artist-stats") != nil && tree.point(ofText: "Your ranking") != nil, "the profile has no figures")
        p.expect(tree.point(ofID: "artist-listening") == nil, "a chart without listens")
        // A picture of their own, from a file; not an image: nothing changes; removed: the covers again.
        let picture = PNG.encode(Bitmap(width: 6, height: 4, fill: (255, 0, 0, 255)))
        p.expect(!library.setArtistPicture(artist, [1, 2, 3]) && library.artistPicture(artist) == nil, "bytes that are no image became a picture")
        p.expect(library.setArtistPicture(artist, picture) && library.artistPicture(artist.uppercased()) != nil, "the picture is not kept")
        library.saveNow()
        let again = MusicLibrary(dataFolder: library.dataFolder, musicFolder: library.musicFolder, files: library.files, watcher: HeadlessFileWatcher())
        again.load()
        p.expect(again.artistPicture(artist) == library.artistPicture(artist), "the picture is not saved")
        library.setArtistPicture(artist, nil)
        p.expect(library.artistPicture(artist) == nil, "the picture stays")
        p.expect(tree.point(ofID: "artist-song-1") != nil && tree.click(id: "artist-all-songs"), "the artist's page has no songs")
        settle(tree)
        p.expect(tree.point(ofID: "column-title") != nil && browser.rows.allSatisfy { $0.displayArtist == artist }, "All songs is not the table of their songs")
        p.expect(tree.click(id: "artist-overview"), "no way back to the artist's page")
        settle(tree)
        p.expect(tree.point(ofID: "artist-albums") != nil, "Overview does not go back to the artist's page")
        p.expect(LibraryPagesModel.credits("A feat. The B, C & D (with E)") == ["a", "the b", "c", "d", "e"].map(Collation.fold), "credits: \(LibraryPagesModel.credits("A feat. The B, C & D (with E)"))")

        // The now playing pane's artist leads to the profile.
        browser.open(.all)
        settle(tree)
        let playing = player.current?.displayArtist ?? ""
        p.expect(tree.click(id: "now-playing-artist") && browser.section == .artist(playing), "the playing artist's name does not open their profile")

        // Profile: empty, then with a history.
        browser.open(.profile)
        settle(tree)
        p.expect(tree.point(ofID: "profile-empty") != nil, "the profile without listens says how stats start")
        let history = ListenHistory(preview: ListenSeeder.listens(tracks: library.tracks, count: 600, now: MusicLibrary.now(), calendar: .local,
                                                                     device: UUID()), device: UUID())
        let (t2, b2, _) = window(library, fonts, history: history)
        b2.open(.profile)
        settle(t2)
        p.expect(t2.point(ofText: "Listening over time") != nil && t2.point(ofText: "Top artists") != nil, "the profile shows its sections")
        _ = t2.click(id: "range-4")
        t2.update(); _ = t2.render(background: Theme.i2s.colors.background)
        p.expect(t2.point(ofText: "Every artist you've heard is new to all time. Pick a period to see who you found in it.") != nil
                 || t2.point(ofText: "New artists") != nil, "All time changes the period")
        return p.list
    }

    @MainActor static func big(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 500, albumsPerArtist: 10, tracksPerAlbum: 2))
        p.expect(library.albums.count == 5_000, "5,000 albums (\(library.albums.count))")
        func built(_ name: String, _ step: () -> Void) -> Int {
            tree.bodyLog = []
            step()
            tree.update()
            _ = tree.render(background: Theme.i2s.colors.background)
            let n = (tree.bodyLog ?? []).filter { $0.contains(name) }.count
            tree.bodyLog = nil
            return n
        }
        let t0 = Platform.clock.uptime
        // The list first, so a screenful of rows is in view.
        let store = CustomizeStore()
        store.engine.moveSection(CustomElement.albumsList.rawValue, in: PageID.albums.rawValue, defaults: PageID.albums.sections.map(\.rawValue), to: 0)
        let (tree, browser, _) = window(library, fonts, customize: store)
        let open = built("AlbumRow") { browser.open(.albums); settle(tree) }
        let ms = (Platform.clock.uptime - t0).components
        Platform.process.writeStandardError("pages-5k: Albums page opened in \(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000) ms, \(open) rows built\n")
        p.expect(open >= 5 && open <= 40, "opening the Albums page builds only the rows in view (\(open))")
        // In the pane (the tree's points are pixels at scale 2).
        let firstRow = "album-row-" + LibraryPagesModel.of(library).sorted(.added)[0].group.key
        let mid = tree.point(ofID: firstRow) ?? Point(x: 500, y: 500)
        var scrolled = 0
        for _ in 0..<10 { scrolled = max(scrolled, built("AlbumRow") { _ = tree.scroll(at: mid, dy: 600) }) }
        p.expect(scrolled > 0 && scrolled <= 40, "scrolling the album list builds only the rows coming into view (\(scrolled) per step)")
        let cards = built("ArtistRow") { browser.open(.artists); settle(tree) }
        p.expect(cards > 0 && cards <= 40, "the Artists page builds only the rows in view (\(cards))")
        var cardScroll = 0
        let cardsAt = tree.point(ofID: "artists-page") ?? mid
        for _ in 0..<10 { cardScroll = max(cardScroll, built("ArtistRow") { _ = tree.scroll(at: cardsAt, dy: 600) }) }
        p.expect(cardScroll > 0 && cardScroll <= 40, "scrolling the artist grid builds only the cards coming into view (\(cardScroll) per step)")
        return p.list
    }
}

/// Screens of the pages (references main-albums, main-artists, main-artist, main-profile and
/// their wide page-only variants).
enum PageScreens {
    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts, size: Size) {
        func window(_ configure: (Browser, MusicLibrary) -> Void) -> MainWindow {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            let browser = Browser(library: library)
            browser.history = seeded(library)
            configure(browser, library)
            return MainWindow(player: Player(library: library, outputEnabled: false), browser: browser, fonts: fonts,
                              customize: CustomizeStore(), themes: ThemeManager(theme: AppTheme()))
        }
        screens.register(name: "main-albums", description: "The Albums page of the 400-song library", defaultSize: size) {
            window { b, _ in b.open(.albums) }
        }
        screens.register(name: "main-artists", description: "The Artists page of the 400-song library", defaultSize: size) {
            window { b, _ in b.open(.artists) }
        }
        screens.register(name: "main-artist", description: "Artist 0's page: songs played most, albums, appearances", defaultSize: size) {
            window { b, _ in b.open(.artist("Artist 0")) }
        }
        screens.register(name: "main-artist-wide", description: "Artist 0's profile alone, 1000 pt wide", defaultSize: Size(width: 1000, height: 1500)) {
            wide(.artist("Artist 0"), fonts)
        }
        screens.register(name: "main-artists-few", description: "The Artists page of a small library, nothing played", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 1, tracksPerAlbum: 8)), browser = Browser(library: library)
            browser.open(.artists)
            return MainWindow(player: Player(library: library, outputEnabled: false), browser: browser, fonts: fonts)
        }
        for (name, theme) in [("main-panes", 0), ("main-panes-ledger", 8)] {
            screens.register(name: name, description: "Up next, Song details and Recently played shown", defaultSize: Size(width: size.width, height: 1000)) {
                let library = ScratchLibrary.musicLibrary(ScratchLibrary.library()), browser = Browser(library: library), store = CustomizeStore()
                browser.history = seeded(library)
                let themes = ThemeManager(theme: AppTheme()), settings = AppSettings()
                store.link(themes: themes, settings: settings)
                themes.apply(AppTheme.presets[theme])
                for pane in PaneID.extras { store.togglePane(pane) }
                return MainWindow(player: .preview(library: library, current: 0, position: 2, playing: true), browser: browser, fonts: fonts,
                                  customize: store, themes: themes, settings: settings)
            }
        }
        screens.register(name: "main-profile", description: "The profile with a seeded listening history (30 days)", defaultSize: size) {
            window { b, _ in b.open(.profile) }
        }
        for (name, height, section) in [("main-albums-wide", 1500.0, LibrarySection.albums), ("main-artists-wide", 1500, .artists),
                                        ("main-profile-wide", 2700, .profile)] {
            screens.register(name: name, description: "The \(section.title) page alone, 1000 pt wide", defaultSize: Size(width: 1000, height: height)) {
                wide(section, fonts)
            }
        }
    }

    /// One page alone (no window around it), as meimei's page snapshots.
    @MainActor static func wide(_ section: LibrarySection, _ fonts: UIFonts) -> some View {
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let browser = Browser(library: library)
        let history = seeded(library)
        browser.history = history
        let player = Player(library: library, outputEnabled: false)
        let type = PanelType(fonts: fonts)
        return WindowRoot(customize: CustomizeStore(), fonts: fonts, themes: ThemeManager(theme: AppTheme())) {
            if section == .albums {
                AlbumsPage(player: player, browser: browser, type: type)
            } else if section == .artists {
                ArtistsPage(player: player, browser: browser, type: type)
            } else if case .artist(let name) = section {
                ArtistPage(name: name, player: player, browser: browser, type: type, data: AppSettingsData())
            } else {
                ProfilePage(browser: browser, history: history, player: player, settings: nil, type: type)
            }
        }
    }

    /// About 1,500 listens over the last 400 days of the scratch library (same every run for a day).
    @MainActor static func seeded(_ library: MusicLibrary) -> ListenHistory {
        ListenHistory(preview: ListenSeeder.listens(tracks: library.tracks, count: 1_500, now: MusicLibrary.now(), calendar: .local,
                                                    device: UUID(bytes: [UInt8](repeating: 1, count: 16))),
                      device: UUID(bytes: [UInt8](repeating: 1, count: 16)))
    }
}
