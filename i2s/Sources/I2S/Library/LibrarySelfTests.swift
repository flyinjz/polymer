import Polymer

/// The library UI's self-tests: meimei CoreChecks' "models" and the library part of "rules"
/// (skin and theme rules went with the skins), the sidebar's sections and genres, live smart
/// playlists, navigation, group headings and the playlist sheets. Screens: main-liked,
/// main-album, sheet-new-playlist, sheet-edit-smart-playlist.
enum LibrarySelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("core-models", description: "meimei CoreChecks models: smart rules (folded text, flags, minutes, unknown year), row striping, durations") {
                models()
            },
            AppSelfTest("core-rules", description: "meimei CoreChecks rules: section keys round-trip, column sorts, accent-blind filter, group rows, duplicates, library.json") {
                rules()
            },
            AppSelfTest("library-sidebar", description: "Counts, genres (folded, opened, selected), starter smart playlists counted live, back and forward") {
                sidebar(fonts)
            },
            AppSelfTest("library-sheets", description: "New playlist and smart playlist sheets: create, rules, live count, edit, rename, delete") {
                sheets(fonts)
            },
        ]
    }

    static func track(_ title: String, artist: String = "Artist", album: String = "Record", n: Int = 1, plays: Int = 0,
                      seconds: Double = 200, rate: Int = 44_100, depth: Int = 16, year: Int? = nil, genre: String = "") -> MusicTrack {
        MusicTrack(id: UUID(), path: "/x/\(title).flac", title: title, artist: artist, album: album, albumArtist: "",
                   trackNumber: n, discNumber: nil, year: year, genre: genre, duration: seconds, format: "FLAC", bitDepth: depth,
                   sampleRate: rate, channels: 2, frames: 0, size: 0, modified: 0, added: Date(timeIntervalSinceReferenceDate: 0),
                   plays: plays, lastPlayed: nil, liked: false, coverKey: nil)
    }

    // MARK: Core

    @MainActor static func models() -> [String] {
        var p = MusicSelfTests.Problems()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        let t = track("Song", artist: "Björk", album: "Post", plays: 3, rate: 96_000, depth: 24)
        p.expect(SmartRule(field: .artist, op: .contains, value: "bjo").matches(t, now: now), "contains ignores case and diacritics")
        p.expect(!SmartRule(field: .artist, op: .notContains, value: "BJÖ").matches(t, now: now), "does-not-contain is the exact inverse")
        p.expect(SmartRule(field: .artist, op: .equals, value: "bjork").matches(t, now: now), "text equality ignores case and diacritics")
        p.expect(SmartRule(field: .hiRes, op: .isTrue).matches(t, now: now) && !SmartRule(field: .hiRes, op: .isFalse).matches(t, now: now), "flag rules")
        p.expect(SmartRule(field: .duration, op: .equals, value: "3").matches(t, now: now), "length in whole minutes")
        p.expect(!SmartRule(field: .year, op: .lte, value: "2000").matches(t, now: now), "unknown year never matches")
        p.expect(SmartRule(field: .playCount, op: .gte, value: "3").matches(t, now: now), "numeric at-least")
        let rows = LibraryRow.build(from: [t, t, t], groupBy: .none)
        p.expect(rows.compactMap { if case .track(_, let s) = $0 { s } else { nil } } == [false, true, false], "row striping")
        p.expect(Format.clock(3725) == "1:02:05" && Format.clock(Int(59.9)) == "0:59", "duration formatting")
        return p.list
    }

    @MainActor static func rules() -> [String] {
        var p = MusicSelfTests.Problems()
        let keys: [LibrarySection] = [.all, .albums, .artists, .liked, .recentlyAdded, .recentlyPlayed, .mostPlayed, .profile,
                                      .artist("A: B"), .genre("Jazz"), .playlist(UUID()), .album("a::b")]
        p.expect(keys.allSatisfy { LibrarySection(key: $0.key) == $0 } && LibrarySection(key: "nope") == nil, "library section keys round-trip")
        let tracks = [track("Banana", artist: "Zed", n: 2, plays: 3), track("apple", artist: "Émile", n: 1, plays: 9), track("Cherry", artist: "emile", n: 3)]
        p.expect(MusicSort.title.sorted(tracks).map(\.title) == ["apple", "Banana", "Cherry"]
                 && MusicSort.plays.sorted(tracks, ascending: false).map(\.title) == ["apple", "Banana", "Cherry"], "column sorts")
        p.expect(LibraryRules.filter(tracks, by: "EMILE").count == 2, "filter ignores case and accents")
        p.expect(LibraryRules.filter(tracks, by: "emile cher").map(\.title) == ["Cherry"], "every filter word must match")
        // The byte search finds exactly what `String.contains` finds.
        let texts = ["", "abc", "aab aaab", "a\r\nb", "ночь at sea", "e\u{327}clair;", "夜 night"]
        let finds = ["", "a", "aaab", "abcd", "\n", "\r", "ночь", "sea", "e", "\u{37E}", "夜", "night", "zz"]
        for t in texts {
            for w in finds { p.expect(SearchText(t).contains(w) == t.contains(w), "search \(t.debugDescription) for \(w.debugDescription)") }
        }
        let shelf = ScratchLibrary.musicLibrary([])
        shelf.preview(tracks: tracks)
        let filtering = Browser(library: shelf)
        filtering.filter = "ch"
        p.expect(filtering.rows.map(\.title) == ["Cherry"], "the browser filters")
        var renamed = tracks
        renamed[0].title = "Peach"; renamed[2].title = "Plum"
        shelf.preview(tracks: renamed)
        p.expect(filtering.rows.map(\.title) == ["Peach"], "a renamed track is searched by its new name")
        p.expect(LibraryRules.longDuration(3600 * 22 + 38 * 60) == "22 hr 38 min" && LibraryRules.longDuration(3600) == "1 hr"
                 && LibraryRules.longDuration(59 * 60) == "59 min", "long durations")

        // Group rows: groups by title (years newest first), stripes restart, headings count and time.
        let y = [track("a", year: 1990, genre: "Rock"), track("b", year: 2001, genre: "Jazz"), track("c", year: 1990, genre: "Rock"), track("d")]
        let byYear = LibraryRow.build(from: y, groupBy: .year)
        let headings = byYear.compactMap { if case .header(let t, _) = $0 { t } else { nil } }
        p.expect(headings == ["Unknown Year", "2001", "1990"], "year groups newest first: \(headings)")
        p.expect(byYear.last == .track(y[2], stripe: true) && byYear[byYear.count - 2] == .track(y[0], stripe: false), "stripes restart per group")
        if case .header(_, let detail) = byYear[byYear.count - 3] { p.expect(detail == "2 tracks · 6:40", "group detail \(detail)") }
        p.expect(LibraryRow.build(from: y, groupBy: .genre).compactMap { if case .header(let t, _) = $0 { t } else { nil } } == ["Jazz", "Rock", "Unknown"],
                 "genre groups by name")

        // Duplicates: same song in two files; the same record filed twice.
        var a = track("Hello, World!", artist: "Band", album: "First"), b = track("hello world", artist: "BAND", album: "First ")
        b.duration = 200.4
        a.albumArtist = "Band"; b.albumArtist = "Band."
        let groups = DuplicateFinder.groups(in: [a, b, track("Other")])
        p.expect(DuplicateIdentity.normalize("  Héllo,  World! ") == "hello world", "normalize: \(DuplicateIdentity.normalize("  Héllo,  World! "))")
        p.expect(groups.contains { $0.kind == .songs && $0.tracks.count == 2 }, "a song in two files is one group")
        p.expect(groups.contains { $0.kind == .albums } , "an album filed under two keys is one group: \(groups.map(\.id))")

        // library.json: the starters are added once, and a deleted one stays deleted.
        let fs = InMemoryFileSystem()
        let lib = MusicLibrary(dataFolder: "/d", musicFolder: "/m", files: fs, watcher: HeadlessFileWatcher())
        p.expect(lib.playlists.map(\.name) == ["Hi-Res", "Recently Added", "Unplayed"] && lib.playlists.allSatisfy { $0.isSmart && $0.isBuiltIn },
                 "a new library starts with the starter smart playlists")
        lib.deletePlaylist(lib.playlists[0].id)
        lib.saveNow()
        let again = MusicLibrary(dataFolder: "/d", musicFolder: "/m", files: fs, watcher: HeadlessFileWatcher())
        again.load()
        p.expect(again.playlists.map(\.name) == ["Recently Added", "Unplayed"], "a deleted starter stays deleted: \(again.playlists.map(\.name))")
        let old = #"{"version":1,"tracks":[],"playlists":[{"id":"6C0C1D7E-1B1A-4F58-9C8A-2C3B6B0F1A11","name":"Mine","trackIDs":[]}]}"#
        try? fs.writeAtomically(Array(old.utf8), to: "/d/library.json")
        let older = MusicLibrary(dataFolder: "/d", musicFolder: "/m", files: fs, watcher: HeadlessFileWatcher())
        older.load()
        p.expect(older.playlists.map(\.name) == ["Mine", "Hi-Res", "Recently Added", "Unplayed"], "a file from before the starters gets them once")
        return p.list
    }

    // MARK: Sidebar and navigation

    @MainActor static func sidebar(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let (tree, _, browser, _) = TableSelfTests.window(library, fonts)
        // Tall enough for the whole sidebar.
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1500))
        func listed(_ genre: String) -> Bool { tree.update(); return tree.point(ofID: "genre-" + genre) != nil }
        let genres = library.genres
        p.expect(!genres.isEmpty && genres.reduce(0) { $0 + $1.count } == library.trackCount, "genre counts cover the library")
        p.expect(AppSelfTests.shows(tree, "Genres") && !listed(genres[0].name), "genres start folded")
        p.expect(tree.click(id: "genres-toggle"), "the genres chevron cannot be clicked")
        _ = tree.tick(0.5)   // the rows slide in over 0.2 s
        p.expect(browser.genresExpanded && genres.allSatisfy { listed($0.name) }, "the chevron opens the genres")
        tree.click(id: "genre-" + genres[0].name)
        p.expect(browser.section == .genre(genres[0].name) && browser.rows.count == genres[0].count && AppSelfTests.shows(tree, "Genre"),
                 "a genre row shows its songs under a Genre eyebrow (\(browser.rows.count))")
        tree.click(id: "genres-toggle")
        _ = tree.tick(0.5)   // the folded rows slide out over 0.2 s
        p.expect(listed(genres[0].name) && (genres.count < 2 || !listed(genres[1].name)),
                 "folded, the showing genre stays listed")

        // Smart playlists: counts from the rules, live on a play.
        let unplayed = library.playlists.first { $0.name == "Unplayed" }!
        let zero = library.tracks.filter { $0.plays == 0 }
        p.expect(library.count(ofPlaylist: unplayed.id) == zero.count, "Unplayed counts \(library.count(ofPlaylist: unplayed.id)) of \(zero.count)")
        p.expect(AppSelfTests.shows(tree, "Smart · \(zero.count) songs"), "the rail shows the Unplayed count")
        if let first = zero.first { library.recordPlay(first.id) }
        p.expect(library.count(ofPlaylist: unplayed.id) == zero.count - 1 && AppSelfTests.shows(tree, "Smart · \(zero.count - 1) songs"),
                 "a play updates the Unplayed count at once")
        tree.click(text: "Unplayed")
        p.expect(browser.section == .playlist(unplayed.id) && browser.rows.count == zero.count - 1 && AppSelfTests.shows(tree, "Smart Playlist")
                 && AppSelfTests.shows(tree, "Rules"), "a smart playlist opens with its rules button")

        // Back and forward.
        tree.click(text: "Albums")
        browser.goBack()
        p.expect(browser.section == .playlist(unplayed.id) && browser.canGoForward, "back returns to the playlist")
        browser.goBack()
        p.expect(browser.section == .genre(genres[0].name), "back again to the genre")
        browser.goForward(); browser.goForward()
        p.expect(browser.section == .albums && !browser.canGoForward, "forward to Albums")
        browser.open(.liked)
        p.expect(!browser.canGoForward && browser.canGoBack, "a new visit clears forward")
        let commands = CommandRegistry()
        LibraryCommands.register(in: commands, browser: browser, ui: AppUI())
        commands.command(for: "library.back")?.perform()
        p.expect(browser.section == .albums, "⌘[ goes back")
        p.expect(commands.command(for: "library.forward")?.isEnabled() == true, "⌘] is enabled after going back")
        commands.command(for: "library.newPlaylist")?.perform()
        p.expect(browser.sheet != nil, "⌘N opens the New Playlist sheet")
        browser.sheet = nil

        // Album and artist menus on the Albums page (the latest addition is always in view).
        browser.open(.albums)
        PagesSelfTests.settle(tree)                 // the back / forward slides above end first
        let album = LibraryPagesModel.of(library).sorted(.added)[0].group
        p.expect(tree.rightClick(id: "open-" + album.key) && AppSelfTests.shows(tree, "Open Album") && AppSelfTests.shows(tree, "Like All"),
                 "an album row's menu")
        tree.click(text: "Show Artist")
        p.expect(browser.section == .artist(album.artist) && tree.point(ofID: "artist-page") != nil, "Show Artist opens the artist")

        // Header summary and the empty view.
        browser.open(.all)
        p.expect(AppSelfTests.shows(tree, "\(Format.grouped(library.trackCount)) tracks · \(LibraryRules.longDuration(library.totalDuration))"),
                 "the header says N tracks · H hr M min")
        browser.filter = "zzzz"
        p.expect(AppSelfTests.shows(tree, "No matches") && AppSelfTests.shows(tree, "No results for \u{201C}zzzz\u{201D}"), "no matches")
        browser.filter = ""
        return p.list
    }

    // MARK: Sheets

    @MainActor static func sheets(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let (tree, _, browser, _) = TableSelfTests.window(library, fonts)
        p.expect(tree.click(id: "new-playlist"), "+ cannot be clicked")
        p.expect(AppSelfTests.shows(tree, "New Playlist") && AppSelfTests.shows(tree, "Smart Playlist"), "the New Playlist sheet shows")
        tree.click(text: "Create")
        p.expect(browser.sheet != nil, "Create with no name does nothing")
        tree.click(text: "Smart Playlist")
        p.expect(AppSelfTests.shows(tree, "Edit Smart Playlist") || AppSelfTests.shows(tree, "All rules"),
                 "Smart Playlist shows the rules")
        guard case .playlistEditor(let draft) = browser.sheet else { p.expect(false, "no playlist draft"); return p.list }
        tree.click(id: "playlist-name")
        for k in ["J", "a", "z", "z"] { tree.key(k) }
        draft.rules = [SmartRule(field: .genre, op: .equals, value: "jazz")]
        let jazz = library.tracks.filter { Collation.fold($0.genre) == "jazz" }.count
        p.expect(AppSelfTests.shows(tree, jazz == 1 ? "1 track matches" : "\(jazz) tracks match"), "the sheet counts the matches live (\(jazz))")
        tree.click(text: "Add Rule")
        p.expect(draft.rules.count == 2, "Add Rule adds a rule")
        draft.rules.removeLast()
        tree.click(id: "limit-switch")
        p.expect(draft.limitEnabled && draft.limitValue == 25, "the switch turns the 25-track limit on")
        tree.click(text: "Create")
        let made = library.playlists.last
        p.expect(made?.name == "Jazz" && made?.isSmart == true && made?.smartLimit == 25 && browser.sheet == nil
                 && browser.section == .playlist(made?.id ?? UUID()) && browser.rows.count == min(25, jazz),
                 "Create makes the smart playlist and opens it: \(made?.name ?? "none") \(browser.rows.count)")

        // Edit its rules from the header's Rules button: Save keeps the id.
        tree.click(text: "Rules")
        p.expect(AppSelfTests.shows(tree, "Edit Smart Playlist") && AppSelfTests.shows(tree, "Save"), "Rules opens Edit Smart Playlist")
        if case .playlistEditor(let edit) = browser.sheet { edit.limitEnabled = false; edit.matchAll = false }
        tree.click(text: "Save")
        p.expect(library.playlist(made?.id ?? UUID())?.smartLimit == nil && library.playlist(made?.id ?? UUID())?.matchAll == false
                 && browser.rows.count == jazz, "Save updates the rules in place")

        // A manual playlist: rename, then delete (asks first).
        let id = library.newPlaylist(named: "Mine")
        browser.editPlaylist(id)
        p.expect(AppSelfTests.shows(tree, "Rename Playlist"), "Rename Playlist sheet")
        if case .playlistEditor(let edit) = browser.sheet { edit.name = "Ours" }
        tree.click(text: "Save")
        p.expect(library.playlist(id)?.name == "Ours", "rename saves")
        browser.open(.playlist(id))
        tree.rightClick(id: "playlist-Ours")
        p.expect(AppSelfTests.shows(tree, "Rename…") && AppSelfTests.shows(tree, "Delete Playlist…"), "the playlist menu offers Rename and Delete")
        tree.click(text: "Delete Playlist…")
        p.expect(AppSelfTests.shows(tree, "Only the playlist is deleted. Its tracks stay in your library."), "Delete asks first")
        tree.click(text: "Delete")
        p.expect(library.playlist(id) == nil && browser.section == .all, "Delete removes it and leaves its view")
        return p.list
    }
}

/// Screens of the library UI.
enum LibraryScreens {
    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts, size: Size) {
        func window(_ library: MusicLibrary, _ configure: (Browser) -> Void) -> MainWindow {
            let browser = Browser(library: library)
            configure(browser)
            return MainWindow(player: Player(library: library, outputEnabled: false), browser: browser, fonts: fonts,
                              customize: CustomizeStore(), themes: ThemeManager(theme: AppTheme()))
        }
        screens.register(name: "main-liked", description: "Liked Songs of the 400-song library", defaultSize: size) {
            window(ScratchLibrary.musicLibrary(ScratchLibrary.library())) { $0.open(.liked) }
        }
        screens.register(name: "main-album", description: "The first album of the 400-song library open", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return window(library) { $0.open(.album(library.tracks[0].albumKey)) }
        }
        screens.register(name: "main-grouped", description: "All Music grouped by album, headings in the table", defaultSize: size) {
            window(ScratchLibrary.musicLibrary(ScratchLibrary.library())) { $0.groupBy = .album }
        }
        screens.register(name: "sheet-new-playlist", description: "New Playlist sheet over the main window", defaultSize: size) {
            window(ScratchLibrary.musicLibrary(ScratchLibrary.library())) { $0.newPlaylist() }
        }
        screens.register(name: "sheet-edit-smart-playlist", description: "Edit Smart Playlist sheet (Hi-Res)", defaultSize: size) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return window(library) { b in if let p = library.playlists.first { b.editPlaylist(p.id) } }
        }
    }
}
