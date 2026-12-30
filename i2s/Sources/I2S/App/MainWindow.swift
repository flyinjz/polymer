import Polymer

struct UIFonts: Equatable {
    let ui: Font, small: Font, mono: Font, icon: Font
    /// Player bar title, search field, player times, status bar.
    let title: Font, search: Font, time: Font, status: Font
    /// The search field's magnifier and repeat; previous / next; play / pause.
    let iconSmall: Font, step: Font, iconLarge: Font

    /// Headings.
    let bold: Font
    /// The icons' size against the design's: the setting and the pack's own (`IconTheme.drawnScale`).
    let iconScale: Double

    /// The fonts of the window's typeface at the icon size in use, made once each.
    @MainActor static func of(_ family: AppFontFamily, _ variant: FontVariant = FontVariant()) -> UIFonts {
        let scale = IconTheme.shared.drawnScale, key = Key(family: family, variant: variant)
        if let f = made[key], f.iconScale == scale { return f }
        let f = UIFonts(family, variant, iconScale: scale)
        made[key] = f
        return f
    }
    @MainActor private static var made: [Key: UIFonts] = [:]
    struct Key: Hashable { let family: AppFontFamily, variant: FontVariant }
    /// The variant these are, for headings at a weight of their own.
    let variant: FontVariant

    @MainActor init(_ family: AppFontFamily = .plexSans, _ variant: FontVariant = FontVariant(), iconScale: Double = 1) {
        self.variant = variant
        self.iconScale = iconScale
        let fb = Fonts.fallbacks
        bold = Font(Fonts.face(family, .bold, variant), size: 13, fallbacks: fb)
        let plex = Fonts.face(family, .regular, variant), icons = Fonts.face("SymbolsNerdFont-Regular.ttf")
        ui = Font(plex, size: 13, fallbacks: fb)
        small = Font(plex, size: 11, fallbacks: fb)
        self.mono = Font(plex, size: 12, fallbacks: fb)
        title = Font(plex, size: 13, fallbacks: fb)
        search = Font(plex, size: 11.5, fallbacks: fb)
        time = Font(plex, size: 10, fallbacks: fb)
        status = Font(plex, size: 11, fallbacks: fb)
        icon = Font(icons, size: 15 * iconScale, fallbacks: Fonts.icons)
        iconSmall = Font(icons, size: 12 * iconScale, fallbacks: Fonts.icons)
        step = Font(icons, size: 20 * iconScale, fallbacks: Fonts.icons)
        iconLarge = Font(icons, size: 26 * iconScale, fallbacks: Fonts.icons)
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
    @State private var idleFade = IdleFade()
    @Environment(\.windowControl) private var windowControl
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let t = customize.tokens
        // The one place the theme is applied: model + cover accent + tokens -> skin -> Polymer tokens.
        let skin = {
            var s = themes.skin(tokens: t)
            s.selectionStyle = settings.data.selectionStyle
            s.edge = Skin.edge(density: settings.data.density, radius: s.radius, pane: s.pane, gap: t.gap)
            return s
        }()
        // The panes and bars draw in the window's typeface; Customize keeps its own.
        let type = UIFonts.of(t.typeface ?? .plexSans, t.variant)
        let theme = Theme.i2s(skin)
        ZStack(alignment: .topTrailing) {
            let d = settings.data
            let dim = idleFade.idle && !customize.isCustomizing
            HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
            // One gap everywhere: between the rows, between the panes and to the window's edges.
            // The title strip includes the gap under it, so its controls sit centred. With no gap
            // the rows meet and one line parts them, as one line parts the panes.
            let seamless = t.gap <= 0
            VStack(spacing: 0) {
                TopBar(fonts: type, sidebarVisible: $sidebarVisible, customize: customize, themes: themes, settings: settings, gap: t.gap)
                    .frame(height: TopBar.height + t.gap)
                    .idleDimmed(dim)
                VStack(spacing: t.gap) {
                    if d.playerBarPosition == .top {
                        rowLine(seamless, skin)
                        PlayerBar(player: player, fonts: type, style: d.playerBarStyle).idleDimmed(dim)
                    }
                    rowLine(seamless, skin)
                    PaneArea(player: player, browser: browser, fonts: type, customize: customize, settings: settings,
                             sidebarVisible: sidebarVisible)
                        .environment(\.idleDim, dim)
                        .frame(maxHeight: .infinity)
                    if d.playerBarPosition == .bottom {
                        rowLine(seamless, skin)
                        PlayerBar(player: player, fonts: type, style: d.playerBarStyle).idleDimmed(dim)
                    }
                    if d.showStatusBar {
                        rowLine(seamless, skin)
                        StatusBar(browser: browser, fonts: type, settings: d)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: t.gap, bottom: t.gap, trailing: t.gap))
            }
            .environment(\.panelSeams, seamless)
            .id(UIFonts.Key(family: t.typeface ?? .plexSans, variant: t.variant))   // views that skip on equal data still take the new face
            .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface, variant: t.variant))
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
                    .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface, variant: t.variant))
                    // meimei: the palette fades in and out over 0.15 s.
                    .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.15)))
            }
        }
        .font(Font(fonts.mono.face, size: 12))
        .environment(\.accessibilityReduceMotion, SystemLook.shared.reducesMotion(settings.data.motion))
        .environment(\.menuLook, WindowRoot<EmptyView>.menuLook(t.typeface ?? .plexSans, t.variant))
        .foregroundStyle(theme.colors.textPrimary)
        .background(WindowBackdrop(skin: skin, themes: themes, player: player, ambientKey: browser.library.ambientCoverKey,
                                   fade: settings.data.coverFade))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination { paths, _ in MusicDrop.perform(paths, player: player, browser: browser, folders: LibraryManager.shared?.folders).accepted }
        .librarySheets(browser: browser)
        .theme(theme)
        .upNextSheet(player: player)
        .metadataSheets(manager: LibraryManager.shared, settings: settings)
        .environment(\.coverInk, settings.data.coverInk)
        .environment(\.upNextClock, settings.data.upNextClock)
        .environment(\.dotNumerals, settings.data.dotNumerals)
        .onChange(of: 0, initial: true) { _, _ in
            ui.openWindow = openWindow
            ui.run = run
            customize.link(themes: themes, settings: settings)
        }
        .onChange(of: settings.data.idleFade, initial: true) { _, seconds in idleFade.run(after: seconds) }
        .onChange(of: settings.data.systemWindowFrame, initial: true) { _, sys in
            windowControl.setCornerStyle(sys ? .system : .square)
        }
    }

    /// The line between two rows that meet.
    @ViewBuilder private func rowLine(_ on: Bool, _ skin: Skin) -> some View {
        if on, skin.borderWidth > 0 { skin.hairline.frame(height: skin.borderWidth).frame(maxWidth: .infinity) }
    }

    /// The palette's commands that need the window (meimei `PaletteCommand` in MainWindowView).
    private func run(_ command: PaletteCommand) {
        switch command {
        case .settings: ui.openSettings()
        case .equalizer: openWindow(id: AppWindows.equalizer)
        case .miniPlayer: openWindow(id: AppWindows.mini)
        case .goToCurrent: if let t = player.current { browser.open(.album(t.albumKey)); browser.selection = [t.id] }
        case .newPlaylist: browser.newPlaylist(with: browser.selectedRows.map(\.id))
        case .importPlaylist: MusicDrop.importPlaylists(player: player, browser: browser)
        case .getInfo: LibraryManager.shared?.showInfo(browser.selection.first)
        case .library: openWindow(id: AppWindows.library)
        case .addMusic:
            if let folders = LibraryManager.shared?.folders { AddFolderPanel.run(folders); return }
            let library = browser.library
            Platform.fileDialogs.openFolder(FileDialogOptions(title: "Choose Music Folder", directory: library.musicFolder)) { path in
                if let path { library.chooseMusicFolder(path) }
            }
        }
    }
}

/// The columns of panes, placed by `PaneGeometry` from the layout. The line between two panes
/// drags to resize them, always. While customizing, dragging a pane moves it: the panes go blank
/// and `PaneShapes` shows where everything would land (panes never move freely off the grid).
struct PaneArea: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    let customize: CustomizeStore
    let settings: AppSettings
    let sidebarVisible: Bool
    @State private var paneDrag = PaneDragModel()
    @State private var areaAnchor = FrameAnchor()
    @Environment(\.skin) private var skin
    @Environment(\.idleDim) private var idleDim

    var body: some View {
        var layout = customize.layout
        // meimei MainWindowView.isVisible: the sidebar toggle and the panel settings. Lyrics show by
        // the layout's hidden set (i2s keeps meimei's `showLyrics` there, Customize/CustomizeData.swift).
        if !sidebarVisible || !settings.data.showSidebar { layout.hidden.formUnion([.nowPlaying, .browse]) }
        if !settings.data.showAlbumGrid { layout.hidden.insert(.playlists) }
        let gap = customize.tokens.gap, editing = customize.isCustomizing, lifted = paneDrag.lifted
        // `PaneGeometry` reckons with a 12 pt inset around the cover; the card's height takes up the difference.
        let info = NowPlayingPanel.infoHeight(playing: player.hasTrack, settings.data) - (skin.edge - 12)
        return GeometryReader { proxy in
            let frames = PaneGeometry.frames(layout, size: proxy.size, gap: gap, info: info)
            ZStack(alignment: .topLeading) {
                ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { p in
                    let f = frames[p]!
                    let content = pane(p)
                        .frame(width: f.width, height: f.height, alignment: .topLeading)
                        .clipped()   // cuts a too-wide table
                    // The drag gesture sits inside `.offset` so hit-testing is in the pane's
                    // shifted coordinates and its content frame never overlaps another pane.
                    if editing {
                        content.opacity(lifted == nil ? 1 : 0)
                            .gesture(paneDragGesture(p, frames: frames, layout: layout, size: proxy.size))
                            .pointerStyle(lifted == nil ? .grabIdle : .grabActive)
                            .offset(x: f.minX, y: f.minY)
                    } else {
                        content.offset(x: f.minX, y: f.minY)
                    }
                }
                if gap <= 0, lifted == nil {
                    PaneSeams(frames: frames, width: skin.borderWidth, color: skin.hairline)
                }
                if lifted == nil {
                    ForEach(PaneBoundary.all(layout: layout, frames: frames, gap: gap), id: \.id) { b in
                        PaneDivider(boundary: b, frames: frames, layout: layout, gap: gap, info: info, customize: customize)
                            .offset(x: b.strip.minX, y: b.strip.minY)
                    }
                }
                if editing {
                    PaneShapes(model: paneDrag, gap: gap, info: info, size: proxy.size)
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
        case .nowPlaying: NowPlayingPanel(player: player, fonts: fonts)
        case .browse: PanelBox(.browsePanel) { LibraryList(browser: browser, type: type) }.idleDimmed(idleDim)
        case .library: LibraryPanel(player: player, browser: browser, fonts: fonts, settings: settings)
        case .lyrics: LyricsPanel(player: player)
        case .playlists: RightPanel(browser: browser, fonts: fonts).idleDimmed(idleDim)
        case .upNext: UpNextPane(player: player, fonts: fonts)
        case .song: SongPane(player: player, browser: browser, type: type)
        case .recent: RecentPane(player: player, browser: browser, type: type)
        }
    }

    /// Dragging a pane by its body: aims at the grid slot under the pointer, and on release
    /// commits the layout, so the pane always lands on the grid.
    private func paneDragGesture(_ p: PaneID, frames: [PaneID: Rect], layout: PaneLayout, size: Size) -> DragGesture {
        func aim(_ location: Point) {
            let origin = areaAnchor.frame?.origin ?? .zero
            paneDrag.aim(PaneDrag.target(point: Point(x: location.x - origin.x, y: location.y - origin.y), frames: paneDrag.frames,
                                         layout: paneDrag.layout, moving: p, area: size, previous: paneDrag.target))
        }
        return DragGesture(minimumDistance: 4)
            .onChanged { value in
                if paneDrag.lifted != p {
                    customize.engine.select(p.element.rawValue)
                    paneDrag.lift(p, layout: layout, frames: frames)
                }
                aim(value.location)
            }
            .onEnded { value in
                guard paneDrag.lifted == p else { return paneDrag.drop() }
                aim(value.location)
                if let target = paneDrag.target {
                    // The panes hidden only by the sidebar button or a setting stay out of the saved set.
                    var next = customize.layout
                    next.move(p, to: target)
                    customize.setLayout(next)
                }
                paneDrag.drop()
            }
    }

    static func dropTarget(_ point: Point, frames: [PaneID: Rect], layout: PaneLayout, moving: PaneID) -> DropTarget? {
        PaneDrag.target(point: point, frames: frames, layout: layout, moving: moving)
    }
}

/// The line between two panes: thin and quiet until the pointer is on it, then dragged to resize
/// them. It locks on to useful sizes (the design's, a matching column, equal halves, the cover's
/// own height) and shows the accent there; ⌥ drags freely, a double click puts the design back.
private struct PaneDivider: View {
    let boundary: PaneBoundary
    let frames: [PaneID: Rect]
    let layout: PaneLayout
    let gap: Double
    let info: Double
    let customize: CustomizeStore
    @State private var start: (frames: [PaneID: Rect], layout: PaneLayout)?
    @State private var hovered = false
    @State private var locked = false
    @Environment(\.theme) private var theme

    var body: some View {
        let column = boundary.kind == .column, s = boundary.strip, on = hovered || start != nil
        ZStack {
            Color(white: 0, opacity: 0.0001)
            Capsule().foregroundStyle(locked ? theme.colors.accent : theme.colors.textPrimary.opacity(start != nil ? 0.6 : 0.35))
                .frame(width: column ? 2 : max(0, s.width - 2 * inset), height: column ? max(0, s.height - 2 * inset) : 2)
                .opacity(on ? 1 : 0)
                .animation(.easeOut(duration: 0.12), value: on)
                .animation(.easeOut(duration: 0.12), value: locked)
        }
        .frame(width: s.width, height: s.height)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onClick { if $0.count == 2 { customize.setLayout(boundary.reset(customize.layout)) } }
        .gesture(DragGesture(minimumDistance: 1).onChanged(drag).onEnded { _ in
            start = nil
            locked = false
            customize.engine.endGesture()
        })
        .pointerStyle(column ? .columnResize : .rowResize)
        .accessibilityIdentifier(boundary.id)
    }

    /// The line stops short of the panes' corners.
    private var inset: Double { max(gap <= 0 ? 0 : 6, gap <= 0 ? 0 : theme.radii.medium) }

    private func drag(_ value: DragGesture.Value) {
        let from = start ?? (frames, customize.layout)
        if start == nil { start = from }
        let r = PaneResize(pane: boundary.pane, horizontal: boundary.kind == .column ? .trailing : nil,
                           vertical: boundary.kind == .stack ? .bottom : nil, frames: from.frames, layout: from.layout, gap: gap, info: info)
            .apply(dx: value.translation.width, dy: value.translation.height, snapping: !value.modifiers.contains(.option))
        if locked != !r.guides.isEmpty { locked = !r.guides.isEmpty }
        if r.layout != customize.layout { customize.setLayout(r.layout, coalesce: boundary.id) }
    }
}
