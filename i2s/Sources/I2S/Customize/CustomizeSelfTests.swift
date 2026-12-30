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
            AppSelfTest("customize-extra-panes", description: "Up next, Song details and Recently played: hidden in old layouts, shown from a menu, filled, and usable") { extraPanes(fonts) },
            AppSelfTest("customize-snap", description: "Dragging a pane previews its snapped grid slot and lands on the grid; panels never free-move") { snap(fonts) },
            AppSelfTest("customize-element-fixed", description: "Text, controls and covers keep their layout place: no free drags, nudges or saved offsets") { fixedElements(fonts) },
            AppSelfTest("customize-mode", description: "The brush toggles Customize; click, ⇧-click, right-click menu, Done") { mode(fonts) },
            AppSelfTest("customize-panel", description: "The Look panel docks beside the window; looks, colour, type, density, surface and layout dials edit; the quick bar sits on its part, never over it") { panel(fonts) },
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

    /// Updates until the quick bar has read the parts' laid-out frames (it looks again once the
    /// window is laid out after a change; a window draws that second pass at once).
    @MainActor static func settle(_ tree: ViewTree) {
        tree.update()
        tree.update()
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
        p.expect(l.columns.first?.panes == [.library] && Set(l.columns.flatMap(\.panes)) == Set(PaneID.allCases) && l.hidden == Set([.lyrics] + PaneID.extras),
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

    @MainActor static func extraPanes(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        // A layout saved before these panes existed is the same layout, with them out of sight.
        let old = #"{"columns":[{"panes":["nowPlaying","browse"]},{"panes":["library"]},{"panes":["lyrics"]},{"panes":["playlists"]}],"hidden":["lyrics"]}"#
        let read = try? JSONDecoder().decode(PaneLayout.self, from: Array(old.utf8))
        p.expect(read == .standard && read?.hidden.isSuperset(of: PaneID.extras) == true, "an older layout reads as \(String(describing: read))")
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library(songs: 40)), browser = Browser(library: library)
        browser.history = PageScreens.seeded(library)
        let player = Player.preview(library: library, current: 0, position: 2, playing: true), store = CustomizeStore()
        let tree = ViewTree(MainWindow(player: player, browser: browser, fonts: fonts, customize: store, themes: ThemeManager(theme: AppTheme())),
                            environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1000))
        tree.update()
        p.expect(tree.point(ofID: "upNextPanel") == nil && tree.point(ofID: "songPanel") == nil && tree.point(ofID: "recentPanel") == nil, "a new pane shows unasked")
        p.expect(tree.rightClick(at: Point(x: 1100, y: 500)) && tree.point(ofText: "Panes") != nil, "a pane's menu does not list the panes")
        tree.dismissContextMenu()
        for pane in PaneID.extras { store.togglePane(pane) }
        tree.update()
        for id in ["upNextPanel", "up-next-0", "songPanel", "song-details", "recentPanel", "recent-0"] { p.expect(tree.point(ofID: id) != nil, "no \(id)") }
        // They work: jump to an upcoming song, open the album, play a recent one.
        let next = player.upNext[0].id
        p.expect(tree.click(id: "up-next-0") && player.current?.id == next, "a click in Up next does not jump")
        tree.update()
        p.expect(tree.click(id: "song-album") && browser.section == .album(player.current!.albumKey), "the album in Song details does not open")
        tree.update()
        for pane in [PaneID.upNext, .recent] { store.togglePane(pane) }
        tree.update()
        p.expect(tree.point(ofID: "upNextPanel") == nil && tree.point(ofID: "songPanel") != nil, "a pane does not hide again")
        player.clearUpNext()
        store.togglePane(.upNext)
        tree.update()
        p.expect(tree.point(ofID: "up-next-empty") != nil, "an empty Up next says nothing")
        let facts = SongPane.groups(library.tracks[0], output: nil).flatMap { $0 }
        p.expect(facts.contains { $0.name == "Title" } && !facts.contains { $0.value.isEmpty || $0.name == "Output" }, "details \(facts)")
        return p.list
    }

    @MainActor static func panes(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let layout = PaneLayout.standard, size = Size(width: 1228, height: 620)
        let f = PaneGeometry.frames(layout, size: size, gap: 6)
        // The card: cover and details up to 62% of the column, so at this size the cover keeps the pane's inset.
        p.expect(f[.nowPlaying] == Rect(x: 0, y: 0, width: 307, height: 384) && f[.browse]?.minY == 390 && f[.browse]?.maxY == 620,
                 "column 1 frames \(String(describing: f[.nowPlaying])) \(String(describing: f[.browse]))")
        p.expect(f[.library] == Rect(x: 313, y: 0, width: 659, height: 620) && f[.playlists]?.minX == 978 && f[.lyrics] == nil,
                 "library \(String(describing: f[.library])), playlists \(String(describing: f[.playlists]))")
        // One gap everywhere, whatever the size: every column ends at the bottom edge, and the same
        // space parts stacked panes and columns.
        for h in [611.0, 620, 637, 702] {
            for gap in [0.0, 6, 14] {
                let l = Arrangement.fourColumns.layout, f = PaneGeometry.frames(l, size: Size(width: 1400, height: h), gap: gap)
                p.expect(l.visibleColumns.allSatisfy { f[$0.panes.last!]!.maxY == h }, "columns end apart at height \(h), gap \(gap)")
                p.expect(f[.playlists]!.minY - f[.lyrics]!.maxY == gap && f[.browse]!.minX - f[.nowPlaying]!.maxX == gap,
                         "gaps differ at height \(h), gap \(gap)")
            }
        }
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
        p.expect(g[.nowPlaying]?.height == 424 && g[.browse]?.minY == 430, "vertical resize gave \(String(describing: g[.nowPlaying]))")
        // It locks on to the design's width, equal halves, and lets go beyond their reach; a double click resets.
        let back0 = PaneResize(pane: .browse, horizontal: .trailing, frames: PaneGeometry.frames(narrow.layout, size: size, gap: 6),
                               layout: narrow.layout, gap: 6).apply(dx: 50, dy: 0)
        p.expect(back0.layout.columns[0].width == 307 && back0.guides.count == 1, "no lock at the design's width: \(String(describing: back0.layout.columns[0].width))")
        let past = PaneResize(pane: .browse, horizontal: .trailing, frames: f, layout: layout, gap: 6).apply(dx: 30, dy: 0)
        p.expect(past.layout.columns[0].width == 337 && past.guides.isEmpty, "held too far from a lock: \(String(describing: past.layout.columns[0].width))")
        let half = PaneResize(pane: .nowPlaying, vertical: .bottom, frames: f, layout: layout, gap: 6).apply(dx: 0, dy: -68)
        p.expect(half.layout.columns[0].weights["nowPlaying"] == 307 && half.guides.count == 1, "no lock at equal halves: \(half.layout.columns[0].weights)")
        let bounds = PaneBoundary.all(layout: layout, frames: f, gap: 6)
        p.expect(bounds.map(\.id) == ["resize-nowPlaying-bottom", "resize-nowPlaying-trailing", "resize-library-trailing"], "dividers \(bounds.map(\.id))")
        p.expect(bounds[1].reset(narrow.layout) == layout, "a double click does not put the width back")
        // Drop browse on the library's left quarter: a column of its own before it.
        let drop = PaneArea.dropTarget(Point(x: 330, y: 300), frames: f, layout: layout, moving: .browse)
        var moved = layout
        if let drop { moved.move(.browse, to: drop) }
        p.expect(moved.columns.map(\.panes) == [[.nowPlaying], [.browse], [.library], [.lyrics], [.playlists] + PaneID.extras], "drop gave \(moved.columns.map(\.panes))")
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
            p.expect(preview.layout.columns.map(\.panes) == [[.nowPlaying], [.browse], [.library], [.lyrics], [.playlists] + PaneID.extras],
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
        p.expect(seams.count == 3 && !seamOverlap, "seams: \(seams.count), overlap \(seamOverlap)")
        p.expect(seams.contains { $0.minX == zero[.library]!.minX - 1 && $0.width == 1 }
                 && seams.contains { $0.minY == zero[.browse]!.minY - 1 && $0.height == 1 },
                 "no single shared seam between touching panes")
        let store = CustomizeStore()
        store.setTokens { $0.gap = 0 }
        let tree = CustomizeSelfTests.window(fonts, store)
        tree.update()
        p.expect(tree.point(ofID: "pane-seams") != nil, "the zero-gap seam grid is not drawn")
        p.expect(tree.click(text: "Albums"), "the sidebar takes no clicks under the zero-gap seams")
        // Every line on screen is one point: none doubles where rows, panes and the window's edge meet.
        let edge = tree.render(background: .black)
        let point = edge.width / 1240, lines = [6, 1234].map { Self.thickest(edge, column: $0 * point) }
        p.expect(lines == [point, point], "the lines at zero gap are \(lines) pixels thick, a point is \(point)")
        // Resizing works without Customize.
        store.setTokens { $0.gap = 6 }
        tree.update()
        if let at = tree.point(ofID: "resize-nowPlaying-trailing") {
            tree.pointerMoved(to: at)
            p.expect(tree.pointerStyle == .columnResize, "no resize pointer over the line between columns")
            tree.pointerDown(at: at)
            tree.pointerMoved(to: Point(x: at.x + 40, y: at.y))
            tree.pointerUp(at: Point(x: at.x + 40, y: at.y))
            p.expect(store.layout.columns[0].width == 347, "dragging the line gave \(String(describing: store.layout.columns[0].width))")
            tree.update()
            if let now = tree.point(ofID: "resize-nowPlaying-trailing") { tree.click(at: now, count: 2) }
            p.expect(store.layout == .standard, "a double click on the line does not reset it")
        } else {
            p.expect(false, "no line to drag between the columns")
        }
        return p.list
    }

    /// The most pixels in a row down `x` that are lighter than both neighbours of the run: how thick lines are.
    static func thickest(_ b: Bitmap, column x: Int) -> Int {
        func v(_ y: Int) -> Int { let c = b[x, y]; return Int(c.r) + Int(c.g) + Int(c.b) }
        var best = 0, y = 1
        while y < b.height - 1 {
            guard v(y) > v(y - 1) + 6 else { y += 1; continue }
            var n = 1
            while y + n < b.height, v(y + n) == v(y) { n += 1 }
            if n <= 4, y + n < b.height, v(y + n) < v(y) - 6 { best = max(best, n) }
            y += n
        }
        return best
    }

    @MainActor static func snap(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let tree = window(fonts, store)
        p.expect(tree.click(id: "customize") && store.isCustomizing, "the brush does not start Customize")
        tree.update()
        // Any point of the pane lifts it; an empty one below the list here.
        guard let pane = store.engine.frame(of: CustomElement.browsePanel.rawValue) else { return p.list + ["no browse pane"] }
        let grip = Point(x: pane.midX, y: pane.maxY - 12)
        _ = tree.pointerDown(at: grip)
        tree.pointerMoved(to: Point(x: grip.x + 6, y: grip.y + 6))
        tree.pointerMoved(to: Point(x: 340, y: 300))
        tree.update()
        p.expect(store.layout == PaneLayout.standard, "the layout changed before the drop")
        p.expect(tree.point(ofID: "pane-shapes") != nil, "no pane shapes while dragging")
        p.expect(tree.point(ofID: "resize-nowPlaying-trailing") == nil, "resize lines show while a pane is held")
        p.expect(tree.pointerStyle == .grabActive, "the pointer does not hold the pane")
        _ = tree.pointerUp(at: Point(x: 340, y: 300))
        tree.update()
        p.expect(store.layout.columns.map(\.panes) == [[.nowPlaying], [.browse], [.library], [.lyrics], [.playlists] + PaneID.extras],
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
        // Tall, so the whole Look panel is on screen without scrolling.
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1400))
        p.expect(tree.click(id: "customize") && store.isCustomizing, "the brush does not start Customize")
        tree.update()
        if let panel = tree.frame(ofID: "look-panel"), let brush = tree.frame(ofID: "customize") {
            p.expect(panel.maxX == 1240 && panel.height == 1400 && panel.width == LookPanel.width && brush.maxX <= panel.minX,
                     "the panel \(panel) does not dock beside the window (brush \(brush))")
        } else {
            p.expect(false, "no Look panel while customizing")
        }
        p.expect(tree.click(id: "nowPlayingTitle") && store.primary == .nowPlayingTitle, "click selected \(String(describing: store.primary))")
        settle(tree)
        p.expect(tree.elementTree.contains("Now playing title") || tree.point(ofID: "tweak-title") != nil, "the panel does not narrow to the part")
        if let bar = tree.frame(ofID: "quick-bar"), let part = tree.frame(ofID: "nowPlayingTitle") {
            p.expect(!bar.intersects(part), "the quick bar \(bar) covers its part \(part)")
        } else {
            p.expect(false, "no quick bar on the selected part")
        }
        p.expect(tree.hasActiveAnimations, "the selected element's marching-ants outline does not animate")
        let antsBefore = CustomizeSelfTests.render(tree)
        _ = tree.tick(0.25)
        let antsAfter = CustomizeSelfTests.render(tree)
        p.expect(antsBefore != antsAfter, "the marching ants did not move between frames")
        p.expect(tree.click(id: "statusText", modifiers: .shift) && store.selected == [.nowPlayingTitle, .statusText],
                 "⇧-click gave \(store.selected)")
        tree.update()
        p.expect(tree.elementTree.contains("2 parts"), "the panel does not name the two parts")
        p.expect(tree.click(id: "weight-bold"), "no Bold weight in the panel")
        p.expect(store.style(.nowPlayingTitle).weight == .bold && store.style(.statusText).weight == .bold, "the weight missed the selection: \(store.style(.nowPlayingTitle).weight.map(\.rawValue) ?? "nil"), \(store.style(.statusText).weight.map(\.rawValue) ?? "nil")")
        p.expect(tree.click(id: "customize-undo") && store.style(.statusText).weight == nil, "undo button")
        p.expect(tree.rightClick(id: "playerTitle") && tree.elementTree.contains("Copy Style") && tree.elementTree.contains("Hide"),
                 "right-click menu lacks Hide / Copy Style")
        p.expect(tree.elementTree.contains("Select All Text") && tree.elementTree.contains("Edit Style"), "right-click menu lacks Select All Text / Edit Style")
        tree.dismissContextMenu()
        // The library table is a part like any other; the panel has the table's rows and columns.
        p.expect(tree.click(id: "tableText") && store.primary == .tableText, "a click on the track table selects \(store.engine.selection)")
        tree.update()
        p.expect(tree.point(ofID: "shows-column-genre") != nil && tree.point(ofID: "density-menu") != nil, "the table's panel lacks columns or density")
        p.expect(tree.click(id: "look-back") && store.engine.selection.isEmpty && tree.point(ofID: "look-title") != nil, "‹ Customize does not step back")
        p.expect(tree.click(id: "tab-parts"), "no Parts section")
        tree.update()
        p.expect(tree.click(id: "layer-browsePanel") && store.primary == .browsePanel, "a part row does not select")
        store.engine.clearSelection()
        store.search = "library ti"
        tree.update()
        p.expect(tree.click(id: "result-libraryTitle") && store.primary == .libraryTitle && store.search.isEmpty,
                 "a search result does not select (\(String(describing: store.primary)))")
        p.expect(tree.click(id: "customize-done") && !store.isCustomizing, "Done does not end Customize")
        tree.update()
        p.expect(tree.point(ofID: "look-panel") == nil, "the panel stayed open")
        return p.list
    }

    @MainActor static func panel(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeStore()
        let themes = ThemeManager(theme: AppTheme())
        let settings = AppSettings()
        let tree = StudioSelfTests.window(fonts, store, themes: themes, settings: settings)
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 1400))
        store.isCustomizing = true
        tree.update()
        // The window moves over: nothing of it lies under the panel.
        guard let panel = tree.frame(ofID: "look-panel") else { return ["no Look panel"] }
        for id in ["customize", "playerTitle", "statusText", "libraryTitle"] {
            if let f = tree.frame(ofID: id) { p.expect(f.maxX <= panel.minX, "\(id) at \(f) lies under the panel \(panel)") }
        }
        // Looks: a tile applies the whole theme and is marked.
        p.expect(tree.click(id: "look-atelier") && themes.theme.name == "Atelier" && store.layout != .standard, "the Atelier tile gives \(themes.theme.name)")
        p.expect(tree.click(id: "look-i2s") && themes.theme.sameTheme(as: AppTheme()) && store.layout == .standard, "the i2s tile does not restore the design")
        // Colour: a fixed accent, then the cover again.
        p.expect(tree.click(id: "tab-color"), "no Color section")
        tree.update()
        p.expect(tree.click(id: "accent-#4F7CFF") && themes.theme.accentMode == .fixed && themes.theme.colors.accent.hex == 0x4F7CFF,
                 "a colour dot gives \(themes.theme.accentMode) \(themes.theme.colors.accent.hex)")
        p.expect(tree.click(id: "accent-#D8D8D8") && themes.theme.colors.accentText.hex == 0x111111, "a light accent keeps light text on it")
        p.expect(tree.click(id: "accent-cover") && themes.theme.accentMode == .cover, "the cover dot does not follow the cover")
        // Type.
        p.expect(tree.click(id: "tab-type"), "no Type section")
        tree.update()
        p.expect(tree.click(id: "typeface-inter") && store.tokens.typeface == .inter, "the Inter tile gives \(String(describing: store.tokens.typeface))")
        p.expect(tree.click(id: "typeface-plexSans") && store.tokens.typeface == nil, "the Plex tile does not restore the design's type")
        p.expect(tree.click(id: "text-scale-up") && abs(store.tokens.textScale - 1.05) < 0.001, "text size + gives \(store.tokens.textScale)")
        // Corners, density and surface.
        p.expect(tree.click(id: "tab-shape"), "no Shape section")
        tree.update()
        p.expect(tree.click(id: "corners-round") && themes.theme.radius == 12, "the Round tile gives a radius of \(themes.theme.radius)")
        p.expect(tree.click(id: "corners-square") && themes.theme.radius == 0, "the Square tile gives a radius of \(themes.theme.radius)")
        p.expect(tree.click(id: "density-compact") && settings.data.density == .compact, "the density tile gives \(settings.data.density)")
        p.expect(tree.click(id: "tab-color"), "no Color section")
        tree.update()
        p.expect(tree.click(id: "surface-dim") && themes.theme.glass.backdropVeil == SurfaceChoice.dimVeil, "Dim gives a veil of \(themes.theme.glass.backdropVeil)")
        p.expect(tree.click(id: "surface-solid") && themes.theme.backdrop == .solid, "Solid keeps the cover")
        p.expect(tree.click(id: "surface-cover") && themes.theme.backdrop == .art && themes.theme.glass.backdropVeil < 0.5, "Cover is still dim or solid")
        // Layout: arrangements and spacing.
        p.expect(tree.click(id: "tab-layout"), "no Layout section")
        tree.update()
        p.expect(tree.click(id: "arrangement-focus") && Arrangement.of(store.layout) == .focus && store.layout.hidden.contains(.nowPlaying),
                 "Focus gives \(Arrangement.shape(store.layout))")
        tree.update()
        p.expect(tree.point(ofID: "nowPlayingTitle") == nil, "Focus still shows now playing")
        p.expect(tree.click(id: "arrangement-standard") && store.layout == .standard, "Standard does not restore the layout")
        p.expect(tree.click(id: "gap-up") && store.tokens.gap == DesignTokens().gap + 2, "spacing + gives \(store.tokens.gap)")
        // Every arrangement draws as its own picture.
        p.expect(Set(Arrangement.allCases.map { Arrangement.shape($0.layout) }).count == Arrangement.allCases.count, "two arrangements are the same")
        // The quick bar: above a small part, inside a pane, and its edits land.
        store.engine.select(CustomElement.nowPlayingTitle.rawValue)
        settle(tree)
        if let bar = tree.frame(ofID: "quick-bar"), let part = tree.frame(ofID: "nowPlayingTitle") {
            p.expect(!bar.intersects(part) && bar.maxX <= panel.minX, "the quick bar \(bar) covers \(part) or the panel")
        } else {
            p.expect(false, "no quick bar on the title")
        }
        p.expect(tree.click(id: "quick-larger") && store.customization(.nowPlayingTitle).scale == 1.05, "A+ gives \(store.customization(.nowPlayingTitle).scale)")
        p.expect(tree.click(id: "quick-bold") && store.style(.nowPlayingTitle).weight == .bold, "B does not bold the title")
        p.expect(tree.click(id: "quick-tone-accent") && store.style(.nowPlayingTitle).tone == .accent, "the accent dot does not colour the title")
        store.engine.select(CustomElement.libraryPanel.rawValue)
        settle(tree)
        if let bar = tree.frame(ofID: "quick-bar"), let pane = store.engine.frame(of: CustomElement.libraryPanel.rawValue) {
            p.expect(bar.minX >= pane.minX && bar.maxX <= pane.maxX && bar.minY >= pane.minY, "the pane's quick bar \(bar) is not inside \(pane)")
        } else {
            p.expect(false, "no quick bar on the library pane")
        }
        p.expect(tree.click(id: "quick-fill-darker") && store.style(.libraryPanel).fill == 0x000000, "Darker does not fill the pane")
        p.expect(tree.click(id: "panel-glass") && store.style(.libraryPanel).fill == nil, "the panel's Glass tile does not clear the fill")
        // The part's every control is in view, and the rail steps out of it.
        p.expect(tree.point(ofID: "slider-padding") != nil, "the part's page lacks padding")
        p.expect(tree.click(id: "tab-shape") && store.primary == nil && store.shownTab == .shape, "the rail does not leave the part")
        return p.list
    }
}
