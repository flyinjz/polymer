import Polymer

struct UIFonts: Equatable {
    let ui: Font, small: Font, mono: Font, icon: Font
    /// Player bar title, search field, player times, status bar.
    let title: Font, search: Font, time: Font, status: Font
    /// The search field's magnifier and repeat; previous / next; play / pause.
    let iconSmall: Font, step: Font, iconLarge: Font

    @MainActor init() {
        let fb = Fonts.fallbacks
        let plex = Fonts.face("IBMPlexSans-Regular.otf"), icons = Fonts.face("SymbolsNerdFont-Regular.ttf")
        ui = Font(plex, size: 13, fallbacks: fb)
        small = Font(plex, size: 11, fallbacks: fb)
        self.mono = Font(plex, size: 12, fallbacks: fb)
        title = Font(plex, size: 13, fallbacks: fb)
        search = Font(plex, size: 11.5, fallbacks: fb)
        time = Font(plex, size: 10, fallbacks: fb)
        status = Font(plex, size: 11, fallbacks: fb)
        icon = Font(icons, size: 15)
        iconSmall = Font(icons, size: 12)
        step = Font(icons, size: 20)
        iconLarge = Font(icons, size: 26)
    }
}

/// The main window: top strip, player bar, the columns of panes and the status bar, a grid gap
/// apart. Customize mode docks the Look panel at the right edge (the window moves over), puts the
/// quick bar on the selected part, and lets panes be dragged and resized.
struct MainWindow: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    var customize = CustomizeStore()
    /// The theme and what the playing cover adds (accent, blurred backdrop); `<data>/theme.json`.
    var themes = ThemeManager()
    /// Preferences (`<data>/settings.json`): which panes and bars show, the player bar's place.
    var settings = AppSettings()
    /// The command palette (⌘K) and the Settings page; commands reach the windows through it.
    var ui = AppUI()
    @State private var sidebarVisible = true
    @Environment(\.windowControl) private var windowControl
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let t = customize.tokens
        // The one place the theme is applied: model + cover accent + tokens -> skin -> Polymer tokens.
        let skin = themes.skin(tokens: t)
        let theme = Theme.i2s(skin)
        ZStack(alignment: .topTrailing) {
            let d = settings.data
            HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
            VStack(spacing: t.gap) {
                TopBar(fonts: fonts, sidebarVisible: $sidebarVisible, customize: customize, themes: themes, settings: settings)
                if d.playerBarPosition == .top { PlayerBar(player: player, fonts: fonts) }
                PaneArea(player: player, browser: browser, fonts: fonts, customize: customize, settings: settings,
                         sidebarVisible: sidebarVisible)
                    .frame(maxHeight: .infinity)
                if d.playerBarPosition == .bottom { PlayerBar(player: player, fonts: fonts) }
                if d.showStatusBar { StatusBar(browser: browser, fonts: fonts, settings: d) }
            }
            .padding(EdgeInsets(top: 0, leading: 6, bottom: 6, trailing: 6))
            .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface))
            .environment(\.skin, skin)
            .customizeState(customize.engine)
            .environment(\.customizeStore, customize)
            .environment(\.appActions, AppActions(player: player, browser: browser))
            .environment(\.appSettings, settings)
            .environment(\.appUI, ui)
            if customize.isCustomizing {
                CustomizeSnapGuides(state: customize.engine)
                QuickBar(store: customize, fonts: fonts)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if customize.isCustomizing {
                LookPanel(store: customize, themes: themes, settings: settings, fonts: fonts)
                    .environment(\.skin, skin)
                    .environment(\.appUI, ui)
                    .environment(\.appSettings, settings)
                    .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.14)))
            }
            }
            if ui.paletteOpen {
                CommandPaletteView(player: player, browser: browser, ui: ui, fonts: fonts) { run($0) }
                    .environment(\.skin, skin)
                    .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface))
                    // meimei: the palette fades in and out over 0.15 s.
                    .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.15)))
            }
        }
        .font(Font(fonts.mono.face, size: 12))
        .environment(\.menuLook, WindowRoot<EmptyView>.menuLook(t.typeface ?? .plexSans))
        .foregroundStyle(theme.colors.textPrimary)
        .background(WindowBackdrop(skin: skin, themes: themes, player: player, ambientKey: browser.library.ambientCoverKey))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .librarySheets(browser: browser)
        .theme(theme)
        .upNextSheet(player: player)
        .metadataSheets(manager: LibraryManager.shared, settings: settings)
        .onChange(of: 0, initial: true) { _, _ in
            ui.openWindow = openWindow
            customize.link(themes: themes, settings: settings)
        }
        .onChange(of: settings.data.systemWindowFrame, initial: true) { _, sys in
            windowControl.setCornerStyle(sys ? .system : .square)
        }
    }

    /// The palette's commands that need the window (meimei `PaletteCommand` in MainWindowView).
    private func run(_ command: PaletteCommand) {
        switch command {
        case .settings: ui.openSettings()
        case .equalizer: openWindow(id: AppWindows.equalizer)
        case .miniPlayer: openWindow(id: AppWindows.mini)
        case .goToCurrent: if let t = player.current { browser.open(.album(t.albumKey)); browser.selection = [t.id] }
        case .newPlaylist: browser.newPlaylist(with: browser.selectedRows.map(\.id))
        case .getInfo: LibraryManager.shared?.showInfo(browser.selection.first)
        case .library: openWindow(id: AppWindows.library)
        case .downloads: AppWindows.openDownloads(ui: ui, openWindow: openWindow)
        case .addMusic:
            let library = browser.library
            Platform.fileDialogs.openFolder(FileDialogOptions(title: "Choose Music Folder", directory: library.musicFolder)) { path in
                if let path { library.chooseMusicFolder(path) }
            }
        }
    }
}

/// The columns of panes, placed by `PaneGeometry` from the layout. While customizing, shared
/// edges get resize handles (snapping, with guides), each pane a grip, and dragging a pane
/// previews its snapped grid slot before it lands (panes never move freely off the grid).
struct PaneArea: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    let customize: CustomizeStore
    let settings: AppSettings
    let sidebarVisible: Bool
    @State private var resizeStart: (frames: [PaneID: Rect], layout: PaneLayout)? = nil
    @State private var paneDrag = PaneDragModel()
    @State private var areaAnchor = FrameAnchor()
    @Environment(\.theme) private var theme
    @Environment(\.skin) private var skin

    var body: some View {
        var layout = customize.layout
        // meimei MainWindowView.isVisible: the sidebar toggle and the panel settings. Lyrics show by
        // the layout's hidden set (i2s keeps meimei's `showLyrics` there, Customize/CustomizeData.swift).
        if !sidebarVisible || !settings.data.showSidebar { layout.hidden.formUnion([.nowPlaying, .browse]) }
        if !settings.data.showAlbumGrid { layout.hidden.insert(.playlists) }
        let gap = customize.tokens.gap, editing = customize.isCustomizing
        let info = NowPlayingPanel.infoHeight(playing: player.hasTrack)
        return GeometryReader { proxy in
            let frames = PaneGeometry.frames(layout, size: proxy.size, gap: gap, info: info)
            let seamless = gap <= 0
            let bleed = seamless ? 0.0 : 1.0
            ZStack(alignment: .topLeading) {
                ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { p in
                    let f = frames[p]!
                    let content = pane(p)
                        .frame(width: f.width, height: f.height, alignment: .topLeading)
                        .frame(width: f.width + 2 * bleed, height: f.height + 2 * bleed)
                        .clipped()   // keeps the corner ticks, cuts a too-wide table
                        .environment(\.panelSeams, seamless)
                    // The drag gesture sits inside `.offset` so hit-testing is in the pane's
                    // shifted coordinates and its content frame never overlaps another pane.
                    if editing {
                        content.gesture(paneDragGesture(p, frames: frames, layout: layout, size: proxy.size))
                            .offset(x: f.minX - bleed, y: f.minY - bleed)
                    } else {
                        content.offset(x: f.minX - bleed, y: f.minY - bleed)
                    }
                }
                if seamless {
                    PaneSeams(frames: frames, width: skin.borderWidth, color: skin.hairline)
                }
                if editing {
                    PaneDragOverlay(model: paneDrag, fonts: fonts, gap: gap, info: info, size: proxy.size)
                    ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { p in
                        handles(p, frames: frames, layout: layout, gap: gap, size: proxy.size)
                    }
                    ForEach(customize.guides, id: \.self) { g in
                        if g.axis == .x {
                            theme.colors.accent.frame(width: 1, height: proxy.size.height).offset(x: g.position, y: 0)
                        } else {
                            theme.colors.accent.frame(width: proxy.size.width, height: 1).offset(x: 0, y: g.position)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .frameAnchor(areaAnchor)
        }
    }

    @ViewBuilder
    private func pane(_ p: PaneID) -> some View {
        let type = PanelType(fonts: fonts)
        switch p {
        case .nowPlaying: NowPlayingPanel(player: player)
        case .browse: PanelBox(.browsePanel) { LibraryList(browser: browser, type: type) }
        case .library: LibraryPanel(player: player, browser: browser, fonts: fonts, settings: settings)
        case .lyrics: LyricsPanel(player: player)
        case .playlists: RightPanel(browser: browser, fonts: fonts)
        }
    }

    /// Resize strips on the pane's shared edges and a grip near its top edge.
    private func handles(_ p: PaneID, frames: [PaneID: Rect], layout: PaneLayout, gap: Double, size: Size) -> some View {
        let f = frames[p]!
        let edges = PaneResize.movableEdges(of: p, layout: layout, frames: frames)
        return ZStack(alignment: .topLeading) {
            ForEach(edges.horizontal.filter { $0 == .trailing }, id: \.self) { e in
                strip(p, h: e, v: nil, frames: frames, layout: layout, gap: gap)
                    .frame(width: 8, height: f.height).offset(x: f.maxX - 4, y: f.minY)
                    .accessibilityIdentifier("resize-\(p.rawValue)-trailing")
            }
            ForEach(edges.vertical.filter { $0 == .bottom }, id: \.self) { e in
                strip(p, h: nil, v: e, frames: frames, layout: layout, gap: gap)
                    .frame(width: f.width, height: 8).offset(x: f.minX, y: f.maxY - 4)
                    .accessibilityIdentifier("resize-\(p.rawValue)-bottom")
            }
            // The grip shows on the selected pane only, in its top-left corner (the quick bar
            // takes the top-right); any pane also moves by dragging its body.
            if customize.engine.selection.contains(p.element.rawValue) {
                PaneGrip(pane: p, drag: paneDragGesture(p, frames: frames, layout: layout, size: size))
                    .offset(x: f.minX + 8, y: f.minY + 15)
            }
        }
    }

    private func strip(_ p: PaneID, h: HorizontalEdge?, v: VerticalEdge?, frames: [PaneID: Rect], layout: PaneLayout, gap: Double) -> some View {
        Color(white: 0, opacity: 0.0001)
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let start = resizeStart ?? (frames, customize.layout)
                        if resizeStart == nil { resizeStart = start }
                        let r = PaneResize(pane: p, horizontal: h, vertical: v, frames: start.frames, layout: start.layout, gap: gap)
                            .apply(dx: value.translation.width, dy: value.translation.height)
                        customize.guides = r.guides
                        customize.setLayout(r.layout, coalesce: "resize:\(p.rawValue)")
                    }
                    .onEnded { _ in
                        resizeStart = nil
                        customize.guides = []
                        customize.engine.endGesture()
                    }
            )
    }

    /// Dragging a pane (its body or its grip): follows the pointer in the panes' area, previews
    /// the snapped grid slot, and on release commits the layout — the pane always lands on the grid.
    private func paneDragGesture(_ p: PaneID, frames: [PaneID: Rect], layout: PaneLayout, size: Size) -> DragGesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let origin = areaAnchor.frame?.origin ?? .zero
                let point = Point(x: value.location.x - origin.x, y: value.location.y - origin.y)
                if paneDrag.drag?.pane != p {
                    customize.engine.select(p.element.rawValue)
                    paneDrag.drag = PaneDragSession(pane: p, pointer: point, target: nil, layout: layout, frames: frames)
                }
                let previous = paneDrag.drag?.target
                paneDrag.drag?.pointer = point
                paneDrag.drag?.target = PaneDrag.target(point: point, frames: frames, layout: layout, moving: p,
                                                         area: size, previous: previous)
            }
            .onEnded { value in
                guard let drag = paneDrag.drag, drag.pane == p else { paneDrag.drag = nil; return }
                let origin = areaAnchor.frame?.origin ?? .zero
                let point = Point(x: value.location.x - origin.x, y: value.location.y - origin.y)
                if let target = PaneDrag.target(point: point, frames: drag.frames, layout: drag.layout, moving: p,
                                                area: size, previous: nil) {
                    var next = drag.layout
                    next.move(p, to: target)
                    customize.setLayout(next)
                }
                paneDrag.drag = nil
            }
    }

    static func dropTarget(_ point: Point, frames: [PaneID: Rect], layout: PaneLayout, moving: PaneID) -> DropTarget? {
        PaneDrag.target(point: point, frames: frames, layout: layout, moving: moving)
    }
}
