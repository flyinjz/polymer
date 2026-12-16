// Customize self-tests (`I2S --self-test customize-*`) and the stores behind the `main-customize*`
// and `main-layout` screens. All in memory: no real folder is read or written, no window opens.
import Polymer

enum CustomizeScreens {
    /// Customizing, the track title (now playing card) selected, the inspector on `tab`.
    @MainActor static func store(tab: InspectorTab) -> CustomizeStore {
        let s = CustomizeStore()
        s.isCustomizing = true
        s.engine.select(CustomElement.nowPlayingTitle.rawValue)
        s.tab = tab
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
            AppSelfTest("customize-element-snap", description: "Text, controls and images snap to their own grids, panel edges/centres and home, with guides and a position tag") { snapElements(fonts) },
            AppSelfTest("customize-mode", description: "The brush toggles Customize; click, ⇧-click, right-click menu, Done") { mode(fonts) },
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
        store.edit([.nowPlayingTitle]) { $0.sizeScale = 1.5; $0.weight = .bold; $0.color = 0xE0475B }
        let look = TextLook(style: store.style(.nowPlayingTitle))
        let f = StyledText<EmptyView>.font(Font(Fonts.face("GeistMono-Regular.otf"), size: 13), look)
        p.expect(f.size == 19.5 && f.face === Fonts.face(.geistMono, .bold), "text style gives \(f.size) pt, bold \(f.face === Fonts.face(.geistMono, .bold))")
        let styled = render(tree)
        p.expect(styled != before, "a text style changes nothing on screen")
        store.edit([.statusBar]) { $0.fill = 0x7961DE; $0.fillOpacity = 1; $0.border = 0xFFFFFF; $0.borderSides = [.top] }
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
        for v in [1.1, 1.2, 1.3] { store.edit(coalesce: "size") { $0.sizeScale = v } }
        store.engine.endGesture()
        p.expect(store.style(.playerTitle).sizeScale == 1.3, "slider value \(String(describing: store.style(.playerTitle).sizeScale))")
        store.undo()
        p.expect(store.style(.playerTitle).sizeScale == nil && store.style(.playerTitle).weight == .light,
                 "one undo after a drag gives \(store.style(.playerTitle))")
        store.undo()
        p.expect(store.style(.playerTitle).isEmpty && !store.engine.canUndo, "second undo leaves \(store.style(.playerTitle))")
        store.redo(); store.redo()
        p.expect(store.style(.playerTitle).sizeScale == 1.3, "redo gives \(store.style(.playerTitle))")
        store.engine.select(CustomElement.statusText.rawValue, modifiers: .shift)
        store.edit { $0.lines = 2 }
        p.expect(store.style(.playerTitle).sizeScale == 1.3 && store.style(.playerTitle).lines == 2 && store.style(.statusText).lines == 2,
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
        p.expect(s.sizeScale == 1.25 && s.tracking == 0.5 && s.weight == nil, "bad field not dropped alone: \(s)")
        let bar = store.style(.statusBar)
        p.expect(bar.fill == 0x123456 && bar.borderSides == [.top, .bottom] && bar.ticks == false, "panel style \(bar)")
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

    @MainActor static func snapElements(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        // Per-element snap parameters: text 2 pt, controls 4 pt, covers/images 8 pt, panels on the grid.
        p.expect(store.engine.snapStep(for: "nowPlayingTitle") == 2 && store.engine.snapStep(for: "playerTitle") == 2,
                 "text snap step is \(store.engine.snapStep(for: "playerTitle"))")
        p.expect(store.engine.snapStep(for: "transportButtons") == 4, "control snap step is \(store.engine.snapStep(for: "transportButtons"))")
        p.expect(store.engine.snapStep(for: "nowPlayingCover") == 8 && store.engine.snapStep(for: "miniCover") == 8,
                 "image snap step is \(store.engine.snapStep(for: "nowPlayingCover"))")
        let tree = window(fonts, store)
        p.expect(tree.click(id: "customize") && store.isCustomizing, "the brush does not start Customize")
        tree.update()
        guard let title = tree.point(ofID: "nowPlayingTitle") else { return p.list + ["no nowPlayingTitle"] }
        // Small drag: snaps back home (offset zero) and labels it.
        _ = tree.pointerDown(at: title)
        tree.pointerMoved(to: Point(x: title.x + 3, y: title.y + 2))
        tree.update()
        p.expect(store.customization(.nowPlayingTitle).offset == .zero, "a small drag did not snap home: \(store.customization(.nowPlayingTitle).offset)")
        p.expect(store.engine.dragInfo?.label == "home", "home drag label is \(String(describing: store.engine.dragInfo?.label))")
        // Far right drag: snaps to the now-playing pane's right edge, draws a guide and shows the position tag.
        tree.pointerMoved(to: Point(x: title.x + 200, y: title.y + 1))
        tree.update()
        let right = store.customization(.nowPlayingTitle).offset
        p.expect(right.x > 100 && abs(right.y) < 0.001, "right-edge drag gave \(right)")
        p.expect(store.engine.snapGuides.contains { $0.axis == .x && abs($0.position - 313) <= 1 },
                 "no pane-edge guide: \(store.engine.snapGuides)")
        p.expect(tree.point(ofID: "snap-guide-0") != nil, "the guide is not drawn")
        p.expect(store.engine.dragInfo?.label.contains("right edge") == true, "drag label is \(String(describing: store.engine.dragInfo?.label))")
        p.expect(tree.elementTree.contains("right edge") && tree.elementTree.contains("x \(Int((store.engine.dragInfo?.position.x ?? 0).rounded()))"),
                 "the position tag is missing")
        _ = tree.pointerUp(at: Point(x: title.x + 200, y: title.y + 1))
        tree.update()
        p.expect(store.engine.dragInfo == nil && store.engine.snapGuides.isEmpty, "guides stayed after release")
        // With snapping off in the Window tab, the same drag moves freely at whole points.
        guard let now = tree.point(ofID: "nowPlayingTitle") else { return p.list + ["title disappeared"] }
        let base = store.customization(.nowPlayingTitle).offset
        store.engine.snapEnabled = false
        _ = tree.pointerDown(at: now)
        tree.pointerMoved(to: Point(x: now.x - 30, y: now.y - 20))
        tree.update()
        p.expect(store.customization(.nowPlayingTitle).offset == Point(x: base.x - 30, y: base.y - 20),
                 "snap off did not move freely: \(store.customization(.nowPlayingTitle).offset) from \(base)")
        p.expect(store.engine.dragInfo?.label == "free" && store.engine.snapGuides.isEmpty, "snap off label \(String(describing: store.engine.dragInfo?.label))")
        _ = tree.pointerUp(at: Point(x: now.x - 30, y: now.y - 20))
        tree.update()
        // Snap back on: a grid drag lands on the 2 pt text grid / edge with a label.
        store.engine.snapEnabled = true
        guard let free = tree.point(ofID: "nowPlayingTitle") else { return p.list + ["title disappeared"] }
        let freeOffset = store.customization(.nowPlayingTitle).offset
        _ = tree.pointerDown(at: free)
        tree.pointerMoved(to: Point(x: free.x + 24, y: free.y + 24))
        tree.update()
        p.expect(store.engine.dragInfo?.label.contains("grid 2 pt") == true || store.engine.dragInfo?.label.contains("edge") == true,
                 "grid drag label is \(String(describing: store.engine.dragInfo?.label))")
        let moved = store.customization(.nowPlayingTitle).offset
        p.expect(moved != freeOffset, "the grid drag did not move the title")
        // Dragging far beyond the pane clamps the part inside it: it can never leave the view.
        tree.pointerMoved(to: Point(x: free.x + 1000, y: free.y + 1000))
        tree.update()
        let drag = store.engine.dragInfo
        p.expect(drag?.label.contains("locked to pane") == true, "clamp label is \(String(describing: drag?.label))")
        p.expect((drag?.position.x ?? 0) >= 6 && (drag?.position.x ?? 999) <= 313
                 && (drag?.position.y ?? 0) >= 116 && (drag?.position.y ?? 999) <= 459,
                 "the title left its pane: \(String(describing: drag?.position))")
        _ = tree.pointerUp(at: Point(x: free.x + 1000, y: free.y + 1000))
        tree.update()
        // Pinned parts (the album cover, lyrics, lists and readouts) cannot be dragged or nudged,
        // and trying shows "pinned" without falling through to the pane drag.
        let layoutBefore = store.layout
        p.expect(store.engine.isPinned("nowPlayingCover") && store.engine.isPinned("lyricsText")
                 && store.engine.isPinned("tableText") && !store.engine.isPinned("nowPlayingTitle"),
                 "pinned targets wrong")
        if let cover = tree.point(ofID: "nowPlayingCover") {
            _ = tree.pointerDown(at: cover)
            tree.pointerMoved(to: Point(x: cover.x + 30, y: cover.y + 30))
            tree.update()
            p.expect(store.customization(.nowPlayingCover).offset == .zero, "the cover moved: \(store.customization(.nowPlayingCover).offset)")
            p.expect(store.engine.dragInfo?.label == "pinned", "cover drag label is \(String(describing: store.engine.dragInfo?.label))")
            p.expect(store.layout == layoutBefore, "dragging the pinned cover moved the pane")
            _ = tree.pointerUp(at: Point(x: cover.x + 30, y: cover.y + 30))
            tree.update()
            store.engine.select("nowPlayingCover")
            store.nudge(dx: 10, dy: 10)
            p.expect(store.customization(.nowPlayingCover).offset == .zero, "arrow keys moved the pinned cover")
        } else {
            p.expect(false, "no nowPlayingCover to drag")
        }
        _ = tree.pointerUp(at: Point(x: 0, y: 0))
        tree.update()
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
        p.expect(tree.point(ofID: "inspector") != nil, "no inspector while customizing")
        p.expect(tree.click(id: "nowPlayingTitle") && store.primary == .nowPlayingTitle, "click selected \(String(describing: store.primary))")
        p.expect(tree.hasActiveAnimations, "the selected element's marching-ants outline does not animate")
        let antsBefore = CustomizeSelfTests.render(tree)
        _ = tree.tick(0.25)
        let antsAfter = CustomizeSelfTests.render(tree)
        p.expect(antsBefore != antsAfter, "the marching ants did not move between frames")
        p.expect(tree.click(id: "statusText", modifiers: .shift) && store.selected == [.nowPlayingTitle, .statusText],
                 "⇧-click gave \(store.selected)")
        tree.update()
        p.expect(tree.click(id: "seg-bold"), "no weight control in the Element tab")
        p.expect(store.style(.nowPlayingTitle).weight == .bold && store.style(.statusText).weight == .bold, "the inspector edit missed the selection")
        p.expect(tree.click(id: "customize-undo") && store.style(.statusText).weight == nil, "undo button")
        p.expect(tree.rightClick(id: "playerTitle") && tree.elementTree.contains("Copy Style") && tree.elementTree.contains("Hide"),
                 "right-click menu lacks Hide / Copy Style")
        p.expect(tree.elementTree.contains("Select All Text") && tree.elementTree.contains("Edit Style"), "right-click menu lacks Select All Text / Edit Style")
        tree.dismissContextMenu()
        p.expect(tree.click(id: "seg-Elements") && store.tab == .elements, "Elements tab")
        tree.update()
        p.expect(tree.click(id: "layer-browsePanel") && store.primary == .browsePanel, "an Elements row does not select")
        store.search = "library ti"
        tree.update()
        p.expect(tree.click(id: "result-libraryTitle") && store.primary == .libraryTitle && store.tab == .style && store.search.isEmpty,
                 "a search result does not select and show the style (\(String(describing: store.primary)), \(store.tab))")
        p.expect(tree.click(id: "customize-done") && !store.isCustomizing, "Done does not end Customize")
        tree.update()
        p.expect(tree.point(ofID: "inspector") == nil, "inspector left open")
        return p.list
    }
}
