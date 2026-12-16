// Self-tests and screens of the Customize studio: what an edit costs (view bodies), the studio's
// controls on the real window, the new style properties on screen, the theme creator and its
// library, and theme.json's migration. All in memory, headless.
import Polymer

enum StudioSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("customize-perf", description: "A style edit, a hover, a selection and a scale re-evaluate only the views that show them") { perf(fonts) },
            AppSelfTest("customize-studio", description: "Studio: section reset, eye, search, gradient, radius, letter spacing and shadow on screen") { studio(fonts) },
            AppSelfTest("customize-theme", description: "Theme creator: presets, edits with undo, save, duplicate, rename, delete, tint, the Theme tab") { themeCreator(fonts) },
            AppSelfTest("customize-undo-studio", description: "⌘Z and ⇧⌘Z while customizing undo and redo style and theme edits in the order they were made") { undo(fonts) },
            AppSelfTest("customize-theme-file", description: "theme.json keeps the saved themes; an older bare theme.json migrates; theme JSON import") { themeFile() },
        ]
    }

    /// Body evaluations per step, averaged over `n`; `top` gets the most evaluated views.
    @MainActor static func bodies(_ tree: ViewTree, _ n: Int, top: inout String, _ step: (Int) -> Void) -> Int {
        let b0 = tree.bodyEvaluations
        tree.bodyLog = []
        for i in 0..<n {
            step(i)
            tree.update()
            _ = tree.render(background: Theme.i2s.colors.background)
        }
        var counts: [String: Int] = [:]
        for name in tree.bodyLog ?? [] { counts[name, default: 0] += 1 }
        tree.bodyLog = nil
        top = counts.sorted { $0.value > $1.value }.prefix(8).map { "\($0.value / n) \($0.key.prefix(50))" }.joined(separator: ", ")
        return (tree.bodyEvaluations - b0) / n
    }

    /// The main window on `store` and a theme manager of its own (the studio edits the newest).
    @MainActor static func window(_ fonts: UIFonts, _ store: CustomizeStore, themes: ThemeManager) -> ViewTree {
        let lib = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3))
        let tree = ViewTree(MainWindow(player: Player(library: lib, outputEnabled: false), browser: Browser(library: lib), fonts: fonts,
                                       customize: store, themes: themes), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        _ = tree.render(background: Theme.i2s.colors.background)
        return tree
    }

    // MARK: Undo

    @MainActor static func undo(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let themes = ThemeManager(theme: AppTheme())
        let tree = window(fonts, store, themes: themes)
        let commands = CommandRegistry()
        store.register(in: commands)
        @discardableResult func key(_ k: String) -> Bool { commands.handleKeyPress(KeyPress(k)!) }
        store.isCustomizing = true
        tree.update()
        store.edit([.playerTitle]) { $0.sizeScale = 1.2 }
        themes.edit { $0.radius = 7 }
        store.edit([.statusBar]) { $0.fillOpacity = 0.5 }
        func state() -> String { "title \(store.style(.playerTitle).sizeScale ?? 1), radius \(themes.theme.radius), status \(store.style(.statusBar).fillOpacity ?? 0)" }
        key("cmd+z")
        p.expect(store.style(.statusBar).isEmpty && themes.theme.radius == 7, "first ⌘Z: \(state())")
        key("cmd+z")
        p.expect(themes.theme.radius == AppTheme().radius && store.style(.playerTitle).sizeScale == 1.2, "second ⌘Z undoes the theme: \(state())")
        key("cmd+shift+z")
        p.expect(themes.theme.radius == 7 && store.style(.statusBar).isEmpty, "⇧⌘Z redoes the theme: \(state())")
        key("cmd+z"); key("cmd+z")
        p.expect(store.style(.playerTitle).isEmpty && !store.canUndoAll, "everything undone: \(state())")
        // Not customizing, ⌘Z is left alone.
        store.edit([.playerTitle]) { $0.sizeScale = 1.1 }
        store.isCustomizing = true
        store.engine.select(CustomElement.playerTitle.rawValue)
        // Parts keep their layout place: the arrows are not taken and move nothing.
        p.expect(!key("down") && store.customization(.playerTitle).offset == .zero,
                 "the arrows moved the selection: \(store.customization(.playerTitle).offset)")
        p.expect(key("escape") && !store.isCustomizing, "Escape did not leave customize mode")
        p.expect(!key("cmd+z") && store.style(.playerTitle).sizeScale == 1.1, "⌘Z outside customize changed styles")
        return p.list
    }

    // MARK: Perf

    @MainActor static func perf(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let themes = ThemeManager(theme: AppTheme())
        let tree = window(fonts, store, themes: themes)
        var top = ""
        func log(_ label: String, _ n: Int) { Platform.process.writeStandardError("perf \(label): \(n) bodies: \(top)\n") }
        // Not customizing: an edit re-evaluates the edited element (and the table, which reads its columns).
        let style = bodies(tree, 10, top: &top) { i in store.edit([.nowPlayingTitle], coalesce: "size") { $0.sizeScale = 1 + Double(i + 1) * 0.02 } }
        log("style edit", style)
        p.expect(style <= 12, "a text style edit re-evaluated \(style) view bodies (limit 12): \(top)")
        let panel = bodies(tree, 10, top: &top) { i in store.edit([.statusBar], coalesce: "fill") { $0.fill = 0x7961DE; $0.fillOpacity = 0.2 + Double(i) * 0.05 } }
        log("panel edit", panel)
        p.expect(panel <= 12, "a panel style edit re-evaluated \(panel) view bodies (limit 12): \(top)")
        // The track table reads only its columns: a style edit elsewhere leaves it alone.
        tree.bodyLog = []
        store.edit([.statusBar]) { $0.fillOpacity = 0.9 }
        tree.update()
        let table = (tree.bodyLog ?? []).filter { $0.hasPrefix("TrackTable") || $0.hasPrefix("PolymerTable") }
        tree.bodyLog = nil
        p.expect(table.isEmpty, "a style edit re-evaluated the track table: \(table)")
        // Customizing: hover outlines and the studio's tab follow only what changed.
        store.isCustomizing = true
        tree.update()
        let a = tree.point(ofID: "playerTitle"), b = tree.point(ofID: "statusText")
        p.expect(a != nil && b != nil, "player title or status text not found")
        if let a, let b {
            let hover = bodies(tree, 10, top: &top) { i in tree.pointerMoved(to: i % 2 == 0 ? a : b) }
            log("hover", hover)
            p.expect(hover <= 20, "hovering parts while customizing re-evaluated \(hover) view bodies (limit 20): \(top)")
        }
        let keys = [CustomElement.playerTitle, .statusText, .libraryTitle, .nowPlayingTitle]
        let select = bodies(tree, 8, top: &top) { i in store.engine.select(keys[i % keys.count].rawValue) }
        log("select", select)
        p.expect(select <= 70, "selecting a part re-evaluated \(select) view bodies (limit 70: the two outlines and the Style tab): \(top)")
        let drag = bodies(tree, 10, top: &top) { i in store.edit(coalesce: "tracking") { $0.tracking = Double(i + 1) * 0.1 } }
        log("studio slider", drag)
        p.expect(drag <= 45, "a studio slider step re-evaluated \(drag) view bodies (limit 45: the part and the Style tab): \(top)")
        let scale = bodies(tree, 10, top: &top) { i in store.place([.statusText], coalesce: "scale") { $0.scale = 1 + Double(i + 1) * 0.02 } }
        log("scale", scale)
        p.expect(scale <= 30, "scaling one part re-evaluated \(scale) view bodies (limit 30): \(top)")
        store.tab = .theme
        tree.update()
        let theme = bodies(tree, 6, top: &top) { i in themes.edit(coalesce: "veil") { $0.glass.backdropVeil = 0.3 + Double(i) * 0.05 } }
        log("theme backdrop slider", theme)
        p.expect(theme <= 40, "a backdrop slider step re-evaluated \(theme) view bodies (limit 40: the backdrop and the Theme tab): \(top)")
        return p.list
    }

    // MARK: Studio

    @MainActor static func studio(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store, themes: ThemeManager(theme: AppTheme()))
        let plain = CustomizeSelfTests.render(tree)

        // Section reset clears only its section.
        store.reveal(.statusBar)
        store.edit { $0.fill = 0x2FB5A8; $0.radius = 8; $0.border = 0xFFFFFF; $0.depth = 2 }
        store.edit { $0.setGradient(0xE0475B) }
        p.expect(store.style(.statusBar).fill == nil && store.style(.statusBar).gradientFrom == 0x2FB5A8, "a gradient does not take over the fill")
        let styled = CustomizeSelfTests.render(tree)
        p.expect(styled != plain, "fill, gradient, radius, border and depth change nothing on screen")
        p.expect(tree.click(id: "reset-fill"), "no Reset on the fill section")
        let s = store.style(.statusBar)
        p.expect(s.fill == nil && s.gradient == nil && s.radius == nil && s.border == 0xFFFFFF && s.depth == 2, "fill reset left \(s)")
        store.undo()
        p.expect(store.style(.statusBar).gradient == 0xE0475B, "a section reset is not one undo step")

        // Gradient and radius each reach the screen.
        store.edit { $0.setGradient(nil) }
        p.expect(store.style(.statusBar).fill == 0x2FB5A8 && store.style(.statusBar).gradientFrom == nil, "removing the gradient loses the fill")
        let noGradient = CustomizeSelfTests.render(tree)
        store.edit { $0.setGradient(0xE0475B) }
        p.expect(CustomizeSelfTests.render(tree) != noGradient, "the gradient changes nothing on screen")
        // A glass panel's gradient lies over the glass at its own strength (it was dimmed under it).
        store.edit { $0.setGradient(nil); $0.fill = 0xFF2020; $0.fillOpacity = 1; $0.setGradient(0xFF2020) }
        if let c = tree.point(ofID: "statusBar") {
            let image = CustomizeSelfTests.render(tree), k = Double(image.width) / 1240
            let px = image[Int(c.x * k) - 300, Int(c.y * k)]
            p.expect(px.r > 240 && px.g < 50, "the status bar's opaque red gradient shows as \(px.r),\(px.g),\(px.b) (dimmed by the glass)")
        } else {
            p.expect(false, "no status bar")
        }
        // A controls element's tint colours its icons at rest.
        func reddest(_ id: String) -> Int {
            guard let c = tree.point(ofID: id) else { return -1 }
            let image = CustomizeSelfTests.render(tree), k = Double(image.width) / 1240
            var best = 0
            for y in Int((c.y - 10) * k)...Int((c.y + 10) * k) { for x in Int((c.x - 10) * k)...Int((c.x + 10) * k) {
                let px = image[x, y]; best = max(best, Int(px.r) - Int(px.g))
            } }
            return best
        }
        let untinted = reddest("next")
        store.edit([.transportButtons]) { $0.color = 0xFF2020 }
        let tinted = reddest("next")
        p.expect(untinted < 30 && tinted > 150, "the transport tint does not reach the Next icon (\(untinted) -> \(tinted))")
        store.edit([.transportButtons]) { $0.color = nil }
        store.reveal(.statusBar)
        store.edit { $0.radius = nil }
        let square = CustomizeSelfTests.render(tree)
        store.edit { $0.radius = 12 }
        p.expect(CustomizeSelfTests.render(tree) != square, "the corner radius changes nothing on screen")

        // Letter spacing and the legibility shadow on a text.
        store.reveal(.libraryTitle)
        let before = CustomizeSelfTests.render(tree)
        store.edit { $0.tracking = 2 }
        let spaced = CustomizeSelfTests.render(tree)
        p.expect(spaced != before, "letter spacing changes nothing on screen")
        store.edit { $0.shadow = true }
        p.expect(CustomizeSelfTests.render(tree) != spaced, "the legibility shadow changes nothing on screen")

        // The eye hides and shows; panes hide through the layout.
        store.tab = .elements
        tree.update()
        p.expect(tree.click(id: "show-browsePanel") && store.layout.hidden.contains(.browse), "the eye does not hide the browse pane")
        tree.update()
        p.expect(tree.click(id: "show-browsePanel") && !store.layout.hidden.contains(.browse), "the eye does not show it again")

        // Search: matches by label, name and group; Return reveals the first.
        p.expect(CustomElement.search("title").contains(.playerTitle) && CustomElement.search("EQUALIZER").contains(.eqGraph)
                 && CustomElement.search("zzz").isEmpty, "search gives \(CustomElement.search("title").map(\.rawValue))")
        store.search = "zzz"
        tree.update()
        p.expect(tree.elementTree.contains("No element matches"), "no message for a search without results")
        store.search = ""

        // Every tab draws with its parts.
        for (tab, id) in [(InspectorTab.style, "slider-scale"), (.elements, "layer-playerBar"), (.theme, "theme-swatches"),
                          (.window, "slider-gap"), (.files, "workspace-name")] {
            store.tab = tab
            tree.update()
            p.expect(tree.point(ofID: id) != nil, "the \(tab.title) tab lacks \(id)")
        }
        return p.list
    }

    // MARK: Theme

    @MainActor static func themeCreator(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let m = ThemeManager(theme: AppTheme())
        // Edits: a slider drag is one undo step.
        for v in [0.3, 0.32, 0.35] { m.edit(coalesce: "panel") { $0.glass.panelOpacity = v } }
        m.endGesture()
        m.edit { $0.colors.accent = ThemeColor(0x4F7CFF) }
        m.undo()
        p.expect(m.theme.colors.accent == AppTheme().colors.accent && m.theme.glass.panelOpacity == 0.35, "undo of the accent gives \(m.theme.colors.accent)")
        m.undo()
        p.expect(m.theme == AppTheme() && !m.canUndo, "the drag is not one undo step")
        m.redo(); m.redo()
        p.expect(m.theme.colors.accent.hex == 0x4F7CFF, "redo gives \(m.theme.colors.accent)")

        // Presets, save, duplicate, rename, delete.
        m.apply(AppTheme.presets[2])
        p.expect(m.theme.name == "Midnight" && m.theme.accentMode == .fixed, "preset not applied: \(m.theme.name)")
        m.edit { $0.radius = 4 }
        m.saveCurrent()
        p.expect(m.saved.map(\.name) == ["Midnight"] && m.saved[0].radius == 4, "save gives \(m.saved.map(\.name))")
        m.duplicateCurrent()
        p.expect(m.theme.name == "Midnight copy" && m.saved.map(\.name) == ["Midnight", "Midnight copy"], "duplicate gives \(m.saved.map(\.name))")
        m.renameCurrent("Night")
        p.expect(m.theme.name == "Night" && m.saved.map(\.name) == ["Midnight", "Night"], "rename gives \(m.saved.map(\.name))")
        m.renameCurrent("Midnight")
        p.expect(m.theme.name == "Midnight 2", "renaming onto a taken name gives \(m.theme.name)")
        m.deleteSaved("Midnight 2")
        p.expect(m.saved.map(\.name) == ["Midnight"], "delete gives \(m.saved.map(\.name))")

        // The glass tint takes the accent.
        var tinted = AppTheme()
        tinted.accentMode = .fixed
        tinted.colors.accent = ThemeColor(0xFF0000)
        tinted.glass.coverTint = 0.2
        let skin = tinted.resolved(coverAccent: nil, tokens: DesignTokens())
        p.expect(abs(skin.glassTint.red - 0.2) < 0.01 && skin.glassTint.green == 0, "tint gives \(skin.glassTint)")
        p.expect(Skin.stock.glassTint == .black, "the design's glass is not black")

        // The Theme tab on the window: a control edits, the header's undo undoes the theme edit.
        let store = CustomizeStore()
        let themes = ThemeManager(theme: AppTheme())
        let tree = window(fonts, store, themes: themes)
        store.isCustomizing = true
        tree.update()
        p.expect(tree.click(id: "seg-Theme") && store.tab == .theme, "no Theme tab")
        tree.update()
        let art = CustomizeSelfTests.render(tree)
        p.expect(tree.click(id: "seg-solid") && themes.theme.backdrop == .solid, "the backdrop control does not edit the theme")
        p.expect(CustomizeSelfTests.render(tree) != art || themes.artworkImage == nil, "the backdrop edit changes nothing")
        p.expect(tree.click(id: "customize-undo") && themes.theme.backdrop == .art, "undo on the Theme tab does not undo the theme edit")
        p.expect(tree.click(id: "button-Save") && themes.saved.count == 1, "Save does not add the theme to the library")
        return p.list
    }

    @MainActor static func themeFile() -> [String] {
        var p = MusicSelfTests.Problems()
        let fs = InMemoryFileSystem()
        // An older theme.json: the bare theme.
        var old = AppTheme()
        old.name = "Mine"
        old.backdrop = .solid
        guard let json = try? JSONEncoder().encodeJSON(old) else { return ["theme does not encode"] }
        try? fs.createDirectory("/d")
        try? fs.writeAtomically(Array(json.pretty.utf8), to: "/d/theme.json")
        let m = ThemeManager(folder: "/d", files: fs)
        p.expect(m.theme == old && m.saved.isEmpty, "the bare theme.json reads as \(m.theme.name)")
        m.saveCurrent()
        m.edit { $0.glass.coverTint = 0.1 }
        m.saveNow()
        let back = ThemeManager(folder: "/d", files: fs)
        p.expect(back.theme == m.theme && back.saved == m.saved && back.saved.first?.name == "Mine", "theme.json does not keep the library")
        let text = (try? fs.read("/d/theme.json")).map { String(decoding: $0, as: UTF8.self) } ?? ""
        p.expect(text.contains("\"version\"") && text.contains("\"saved\""), "theme.json not in the library shape")

        // Import: one theme, and a whole theme.json; a broken one is refused.
        var other = AppTheme()
        other.name = "Imported"
        other.radius = 3
        let fresh = ThemeManager(theme: AppTheme())
        p.expect(fresh.importJSON((try? JSONEncoder().encodeJSON(other)) ?? .null) == nil && fresh.theme == other, "a theme file does not import")
        p.expect(fresh.importJSON(ThemeFile.json(theme: old, saved: [old, other])) == nil && fresh.theme == old
                 && fresh.saved.map(\.name) == ["Mine", "Imported"], "a theme.json read gives \(fresh.saved.map(\.name))")
        p.expect(fresh.importJSON(.string("x")) != nil, "a non-object imports")
        // Lenient: a bad colour keeps the rest.
        let lenient = ThemeFile.read(Array(#"{"version":2,"theme":{"name":"L","radius":2,"colors":{"accent":"nope"}},"saved":[1]}"#.utf8))
        p.expect(lenient.theme.name == "L" && lenient.theme.radius == 2 && lenient.theme.colors.accent == AppTheme().colors.accent && lenient.saved.isEmpty,
                 "lenient read gives \(lenient.theme.name)")
        return p.list
    }
}

extension CustomizeScreens {
    /// The studio's screens (`studio-*`), on the 400-song library.
    @MainActor static func registerStudio(in screens: ScreenRegistry, fonts: UIFonts) {
        let size = Size(width: 1240, height: 780)
        func window(_ store: CustomizeStore, theme: AppTheme = AppTheme(), playing: Bool = false) -> MainWindow {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
            let player = playing ? Player.preview(library: library, current: 0, position: 2, playing: true) : Player(library: library, outputEnabled: false)
            let themes = ThemeManager(theme: theme)
            themes.ingestNow(key: player.current?.coverKey)
            return MainWindow(player: player, browser: Browser(library: library), fonts: fonts, customize: store, themes: themes)
        }
        func store(_ tab: InspectorTab, _ select: [CustomElement] = [], search: String = "", _ edit: (CustomizeStore) -> Void = { _ in }) -> CustomizeStore {
            let s = CustomizeStore()
            s.isCustomizing = true
            for (i, e) in select.enumerated() { s.engine.select(e.rawValue, modifiers: i == 0 ? [] : .shift) }
            edit(s)
            s.tab = tab
            s.search = search
            return s
        }
        screens.register(name: "studio-style-text", description: "Studio, Style tab: the track title in Inter bold, spaced, with the legibility shadow", defaultSize: size) {
            window(store(.style, [.nowPlayingTitle]) { $0.edit { s in s.font = .inter; s.weight = .bold; s.tracking = 1.5; s.shadow = true; s.sizeScale = 1.3 } })
        }
        screens.register(name: "studio-style-panel", description: "Studio, Style tab: the status bar with a gradient, radius and a top border", defaultSize: size) {
            window(store(.style, [.statusBar]) { $0.edit { s in s.gradientFrom = 0x2C1737; s.gradient = 0x7961DE; s.gradientAxis = .horizontal; s.fillOpacity = 0.8; s.radius = 6; s.border = 0x7961DE; s.borderSides = [.top] } })
        }
        screens.register(name: "studio-multi", description: "Studio: three parts selected, one edit reaching all", defaultSize: size) {
            window(store(.style, [.playerTitle, .libraryTitle, .statusText]) { $0.edit { s in s.color = 0xE3B341 } })
        }
        screens.register(name: "studio-elements", description: "Studio, Elements tab: columns and parts, the status text hidden", defaultSize: size) {
            window(store(.elements, [.libraryTitle]) { $0.hide(.statusText) })
        }
        screens.register(name: "studio-search", description: "Studio: searching \"title\"", defaultSize: size) {
            window(store(.style, search: "title"))
        }
        screens.register(name: "studio-theme", description: "Studio, Theme tab: the Midnight preset over the playing cover", defaultSize: size) {
            window(store(.theme), theme: AppTheme.presets[2], playing: true)
        }
        screens.register(name: "studio-theme-glass", description: "Studio, Theme tab: the Clear Glass preset, cover tint, playing", defaultSize: size) {
            window(store(.theme), theme: AppTheme.presets[4], playing: true)
        }
        screens.register(name: "studio-window", description: "Studio, Window tab: tokens, icons, buttons, window buttons, table", defaultSize: size) {
            window(store(.window))
        }
        screens.register(name: "studio-files", description: "Studio, Files tab: workspaces, style and theme files", defaultSize: size) {
            window(store(.files) { $0.saveWorkspace("Night") })
        }
    }
}
