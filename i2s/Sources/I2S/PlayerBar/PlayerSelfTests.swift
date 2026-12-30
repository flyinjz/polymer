// Self-tests of the player package (`I2S --self-test lyrics-*`, `queue`, `transport`, `up-next`,
// `player-bar`): LRC parsing and the line sung at fixed times, lyrics found beside the file and
// followed through seeks, Up Next editing and its play order, previous / next as meimei has
// them, the Up Next sheet's rows and drag reorder, and the bar's parts. In memory, headless.
import Polymer

enum PlayerSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("lyrics-parse", description: "LRC stamps (several per line, [mm:ss:xx], word stamps), plain text, encodings, the line at fixed times") { parse() },
            AppSelfTest("lyrics-sync", description: "A .lrc beside the file loads with the track, follows seeks and the offset; clicking a line seeks, and the lines around it fade") { sync(fonts) },
            AppSelfTest("queue", description: "Play Next, Add to Queue, remove, reorder and clear set what plays next, through gapless advance") { queue() },
            AppSelfTest("transport", description: "Previous restarts after 3 s or on the first track, else goes back (wrapping); next stops at the end unless repeating") { transport() },
            AppSelfTest("up-next", description: "The Up Next sheet lists what plays next; click jumps, drag reorders, Clear empties") { upNext(fonts) },
        ]
    }

    // MARK: Lyrics

    @MainActor static func parse() -> [String] {
        var p = MusicSelfTests.Problems()
        let raw = "[ar:Someone]\n[00:12.00]Line one\r\n[00:17.20][01:02.5]Repeat <00:17.50>word\n[00:20:30]Colon fraction\nno stamp\n[00:05]Early\n"
        let (lines, synced) = Lyrics.read(raw)
        p.expect(synced, "stamped text read as plain")
        p.expect(lines.map(\.text) == ["Early", "Line one", "Repeat word", "Colon fraction", "Repeat word"], "lines \(lines.map(\.text))")
        p.expect(lines.map(\.time) == [5, 12, 17.2, 20.3, 62.5], "times \(lines.map(\.time))")
        p.expect(lines.map(\.id) == Array(0..<5), "ids \(lines.map(\.id))")
        let at: [(Double, Int?)] = [(0, nil), (4.99, nil), (5, 0), (11.99, 0), (12, 1), (18, 2), (20.3, 3), (61, 3), (62.5, 4), (600, 4)]
        for (t, want) in at {
            let got = Lyrics.currentIndex(in: lines, at: t)
            p.expect(got == want, "line at \(t) s: \(String(describing: got)), want \(String(describing: want))")
        }
        let plain = Lyrics.read("One\n Two \n\n\n")
        p.expect(!plain.synced && plain.lines.map(\.text) == ["One", "Two"], "plain \(plain.lines.map(\.text))")
        p.expect(Lyrics.decode([0xFF, 0xFE, 0x48, 0, 0xE9, 0]) == "Hé", "UTF-16LE")
        p.expect(Lyrics.decode([0xEF, 0xBB, 0xBF, 0x41]) == "A", "UTF-8 with BOM")
        p.expect(Lyrics.decode([0x93, 0x41, 0x94, 0xE9]) == "\u{201C}A\u{201D}é", "Windows-1252")
        p.expect(LyricsStore.lrcPath(for: "/m/Band/Song.flac") == "/m/Band/Song.lrc", "lrc path")
        p.expect(LyricsMenu.signed(0.5) == "+0.5 s" && LyricsMenu.signed(-1) == "−1.0 s", "offset labels")
        return p.list
    }

    @MainActor static func sync(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, fs) = AppSelfTests.generated(seconds: 3)
        let t = lib.tracks
        try? fs.write(Array("[00:00.50]a\n[00:01.00]b\n[00:02.00]c\n".utf8), to: LyricsStore.lrcPath(for: t[0].path))
        let player = Player(library: lib, outputEnabled: false), store = player.lyrics
        p.expect(!store.hasTrack && store.lines.isEmpty, "lyrics before playing")
        player.play(t[0], in: t)
        p.expect(store.isSynced && store.lines.map(\.text) == ["a", "b", "c"] && store.sourceLabel == "1.lrc",
                 "loaded \(store.lines.map(\.text)) from \(store.sourceLabel)")
        p.expect(store.current == nil, "line at 0 s: \(String(describing: store.current))")
        player.seek(1.2)
        p.expect(store.current == 1, "line at 1.2 s: \(String(describing: store.current))")
        store.offset = 1
        p.expect(store.current == 2, "line at 1.2 s + 1 s offset: \(String(describing: store.current))")
        store.offset = 0
        _ = AppSelfTests.run(player, 1)
        p.expect(store.current == 2, "line after playing to \(player.position) s: \(String(describing: store.current))")

        // The pane: lines shown, a click on one plays from it.
        let tree = ViewTree(LyricsPanel(player: player).theme(Theme.i2s).frame(width: 280, height: 500), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 280, height: 500))
        _ = tree.render(background: Theme.i2s.colors.background)
        p.expect(!AppSelfTests.shows(tree, "[synced]"), "[synced] badge should not be shown")
        /// How bright line a is drawn: past in both places, only its distance to the sung line changes.
        func strength() -> Int {
            guard let at = tree.point(ofText: "a") else { return 0 }
            let image = tree.render(background: Theme.i2s.colors.background)
            var sum = 0
            for y in Int(at.y) - 8...Int(at.y) + 8 { for x in Int(at.x) - 6...Int(at.x) + 6 { sum += Int(image[x, y].r) } }
            return sum
        }
        let far = strength()
        p.expect(tree.click(text: "b"), "line b cannot be clicked")  // only the text itself takes clicks (meimei)
        p.expect(abs(player.position - 1) < 0.01 && store.current == 1, "click on line b: at \(player.position) s, line \(String(describing: store.current))")
        let started = strength()
        _ = tree.tick(0.14)
        let halfway = strength()
        _ = tree.tick(0.6)
        let near = strength()
        p.expect(started == far && halfway > far && near > halfway, "a line near the sung one does not fade to its strength: \(far), \(started), \(halfway), \(near)")
        player.next()
        p.expect(store.lines.isEmpty && store.hasTrack && AppSelfTests.shows(tree, "No lyrics for this track"), "track without lyrics: \(store.lines.count) lines")
        player.stop()
        p.expect(!store.hasTrack && AppSelfTests.shows(tree, "Nothing playing"), "stopped: still has a track")
        return p.list
    }

    // MARK: Queue and transport

    @MainActor static func titles(_ tracks: [MusicTrack]) -> [String] { tracks.map(\.title) }

    @MainActor static func queue() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 3)
        let t = lib.tracks                                                  // Delta, alpha, Charlie, Bravo
        let player = Player(library: lib, outputEnabled: false)
        player.playNext([t[2]])
        p.expect(player.current?.title == "Charlie" && player.upNext.isEmpty, "Play Next with nothing playing: \(player.current?.title ?? "none")")
        player.play(t[0], in: t)
        p.expect(titles(player.upNext) == ["alpha", "Charlie", "Bravo"], "up next \(titles(player.upNext))")
        player.playNext([t[3]])
        player.addToQueue([t[0]])
        p.expect(titles(player.upNext) == ["Bravo", "alpha", "Charlie", "Bravo", "Delta"], "after Play Next and Add to Queue: \(titles(player.upNext))")
        player.moveUpNext(from: 0, to: 2)
        p.expect(titles(player.upNext) == ["alpha", "Charlie", "Bravo", "Bravo", "Delta"], "after moving the first to third: \(titles(player.upNext))")
        player.removeUpNext(at: 1)
        p.expect(titles(player.upNext) == ["alpha", "Bravo", "Bravo", "Delta"], "after removing the second: \(titles(player.upNext))")
        player.seek(2.7); _ = AppSelfTests.run(player, 0.6)
        p.expect(player.current?.title == "alpha" && player.position < 0.5, "gapless advance went to \(player.current?.title ?? "none")")
        player.seek(2.7); _ = AppSelfTests.run(player, 0.6)
        p.expect(player.current?.title == "Bravo", "second advance went to \(player.current?.title ?? "none")")
        player.jumpUpNext(to: 1)
        p.expect(player.current?.title == "Delta" && player.upNext.isEmpty, "jump to the last: \(player.current?.title ?? "none"), up next \(titles(player.upNext))")
        player.addToQueue([t[1], t[2]])
        player.clearUpNext()
        p.expect(player.upNext.isEmpty && player.current?.title == "Delta", "after Clear: \(titles(player.upNext))")
        player.addToQueue([t[1]])
        player.seek(2.7); _ = AppSelfTests.run(player, 0.6)
        p.expect(player.current?.title == "alpha", "added track did not play next: \(player.current?.title ?? "none")")
        return p.list
    }

    @MainActor static func transport() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 6)
        let t = lib.tracks
        let player = Player(library: lib, outputEnabled: false)
        player.play(t[1], in: t)
        player.seek(4)
        player.previous()
        p.expect(player.current?.title == "alpha" && player.position == 0, "previous after 3 s: \(player.current?.title ?? "none") at \(player.position)")
        player.seek(2.5)
        player.previous()
        p.expect(player.current?.title == "Delta", "previous before 3 s: \(player.current?.title ?? "none")")
        player.seek(1)
        player.previous()
        p.expect(player.current?.title == "Delta" && player.position == 0, "previous on the first track: \(player.current?.title ?? "none") at \(player.position)")
        player.cycleRepeat()                                                                  // all
        player.previous()
        p.expect(player.current?.title == "Bravo", "previous on the first track, repeating: \(player.current?.title ?? "none")")
        player.next()
        p.expect(player.current?.title == "Delta", "next on the last, repeating: \(player.current?.title ?? "none")")
        player.cycleRepeat(); player.cycleRepeat()                                            // one, off
        player.play(3)
        player.next()
        p.expect(player.current == nil && !player.isPlaying, "next on the last track: \(player.current?.title ?? "none"), playing \(player.isPlaying)")
        player.toggle()
        p.expect(player.current?.title == "Delta" && player.isPlaying, "play after stopping: \(player.current?.title ?? "none")")
        // The Playback commands and their shortcuts.
        let commands = CommandRegistry()
        PlayerCommands.register(in: commands, player: player)
        p.expect(commands.handleKeyPress(KeyPress("cmd+right")!) && player.current?.title == "alpha", "⌘→ played \(player.current?.title ?? "none")")
        player.setVolume(0.5)
        p.expect(commands.handleKeyPress(KeyPress("cmd+down")!) && abs(player.volume - 0.45) < 1e-9, "⌘↓ set the volume to \(player.volume)")
        p.expect(commands.handleKeyPress(KeyPress("cmd+alt+s")!) && player.shuffle, "⌥⌘S did not shuffle")
        p.expect(commands.execute(.mediaStop) && player.current == nil, "Stop left \(player.current?.title ?? "none")")
        return p.list
    }

    @MainActor static func upNext(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 3)
        let t = lib.tracks
        let player = Player(library: lib, outputEnabled: false)
        let host = Theme.i2s.colors.background.frame(width: 600, height: 700).upNextSheet(player: player)
            .font(Font(fonts.mono.face, size: 12)).theme(Theme.i2s)
        let tree = ViewTree(host, environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 600, height: 700))
        player.showsUpNext = true
        _ = tree.render(background: Theme.i2s.colors.background)
        p.expect(AppSelfTests.shows(tree, "Up Next") && AppSelfTests.shows(tree, "Nothing is playing."), "empty sheet")
        player.play(t[0], in: t)
        p.expect(AppSelfTests.shows(tree, "3 tracks") && AppSelfTests.shows(tree, "Charlie"), "rows missing")
        // Drag the first row (alpha) two rows down.
        if let a = tree.point(ofID: "up-next-0") {
            _ = tree.pointerDown(at: a)
            tree.pointerMoved(to: Point(x: a.x, y: a.y + 40))
            tree.pointerMoved(to: Point(x: a.x, y: a.y + 2 * UpNextView.rowHeight))
            _ = tree.pointerUp(at: Point(x: a.x, y: a.y + 2 * UpNextView.rowHeight))
        } else {
            p.expect(false, "no row up-next-0")
        }
        p.expect(titles(player.upNext) == ["Charlie", "Bravo", "alpha"], "after dragging alpha down two rows: \(titles(player.upNext))")
        p.expect(tree.click(id: "up-next-1"), "row up-next-1 cannot be clicked")
        p.expect(player.current?.title == "Bravo" && titles(player.upNext) == ["alpha"], "click jumped to \(player.current?.title ?? "none")")
        p.expect(tree.click(id: "up-next-clear") && player.upNext.isEmpty, "Clear left \(titles(player.upNext))")
        p.expect(AppSelfTests.shows(tree, "Nothing after this track."), "no empty text after Clear")
        p.expect(tree.click(text: "Done") && !player.showsUpNext, "Done did not close the sheet")
        return p.list
    }
}

/// Headless screens of the player package's panes and sheet (`I2S --screen pane-lyrics`, …).
@MainActor
enum PlayerScreens {
    /// Synced lines like meimei's fixture, the third one sung.
    static let fixtureLyrics = """
        [00:00.00]Lines arrive as the song moves on
        [00:01.00]each one lit while it is sung
        [00:02.00]the next one waiting underneath
        [00:03.00]and the last one fading out
        [00:04.00]until the record turns again
        [00:05.00]quiet now, the needle lifts
        """

    /// Hangul with Latin mixed in (fonts without Hangul fall back per run).
    static let koreanLyrics = """
        [00:00.00]암흑 같은 곳 한 줄기의 빛도 없는걸
        [00:01.00]둘러봐도, uh, 나뿐인걸
        [00:02.00]I'm out of control (control), 다시 한번 잡은 방향키
        [00:03.00]시간마저, uh, 멈춘듯해
        """

    static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        func root<V: View>(_ v: V) -> some View {
            WindowRoot(customize: CustomizeStore(), fonts: fonts) { v }.background(Theme.i2s.colors.background)
        }
        func playing() -> Player {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            return Player.preview(library: library, current: 0, position: 2, playing: true)
        }
        screens.register(name: "pane-lyrics", description: "Lyrics pane, synced fixture lyrics at the third line", defaultSize: Size(width: 280, height: 600)) {
            let p = playing()
            p.lyrics.apply(fixtureLyrics, label: "fixture.lrc")
            p.lyrics.sync(position: 2.5)
            return root(LyricsPanel(player: p))
        }
        screens.register(name: "pane-lyrics-korean", description: "Korean lyrics in Space Grotesk Light at 114 %: the Hangul fallback wraps by words",
                         defaultSize: Size(width: 480, height: 600)) {
            // The live app's Hangul face where the OS has one (headless runs load only Inter).
            if let bytes = try? Platform.files.read("/System/Library/Fonts/AppleSDGothicNeo.ttc"), let face = try? FontFace(data: bytes) {
                Font.defaultFallbacks = Fonts.fallbacks + [face]
            }
            let p = playing()
            p.lyrics.apply(koreanLyrics, label: "korean.lrc")
            p.lyrics.sync(position: 0.5)
            let store = CustomizeStore()
            store.edit([.lyricsText]) { $0.font = .spaceGrotesk; $0.weight = .light }
            store.engine.setScale(1.14, for: CustomElement.lyricsText.rawValue)
            return WindowRoot(customize: store, fonts: fonts) { LyricsPanel(player: p) }.background(Theme.i2s.colors.background)
        }
        screens.register(name: "pane-lyrics-empty", description: "Lyrics pane, a track without lyrics", defaultSize: Size(width: 280, height: 600)) {
            root(LyricsPanel(player: playing()))
        }
        screens.register(name: "pane-now-playing", description: "Now playing pane, the first of 400 songs", defaultSize: Size(width: 300, height: 480)) {
            root(NowPlayingPanel(player: playing(), fonts: fonts))
        }
        screens.register(name: "sheet-up-next", description: "Up Next sheet, the first of 400 songs playing", defaultSize: Size(width: 400, height: 520)) {
            let p = playing()
            p.showsUpNext = true
            return root(Color(white: 0, opacity: 0.0001).upNextSheet(player: p))
        }
    }
}
