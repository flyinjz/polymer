import Polymer

struct UIFonts {
    let ui: Font, small: Font, mono: Font, icon: Font
    /// Player bar title, search field, player times, status bar.
    let title: Font, search: Font, time: Font, status: Font
    /// The search field's magnifier and repeat; previous / next; play / pause.
    let iconSmall: Font, step: Font, iconLarge: Font

    @MainActor init() {
        ui = Font(Fonts.face("Geist-Regular.otf"), size: 13)
        small = Font(Fonts.face("Geist-Regular.otf"), size: 11)
        let mono = Fonts.face("GeistMono-Regular.otf"), icons = Fonts.face("SymbolsNerdFont-Regular.ttf")
        self.mono = Font(mono, size: 12)
        title = Font(mono, size: 13)
        search = Font(mono, size: 11.5)
        time = Font(mono, size: 10)
        status = Font(mono, size: 11)
        icon = Font(icons, size: 15)
        iconSmall = Font(icons, size: 12)
        step = Font(icons, size: 20)
        iconLarge = Font(icons, size: 26)
    }
}

/// The main window: top strip, player bar, the columns of panes and the status bar, a grid gap
/// apart. Customize mode docks the inspector on the right and shows resize handles on the panes.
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
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let t = customize.tokens
        // The one place the theme is applied: model + cover accent + tokens -> skin -> Polymer tokens.
        let skin = themes.skin(tokens: t)
        let theme = Theme.i2s(skin)
        ZStack(alignment: .topTrailing) {
            let d = settings.data
            VStack(spacing: t.gap) {
                TopBar(fonts: fonts, sidebarVisible: $sidebarVisible, customize: customize)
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
            if ui.paletteOpen {
                CommandPaletteView(player: player, browser: browser, ui: ui, fonts: fonts) { run($0) }
                    .environment(\.skin, skin)
                    .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface))
                    // meimei: the palette fades in and out over 0.15 s.
                    .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.15)))
            }
            if customize.isCustomizing {
                CustomizeInspector(store: customize, fonts: fonts)
                    .frame(width: 304)
                    .padding(EdgeInsets(top: 47, leading: 0, bottom: 14, trailing: 14))
            }
        }
        .font(Font(fonts.mono.face, size: 12))
        .foregroundStyle(theme.colors.textPrimary)
        .background(WindowBackdrop(skin: skin, themes: themes, player: player))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onKeyPress(keys: [.escape, .upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard customize.isCustomizing else { return .ignored }
            let step = press.modifiers.contains(.shift) ? 10.0 : 1.0
            switch press.key {
            case .escape: customize.isCustomizing = false
            case .upArrow: customize.nudge(dx: 0, dy: -step)
            case .downArrow: customize.nudge(dx: 0, dy: step)
            case .leftArrow: customize.nudge(dx: -step, dy: 0)
            default: customize.nudge(dx: step, dy: 0)
            }
            return .handled
        }
        .librarySheets(browser: browser)
        .theme(theme)
        .upNextSheet(player: player)
        .metadataSheets(manager: LibraryManager.shared, settings: settings)
        .onChange(of: 0, initial: true) { _, _ in ui.openWindow = openWindow }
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
/// edges get resize handles (snapping, with guides) and each pane a grip to drag it to another
/// column or stack.
struct PaneArea: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    let customize: CustomizeStore
    let settings: AppSettings
    let sidebarVisible: Bool
    @State private var resizeStart: (frames: [PaneID: Rect], layout: PaneLayout)? = nil
    @Environment(\.theme) private var theme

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
            ZStack(alignment: .topLeading) {
                ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { p in
                    let f = frames[p]!
                    pane(p).frame(width: f.width, height: f.height, alignment: .topLeading)
                        .frame(width: f.width + 2, height: f.height + 2).clipped()   // keeps the corner ticks, cuts a too-wide table
                        .offset(x: f.minX - 1, y: f.minY - 1)
                }
                if editing {
                    ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { p in
                        handles(p, frames: frames, layout: layout, gap: gap)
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

    /// Resize strips on the pane's shared edges and a grip on its top edge.
    private func handles(_ p: PaneID, frames: [PaneID: Rect], layout: PaneLayout, gap: Double) -> some View {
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
            grip(p, frames: frames, layout: layout)
                .offset(x: f.midX - 18, y: f.minY - 3)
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

    /// Drag a pane by its grip: dropped on another pane's left or right quarter it starts a new
    /// column there, on its top or bottom half it stacks above or below it.
    private func grip(_ p: PaneID, frames: [PaneID: Rect], layout: PaneLayout) -> some View {
        theme.colors.textSecondary.frame(width: 36, height: 6)
            .border(theme.colors.border)
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onEnded { value in
                        guard let f = frames[p] else { return }
                        let drop = Point(x: f.midX - 18 + value.location.x, y: f.minY - 3 + value.location.y)
                        guard let target = Self.dropTarget(drop, frames: frames, layout: layout, moving: p) else { return }
                        var l = layout
                        l.move(p, to: target)
                        customize.setLayout(l)
                    }
            )
            .accessibilityIdentifier("grip-\(p.rawValue)")
    }

    static func dropTarget(_ point: Point, frames: [PaneID: Rect], layout: PaneLayout, moving: PaneID) -> DropTarget? {
        for (q, r) in frames where q != moving && r.contains(point) {
            guard let c = layout.columnIndex(of: q), let i = layout.columns[c].panes.firstIndex(of: q) else { continue }
            if point.x < r.minX + r.width / 4 { return .newColumn(index: c) }
            if point.x > r.maxX - r.width / 4 { return .newColumn(index: c + 1) }
            return .stack(column: c, index: point.y < r.midY ? i : i + 1)
        }
        return nil
    }
}
