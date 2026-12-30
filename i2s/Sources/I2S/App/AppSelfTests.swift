// End-to-end self-tests of the app on generated audio files (`I2S --self-test app-*`, `modes`,
// `player`): scan, the main window built on the library, row clicks that play real decoded
// audio, transport modes, filter, sort, sections and saved plays. Everything is in memory: no
// real folder is read or written, no window or audio device opens.
import Polymer

enum AppSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("player", description: "File playback advances, is audible, pauses, seeks at the file's rate and goes gapless to the next track") { player() },
            AppSelfTest("modes", description: "Next, shuffle, repeat and volume on generated files") { modes() },
            AppSelfTest("app-library", description: "Empty library state, Choose Folder, scanned songs in every panel") { library(fonts) },
            AppSelfTest("app-play", description: "A row double-click plays the file; plays and last played are counted and saved") { play(fonts) },
            AppSelfTest("app-browse", description: "Filter, header sort, Group, sections, albums and liked songs") { browse(fonts) },
            AppSelfTest("font-fallback", description: "Every font family inherits the bundled + OS fallback chain so foreign scripts never render as '?'") { fontFallbacks(fonts) },
        ]
    }

    /// Foreign-script coverage: every family and every Font made by a component must inherit the
    /// fallback chain (Inter for Cyrillic/Greek; OS CJK/Unicode faces when installed) rather than
    /// silently dropping to `.notdef`/“?”. In headless checks only the bundled Inter face is
    /// loaded; the full OS chain is added in the live app (`Platform.paths.fallbackFontPaths`).
    @MainActor static func fontFallbacks(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let chain = Fonts.fallbacks
        p.expect(chain.contains { $0.glyph(for: "П") != 0 }, "the fallback chain has no Cyrillic coverage")
        p.expect(Font.defaultFallbacks.count == chain.count, "Font.defaultFallbacks was not installed")
        for family in AppFontFamily.allCases {
            let f = Font(Fonts.face(family, .regular), size: 13)
            let covered = "Привет".unicodeScalars.allSatisfy { sc in
                f.face.glyph(for: sc) != 0 || f.fallbacks.contains { $0.glyph(for: sc) != 0 }
            }
            p.expect(covered && f.fallbacks.count == chain.count, "\(family.label) cannot render Cyrillic with the fallback chain")
        }
        // Fonts created deep inside components (no explicit fallbacks argument) inherit the chain too.
        let component = Font(Fonts.face(.plexSans, .regular), size: 13)
        p.expect(component.fallbacks.contains { $0.glyph(for: "П") != 0 }, "component fonts do not inherit the fallback chain")
        let panel = PanelType(fonts: fonts).mono(13)
        p.expect(panel.fallbacks.count == chain.count, "table/lyrics fonts do not inherit the fallback chain")
        // End to end: a face with no Cyrillic (the symbol font) draws "Привет" through the fallback
        // run instead of question marks / .notdef, so the pixels differ from "??????".
        func bitmap(_ text: String) -> Bitmap? {
            let icons = Fonts.face("SymbolsNerdFont-Regular.ttf")
            let t = ViewTree(Text(text).font(Font(icons, size: 22)).foregroundStyle(.white), environment: EnvironmentValues())
            t.proposedSize = ProposedViewSize(Size(width: 180, height: 44))
            return t.render(background: .black)
        }
        if let real = bitmap("Привет"), let missing = bitmap("??????") {
            p.expect(real != missing, "foreign text is drawn as question marks instead of fallback glyphs")
        } else {
            p.expect(false, "could not render fallback text")
        }
        // Text fields / editors shape through the same fallback runs.
        let iconsFace = Fonts.face("SymbolsNerdFont-Regular.ttf")
        let shaped = ShapedLine.shape("Привет", font: iconsFace, pixelSize: 16, fallbacks: chain)
        p.expect(shaped.glyphs.count >= 6 && shaped.runFaceIndices.contains { $0 > 0 },
                 "a text field's shaped line does not split into fallback runs: \(shaped.runFaceIndices)")
        if !Platform.paths.fallbackFontPaths.isEmpty {
            for text in ["안녕하세요", "你好世界", "こんにちは", "Привет мир"] {
                let ok = text.unicodeScalars.allSatisfy { sc in
                    component.face.glyph(for: sc) != 0 || component.fallbacks.contains { $0.glyph(for: sc) != 0 }
                }
                p.expect(ok, "the OS fallback faces do not cover \(text)")
            }
        }
        return p.list
    }

    /// Library order of the generated songs: Band / First (1 Delta, 2 alpha), Band / Second (1 Charlie, 2 Bravo).
    static let titles = ["Delta", "alpha", "Charlie", "Bravo"]

    /// Four WAV songs at 44.1 kHz (so the engine resamples), `seconds` long, scanned into a library in memory.
    @MainActor static func generated(seconds: Double = 3, folder: String = MusicSelfTests.root)
        -> (MusicLibrary, InMemoryFileSystem) {
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        put(fs, folder: folder, seconds: seconds)
        if folder == MusicSelfTests.root { lib.rescanNow() }
        return (lib, fs)
    }

    static func put(_ fs: InMemoryFileSystem, folder: String, seconds: Double) {
        for (k, title) in titles.enumerated() {
            let album = k < 2 ? "First" : "Second"
            let path = Path.join(folder, "Band/\(album)/\(k + 1).wav")
            try? fs.createDirectory(Path.parent(path))
            try? fs.write(MusicSelfTests.wav(seconds, info: [("INAM", title), ("IART", "Band"), ("IPRD", album),
                                                            ("ITRK", "\(k % 2 + 1)"), ("IGNR", k % 2 == 0 ? "Jazz" : "Rock")]), to: path)
        }
    }

    /// Renders `seconds` of output as a device would (20 ms callbacks); the loudest sample.
    @MainActor static func run(_ p: Player, _ seconds: Double) -> Double {
        var peak = 0.0
        for _ in 0..<Int((seconds * 50).rounded()) { peak = max(peak, p.renderForTest(frames: 960)) }
        return peak
    }

    /// The main window on `lib`, laid out and drawn once at 1240x780.
    @MainActor static func window(_ lib: MusicLibrary, _ fonts: UIFonts) -> (ViewTree, Player, Browser) {
        let player = Player(library: lib, outputEnabled: false), browser = Browser(library: lib)
        let tree = ViewTree(MainWindow(player: player, browser: browser, fonts: fonts), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        _ = tree.render(background: Theme.i2s.colors.background)
        return (tree, player, browser)
    }

    @MainActor static func shows(_ tree: ViewTree, _ text: String) -> Bool {
        tree.update()
        return tree.point(ofText: text) != nil
    }

    // MARK: Tests

    @MainActor static func player() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = generated()
        let player = Player(library: lib, outputEnabled: false)
        p.expect(lib.tracks.map(\.title) == titles, "library order \(lib.tracks.map(\.title))")
        player.play(lib.tracks[0], in: lib.tracks)
        p.expect(abs(player.duration - 3) < 0.01, "duration \(player.duration), want the file's 3 s")
        let peak = run(player, 2)
        p.expect(peak > 0.2, "silent, peak \(peak)")
        p.expect(player.currentIndex == 0 && abs(player.position - 2) < 0.05, "after 2 s: track \(String(describing: player.currentIndex)) at \(player.position)")
        player.toggle()
        p.expect(player.renderForTest(frames: 960) == 0, "paused but not silent")
        player.toggle()
        player.seek(2.5)
        _ = run(player, 0.2)
        p.expect(abs(player.position - 2.7) < 0.05, "seek to 2.5 then 0.2 s gives \(player.position); the engine's seek units are not compensated")
        _ = run(player, 0.5)
        p.expect(player.currentIndex == 1 && player.position < 0.5, "no gapless advance: track \(String(describing: player.currentIndex)) at \(player.position)")
        player.next()
        p.expect(player.currentIndex == 2, "next gave \(String(describing: player.currentIndex))")
        player.previous()
        p.expect(player.currentIndex == 1, "previous gave \(String(describing: player.currentIndex))")
        return p.list
    }

    @MainActor static func modes() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = generated()
        let player = Player(library: lib, outputEnabled: false)
        let end = 3 - 0.3
        player.play(lib.tracks[3], in: lib.tracks); player.cycleRepeat()                  // repeat all
        p.expect(player.repeatMode == .all, "repeat after one press: \(player.repeatMode)")
        player.seek(end); _ = run(player, 1)
        p.expect(player.currentIndex == 0, "repeat all: after the last track came \(String(describing: player.currentIndex))")
        player.cycleRepeat()                                                                 // repeat one
        player.seek(end); _ = run(player, 1)
        p.expect(player.currentIndex == 0 && player.position < 1, "repeat one: track \(String(describing: player.currentIndex)) at \(player.position)")
        player.cycleRepeat()                                                                 // off
        player.play(3); player.seek(end); _ = run(player, 1)
        p.expect(player.currentIndex == 3 && !player.isPlaying, "repeat off: track \(String(describing: player.currentIndex)), playing \(player.isPlaying)")
        player.toggleShuffle(); player.play(1)
        p.expect(player.shuffle && Set(player.order) == Set(0..<4) && player.order.first == 1, "shuffle order \(player.order)")
        var seen = [player.currentIndex ?? -1]
        for _ in 0..<3 { player.next(); seen.append(player.currentIndex ?? -1) }
        p.expect(Set(seen) == Set(0..<4), "shuffle played \(seen)")
        player.toggleShuffle()
        p.expect(player.order == [0, 1, 2, 3], "unshuffled order \(player.order)")
        player.play(0)
        let loud = run(player, 1)
        player.setVolume(0.5)
        let half = run(player, 1)
        player.setVolume(0)
        let silent = run(player, 0.2)
        p.expect(abs(half / loud - 0.25) < 0.02 && silent == 0, "volume peaks \(loud), \(half), \(silent)")
        return p.list
    }

    @MainActor static func library(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = generated(folder: "/scratch/Other")                                  // nothing in the music folder
        lib.rescanNow()
        let (tree, _, _) = window(lib, fonts)
        p.expect(shows(tree, "Your library is empty") && shows(tree, MusicSelfTests.root) && shows(tree, "or drop a folder of music on this window"),
                 "empty state with the folder and the drop is missing")
        p.expect(!shows(tree, "Echo 1 1 1") && !shows(tree, "Echo 0 0"), "fixture songs in the live window")
        guard let dialogs = Platform.fileDialogs as? HeadlessFileDialogs else { return p.list + ["file dialogs are not headless"] }
        let before = dialogs.requests.count
        dialogs.respond(with: ["/scratch/Other"])
        p.expect(tree.click(id: "choose-folder"), "Choose Folder… cannot be clicked")
        p.expect(dialogs.requests.count == before + 1 && dialogs.requests.last?.kind == .openFolder, "Choose Folder… asked no folder")
        p.expect(lib.musicFolder == "/scratch/Other", "chosen folder not used: \(lib.musicFolder)")
        lib.rescanNow()
        p.expect(lib.trackCount == 4, "scanned \(lib.trackCount) songs in the chosen folder")
        for t in titles { p.expect(shows(tree, t), "\(t) is not in the table") }
        p.expect(shows(tree, "4 tracks") && shows(tree, "4 shown"), "status bar counts")
        p.expect(shows(tree, "2 albums") || shows(tree, "4 tracks · 2 albums"), "right panel album count")
        p.expect(!shows(tree, "Your library is empty"), "empty state still shown")
        return p.list
    }

    @MainActor static func play(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, fs) = generated()
        let (tree, player, browser) = window(lib, fonts)
        p.expect(tree.click(text: "Charlie", count: 2), "the Charlie row cannot be clicked")
        p.expect(player.current?.title == "Charlie" && player.queue.map(\.id) == browser.rows.map(\.id), "click played \(player.current?.title ?? "nothing")")
        let peak = run(player, 1)
        p.expect(peak > 0.2, "row click is silent (peak \(peak))")
        p.expect(abs(player.position - 1) < 0.05, "position after 1 s: \(player.position)")
        p.expect(shows(tree, "Charlie") && shows(tree, "0:01"), "player bar does not show the song and time")
        p.expect(player.current?.plays == 1 && player.current?.lastPlayed != nil, "play not counted: \(player.current?.plays ?? -1)")
        player.seek(2.8)
        _ = run(player, 0.5)                                                                   // gapless into Bravo
        p.expect(player.current?.title == "Bravo" && player.current?.plays == 1, "after Charlie: \(player.current?.title ?? "nothing"), \(player.current?.plays ?? -1) plays")
        tree.click(text: "Delta", count: 2)
        p.expect(player.current?.title == "Delta", "second click played \(player.current?.title ?? "nothing")")
        lib.saveNow()
        let again = MusicLibrary(dataFolder: lib.dataFolder, musicFolder: MusicSelfTests.root, files: fs, watcher: HeadlessFileWatcher())
        again.load()
        let plays = Dictionary(uniqueKeysWithValues: again.tracks.map { ($0.title, $0.plays) })
        p.expect(plays == ["Delta": 1, "alpha": 0, "Charlie": 1, "Bravo": 1], "saved plays \(plays)")
        browser.section = .recentlyPlayed
        p.expect(Set(browser.rows.map(\.title)) == ["Charlie", "Bravo", "Delta"], "recently played \(browser.rows.map(\.title))")
        return p.list
    }

    @MainActor static func browse(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = generated()
        let (tree, player, browser) = window(lib, fonts)
        p.expect(tree.click(id: "column-title"), "Title cannot be clicked")
        p.expect(browser.rows.map(\.title) == ["alpha", "Bravo", "Charlie", "Delta"], "title sort \(browser.rows.map(\.title))")
        p.expect(shows(tree, "↑"), "sorted column is not marked")
        tree.click(id: "column-title")
        p.expect(browser.rows.map(\.title) == ["Delta", "Charlie", "Bravo", "alpha"], "title sort reversed \(browser.rows.map(\.title))")
        tree.click(id: "column-title")
        p.expect(browser.sort == .title && browser.ascending && browser.rows.map(\.title) == ["alpha", "Bravo", "Charlie", "Delta"],
                 "a third click sorts ascending again (meimei): \(String(describing: browser.sort))")
        tree.click(text: "Bravo", count: 2)
        let playedFrom = player.current?.title ?? "nothing"
        player.next()
        p.expect(player.current?.title == "Charlie", "next follows the sorted table: \(player.current?.title ?? "nothing") after \(playedFrom), sort \(String(describing: browser.sort)), rows \(browser.rows.map(\.title))")
        tree.click(id: "column-title"); tree.click(id: "column-title")
        tree.click(id: "filter")
        for k in ["c", "H", "a"] { tree.key(k) }
        p.expect(browser.filter == "cHa", "typed filter \(browser.filter)")
        p.expect(browser.rows.map(\.title) == ["Charlie"] && shows(tree, "1 shown"), "filter shows \(browser.rows.map(\.title))")
        browser.filter = "chár"
        p.expect(browser.rows.map(\.title) == ["Charlie"], "accent-folded filter \(browser.rows.map(\.title))")
        browser.filter = ""
        tree.click(text: "Group")
        tree.click(text: "Album Artist")
        p.expect(browser.groupBy == .albumArtist, "the Group menu did not set Album Artist (\(browser.groupBy))")
        browser.groupBy = .album
        p.expect(shows(tree, "First") && shows(tree, "Second") && tree.elementTree.contains(" tracks · "), "Group shows no album headings")
        browser.groupBy = .none
        tree.click(text: "Liked Songs")
        p.expect(browser.section == .liked && browser.rows.isEmpty, "liked songs \(browser.rows.map(\.title))")
        lib.setLiked([lib.tracks[2].id], true)
        p.expect(browser.rows.map(\.title) == ["Charlie"] && shows(tree, "Liked Songs"), "liked after a like: \(browser.rows.map(\.title))")
        tree.click(text: "Albums")
        p.expect(browser.section == .albums && shows(tree, "2 albums · 0 min"), "albums page")
        p.expect(tree.click(id: "open-band::second"), "the Second album cannot be clicked")
        p.expect(browser.section == .album(lib.albums[1].key) && browser.rows.map(\.title) == ["Charlie", "Bravo"], "album opens \(browser.rows.map(\.title))")
        tree.click(text: "Artists")
        p.expect(tree.click(id: "artist-card-Band"), "the artist cannot be clicked")
        p.expect(browser.rows.count == 4, "artist shows \(browser.rows.count) songs")
        tree.click(text: "Recently Added")
        p.expect(browser.rows.count == 4, "recently added \(browser.rows.count)")
        tree.click(text: "Shuffle")
        p.expect(player.shuffle && player.isPlaying && player.queue.count == 4, "Shuffle button: shuffle \(player.shuffle), playing \(player.isPlaying)")
        return p.list
    }
}
