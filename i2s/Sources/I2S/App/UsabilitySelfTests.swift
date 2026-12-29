// Self-tests of everyday use (`I2S --self-test use-*`): what happens when a listener drops music on
// the window, looks for a song with the keyboard, or plays a file that has gone. In memory only.
import Polymer

enum UsabilitySelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("use-missing", description: "A song whose file has gone is passed over, not played as silence") { missing() },
            AppSelfTest("use-drop", description: "Folders and songs dropped on the window join the library; dropped songs play in order") { drop(fonts) },
            AppSelfTest("use-like", description: "⌥⌘L and the search like and unlike the playing song") { like() },
            AppSelfTest("use-playlist-files", description: "M3U and M3U8 playlists read (relative, Windows, file:// paths) and written; a dropped one becomes a playlist") { playlistFiles() },
            AppSelfTest("use-space", description: "Space plays and pauses after a click on a song in the table") { space(fonts) },
            AppSelfTest("use-volume-wheel", description: "The wheel over the volume control turns it up and down, 5 % a notch") { volumeWheel(fonts) },
            AppSelfTest("use-refresh", description: "A song's menu reads its file again (Refresh from File)") { refresh() },
            AppSelfTest("use-find", description: "⌘F puts the keyboard in the filter, where Return plays the first song; on the grids it opens the search") { find(fonts) },
        ]
    }

    @MainActor static func drop(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let root = MusicSelfTests.root
        let (lib, fs) = AppSelfTests.generated(seconds: 1)
        AppSelfTests.put(fs, folder: "/scratch/Elsewhere", seconds: 1)
        try? fs.write(Array("notes".utf8), to: "/scratch/Elsewhere/readme.txt")
        let manager = LibraryManager(library: lib, dataFolder: nil), folders = manager.folders
        folders.addFolders([root])
        folders.scanImmediately()
        let known = Set(lib.tracks.map(\.path))
        func covered(_ path: String) -> Bool { folders.folders.contains { $0.path == path || $0.contains(path) } }
        func plan(_ paths: [String]) -> MusicDrop.Plan { MusicDrop.plan(paths, files: fs, known: known, covered: covered) }

        let inside = lib.tracks.map(\.path)
        p.expect(plan([inside[2], inside[0]]) == MusicDrop.Plan(songs: [inside[2], inside[0]]), "songs in the library: \(plan([inside[2], inside[0]]))")
        let outside = "/scratch/Elsewhere/Band/Second/3.wav"
        p.expect(plan([outside]) == MusicDrop.Plan(folders: ["/scratch/Elsewhere/Band/Second"], songs: [outside]),
                 "a song from outside brings its folder: \(plan([outside]))")
        p.expect(plan(["/scratch/Elsewhere/", outside]) == MusicDrop.Plan(folders: ["/scratch/Elsewhere", "/scratch/Elsewhere/Band/Second"], songs: [outside]),
                 "a folder and a song in it: \(plan(["/scratch/Elsewhere/", outside]))")
        p.expect(plan(["/scratch/Elsewhere/readme.txt", "/scratch/nowhere.flac"]).isEmpty, "a text file or a path that is not there is music")
        let unseen = root + "/Band/Third/5.wav"
        try? fs.createDirectory(Path.parent(unseen))
        try? fs.write(MusicSelfTests.wav(1, info: [("INAM", "Echo")]), to: unseen)
        p.expect(plan([unseen]) == MusicDrop.Plan(rescan: [Path.parent(unseen)], songs: [unseen]), "a new song inside a library folder is scanned: \(plan([unseen]))")
        p.expect(MusicDrop.isSong("/a/B.FLAC") && MusicDrop.isSong("/a/b.wave") && !MusicDrop.isSong("/a/.flac") && !MusicDrop.isSong("/a/flac"), "song names")

        // Through the window: songs the library has play at once, in the order dropped.
        let (tree, player, _) = AppSelfTests.window(lib, fonts)
        let saved = LibraryManager.shared
        LibraryManager.shared = manager
        defer { LibraryManager.shared = saved }
        p.expect(tree.dropFiles([inside[3], inside[1]], at: Point(x: 600, y: 400)), "the window refused songs")
        p.expect(player.current?.path == inside[3] && player.queue.map(\.path) == [inside[3], inside[1]], "dropped songs play: \(player.queue.map(\.title))")
        p.expect(!tree.dropFiles(["/scratch/Elsewhere/readme.txt"], at: Point(x: 600, y: 400)), "the window took a text file")
        // A folder from outside is added at once and scanned; its songs then play.
        p.expect(tree.dropFiles(["/scratch/Elsewhere"], at: Point(x: 40, y: 600)), "the window refused a folder")
        p.expect(folders.folders.map(\.path) == ["/scratch/Elsewhere", root], "the dropped folder was not added: \(folders.folders.map(\.path))")
        folders.scanImmediately()
        MusicDrop.finish(MusicDrop.Plan(songs: [outside]), player: player, browser: nil)
        p.expect(lib.tracks.count == 9 && player.current?.path == outside, "after the scan: \(lib.tracks.count) tracks, playing \(player.current?.path ?? "nothing")")
        return p.list
    }

    @MainActor static func like() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 1)
        let player = Player(library: lib, outputEnabled: false), commands = CommandRegistry()
        PlayerCommands.register(in: commands, player: player)
        let like = commands.command(for: "playback.like")
        p.expect(like?.shortcut == KeyShortcut("l", modifiers: [.command, .option]) && like?.isEnabled() == false, "⌥⌘L is not Like, or works with nothing playing")
        p.expect(!CommandPaletteView.commands(player: player, onCommand: { _ in }).contains { $0.id == "cmd:like" }, "the search offers Like with nothing playing")
        player.play(lib.tracks[1], in: lib.tracks)
        like?.perform()
        p.expect(lib.tracks[1].liked && like?.isChecked?() == true, "⌥⌘L did not like the playing song")
        let item = CommandPaletteView.commands(player: player, onCommand: { _ in }).first { $0.id == "cmd:like" }
        p.expect(item?.title == "Unlike Playing Song", "the search shows \(item?.title ?? "no Like")")
        item?.run()
        p.expect(!lib.tracks[1].liked && lib.tracks.allSatisfy { !$0.liked }, "Unlike from the search left \(lib.tracks.filter(\.liked).map(\.title)) liked")
        return p.list
    }

    @MainActor static func playlistFiles() -> [String] {
        var p = MusicSelfTests.Problems()
        let text = "\u{FEFF}#EXTM3U\r\n#EXTINF:180,Band - Delta\r\nBand/First/1.wav\r\n\r\n../Other/x%20y.flac\n"
            + "file:///C:/Music/A%20B/%C3%A9t%C3%A9.flac\nC:\\Music\\Old\\1.mp3\nhttp://radio.example/stream\n  /abs/./b/../c.wav  \n"
        let got = PlaylistFile.paths(in: text, folder: "/m/Lists")
        p.expect(got == ["/m/Lists/Band/First/1.wav", "/m/Other/x%20y.flac", "C:/Music/A B/été.flac", "C:/Music/Old/1.mp3", "/abs/c.wav"], "read \(got)")
        p.expect(PlaylistFile.isPlaylist("/a/Mix.M3U8") && PlaylistFile.isPlaylist("/a/b.m3u") && !PlaylistFile.isPlaylist("/a/b.m3u.txt"), "playlist names")

        let (lib, fs) = AppSelfTests.generated(seconds: 1)
        let picked = [lib.tracks[3], lib.tracks[0]]
        let written = PlaylistFile.text(picked)
        p.expect(written.hasPrefix("#EXTM3U\n#EXTINF:1,Band - Bravo\n" + picked[0].path + "\n"), "written \(written)")
        let back = PlaylistFile.match(PlaylistFile.paths(in: written, folder: "/"), in: lib.tracks)
        p.expect(back.found.map(\.id) == picked.map(\.id) && back.missing.isEmpty, "a written playlist reads back to other tracks: \(back.found.map(\.title))")
        let cased = PlaylistFile.match([picked[0].path.uppercased(), "/no/such.flac"], in: lib.tracks)
        p.expect(cased.found.map(\.id) == [picked[0].id] && cased.missing == ["/no/such.flac"], "case-folded match: \(cased)")

        // A dropped playlist: entries the library has, and one in a folder it does not have yet.
        let manager = LibraryManager(library: lib, dataFolder: nil), folders = manager.folders
        folders.addFolders([MusicSelfTests.root]); folders.scanImmediately()
        AppSelfTests.put(fs, folder: "/scratch/Away", seconds: 1)
        let list = "/scratch/Lists/Evening.m3u8"
        try? fs.createDirectory("/scratch/Lists")
        try? fs.write(Array("\(lib.tracks[2].path)\n../Away/Band/First/2.wav\n/scratch/gone.flac\n".utf8), to: list)
        let player = Player(library: lib, outputEnabled: false), browser = Browser(library: lib)
        let known = Set(lib.tracks.map(\.path))
        let plan = MusicDrop.plan([list], files: fs, known: known, covered: { path in folders.folders.contains { $0.path == path || $0.contains(path) } })
        p.expect(plan.folders == ["/scratch/Away/Band/First"] && plan.playlists.first?.name == "Evening" && plan.songs.isEmpty,
                 "the playlist's plan: \(plan)")
        let result = MusicDrop.perform([list], player: player, browser: browser, folders: folders)
        p.expect(result.accepted && folders.folders.contains { $0.path == "/scratch/Away/Band/First" }, "the drop did not add the folder")
        folders.scanImmediately()
        MusicDrop.finish(plan, player: player, browser: browser)
        let made = lib.playlists.first { $0.name == "Evening" }
        p.expect(made.map { lib.tracks(inPlaylist: $0.id).map(\.title) } == ["Charlie", "alpha"], "made \(made.map { lib.tracks(inPlaylist: $0.id).map(\.title) } ?? [])")
        p.expect(made.map { browser.section == .playlist($0.id) } == true && player.current == nil, "the playlist did not open, or something played")
        return p.list
    }

    @MainActor static func space(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 1)
        let (tree, player, _) = AppSelfTests.window(lib, fonts)
        tree.click(text: "Charlie", count: 2)
        p.expect(player.isPlaying && tree.focusedElement != nil, "a double click did not play, or left nothing focused")
        // The window offers a key to the views first and to the commands when no view takes it.
        p.expect(!tree.key("space"), "the table kept Space, so it never reaches Play / Pause")
        p.expect(tree.key("b") && tree.key("space") == true, "a space typed after a letter is part of the table's type-select")
        return p.list
    }

    @MainActor static func volumeWheel(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 1)
        let (tree, player, _) = AppSelfTests.window(lib, fonts)
        player.setVolume(0.5)
        guard let at = tree.point(ofID: "volume") else { return ["no volume control"] }
        p.expect(tree.scroll(at: at, dy: -40) && abs(player.volume - 0.55) < 1e-9, "a notch up gives \(player.volume)")
        tree.scroll(at: at, dy: 80)
        p.expect(abs(player.volume - 0.45) < 1e-9, "two notches down give \(player.volume)")
        for _ in 0..<30 { tree.scroll(at: at, dy: 40) }
        p.expect(player.volume == 0, "the volume went below silence: \(player.volume)")
        return p.list
    }

    @MainActor static func refresh() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 1)
        let player = Player(library: lib, outputEnabled: false), browser = Browser(library: lib)
        let actions = AppActions(player: player, browser: browser)
        let saved = LibraryManager.shared
        defer { LibraryManager.shared = saved }
        LibraryManager.shared = nil
        func entry(_ ids: Set<UUID>) -> MenuItem? {
            for e in actions.trackMenu(ids) { if case .item(let i) = e, i.title.hasPrefix("Refresh") { return i } }
            return nil
        }
        p.expect(entry([lib.tracks[0].id])?.isEnabled == false, "Refresh from File is offered with no library manager")
        LibraryManager.shared = LibraryManager(library: lib, dataFolder: nil)
        let one = entry([lib.tracks[0].id])
        p.expect(one?.title == "Refresh from File" && one?.isEnabled == true, "a song's menu has no Refresh from File")
        p.expect(entry(Set(lib.tracks.prefix(2).map(\.id)))?.title == "Refresh 2 Tracks from Files", "two songs' menu does not say Refresh 2")
        return p.list
    }

    @MainActor static func find(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 1)
        let (tree, player, browser) = AppSelfTests.window(lib, fonts)
        let ui = AppUI(), commands = CommandRegistry()
        LibraryCommands.register(in: commands, browser: browser, ui: ui)
        p.expect(commands.command(for: "library.find")?.shortcut == KeyShortcut("f", modifiers: .command), "⌘F is not Find")
        tree.click(text: "Delta")
        commands.command(for: "library.find")?.perform()
        p.expect(tree.focusedElement?.hasPrefix("TextField") == true, "⌘F left focus on \(tree.focusedElement ?? "nothing")")
        for k in ["b", "r"] { tree.key(k) }
        p.expect(browser.filter == "br" && browser.rows.map(\.title) == ["Bravo"], "typing after ⌘F: \"\(browser.filter)\", \(browser.rows.map(\.title))")
        tree.key("return")
        p.expect(player.current?.title == "Bravo" && browser.selection == [lib.tracks[3].id], "Return in the filter played \(player.current?.title ?? "nothing")")
        tree.key("escape")
        p.expect(browser.filter.isEmpty, "Escape kept the filter \(browser.filter)")
        browser.open(.albums)
        commands.command(for: "library.find")?.perform()
        p.expect(ui.paletteOpen, "⌘F on the Albums page did not open the search")
        return p.list
    }

    @MainActor static func missing() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, fs) = AppSelfTests.generated(seconds: 2)
        let player = Player(library: lib, outputEnabled: false)
        try? fs.remove(lib.tracks[0].path)
        player.play(lib.tracks[0], in: lib.tracks)
        _ = AppSelfTests.run(player, 0.5)
        p.expect(player.current?.title == AppSelfTests.titles[1], "a missing file played: \(player.current?.title ?? "nothing") at \(player.position) s")
        return p.list
    }
}
