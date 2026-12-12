// Feel pass (perf, motion, parity with meimei), 2026-12-12. Status:
// done: Canvas fills/images/byte conversion 2-3x faster (scroll 16.5 -> 9 ms over the cover at 2x), per-row table
//       hover, colours animate; hover/press/slider/menu/palette/page-slide motion; now-playing card and table header.
// next: cover backdrop crossfade (0.8 s, costly on CPU), pill-button hover fades, table column insets vs main-default,
//       a scroll blit over the cover backdrop, Mac present path (CADisplayLink, layer contents) once watched by hand.
import Polymer

/// The motion meimei gives its controls (hover fades, press dips, the slider knob), checked
/// headlessly: each starts an animation, ticks without evaluating view bodies and settles.
enum FeelSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("feel", description: "Hover fades, press dips and the slider knob animate as in meimei, ticking without view bodies") {
            main(fonts)
        },
        AppSelfTest("parity", description: "Main window as meimei: the now-playing card (natural height idle, 60% of the column playing), the quiet table header") {
            nowPlaying(fonts)
        }]
    }

    /// At 1240x780 (main-default and main-playing): idle, a 283 pt cover and a 343 pt card; playing,
    /// the card capped at 375 pt and the cover 274 pt; a placeholder glyph on the empty cover.
    @MainActor static func nowPlaying(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let (tree, player, _, _) = TableSelfTests.window(library, fonts)
        func line(_ id: String) -> String { tree.elementTree.split(separator: "\n").first { $0.contains(id) }.map(String.init) ?? "" }
        p.expect(line("#nowPlayingCover").contains("(18, 128, 283x283)"), "idle cover: \(line("#nowPlayingCover"))")
        p.expect(AppSelfTests.shows(tree, Glyph.role("waveform")), "the empty cover has no waveform glyph")
        // The table header as meimei draws it: muted labels, no column lines.
        let image = tree.render(background: Theme.i2s.colors.background)
        if let title = tree.point(ofText: "Title"), let artist = tree.point(ofText: "Artist") {
            var brightest = 0
            for y in Int(title.y * 2) - 8...Int(title.y * 2) + 8 { for x in Int(title.x * 2) - 20...Int(title.x * 2) + 20 { brightest = max(brightest, Int(image[x, y].r)) } }
            p.expect(brightest > 70 && brightest < 120, "header labels are not muted (brightest \(brightest))")
            var line = 0
            for x in Int(title.x * 2)...Int(artist.x * 2) { line = max(line, Int(image[x, Int(title.y * 2) + 18].r)) }
            p.expect(line < 30, "a column line shows in the header (\(line))")
        } else {
            p.expect(false, "no Title or Artist header")
        }
        player.play(library.tracks[0], in: library.tracks)
        tree.update()
        p.expect(line("#nowPlayingCover").contains(", 128, 274x274)"), "playing cover: \(line("#nowPlayingCover"))")
        return p.list
    }

    @MainActor static func main(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let (tree, _, browser, _) = TableSelfTests.window(library, fonts)
        /// `seconds` of motion; a control with a tooltip also fades that in after `Tooltip.delay`.
        func settles(_ what: String, within seconds: Double, tooltip: Bool = false) {
            tree.update()
            p.expect(tree.hasActiveAnimations, "\(what) does not animate")
            let evals = tree.bodyEvaluations
            _ = tree.tick(seconds / 2)
            p.expect(tree.bodyEvaluations == evals, "\(what) evaluated view bodies while animating")
            _ = tree.tick(seconds / 2 + 0.01 + (tooltip ? Tooltip.delay + 0.08 : 0))
            p.expect(!tree.hasActiveAnimations, "\(what) does not settle within \(seconds) s")
            _ = tree.render(background: Theme.i2s.colors.background)
        }
        // A browse row's hover fill fades in and out (0.12 s).
        if let row = tree.point(ofText: "Recently Added") {
            tree.pointerMoved(to: row)
            settles("a browse row's hover fill", within: 0.12)
            tree.pointerMoved(to: Point(x: 620, y: 400))
            settles("a browse row's hover fill leaving", within: 0.12)
        } else {
            p.expect(false, "no Recently Added row")
        }
        // The transport dips while pressed (0.1 s).
        if let play = tree.point(ofID: "play-pause") {
            tree.pointerDown(at: play)
            settles("the play button's press dip", within: 0.1, tooltip: true)
            _ = tree.pointerUp(at: Point(x: play.x + 300, y: play.y))
            settles("the play button's release", within: 0.1)
        } else {
            p.expect(false, "no play button")
        }
        // The seek bar's knob fades in under the pointer (0.12 s).
        if let seek = tree.point(ofID: "seek") {
            tree.pointerMoved(to: seek)
            settles("the seek bar's knob", within: 0.12)
        } else {
            p.expect(false, "no seek bar")
        }
        // Back slides the last page in from the left with a spring while it fades in; a new
        // visit shows at once.
        tree.pointerMoved(to: Point(x: 620, y: 400))
        _ = tree.tick(1)
        browser.open(.albums)
        tree.update()
        p.expect(!tree.hasActiveAnimations, "a new visit animated")
        browser.goBack()
        settles("going back", within: 1.2)
        p.expect(browser.section == .all, "back did not return to the songs")
        // The command palette fades in and out (0.15 s).
        let ui = AppUI()
        ui.palette.synchronous = true
        var env = EnvironmentValues()
        env.displayScale = 2
        let palette = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library),
                                          fonts: fonts, ui: ui), environment: env)
        palette.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        _ = palette.render(background: Theme.i2s.colors.background)
        ui.paletteOpen = true
        palette.update()
        p.expect(palette.hasActiveAnimations && palette.point(ofID: "palette-field") != nil, "the palette does not fade in")
        _ = palette.tick(0.2)
        ui.paletteOpen = false
        palette.update()
        p.expect(palette.hasActiveAnimations, "the palette does not fade out")
        _ = palette.tick(0.2)
        p.expect(!palette.hasActiveAnimations, "the palette's fade does not end")
        return p.list
    }
}
