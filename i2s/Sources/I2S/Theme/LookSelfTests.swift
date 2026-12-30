import Polymer

/// `I2S --self-test look-*`: light and dark versions of every theme stay readable over any cover,
/// the system's appearance is followed, and the Animations options reach what they name.
enum LookSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("look-contrast", description: "Every theme in every flavor, light and dark, over six covers: text and accent contrast") { contrast() },
         AppSelfTest("look-light", description: "Light and dark: own colors turn over, the system is followed, undo, the panel's switch") { light(fonts) },
         AppSelfTest("look-motion", description: "Animations: every option edits, saves and undoes; speed, off and reduced motion reach the animations") { motion(fonts) },
         AppSelfTest("look-lyrics", description: "The line being sung and the hovered one: five and four styles, nothing beside the text, nothing reflows") { lyrics(fonts) },
         AppSelfTest("look-mix", description: "Every field of a theme is in one part; parts of different themes combine, one undo step each") { mix(fonts) }]
    }

    private static let covers: [(String, Bitmap)] = [
        ("black", Bitmap(width: 64, height: 64, fill: (0, 0, 0, 0xFF))), ("white", Bitmap(width: 64, height: 64, fill: (0xFF, 0xFF, 0xFF, 0xFF))),
        ("red", Bitmap(width: 64, height: 64, fill: (0xE0, 0x18, 0x20, 0xFF))), ("yellow", Bitmap(width: 64, height: 64, fill: (0xF6, 0xE0, 0x20, 0xFF))),
        ("blue", Bitmap(width: 64, height: 64, fill: (0x10, 0x30, 0xC0, 0xFF))), ("fixture", BackdropArtwork.fixtureCover("rec:0")!),
    ]

    private static func over(_ top: Color, _ back: Color) -> Color {
        let a = top.opacity
        return Color(red: back.red + (top.red - back.red) * a, green: back.green + (top.green - back.green) * a, blue: back.blue + (top.blue - back.blue) * a)
    }

    private static func ratio(_ ink: Color, _ back: Color) -> Double {
        let a = AlbumColorExtractor.relativeLuminance(over(ink, back)), b = AlbumColorExtractor.relativeLuminance(back)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func contrast() -> [String] {
        var p = MusicSelfTests.Problems()
        for light in [true, false] {
            var worst: [String: (Double, String)] = [:]
            for preset in AppTheme.presets { for flavor in Flavor.allCases { for (name, cover) in covers {
                let t = preset.flavored(flavor, light: light)
                let skin = t.resolved(coverPalette: AlbumColorExtractor.palette(from: cover, light: light), tokens: DesignTokens())
                p.expect(skin.isLight == light && t.isLight == light, "\(preset.name) \(flavor) light \(light) resolves light \(skin.isLight)")
                var back = skin.bgVoid
                if t.backdrop == .art, let art = BackdropArtwork.render(cover) {
                    let blurred = BackdropArtwork.blurredForWindow(art, sigma: t.glass.backdropBlur, saturation: t.glass.backdropSaturation)
                    let shown = light ? BackdropArtwork.lifted(blurred) : BackdropArtwork.dimmed(blurred)
                    let o = (shown.height / 2 * shown.width + shown.width / 2) * 4
                    back = over(skin.veil(t.glass.backdropVeil), Color(red: Double(shown.pixels[o]) / 255, green: Double(shown.pixels[o + 1]) / 255, blue: Double(shown.pixels[o + 2]) / 255))
                }
                for opacity in skin.pane == .bare ? [0] : [skin.panelOpacity, skin.contentOpacity] {
                    let pane = over(skin.glassTint.opacity(opacity), back)
                    let tones: [(String, Color, Double)] = [("primary", skin.textPrimary, 7), ("secondary", skin.textSecondary, 4.5), ("muted", skin.textTertiary, 3), ("accent", skin.accent, 3)]
                    for (tone, ink, _) in tones {
                        let r = ratio(ink, pane)
                        if r < worst[tone]?.0 ?? 99 { worst[tone] = (r, "\(preset.name) in \(flavor) over \(name)") }
                    }
                    let r = ratio(skin.textPrimary, over(skin.selection, pane))
                    if r < worst["selected"]?.0 ?? 99 { worst["selected"] = (r, "\(preset.name) in \(flavor) over \(name)") }
                }
                let r = ratio(skin.textOnAccent, skin.accent)
                if r < worst["on accent"]?.0 ?? 99 { worst["on accent"] = (r, "\(preset.name) in \(flavor) over \(name)") }
            } } }
            let limits: [String: Double] = ["primary": 7, "secondary": 4.5, "muted": 3, "accent": 3, "selected": 7, "on accent": 4.5]
            for (tone, limit) in limits {
                let w = worst[tone] ?? (0, "nothing")
                Platform.process.writeStandardError("light \(light) \(tone): \(Format.decimal(w.0, places: 2)) (\(w.1))\n")
                p.expect(w.0 >= limit, "light \(light): \(tone) text has contrast \(Format.decimal(w.0, places: 2)), want \(limit) (\(w.1))")
            }
        }
        return p.list
    }

    /// Scrolls the Customize panel until the element `id` is in the window (`height` points tall). The panel builds only
    /// what shows, and with nine themes the flavors and the saved looks start below the fold.
    @MainActor static func reveal(_ tree: ViewTree, _ id: String, height: Double) {
        for _ in 0..<30 {
            let f = tree.frame(ofID: id)
            if let f, f.minY >= 60, f.maxY <= height - 10 { return }
            guard let x = (f ?? tree.frame(ofID: "look-i2s") ?? tree.frame(ofID: "appearance-light"))?.midX else { return }
            _ = tree.scroll(at: Point(x: x, y: height / 2), dy: f.map { $0.minY < 60 ? -90 : 90 } ?? 90)
            tree.update()
        }
    }

    @MainActor static func light(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        // Colours of one's own turn over and come back.
        var own = AppTheme()
        own.backdrop = .solid; own.accentMode = .fixed; own.colors.background = ThemeColor(0x101820); own.colors.accent = ThemeColor(0x4F7CFF)
        let turned = own.lit(true)
        p.expect(turned.isLight && Flavor.of(turned) == nil && turned.colors.accent == own.colors.accent, "own colors do not turn over: \(turned.colors.background)")
        p.expect(AppTheme.luma(turned.colors.background.color.turnedOver()) < 0.2 && !turned.lit(false).isLight, "own colors do not turn back")
        for preset in AppTheme.presets {
            p.expect(preset.lit(!preset.isLight).lit(preset.isLight) == preset, "\(preset.name) turned over and back is another theme")
        }
        // The panel: Light recolors the window in one undo step; System follows the system.
        let store = CustomizeStore(), settings = AppSettings(), themes = ThemeManager(theme: AppTheme())
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library(songs: 40))
        let tree = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts,
                                       customize: store, themes: themes, settings: settings), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        store.isCustomizing = true
        store.tab = .themes
        tree.update()
        let dark = tree.render(background: .black)
        p.expect(tree.click(id: "appearance-light") && themes.theme.isLight, "Light does nothing")
        tree.update()
        p.expect(tree.render(background: .black) != dark, "the light window looks the same")
        reveal(tree, "flavor-forest", height: 780)
        p.expect(tree.click(id: "flavor-forest") && Flavor.of(themes.theme) == .forest && themes.theme.isLight, "a flavor leaves the light side")
        tree.update()
        reveal(tree, "look-tonal", height: 780)
        p.expect(tree.click(id: "look-tonal") && themes.theme.name == "Tonal" && themes.theme.isLight, "a theme leaves the light side")
        store.undoAll(); store.undoAll()
        p.expect(themes.theme.isLight, "undo goes too far")
        store.undoAll()
        p.expect(themes.theme == AppTheme(), "undo does not take Light back")
        // The live app's wiring, on the headless system.
        let system = HeadlessSystemPreferences()
        defer { SystemLook.shared.follow { _ in } }
        SystemLook.shared.follow(system) { if settings.data.matchSystemAppearance { themes.setLight($0.colorScheme == .light, undoable: false) } }
        system.set(SystemPreferences(colorScheme: .light))
        p.expect(!themes.theme.isLight, "follows the system without being asked")
        tree.update()
        reveal(tree, "appearance-system", height: 780)
        p.expect(tree.click(id: "appearance-system") && themes.theme.isLight, "System does not take the system's appearance")
        system.set(SystemPreferences(reduceMotion: true, colorScheme: .dark))
        p.expect(!themes.theme.isLight && SystemLook.shared.reducesMotion(.full), "a change of the system's appearance is missed")
        tree.update()
        p.expect(tree.click(id: "appearance-light") && !settings.data.matchSystemAppearance && themes.theme.isLight, "Light does not end System")
        return p.list
    }

    @MainActor static func mix(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        // Every field, changed by itself, is noticed by exactly one part.
        var base = AppTheme()
        base.style = LookStyle()
        func json(_ t: AppTheme) -> JSON { (try? JSONEncoder().encodeJSON(t)) ?? .null }
        func changed(_ v: JSON) -> [JSON] {
            if let b = v.bool { return [.bool(!b)] }
            if let d = v.double { return [.number(d + 1)] }
            return []
        }
        let start = json(base)
        var fields = 0
        for group in ["", "glass", "style"] {
            guard let keys = (group.isEmpty ? start : start[group])?.object else { p.expect(false, "no \(group) in the theme's JSON"); continue }
            for (key, value) in keys where !["name", "glass", "style"].contains(key) {
                let others = AppTheme.presets.compactMap { t -> JSON? in
                    let j = json(t.lit(true)); return (group.isEmpty ? j : j[group])?[key]
                }
                guard let new = (others + changed(value)).first(where: { $0 != value }) else { p.expect(false, "\(group).\(key): no other value to try"); continue }
                var top = start.object!
                if group.isEmpty { top[key] = new } else { var inner = keys; inner[key] = new; top[group] = .object(inner) }
                let t = ThemeFile.read(["version": 3, "theme": .object(top)]).theme
                p.expect(t != base, "\(group).\(key) did not change")
                let parts = LookPart.allCases.filter { !$0.matches(t, base) }
                p.expect(parts.count == 1, "\(group).\(key) is in \(parts.map(\.rawValue))")
                fields += 1
            }
        }
        p.expect(fields > 40, "only \(fields) fields")
        // Through the panel: Herald's effects and Terminal's type on Tonal, then back.
        let store = CustomizeStore(), settings = AppSettings(), themes = ThemeManager(theme: AppTheme())
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library(songs: 40))
        let tree = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts,
                                       customize: store, themes: themes, settings: settings), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 900))
        store.isCustomizing = true
        store.tab = .mix
        tree.update()
        p.expect(tree.point(ofText: "Custom") == nil && tree.point(ofText: "i2s") != nil, "the untouched theme's parts are not named after it")
        let tonal = AppTheme.presets[2]
        themes.apply(tonal)
        tree.update()
        let before = themes.whole
        for (part, theme) in [("effects", "herald"), ("type", "terminal")] {
            p.expect(tree.click(id: "mix-\(part)-menu"), "no menu for \(part)")
            tree.update()
            p.expect(tree.click(id: "mix-\(part)-\(theme)"), "\(part) does not offer \(theme)")
            tree.dismissAllContextMenus()
            tree.update()
        }
        p.expect(tree.point(ofText: "Herald") != nil && tree.point(ofText: "Terminal") != nil, "the panel does not name what the parts came from")
        p.expect(settings.data.coverInk && settings.data.flipDigits && settings.data.dotNumerals && store.tokens.typeface == .jetBrainsMono, "the parts were not taken")
        p.expect(themes.theme.colors == tonal.colors && themes.theme.radius == tonal.radius && settings.data.playerBarStyle == .centred, "taking a part changed another")
        store.undoAll(); store.undoAll()
        p.expect(themes.whole == before, "two undos do not bring the theme back")
        // All parts of any theme make that theme.
        for t in AppTheme.presets {
            for part in LookPart.allCases { themes.take(part, from: t) }
            var made = themes.whole
            made.name = t.name
            p.expect(made == t, "\(t.name)'s parts together are not \(t.name)")
        }
        return p.list
    }

    @MainActor static func motion(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        defer { Motion.apply(AppSettingsData()) }
        let store = CustomizeStore(), settings = AppSettings(), themes = ThemeManager(theme: AppTheme())
        settings.onChange = { Motion.apply($0) }
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library(songs: 40)), browser = Browser(library: library)
        let tree = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false), browser: browser, fonts: fonts,
                                       customize: store, themes: themes, settings: settings), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1000))
        store.isCustomizing = true
        store.tab = .animations
        tree.update()
        let start = settings.data
        let clicks: [(String, (AppSettingsData) -> Bool)] = [
            ("motion-reduced", { $0.motion == .reduced }), ("page-motion-rise", { $0.pageMotion == .rise }), ("hover-motion-soft", { $0.hoverMotion == .soft }),
            ("press-motion-strong", { $0.pressMotion == .strong }), ("lyrics-highlight-words", { $0.lyricsHighlight == .words }),
            ("lyrics-hover-card", { $0.lyricsHover == .card }), ("lyrics-follow-quick", { $0.lyricsFollow == .quick }),
        ]
        for (id, done) in clicks {
            p.expect(tree.click(id: id) && done(settings.data), "\(id) does nothing")
            tree.update()
        }
        for id in ["slider-motion-speed", "slider-cover-fade", "slider-lyrics-fade"] { p.expect(tree.point(ofID: id) != nil, "no \(id)") }
        let json = (try? JSONEncoder().encode(settings.data)) ?? []
        p.expect(AppSettingsData.decodeLeniently(from: json) == settings.data, "the animation options are not saved")
        for _ in clicks { store.undoAll() }
        p.expect(settings.data == start, "undo does not bring the animations back")
        // Off: an animated change is at its end on the next frame. Speed divides the time.
        settings.data.motion = .off
        p.expect(Animation.easeOut(duration: 1).evaluate(at: 0.001).finished, "off still animates")
        p.expect(!Animation.easeOut(duration: 1).delay(0.5).evaluate(at: 0.2).finished, "off skips a delay")
        settings.data.motion = .full
        settings.data.motionSpeed = 2
        p.expect(Animation.linear(duration: 1).evaluate(at: 0.25).progress == 0.5, "twice the speed is not half the time")
        settings.data.motionSpeed = 1
        settings.data.hoverMotion = .instant
        p.expect(Motion.hover == nil, "an instant hover animates")
        p.expect(PageMotion.slide.transition(move: 0) == .identity && PageMotion.rise.transition(move: 0) != .identity && PageMotion.none.transition(move: 1) == .identity,
                 "page transitions")
        return p.list
    }

    @MainActor static func lyrics(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library(songs: 20))
        let player = Player.preview(library: library, current: 0, position: 2.4, playing: true)
        player.lyrics.apply("[00:00.50]The first line is sung\n[00:02.00]A second one follows after it here\n[00:09.00]And then a third\n", label: "x.lrc")
        player.lyrics.sync(position: 2.4)
        let settings = AppSettings(), size = Size(width: 280, height: 300)
        func tree() -> ViewTree {
            let t = ViewTree(LyricsPanel(player: player).theme(Theme.i2s).environment(\.appSettings, settings).frame(width: size.width, height: size.height),
                             environment: EnvironmentValues())
            t.proposedSize = ProposedViewSize(size)
            return t
        }
        func image(_ t: ViewTree) -> Bitmap { t.render(background: .black) }
        /// The first column with ink between two heights.
        func left(_ b: Bitmap, _ rows: Range<Int>, over: Int) -> Int {
            for x in 2..<b.width { for y in rows where Int(b[x, y].r) + Int(b[x, y].g) + Int(b[x, y].b) > over { return x } }
            return -1
        }
        var seen: [Bitmap] = [], places: [[Point]] = []
        for h in LyricsHighlight.allCases {
            settings.data.lyricsHighlight = h
            let t = tree()
            t.update()
            let b = image(t)
            p.expect(!seen.contains(b), "\(h) looks like another style")
            seen.append(b)
            let points = (0..<3).compactMap { t.point(ofID: "lyric-\($0)") }
            p.expect(points.count == 3, "\(h) lacks lines")
            places.append(points)
            // Nothing stands before the text: the first ink is where the words start.
            if h != .card, let at = points.dropFirst().first {
                let x = left(b, Int(at.y) - 14..<Int(at.y) + 14, over: 330), want = 14 + (h == .step ? 10 : 0)
                p.expect(x >= want - 1 && x <= want + 4, "\(h): the first ink of the sung line is at \(x), want \(want)")
            }
        }
        p.expect(places.allSatisfy { $0 == places[0] }, "a style moves the lines: \(places)")
        // The pointer over another line.
        settings.data.lyricsHighlight = .spotlight
        let t = tree()
        t.update()
        let rest = image(t)
        if let third = t.point(ofID: "lyric-2") {
            for h in LyricsHover.allCases {
                settings.data.lyricsHover = h
                t.pointerMoved(to: Point(x: 5, y: 5)); t.update()
                t.pointerMoved(to: Point(x: 30, y: third.y)); t.update()
                for _ in 0..<40 { _ = t.tick(1.0 / 60) }
                p.expect((image(t) == rest) == (h == .none), "hover \(h) \(h == .none ? "changes" : "changes nothing on") the line")
            }
        }
        // Word by word: brighter from the first word on, whole by the end.
        let parts = ["one", "two", "three"]
        p.expect(SungWords.strengths(parts, at: 0) == [0, 0, 0] && SungWords.strengths(parts, at: 1).allSatisfy { $0 > 0.999 }, "words at the ends")
        let half = SungWords.strengths(parts, at: 0.5)
        p.expect(half[0] == 1 && half[0] >= half[1] && half[1] > half[2], "words in the middle: \(half)")
        p.expect(SungWords.duration("a short line", until: 0.5) < 0.5 && SungWords.duration("a short line", until: 60) < 3, "a line's length")
        return p.list
    }
}
