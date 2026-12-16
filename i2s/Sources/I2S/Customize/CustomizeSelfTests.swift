// Customize self-tests (`I2S --self-test customize-*`) and the stores behind the `main-customize*`
// and `main-layout` screens. All in memory: no real folder is read or written, no window opens.
import Polymer

enum CustomizeScreens {
    /// Customizing, the track title (now playing card) selected or nothing.
    @MainActor static func store(selected: Bool) -> CustomizeStore {
        let s = CustomizeStore()
        s.isCustomizing = true
        if selected { s.engine.select(CustomElement.nowPlayingTitle.rawValue) }
        return s
    }

    /// Four columns as in Tests/Reference/main-layout.png.
    @MainActor static func layoutStore() -> CustomizeStore {
        let s = CustomizeStore()
        s.setLayout(layoutFour)
        return s
    }

    static let layoutFour = PaneLayout(columns: [
        PaneColumn(panes: [.nowPlaying], width: 288),
        PaneColumn(panes: [.browse], width: 288),
        PaneColumn(panes: [.library]),
        PaneColumn(panes: [.lyrics, .playlists], width: 272),
    ])
}

enum CustomizeSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("customize-style", description: "A text and a panel style reach the screen; tokens change the gap") { style(fonts) },
            AppSelfTest("customize-undo", description: "Edits undo and redo; a slider drag is one step") { undo() },
            AppSelfTest("customize-workspace", description: "Workspaces save and apply; exporting, importing and the file round trip") { workspace() },
            AppSelfTest("customize-import", description: "meimei's customize.v2 imports leniently; unknown entries are skipped") { importing() },
            AppSelfTest("customize-hidden", description: "A hidden element is not drawn; a hidden pane leaves the layout") { hidden(fonts) },
            AppSelfTest("customize-panes", description: "Pane frames, resize snapping and limits, dropping a pane in a new column, seamless zero-gap borders") { panes(fonts) },
            AppSelfTest("customize-snap", description: "Dragging a pane previews its snapped grid slot and lands on the grid; panels never free-move") { snap(fonts) },
            AppSelfTest("customize-element-fixed", description: "Text, controls and covers keep their layout place: no free drags, nudges or saved offsets") { fixedElements(fonts) },
            AppSelfTest("customize-mode", description: "The brush toggles Customize; click, ⇧-click, right-click menu, Done") { mode(fonts) },
            AppSelfTest("customize-sheet", description: "The part's sheet sits beside it, slides off a covered part the pointer rests on, stays when the pointer heads into it, pins and drags") { sheet(fonts) },
        ] + StudioSelfTests.all(fonts: fonts)
    }

    @MainActor static func window(_ fonts: UIFonts, _ store: CustomizeStore) -> ViewTree {
        let lib = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 2, albumsPerArtist: 2, tracksPerAlbum: 3))
        let tree = ViewTree(MainWindow(player: Player(library: lib, outputEnabled: false), browser: Browser(library: lib), fonts: fonts,
                                       customize: store), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        _ = tree.render(background: Theme.i2s.colors.background)
        return tree
    }

    @MainActor static func render(_ tree: ViewTree) -> Bitmap {
        tree.update()
        return tree.render(background: Theme.i2s.colors.background)
    }

    // MARK: Tests

    @MainActor static func style(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store)
        let before = render(tree)
        store.edit([.nowPlayingTitle]) { $0.weight = .bold; $0.tone = .accent }
        let look = TextLook(style: store.style(.nowPlayingTitle))
        let f = StyledText<EmptyView>.font(Font(Fonts.face("GeistMono-Regular.otf"), size: 13), look)
        p.expect(f.size == 13 && f.face === Fonts.face(.geistMono, .bold), "text style gives \(f.size) pt, bold \(f.face === Fonts.face(.geistMono, .bold))")
        let styled = render(tree)
        p.expect(styled != before, "a text style changes nothing on screen")
        store.edit([.statusBar]) { $0.fill = 0x7961DE; $0.fillOpacity = 0.5; $0.border = .accent; $0.borderSides = [.top] }
        p.expect(render(tree) != styled, "a panel fill and border change nothing on screen")
        let gapBefore = tree.point(ofID: "playerTitle")
        store.setTokens { $0.gap = 14 }
        tree.update()
        p.expect(tree.point(ofID: "playerTitle") != gapBefore, "the grid gap token does not move the panels")
        store.setTokens { $0.typeface = .inter }
        let t = StyledText<EmptyView>.font(Font(Fonts.face("GeistMono-Regular.otf"), size: 13), TextLook(typeface: store.tokens.typeface))
        p.expect(t.face === Fonts.face(.inter, .regular), "the typeface token does not pick Inter")
        return p.list
    }

    @MainActor static func undo() -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        store.engine.select(CustomElement.playerTitle.rawValue)
        store.edit { $0.weight = .light }
        for v in [1.0, 2.0, 3.0] { store.edit(coalesce: "tracking") { $0.tracking = v } }
        store.engine.endGesture()
        p.expect(store.style(.playerTitle).tracking == 3, "slider value \(String(describing: store.style(.playerTitle).tracking))")
        store.undo()
        p.expect(store.style(.playerTitle).tracking == nil && store.style(.playerTitle).weight == .light,
                 "one undo after a drag gives \(store.style(.playerTitle))")
        store.undo()
        p.expect(store.style(.playerTitle).isEmpty && !store.engine.canUndo, "second undo leaves \(store.style(.playerTitle))")
        store.redo(); store.redo()
        p.expect(store.style(.playerTitle).tracking == 3, "redo gives \(store.style(.playerTitle))")
        store.engine.select(CustomElement.statusText.rawValue, modifiers: .shift)
        store.edit { $0.lines = 2 }
        p.expect(store.style(.playerTitle).tracking == 3 && store.style(.playerTitle).lines == 2 && store.style(.statusText).lines == 2,
                 "a multi-selection edit keeps each element's own fields")
        store.undo()
        p.expect(store.style(.playerTitle).lines == nil && store.style(.statusText).lines == nil, "a multi-selection edit is one undo step")
        return p.list
    }

    @MainActor static func workspace() -> [String] {
        var p = MusicSelfTests.Problems()
        let fs = InMemoryFileSystem()
        let store = CustomizeStore(folder: "/data", files: fs)
        store.edit([.libraryTitle]) { $0.font = .spaceGrotesk }
        store.setTokens { $0.gap = 10 }
        store.setLayout(CustomizeScreens.layoutFour)
        store.saveWorkspace("Wide")
        store.resetAll()
        p.expect(store.style(.libraryTitle).isEmpty && store.layout == .standard, "reset everything left \(store.style(.libraryTitle))")
        store.applyWorkspace("Wide")
        p.expect(store.style(.libraryTitle).font == .spaceGrotesk && store.tokens.gap == 10 && store.layout == CustomizeScreens.layoutFour,
                 "applying the workspace gives \(store.style(.libraryTitle)), gap \(store.tokens.gap)")
        let copy = CustomizeStore()
        copy.importJSON(store.exportJSON())
        p.expect(copy.engine.document == store.engine.document && copy.engine.workspaceNames == ["Wide"]
                 && copy.engine.activeWorkspace == "Wide", "exporting then importing differs")
        store.saveNow()
        let file = Path.join("/data", CustomizeStore.fileName)
        p.expect(fs.exists(file), "nothing written to \(file)")
        let reopened = CustomizeStore(folder: "/data", files: fs)
        p.expect(reopened.engine.document == store.engine.document && reopened.engine.workspaceNames == ["Wide"], "the saved file reads back different")
        p.expect(!reopened.engine.canUndo, "loading the file is an undo step")
        return p.list
    }

    /// A file as meimei writes it, with an unknown element, a bad field and an unknown pane.
    static let meimeiFile = """
    {
      "activeWorkspaceID" : "6F0B1E2A-1111-4222-8333-944455556666",
      "layout" : { "columns" : [ { "id" : "6F0B1E2A-1111-4222-8333-944455556601", "panes" : [ "library", "visualizer" ], "weights" : {} } ],
                   "hidden" : [ "lyrics" ], "pages" : { "order" : {}, "hidden" : [] } },
      "styles" : {
        "nowPlayingTitle" : { "sizeScale" : 1.25, "weight" : 5, "tracking" : 0.5 },
        "bogusThing" : { "sizeScale" : 2 },
        "statusBar" : { "fill" : 1193046, "borderSides" : 3, "ticks" : false }
      },
      "tokens" : { "gap" : 8, "tone" : "purple", "cornerTicks" : false, "tickLength" : 7, "textScale" : 1.1, "panelOpacity" : 0.46, "borderWidth" : 1 },
      "workspaces" : [ { "id" : "6F0B1E2A-1111-4222-8333-944455556666", "name" : "Night", "layout" : { "columns" : [] },
                         "tokens" : { "gap" : 2 }, "styles" : { "libraryTitle" : { "lines" : 2 } } } ]
    }
    """

    @MainActor static func importing() -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        guard let json = try? JSON.parse(meimeiFile) else { return ["fixture is not JSON"] }
        let skipped = store.importJSON(json)
        p.expect(skipped.contains("#bogusThing"), "unknown element not reported: \(skipped)")
        let s = store.style(.nowPlayingTitle)
        p.expect(s.tracking == 0.5 && s.weight == nil, "bad field not dropped alone: \(s)")
        let bar = store.style(.statusBar)
        p.expect(bar.fill == 0x123456 && bar.borderSides == [.top, .bottom], "panel style \(bar)")
        let t = store.tokens
        p.expect(t.gap == 8 && t.tone == .neutral && !t.cornerTicks && t.textScale == 1.1, "tokens \(t)")
        let l = store.layout
        p.expect(l.columns.first?.panes == [.library] && Set(l.columns.flatMap(\.panes)) == Set(PaneID.allCases) && l.hidden == [.lyrics],
                 "layout not normalised: \(l)")
        p.expect(store.engine.workspaceNames == ["Night"] && store.engine.activeWorkspace == "Night", "workspaces \(store.engine.workspaceNames)")
        store.applyWorkspace("Night")
        p.expect(store.style(.libraryTitle).lines == 2 && store.tokens.gap == 2, "workspace contents \(store.style(.libraryTitle))")
        p.expect(store.importJSON(.string("nonsense")).count == 1 && store.engine.document.isEmpty, "a non-object file is not skipped whole")
        return p.list
    }

    @MainActor static func hidden(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store)
        p.expect(tree.point(ofID: "statusText") != nil, "status text not found")
        let shown = render(tree)
        store.hide(.statusText)
        tree.update()
        p.expect(tree.point(ofID: "statusText") == nil, "hidden status text is still in the tree")
        p.expect(render(tree) != shown, "hidden status text is still drawn")
        store.reset(.statusText)
        tree.update()
        p.expect(tree.point(ofID: "statusText") != nil, "reset does not show it again")
        store.hide(.collectionRail)
        tree.update()
        p.expect(store.layout.hidden.contains(.playlists) && tree.point(ofID: "railRows") == nil, "hiding the playlists pane leaves it")
        return p.list
    }

    @MainActor static func panes(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let layout = PaneLayout.standard, size = Size(width: 1228, height: 620)
        let f = PaneGeometry.frames(layout, size: size, gap: 6)
        // The card: cover and details up to 60% of a column 1 pt shorter than this one (meimei).
        p.expect(f[.nowPlaying] == Rect(x: 0, y: 0, width: 307, height: 371) && f[.browse]?.minY == 378 && f[.browse]?.maxY == 620,
                 "column 1 frames \(String(describing: f[.nowPlaying])) \(String(describing: f[.browse]))")
        p.expect(f[.library] == Rect(x: 313, y: 0, width: 659, height: 620) && f[.playlists]?.minX == 978 && f[.lyrics] == nil,
                 "library \(String(describing: f[.library])), playlists \(String(describing: f[.playlists]))")
        // Narrow column 1 to within 8 pt of the playlists' 250: it snaps to 250, with a guide there.
        let narrow = PaneResize(pane: .browse, horizontal: .trailing, frames: f, layout: layout, gap: 6).apply(dx: -52, dy: 0)
        p.expect(narrow.layout.columns[0].width == 250 && narrow.guides == [PaneGuide(axis: .x, position: 250)],
                 "snap gave width \(String(describing: narrow.layout.columns[0].width)), guides \(narrow.guides)")
        let free = PaneResize(pane: .browse, horizontal: .trailing, frames: f, layout: layout, gap: 6).apply(dx: -52, dy: 0, snapping: false)
        p.expect(free.layout.columns[0].width == 255 && free.guides.isEmpty, "without snapping: \(String(describing: free.layout.columns[0].width))")
        let tiny = PaneResize(pane: .browse, horizontal: .trailing, frames: f, layout: layout, gap: 6).apply(dx: -400, dy: 0)
        p.expect(tiny.layout.columns[0].width == PaneResize.minWidth, "minimum width: \(String(describing: tiny.layout.columns[0].width))")
        let wide = PaneResize(pane: .library, horizontal: .trailing, frames: f, layout: layout, gap: 6).apply(dx: -500, dy: 0)
        p.expect(wide.layout.columns[3].width == 250 + 659 - PaneResize.libraryMinWidth, "the library keeps its room: \(String(describing: wide.layout.columns[3].width))")
        let taller = PaneResize(pane: .nowPlaying, vertical: .bottom, frames: f, layout: layout, gap: 6).apply(dx: 0, dy: 40)
        let g = PaneGeometry.frames(taller.layout, size: size, gap: 6)
        p.expect(g[.nowPlaying]?.height == 411 && g[.browse]?.minY == 418, "vertical resize gave \(String(describing: g[.nowPlaying]))")
        // Drop browse on the library's left quarter: a column of its own before it.
        let drop = PaneArea.dropTarget(Point(x: 330, y: 300), frames: f, layout: layout, moving: .browse)
        var moved = layout
        if let drop { moved.move(.browse, to: drop) }
        p.expect(moved.columns.map(\.panes) == [[.nowPlaying], [.browse], [.library], [.lyrics], [.playlists]], "drop gave \(moved.columns.map(\.panes))")
        guard let json = try? JSONEncoder().encodeJSON(moved), let back = try? JSONDecoder().decode(PaneLayout.self, from: json) else {
            return p.list + ["layout does not encode"]
        }
        p.expect(back == moved, "layout JSON round trip differs")
        // Grid snapping: only whole grid slots, never pixel positions.
        let mid = Point(x: 700, y: 300)
        p.expect(PaneDrag.target(point: mid, frames: f, layout: layout, moving: .browse) == .stack(column: 1, index: 0),
                 "top half of the library stacks above it")
        p.expect(PaneDrag.target(point: Point(x: 700, y: 500), frames: f, layout: layout, moving: .browse) == .stack(column: 1, index: 1),
                 "bottom half of the library stacks below it")
        p.expect(PaneDrag.target(point: Point(x: 340, y: 300), frames: f, layout: layout, moving: .browse) == .newColumn(index: 1),
                 "left quarter of the library starts a column before it")
        p.expect(PaneDrag.target(point: Point(x: 30, y: 430), frames: f, layout: layout, moving: .browse, previous: .newColumn(index: 1)) == .newColumn(index: 1),
                 "over its own slot the last target stays")
        p.expect(PaneDrag.target(point: Point(x: -50, y: 300), frames: f, layout: layout, moving: .browse, area: size, previous: nil) == nil,
                 "outside the area there is no target")
        if let t = PaneDrag.target(point: Point(x: 340, y: 300), frames: f, layout: layout, moving: .browse),
           let preview = PaneDrag.preview(layout: layout, moving: .browse, target: t, size: size, gap: 6, info: 89) {
            let g = PaneGeometry.frames(preview.layout, size: size, gap: 6, info: 89)
            p.expect(preview.frames == g && preview.slot == g[.browse], "preview slot is not the snapped grid frame")
            p.expect(preview.layout.columns.map(\.panes) == [[.nowPlaying], [.browse], [.library], [.lyrics], [.playlists]],
                     "preview layout \(preview.layout.columns.map(\.panes))")
            p.expect(preview.label == "new column before library", "preview label is \(preview.label)")
            // The snapped slot never overlaps another pane in the preview grid.
            let overlapping = preview.frames.filter { $0.key != .browse && !$0.value.intersection(preview.slot).isEmpty }
            p.expect(overlapping.isEmpty, "preview slot overlaps \(overlapping.keys)")
        } else {
            p.expect(false, "no drop preview for the library's left quarter")
        }
        // Zero gap: panes touch and a single shared seam grid is drawn instead of each pane's
        // border (no double-thick lines between neighbours, no half-hidden lines at the edges).
        let zero = PaneGeometry.frames(layout, size: size, gap: 0)
        p.expect(zero[.browse]?.minY == zero[.nowPlaying]?.maxY && zero[.library]?.minX == zero[.nowPlaying]?.maxX
                 && zero[.playlists]?.minX == zero[.library]?.maxX,
                 "zero-gap frames leave holes: \(String(describing: zero[.nowPlaying])) \(String(describing: zero[.browse])) \(String(describing: zero[.library]))")
        let seams = PaneSeams.seamRects(frames: zero, width: 1)
        var seamOverlap = false
        for i in 0..<seams.count {
            for j in (i + 1)..<seams.count where !seams[i].intersection(seams[j]).isEmpty { seamOverlap = true }
        }
        p.expect(seams.count == 7 && !seamOverlap, "seams: \(seams.count), overlap \(seamOverlap)")
        p.expect(seams.contains { $0.minX == zero[.library]!.minX - 1 && $0.width == 1 }
                 && seams.contains { $0.minY == zero[.browse]!.minY - 1 && $0.height == 1 },
                 "no single shared seam between touching panes")
        let store = CustomizeStore()
        store.setTokens { $0.gap = 0 }
        let tree = CustomizeSelfTests.window(fonts, store)
        tree.update()
        p.expect(tree.point(ofID: "pane-seams") != nil, "the zero-gap seam grid is not drawn")
        return p.list
    }

    @MainActor static func snap(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store)
        p.expect(tree.click(id: "customize") && store.isCustomizing, "the brush does not start Customize")
        tree.update()
        guard let grip = tree.point(ofID: "grip-browse") else { return p.list + ["no grip-browse"] }
        _ = tree.pointerDown(at: grip)
        tree.pointerMoved(to: Point(x: grip.x + 6, y: grip.y + 6))
        tree.pointerMoved(to: Point(x: 340, y: 300))
        tree.update()
        p.expect(store.layout == PaneLayout.standard, "the layout changed before the drop")
        p.expect(tree.point(ofID: "pane-drop-slot") != nil, "no snapped drop preview while dragging")
        p.expect(tree.point(ofID: "pane-drag-card") != nil, "no lifted pane preview while dragging")
        p.expect(tree.elementTree.contains("new column before library"), "the preview does not name its slot")
        _ = tree.pointerUp(at: Point(x: 340, y: 300))
        tree.update()
        p.expect(store.layout.columns.map(\.panes) == [[.nowPlaying], [.browse], [.library], [.lyrics], [.playlists]],
                 "drop landed at \(store.layout.columns.map(\.panes))")
        p.expect(store.customization(.browsePanel).offset == .zero, "a pane took a pixel offset")
        // Dragging a panel itself never moves it freely: its offset stays zero.
        p.expect(!store.isCustomizing || store.customization(.browsePanel).offset == .zero, "panel offset")
        store.isCustomizing = false
        tree.update()
        return p.list
    }

    /// Parts keep their place in the layout: a drag on text, a control or the cover never gives
    /// it a free pixel offset, arrow keys do not nudge, and an offset saved by an older version is
    /// not drawn. Arranging is the layout's job (panes, sections, alignment).
    @MainActor static func fixedElements(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store)
        p.expect(tree.click(id: "customize") && store.isCustomizing, "the brush does not start Customize")
        tree.update()
        for e in [CustomElement.nowPlayingTitle, .transportButtons, .nowPlayingCover] {
            guard let at = tree.point(ofID: e.rawValue) else { p.expect(false, "no \(e.rawValue)"); continue }
            _ = tree.pointerDown(at: at)
            tree.pointerMoved(to: Point(x: at.x + 120, y: at.y + 60))
            tree.update()
            _ = tree.pointerUp(at: Point(x: at.x + 120, y: at.y + 60))
            tree.update()
            p.expect(store.customization(e).offset == .zero, "dragging \(e.rawValue) moved it: \(store.customization(e).offset)")
        }
        let registry = CommandRegistry()
        store.register(in: registry)
        p.expect(!registry.allCommands.contains { $0.id.rawValue.hasPrefix("customize.nudge") }, "arrow keys still nudge parts")
        // An offset from an older version's saved file is ignored: the title stays where the layout puts it.
        guard let home = tree.point(ofID: CustomElement.nowPlayingTitle.rawValue) else { return p.list + ["no title"] }
        store.place([.nowPlayingTitle]) { $0.offset = Point(x: 80, y: 40) }
        tree.update()
        p.expect(tree.point(ofID: CustomElement.nowPlayingTitle.rawValue) == home, "a saved offset moved the title")
        store.isCustomizing = false
        tree.update()
        return p.list
    }

    @MainActor static func mode(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store)
        p.expect(tree.click(id: "customize") && store.isCustomizing, "the brush does not start Customize")
        tree.update()
        p.expect(tree.point(ofID: "customize-hotbar") != nil, "no hot bar while customizing")
        p.expect(tree.click(id: "nowPlayingTitle") && store.primary == .nowPlayingTitle, "click selected \(String(describing: store.primary))")
        tree.update()
        // The part's sheet opens beside it, never over it.
        if let sheet = tree.frame(ofID: "tweak-sheet"), let part = tree.frame(ofID: "nowPlayingTitle") {
            p.expect(TweakPlacement.overlap(sheet, part) == 0, "the sheet \(sheet) covers its part \(part)")
        } else {
            p.expect(false, "no sheet for the selected part")
        }
        p.expect(tree.hasActiveAnimations, "the selected element's marching-ants outline does not animate")
        let antsBefore = CustomizeSelfTests.render(tree)
        _ = tree.tick(0.25)
        let antsAfter = CustomizeSelfTests.render(tree)
        p.expect(antsBefore != antsAfter, "the marching ants did not move between frames")
        p.expect(tree.click(id: "statusText", modifiers: .shift) && store.selected == [.nowPlayingTitle, .statusText],
                 "⇧-click gave \(store.selected)")
        tree.update()
        p.expect(tree.elementTree.contains("2 parts"), "the sheet does not name the two parts")
        p.expect(tree.click(id: "weight-bold"), "no Bold on the sheet")
        p.expect(store.style(.nowPlayingTitle).weight == .bold && store.style(.statusText).weight == .bold, "the sheet's weight missed the selection: \(store.style(.nowPlayingTitle).weight.map(\.rawValue) ?? "nil"), \(store.style(.statusText).weight.map(\.rawValue) ?? "nil")")
        p.expect(tree.click(id: "customize-undo") && store.style(.statusText).weight == nil, "undo button")
        p.expect(tree.rightClick(id: "playerTitle") && tree.elementTree.contains("Copy Style") && tree.elementTree.contains("Hide"),
                 "right-click menu lacks Hide / Copy Style")
        p.expect(tree.elementTree.contains("Select All Text") && tree.elementTree.contains("Edit Style"), "right-click menu lacks Select All Text / Edit Style")
        tree.dismissContextMenu()
        // The library table is a part like any other; its sheet has the table's rows and columns.
        p.expect(tree.click(id: "tableText") && store.primary == .tableText, "a click on the track table selects \(store.engine.selection)")
        tree.update()
        p.expect(tree.point(ofID: "column-genre") != nil && tree.point(ofID: "density-menu") != nil, "the table's sheet lacks columns or density")
        p.expect(tree.click(id: "tweak-close") && store.engine.selection.isEmpty && tree.point(ofID: "tweak-sheet") == nil, "the sheet's close leaves it open")
        p.expect(tree.click(id: "hot-layers") && tree.hasOpenContextMenu, "no Layers on the hot bar")
        p.expect(tree.click(id: "layer-browsePanel") && store.primary == .browsePanel, "a Layers row does not select")
        p.expect(tree.hasOpenContextMenu, "Layers closed on a pick")
        store.search = "library ti"
        tree.update()
        p.expect(tree.click(id: "result-libraryTitle") && store.primary == .libraryTitle && store.search.isEmpty,
                 "a search result does not select (\(String(describing: store.primary)))")
        p.expect(tree.click(at: Point(x: 600, y: 700)) && !tree.hasOpenContextMenu, "a click outside does not close Layers")
        p.expect(tree.click(id: "hot-settings") && tree.elementTree.contains("Library Table"), "the hot bar's Settings menu lacks its sections")
        tree.dismissAllContextMenus()
        p.expect(tree.click(id: "customize-done") && !store.isCustomizing, "Done does not end Customize")
        tree.update()
        p.expect(tree.point(ofID: "customize-hotbar") == nil, "hot bar left open")
        return p.list
    }

    @MainActor static func sheet(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        // Placement: beside the part, inside the window, off what to avoid.
        let b = Rect(origin: Point(x: 6, y: 50), size: Size(width: 1228, height: 724))
        let size = Size(width: 304, height: 400)
        func r(_ o: Point) -> Rect { Rect(origin: o, size: size) }
        let right = Rect(origin: Point(x: 1100, y: 60), size: Size(width: 120, height: 30))
        let atRight = TweakPlacement.place(size: size, target: right, in: b)
        p.expect(TweakPlacement.overlap(r(atRight), right) == 0 && atRight.x + size.width <= b.maxX && atRight.y >= b.minY,
                 "a part at the right edge gets the sheet at \(atRight)")
        let wide = Rect(origin: Point(x: 6, y: 50), size: Size(width: 1228, height: 300))
        let below = TweakPlacement.place(size: size, target: wide, in: b)
        p.expect(TweakPlacement.overlap(r(below), wide) == 0, "a wide part gets the sheet over it at \(below)")
        let avoid = Rect(origin: Point(x: 240, y: 100), size: Size(width: 200, height: 100))
        let off = TweakPlacement.place(size: size, target: Rect(origin: Point(x: 20, y: 100), size: Size(width: 100, height: 20)), avoid: avoid, in: b,
                                       keep: Point(x: 130, y: 100))
        p.expect(TweakPlacement.overlap(r(off), avoid) == 0, "the sheet kept over what to avoid at \(off)")

        // In the window: the sheet opens beside the selection.
        var now = 100.0
        let clock = TweakPlacement.now
        TweakPlacement.now = { now }
        defer { TweakPlacement.now = clock }
        let store = CustomizeStore()
        let tree = window(fonts, store)
        store.isCustomizing = true
        tree.update()
        store.engine.select(CustomElement.nowPlayingTitle.rawValue)
        tree.update(); _ = tree.tick(0.5); tree.update()
        // The smallest part the sheet covers (not the selection): the one the pointer will rest on.
        let selection = CustomElement.nowPlayingTitle
        let sheetNow = tree.frame(ofID: "tweak-sheet")
        let under = CustomElement.allCases.filter { $0 != selection && !CustomElement.panes.contains($0) }.compactMap { e -> (CustomElement, Rect)? in
            guard let f = store.engine.frame(of: e.rawValue), let s = sheetNow, TweakPlacement.overlap(f, s) > 0 else { return nil }
            return (e, f)
        }.min { $0.1.width * $0.1.height < $1.1.width * $1.1.height }
        guard let first = sheetNow, let title = tree.frame(ofID: "nowPlayingTitle"), let (coveredPart, covered) = under else {
            p.expect(false, "no sheet, title or part under the sheet")
            return p.list
        }
        p.expect(TweakPlacement.overlap(first, title) == 0, "the sheet \(first) covers its part \(title)")
        // The pointer crosses the library title on its way into the sheet: the sheet stays.
        store.engine.hoveredTarget = coveredPart.rawValue
        tree.update()
        now += 0.2
        store.engine.hoveredTarget = nil
        tree.update(); _ = tree.tick(0.8); tree.update()
        p.expect(tree.frame(ofID: "tweak-sheet") == first, "the sheet moved when the pointer only crossed a part: \(String(describing: tree.frame(ofID: "tweak-sheet")))")
        // The pointer rests on it: the sheet slides off it, still clear of the selection.
        store.engine.hoveredTarget = coveredPart.rawValue
        tree.update(); _ = tree.tick(1.2); tree.update()
        now += 1
        if let moved = tree.frame(ofID: "tweak-sheet") {
            p.expect(TweakPlacement.overlap(moved, covered) == 0 && TweakPlacement.overlap(moved, title) == 0,
                     "the sheet did not slide off the rested-on part: \(moved)")
            // Leaving the part afterwards does not bring the sheet back over it.
            store.engine.hoveredTarget = nil
            tree.update(); _ = tree.tick(0.5); tree.update()
            p.expect(tree.frame(ofID: "tweak-sheet") == moved, "the sheet jumped back after the hover ended")
        }
        // Pinned, it stays put across selections.
        p.expect(tree.click(id: "tweak-pin"), "no pin")
        let pinned = tree.frame(ofID: "tweak-sheet")?.origin
        store.engine.select(CustomElement.statusBar.rawValue)
        tree.update(); _ = tree.tick(0.6); tree.update()
        p.expect(tree.frame(ofID: "tweak-sheet")?.origin == pinned, "a pinned sheet moved")
        p.expect(tree.click(id: "tweak-pin"), "no pin")
        // The grip moves it.
        if let grip = tree.point(ofID: "tweak-grip"), let before = tree.frame(ofID: "tweak-sheet") {
            _ = tree.pointerDown(at: grip)
            for k in 1...4 { _ = tree.pointerMoved(to: Point(x: grip.x - 20 * Double(k), y: grip.y + 10 * Double(k))) }
            _ = tree.pointerUp(at: Point(x: grip.x - 80, y: grip.y + 40))
            tree.update()
            let after = tree.frame(ofID: "tweak-sheet")
            p.expect(after.map { abs($0.minX - before.minX + 80) < 2 && abs($0.minY - before.minY - 40) < 2 } ?? false,
                     "dragging the grip moved the sheet from \(before) to \(String(describing: after))")
        } else {
            p.expect(false, "no grip")
        }
        return p.list
    }
}