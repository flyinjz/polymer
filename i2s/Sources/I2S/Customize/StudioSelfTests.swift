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
    @MainActor static func window(_ fonts: UIFonts, _ store: CustomizeStore, themes: ThemeManager, settings: AppSettings = AppSettings()) -> ViewTree {
        let lib = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3))
        let tree = ViewTree(MainWindow(player: Player(library: lib, outputEnabled: false), browser: Browser(library: lib), fonts: fonts,
                                       customize: store, themes: themes, settings: settings), environment: EnvironmentValues())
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
        store.edit([.playerTitle]) { $0.tracking = 1.2 }
        themes.edit { $0.radius = 7 }
        store.edit([.statusBar]) { $0.fillOpacity = 0.5 }
        func state() -> String { "title \(store.style(.playerTitle).tracking ?? 0), radius \(themes.theme.radius), status \(store.style(.statusBar).fillOpacity ?? 0)" }
        key("cmd+z")
        p.expect(store.style(.statusBar).isEmpty && themes.theme.radius == 7, "first ⌘Z: \(state())")
        key("cmd+z")
        p.expect(themes.theme.radius == AppTheme().radius && store.style(.playerTitle).tracking == 1.2, "second ⌘Z undoes the theme: \(state())")
        key("cmd+shift+z")
        p.expect(themes.theme.radius == 7 && store.style(.statusBar).isEmpty, "⇧⌘Z redoes the theme: \(state())")
        key("cmd+z"); key("cmd+z")
        p.expect(store.style(.playerTitle).isEmpty && !store.canUndoAll, "everything undone: \(state())")
        // Not customizing, ⌘Z is left alone.
        store.edit([.playerTitle]) { $0.tracking = 1.1 }
        store.isCustomizing = true
        store.engine.select(CustomElement.playerTitle.rawValue)
        tree.update()
        // Parts keep their layout place: the arrows are not taken and move nothing.
        p.expect(!key("down") && store.customization(.playerTitle).offset == .zero,
                 "the arrows moved the selection: \(store.customization(.playerTitle).offset)")
        p.expect(key("escape") && store.isCustomizing && store.engine.selection.isEmpty, "the first Escape does not just close the part's sheet")
        p.expect(key("escape") && !store.isCustomizing, "Escape did not leave customize mode")
        p.expect(!key("cmd+z") && store.style(.playerTitle).tracking == 1.1, "⌘Z outside customize changed styles")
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
        let style = bodies(tree, 10, top: &top) { i in store.edit([.nowPlayingTitle], coalesce: "tracking") { $0.tracking = Double(i + 1) * 0.2 } }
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
        p.expect(select <= 260, "selecting a part re-evaluated \(select) view bodies (limit 260: the two outlines and the sheet, rebuilt for the new part's options): \(top)")
        let drag = bodies(tree, 10, top: &top) { i in store.edit(coalesce: "tracking") { $0.tracking = Double(i + 1) * 0.1 } }
        log("studio slider", drag)
        p.expect(drag <= 55, "a studio slider step re-evaluated \(drag) view bodies (limit 55: the part and the sheet's changed controls): \(top)")
        let scale = bodies(tree, 10, top: &top) { i in store.place([.statusText], coalesce: "scale") { $0.scale = 1 + Double(i + 1) * 0.02 } }
        log("scale", scale)
        p.expect(scale <= 50, "scaling one part re-evaluated \(scale) view bodies (limit 50: the part, the panel's size readout and the quick bar's buttons): \(top)")
        store.engine.clearSelection()
        store.tab = .style
        tree.update()
        let theme = bodies(tree, 6, top: &top) { i in themes.edit(coalesce: "veil") { $0.glass.backdropVeil = 0.3 + Double(i) * 0.05 } }
        log("theme backdrop slider", theme)
        p.expect(theme <= 90, "a backdrop slider step re-evaluated \(theme) view bodies (limit 90: the backdrop and the Look panel's tiles and dots, drawn in the theme): \(top)")
        return p.list
    }

    // MARK: Studio

    @MainActor static func studio(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let settings = AppSettings()
        let tree = window(fonts, store, themes: ThemeManager(theme: AppTheme()), settings: settings)
        let plain = CustomizeSelfTests.render(tree)

        // Section reset clears only its section.
        store.reveal(.statusBar)
        store.edit { $0.fill = 0x2FB5A8; $0.fillOpacity = 0.5; $0.border = .accent; $0.padding = 4 }
        let styled = CustomizeSelfTests.render(tree)
        p.expect(styled != plain, "fill, border and padding change nothing on screen")
        store.isCustomizing = true
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1400))
        tree.update()
        p.expect(tree.click(id: "fold-part-fine"), "no Fine-tune for the status bar")
        tree.update()
        p.expect(tree.click(id: "reset-fill"), "no reset on Fine-tune's Fill")
        let s = store.style(.statusBar)
        p.expect(s.fill == nil && s.fillOpacity == nil && s.border == .accent && s.padding == 4, "fill reset left \(s)")
        store.undo()
        p.expect(store.style(.statusBar).fill == 0x2FB5A8, "a section reset is not one undo step")
        p.expect(tree.click(id: "side-top") && store.style(.statusBar).borderSides == [.trailing, .bottom, .leading], "the Top side does not toggle (\(String(describing: store.style(.statusBar).borderSides)))")
        store.undo()
        p.expect(tree.click(id: "toggle-scan-progress") && !settings.data.statusBarShowScanProgress, "the status bar's sheet does not edit its setting")
        settings.data.statusBarShowScanProgress = true
        store.isCustomizing = false
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        tree.update()

        // A fill only tints the glass: even asked for full strength it stays at most half.
        store.edit { $0.fill = 0xFF2020; $0.fillOpacity = 1 }
        if let c = tree.point(ofID: "statusBar") {
            let image = CustomizeSelfTests.render(tree), k = Double(image.width) / 1240
            let px = image[Int(c.x * k) - 300, Int(c.y * k)]
            p.expect(px.r > 60 && px.r < 230 && px.g < 60, "the status bar's red fill shows as \(px.r),\(px.g),\(px.b) (it should tint, not cover, the glass)")
        } else {
            p.expect(false, "no status bar")
        }
        // A controls element set to the accent colours its icons at rest.
        let red = ThemeManager(theme: { var t = AppTheme(); t.accentMode = .fixed; t.colors.accent.hex = 0xFF2020; return t }())
        let redTree = window(fonts, store, themes: red)
        func reddestIn(_ t: ViewTree, _ id: String) -> Int {
            guard let c = t.point(ofID: id) else { return -1 }
            let image = CustomizeSelfTests.render(t), k = Double(image.width) / 1240
            var best = 0
            for y in Int((c.y - 10) * k)...Int((c.y + 10) * k) { for x in Int((c.x - 10) * k)...Int((c.x + 10) * k) {
                let px = image[x, y]; best = max(best, Int(px.r) - Int(px.g))
            } }
            return best
        }
        let untinted = reddestIn(redTree, "next")
        store.edit([.transportButtons]) { $0.tone = .accent }
        let tinted = reddestIn(redTree, "next")
        p.expect(tinted > untinted + 100, "the transport accent does not reach the Next icon (\(untinted) -> \(tinted))")
        store.edit([.transportButtons]) { $0.tone = nil }

        // Letter spacing and the legibility shadow on a text.
        store.reveal(.libraryTitle)
        let before = CustomizeSelfTests.render(tree)
        store.edit { $0.tracking = 2 }
        let spaced = CustomizeSelfTests.render(tree)
        p.expect(spaced != before, "letter spacing changes nothing on screen")
        store.edit { $0.shadow = true }
        p.expect(CustomizeSelfTests.render(tree) != spaced, "the legibility shadow changes nothing on screen")

        // The eye hides and shows; panes hide through the layout.
        store.engine.clearSelection()
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1400))
        tree.update()
        p.expect(tree.click(id: "tab-layout"), "no Layout tab in the Look panel")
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

        tree.dismissAllContextMenus()

        // Every fold of Fine-tune opens on its controls.
        store.tab = .style
        tree.update()
        p.expect(tree.click(id: "fold-fine"), "no Fine-tune in the Look panel")
        tree.update()
        for (fold, id) in [("fine-colours", "seg-solid"), ("fine-buttons", "button-fill-solid"), ("fine-window", "toggle-system-frame"),
                           ("fine-icons", "icon-pack-menu")] {
            p.expect(tree.click(id: "fold-\(fold)"), "no \(fold) fold")
            tree.update()
            p.expect(tree.point(ofID: id) != nil, "the \(fold) fold lacks \(id)")
            _ = tree.click(id: "fold-\(fold)")
            tree.update()
        }
        store.tab = .looks
        tree.update()
        p.expect(tree.click(id: "fold-fine-files"), "no Setups and files")
        tree.update()
        p.expect(tree.point(ofID: "workspace-name") != nil, "Setups and files lacks a name field")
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

        // A look brings its type, spacing and controls; one undo takes everything back.
        let styles = CustomizeStore(), settings = AppSettings(), looks = ThemeManager(theme: AppTheme())
        styles.link(themes: looks, settings: settings)
        styles.setTokens { $0.gap = 11 }
        settings.data.density = .compact
        let before = (theme: looks.theme, tokens: styles.tokens, settings: settings.data)
        for look in AppTheme.presets {
            looks.apply(look)
            p.expect(LookStyle(tokens: styles.tokens, settings: settings.data) == look.style, "\(look.name) does not set its style")
            p.expect(looks.theme.sameTheme(as: look), "\(look.name) is not applied")
            looks.undo()
            p.expect(looks.theme == before.theme && styles.tokens == before.tokens && settings.data == before.settings,
                     "one undo does not take \(look.name) back")
            looks.redo()
            p.expect(LookStyle(tokens: styles.tokens, settings: settings.data) == look.style, "redo of \(look.name) loses its style")
            looks.undo()
            let read = ThemeFile.read(ThemeFile.json(theme: look, saved: [look]))
            p.expect(read.theme == look && read.saved == [look], "\(look.name) changes when saved and read back")
        }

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
        store.tab = .style
        tree.update()
        let art = CustomizeSelfTests.render(tree)
        p.expect(tree.click(id: "surface-solid") && themes.theme.backdrop == .solid, "the Surface dial does not edit the theme")
        p.expect(CustomizeSelfTests.render(tree) != art || themes.artworkImage == nil, "the backdrop edit changes nothing")
        p.expect(tree.click(id: "customize-undo") && themes.theme.backdrop == .art, "the panel's undo does not undo the theme edit")
        store.tab = .looks
        tree.update()
        p.expect(tree.click(id: "look-menu") && tree.hasOpenContextMenu, "no Look menu")
        p.expect(tree.click(text: "Save as New Look") && themes.saved.count == 1, "Save as New Look does not add the look: \(themes.saved.map(\.name))")
        tree.dismissAllContextMenus()
        tree.update()
        p.expect(tree.point(ofID: "look-i2s-copy") != nil, "the saved look has no tile")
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
            window(store(.style, [.nowPlayingTitle]) { $0.edit { s in s.font = .inter; s.weight = .bold; s.tracking = 1.5; s.shadow = true } })
        }
        screens.register(name: "studio-style-panel", description: "Studio, Style tab: the status bar with a tinted fill and a top accent line", defaultSize: size) {
            window(store(.style, [.statusBar]) { $0.edit { s in s.fill = 0x7961DE; s.fillOpacity = 0.3; s.border = .accent; s.borderSides = [.top] } })
        }
        screens.register(name: "studio-multi", description: "Studio: three parts selected, one edit reaching all", defaultSize: size) {
            window(store(.style, [.playerTitle, .libraryTitle, .statusText]) { $0.edit { s in s.tone = .accent } })
        }
        screens.register(name: "studio-elements", description: "Studio, Layout tab: columns and parts, the status text hidden", defaultSize: size) {
            window(store(.layout, [.libraryTitle]) { $0.hide(.statusText) })
        }
        screens.register(name: "studio-search", description: "Studio: searching \"title\"", defaultSize: size) {
            window(store(.style, search: "title"))
        }
        screens.register(name: "studio-theme", description: "Studio, Looks tab: the Midnight preset over the playing cover", defaultSize: size) {
            window(store(.looks), theme: AppTheme.presets[2], playing: true)
        }
        screens.register(name: "studio-theme-glass", description: "Studio, Looks tab: the Clear Glass preset, cover tint, playing", defaultSize: size) {
            window(store(.looks), theme: AppTheme.presets[4], playing: true)
        }
        screens.register(name: "studio-window", description: "Studio, Style tab: the dials", defaultSize: size) {
            window(store(.style))
        }
        screens.register(name: "studio-files", description: "Studio, Looks tab with a saved setup", defaultSize: size) {
            window(store(.looks) { $0.saveWorkspace("Night") })
        }
    }
}
