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
            // meimei's insets: header labels 7 pt into their column, cell text 12, so a left-aligned
            // column's text starts 5 pt right of its label and the # column's ends 5 pt left of it.
            func edge(_ x0: Double, _ x1: Double, _ y: Double, last: Bool) -> Int? {
                var found: Int?
                for x in Int(x0 * 2)...Int(x1 * 2) {
                    var lit = false
                    for yy in Int((y - 6) * 2)...Int((y + 6) * 2) where image[x, yy].r > 60 { lit = true; break }
                    if lit { if !last && found == nil { found = x }; if last { found = x } }
                }
                return found
            }
            let rowY = title.y + 25.5
            if let hl = edge(artist.x - 40, artist.x, title.y, last: false), let rl = edge(artist.x - 40, artist.x, rowY, last: false) {
                p.expect(abs(rl - hl - 10) <= 2, "Artist cell text starts \(Double(rl - hl) / 2) pt right of its label (meimei 5)")
            } else {
                p.expect(false, "no Artist label or cell text")
            }
            if let hash = tree.point(ofText: "#"), let hr = edge(hash.x - 20, hash.x + 10, title.y, last: true),
               let rr = edge(hash.x - 20, hash.x + 10, rowY, last: true) {
                p.expect(abs(hr - rr - 10) <= 3, "the track number ends \(Double(hr - rr) / 2) pt left of #'s right edge (meimei 5)")
            } else {
                p.expect(false, "no # label or track number")
            }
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
        let (tree, player, browser, _) = TableSelfTests.window(library, fonts)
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
        // A pill (the library's Shuffle) brightens under the pointer over 0.12 s and sinks while pressed.
        if let pill = tree.point(ofText: "Shuffle") {
            tree.pointerMoved(to: pill)
            settles("the Shuffle pill's hover", within: 0.12, tooltip: true)
            tree.pointerDown(at: pill)
            settles("the Shuffle pill's press", within: 0.08)
            _ = tree.pointerUp(at: Point(x: pill.x, y: pill.y + 300))
            settles("the Shuffle pill's release and hover fade", within: 0.12)
        } else {
            p.expect(false, "no Shuffle pill")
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
        // Changing to a track with a different cover crossfades the blurred backdrop over 0.8 s.
        let firstKey = library.tracks.first?.coverKey
        if let k1 = firstKey,
           let k2 = library.tracks.first(where: { $0.coverKey != k1 })?.coverKey {
            let tm = ThemeManager()
            let bgTree = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false),
                                             browser: Browser(library: library), fonts: fonts, themes: tm), environment: env)
            bgTree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
            _ = bgTree.render(background: Theme.i2s.colors.background)
            tm.ingestNow(key: k1)
            _ = bgTree.render(background: Theme.i2s.colors.background)
            tm.ingestNow(key: k2)
            bgTree.update()
            p.expect(bgTree.hasActiveAnimations, "the cover backdrop crossfade does not animate")
            let evals = bgTree.bodyEvaluations
            _ = bgTree.tick(0.4)
            p.expect(bgTree.bodyEvaluations == evals, "the cover backdrop crossfade evaluated view bodies while animating")
            _ = bgTree.tick(0.5)
            p.expect(!bgTree.hasActiveAnimations, "the cover backdrop crossfade does not settle within 0.9 s")
        }
        return p.list
    }
}
