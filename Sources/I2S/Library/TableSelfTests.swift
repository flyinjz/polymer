import Polymer

/// The track table in the main window: selection, keys, play, menus, drag to a playlist, column
/// sort / resize / move kept in the Customize layout, and scrolling a big library.
enum TableSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("table", description: "Track table: select, ⇧/⌘ click, keys, Return plays, row menu, like, playlists, drag rows, columns") {
                table(fonts)
            },
            AppSelfTest("table-scroll-20k", description: "Scrolling 20,000 tracks builds only the rows that fit and stays cheap per frame") {
                scroll(fonts)
            },
        ]
    }

    @MainActor static func window(_ library: MusicLibrary, _ fonts: UIFonts) -> (ViewTree, Player, Browser, CustomizeStore) {
        let player = Player(library: library, outputEnabled: false), browser = Browser(library: library), store = CustomizeStore()
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(MainWindow(player: player, browser: browser, fonts: fonts, customize: store), environment: env)
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        _ = tree.render(background: Theme.i2s.colors.background)
        return (tree, player, browser, store)
    }

    @MainActor static func table(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        let (tree, player, browser, store) = window(library, fonts)
        let rows = browser.rows
        func click(_ i: Int, _ m: EventModifiers = [], count: Int = 1) { tree.click(id: "row-\(i)", modifiers: m, count: count); tree.update() }

        // Selection and keys.
        click(2)
        p.expect(browser.selection == [rows[2].id] && player.current == nil, "click selects without playing")
        click(5, .shift)
        p.expect(browser.selection == Set(rows[2...5].map(\.id)), "⇧-click selects the range: \(browser.selection.count)")
        click(3, .command)
        p.expect(browser.selection == Set([2, 4, 5].map { rows[$0].id }), "⌘-click toggles a row")
        click(1)
        tree.key("down"); tree.key("shift+down")
        p.expect(browser.selection == Set([2, 3].map { rows[$0].id }), "down and ⇧-down move and extend: \(browser.selection.count)")
        tree.key("return")
        p.expect(player.current?.id == rows[3].id && player.queue.count == rows.count, "Return plays the cursor row: \(player.current?.title ?? "none")")
        click(7, count: 2)
        p.expect(player.current?.id == rows[7].id, "double-click plays")
        tree.key("end")
        p.expect(browser.selection == [rows[rows.count - 1].id], "End selects the last row")
        tree.key("home")
        p.expect(browser.selection == [rows[0].id], "Home selects the first row")

        // Row menu: like the selection, make a playlist from it, add to it.
        click(0); click(1, .shift)
        p.expect(tree.rightClick(id: "row-1"), "right-click opens the row menu")
        let reveal = Platform.operatingSystem == .macOS ? "Show in Finder" : Platform.operatingSystem == .windows ? "Show in Explorer" : "Show in Folder"
        for entry in ["2 tracks", "Play", "Play Next", "Add to Queue", "Like", "Add to Playlist", reveal, "Remove 2 Tracks from Library…", "Customize Track list…"] {
            p.expect(AppSelfTests.shows(tree, entry), "row menu lacks \(entry)")
        }
        tree.click(text: "Like")
        p.expect(library.track(id: rows[0].id)?.liked == true && library.track(id: rows[1].id)?.liked == true, "Like likes the selection")
        tree.rightClick(id: "row-1")
        if let sub = tree.point(ofText: "Add to Playlist") { tree.pointerMoved(to: sub); tree.update() }
        tree.click(text: "New Playlist from Selection…")
        p.expect(AppSelfTests.shows(tree, "New Playlist from Selection") && AppSelfTests.shows(tree, "Starts with 2 tracks."),
                 "New Playlist from Selection opens the playlist sheet")
        tree.click(id: "playlist-name")
        for k in ["M", "i", "x"] { tree.key(k) }
        tree.click(text: "Create")
        let manual = library.playlists.filter { !$0.isSmart }
        p.expect(manual.map(\.trackIDs) == [[rows[0].id, rows[1].id]] && manual.first?.name == "Mix",
                 "new playlist holds the selection: \(manual.map(\.name)) \(manual.map(\.trackIDs.count))")
        p.expect(browser.section == .playlist(manual.first?.id ?? UUID()), "Create opens the new playlist")
        tree.click(text: "All Music")
        p.expect(AppSelfTests.shows(tree, "Mix"), "the new playlist is in the right column")

        // Drag a row onto the playlist, and the selection onto Liked Songs.
        func drag(_ i: Int, to target: Point?) {
            guard let from = tree.point(ofID: "row-\(i)"), let target else { p.expect(false, "drag ends not found"); return }
            tree.pointerDown(at: from)
            tree.pointerMoved(to: Point(x: from.x + 8, y: from.y + 8))
            tree.pointerMoved(to: target)
            tree.pointerUp(at: target)
            tree.update()
        }
        drag(9, to: tree.point(ofText: "Mix"))
        p.expect(library.playlists.first { !$0.isSmart }?.trackIDs == [rows[0].id, rows[1].id, rows[9].id], "dropping a row adds it to the playlist")
        click(10); click(11, .shift)
        drag(11, to: tree.point(ofText: "Liked Songs"))
        p.expect(library.track(id: rows[10].id)?.liked == true && library.track(id: rows[11].id)?.liked == true, "dropping the selection on Liked Songs likes it")
        tree.click(text: "Mix")
        p.expect(browser.rows.map(\.id) == [rows[0].id, rows[1].id, rows[9].id], "the playlist opens in the table")
        // In a manual playlist: drag a row onto another to move it there, Delete removes from the playlist.
        drag(2, to: tree.point(ofID: "row-0"))
        p.expect(browser.rows.map(\.id) == [rows[9].id, rows[0].id, rows[1].id], "dragging a row onto the first moves it to the top")
        click(0)
        tree.key("delete")
        p.expect(browser.rows.map(\.id) == [rows[0].id, rows[1].id] && library.trackCount == 72, "Delete takes the track out of the playlist only")
        tree.click(text: "All Music")

        // Columns: sort, resize and move are kept in the Customize layout.
        tree.click(id: "column-artist")
        p.expect(browser.sort == .artist && browser.ascending, "header click sorts by artist")
        tree.click(id: "column-artist")
        p.expect(browser.sort == .artist && !browser.ascending, "second click reverses")
        tree.click(id: "column-artist")
        p.expect(browser.sort == .artist && browser.ascending, "a third click sorts ascending again (meimei)")
        tree.click(text: "Liked Songs"); tree.click(text: "All Music")
        p.expect(browser.sort == nil, "a new section opens in its own order")
        if let title = tree.point(ofID: "column-title") {
            tree.pointerDown(at: title)
            tree.pointerMoved(to: Point(x: title.x + 60, y: title.y))
            tree.pointerMoved(to: Point(x: title.x + 400, y: title.y))
            tree.pointerUp(at: Point(x: title.x + 400, y: title.y))
            tree.update()
        }
        p.expect(TrackTable.order(store.tableColumns).firstIndex(of: "title") ?? 0 > 1, "dragging Title moves it: \(store.tableColumns.order)")
        store.engine.undo()
        p.expect(store.tableColumns == TableColumns(), "the move is one undo step")

        // Remove from library leaves the table and the next scan.
        let count = library.trackCount
        click(4)
        tree.rightClick(id: "row-4")
        tree.click(text: "Remove from Library…")
        p.expect(AppSelfTests.shows(tree, "Remove this track from the library?"), "Remove from Library asks first")
        tree.click(text: "Remove")
        p.expect(library.trackCount == count - 1 && browser.selection.isEmpty && !AppSelfTests.shows(tree, rows[4].title),
                 "Remove from Library: \(library.trackCount) tracks")
        return p.list
    }

    /// 20,000 generated tracks: rows built stay those that fit; a scrolled frame runs a bounded
    /// number of bodies; prints the time per frame.
    @MainActor static func scroll(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 50, albumsPerArtist: 40, tracksPerAlbum: 10))
        p.expect(library.trackCount == 20_000, "generated \(library.trackCount) tracks")
        let (tree, _, browser, _) = window(library, fonts)
        let mid = Point(x: 700, y: 500)
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        var worst = 0, total = Duration.zero
        let frames = 200
        for _ in 0..<frames {
            let b = tree.bodyEvaluations
            let t0 = Platform.clock.uptime
            _ = tree.scroll(at: mid, dy: 7)
            tree.update()
            _ = tree.render(background: Theme.i2s.colors.background)
            total += Platform.clock.uptime - t0
            worst = max(worst, tree.bodyEvaluations - b)
        }
        let built = tree.elementTree.split(separator: "\n").filter { $0.contains("TableRowView") }.count
        Platform.process.writeStandardError("table 20k: \(Format.decimal(ms(total) / Double(frames), places: 2)) ms per 7pt scroll frame, worst \(worst) bodies, \(built) rows built\n")
        // 1240x780: the table body is about 520pt, 25 rows of 21pt plus one partly shown.
        p.expect(built > 0 && built <= 30, "rows built: \(built)")
        p.expect(worst <= 30 * 2 + 4, "a scrolled frame re-evaluated \(worst) bodies; at most the rows that changed slot")
        p.expect(tree.point(ofText: browser.rows[1400 / 21].title) != nil || tree.point(ofText: browser.rows[1400 / 21 + 1].title) != nil,
                 "the rows at 1,400pt are shown after scrolling")
        tree.click(id: "row-\(1400 / 21 + 2)")
        tree.key("end")
        p.expect(tree.point(ofText: browser.rows[19_999].title) != nil, "End shows the last of 20,000 rows")
        return p.list
    }
}
