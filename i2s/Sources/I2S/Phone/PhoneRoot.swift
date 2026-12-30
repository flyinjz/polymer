import Polymer

// i2s on iPhone: the same library, player, themes and settings as the desktop app, laid out for
// one hand. Pages scroll under a floating glass dock (the tabs, search, and the mini player);
// tapping the mini player raises Now Playing over the playing cover, which a swipe down puts
// away. Taps, scrolls, flings and long presses come from Polymer's touch input (`TouchTracker`).

enum PhoneTab: Equatable { case library, playlists, search }
enum PhoneLibraryView: Equatable { case albums, artists, songs }
/// A page pushed over a tab's root.
enum PhoneRoute: Equatable {
    case album(String)
    case artist(String)
    case playlist(UUID)
}
enum PhoneNowPlayingMode: Equatable { case art, lyrics, queue }

/// The type the phone draws in: the theme's typeface at phone sizes.
@MainActor
struct PhoneType {
    let regular: FontFace, bold: FontFace, fonts: UIFonts
    init(_ family: AppFontFamily, _ variant: FontVariant) {
        fonts = UIFonts.of(family, variant)
        regular = Fonts.face(family, .regular, variant)
        bold = Fonts.face(family, .bold, variant)
    }
    func text(_ size: Double) -> Font { Font(regular, size: size, fallbacks: Fonts.fallbacks) }
    func strong(_ size: Double) -> Font { Font(bold, size: size, fallbacks: Fonts.fallbacks) }
    func icon(_ size: Double) -> Font { PanelType(fonts: fonts).icon(size) }
    func mono(_ size: Double) -> Font { Font(Fonts.face(.geistMono, .regular), size: size, fallbacks: Fonts.fallbacks) }
}

/// The phone's colours, all from the theme and the playing cover.
struct PhoneInk {
    let ink: Color, ink2: Color, ink3: Color
    let fill: Color, fill2: Color, line: Color, sheen: Color
    let accent: Color, onAccent: Color, ground: Color
    init(_ theme: Theme, _ skin: Skin) {
        ink = theme.colors.textPrimary; ink2 = theme.colors.textSecondary; ink3 = theme.colors.textMuted
        fill = skin.lift(0.07); fill2 = skin.lift(0.13); line = skin.lift(0.1); sheen = skin.lift(0.16)
        accent = skin.accent; onAccent = skin.textOnAccent
        ground = Color(red: skin.bgVoid.red, green: skin.bgVoid.green, blue: skin.bgVoid.blue)
    }
}

private enum PhoneTypeKey: EnvironmentKey { static var defaultValue: PhoneType? { nil } }
private enum PhoneInkKey: EnvironmentKey { static var defaultValue: PhoneInk? { nil } }

extension EnvironmentValues {
    var phoneType: PhoneType? {
        get { self[PhoneTypeKey.self] }
        set { self[PhoneTypeKey.self] = newValue }
    }
    var phoneInk: PhoneInk? {
        get { self[PhoneInkKey.self] }
        set { self[PhoneInkKey.self] = newValue }
    }
}

/// The phone's whole screen, themed as the main window is.
struct PhoneRoot: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    var customize = CustomizeStore()
    var themes = ThemeManager()
    var settings = AppSettings()
    var start = PhoneStart()

    var body: some View {
        let t = customize.tokens
        let skin = themes.skin(tokens: t)
        let theme = Theme.i2s(skin)
        let type = PhoneType(t.typeface ?? .plexSans, t.variant)
        let ink = PhoneInk(theme, skin)
        let backdrop = WindowBackdrop(skin: skin, themes: themes, player: player, ambientKey: browser.library.ambientCoverKey,
                                      fade: settings.data.coverFade)
        PhoneShell(player: player, library: browser.library, type: type, ink: ink, backdrop: backdrop, start: start)
            .font(type.text(16))
            .foregroundStyle(ink.ink)
            .buttonStyle(PhonePressStyle())
            // The menu panel draws its own glass; no square plate behind it.
            .environment(\.drawsMenuSurface, false)
            .environment(\.phoneType, type)
            .environment(\.phoneInk, ink)
            .environment(\.skin, skin)
            .environment(\.appActions, AppActions(player: player, browser: browser))
            .environment(\.appSettings, settings)
            .environment(\.menuLook, Self.touchMenu(WindowRoot<EmptyView>.menuLook(t.typeface ?? .plexSans, t.variant)))
            .environment(\.accessibilityReduceMotion, SystemLook.shared.reducesMotion(settings.data.motion))
            .environment(\.coverInk, settings.data.coverInk)
            .background(ZStack { ink.ground; backdrop })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .theme(theme)
    }
}

/// Where the phone opens (the headless screens start on other pages).
struct PhoneStart: Equatable {
    var tab = PhoneTab.library
    var view = PhoneLibraryView.albums
    var route: PhoneRoute? = nil
    var nowPlaying = false
    var mode = PhoneNowPlayingMode.art
    var query = ""
}

/// The tabs, the pages pushed over them, the dock and Now Playing.
private struct PhoneShell: View {
    let player: Player
    let library: MusicLibrary
    let type: PhoneType
    let ink: PhoneInk
    let backdrop: WindowBackdrop
    @State var tab: PhoneTab
    @State var view: PhoneLibraryView
    @State var route: PhoneRoute?
    @State var nowPlaying: Bool
    @State var mode: PhoneNowPlayingMode
    @State var query: String
    /// How far a downward swipe has pulled Now Playing, in points.
    @State private var pull = 0.0
    /// How far a page pushed over the tabs is being dragged back from the left edge.
    @State private var edge = 0.0
    @Environment(\.safeAreaInsets) private var safe

    init(player: Player, library: MusicLibrary, type: PhoneType, ink: PhoneInk, backdrop: WindowBackdrop, start: PhoneStart) {
        self.player = player; self.library = library; self.type = type; self.ink = ink; self.backdrop = backdrop
        _tab = State(initialValue: start.tab); _view = State(initialValue: start.view); _route = State(initialValue: start.route)
        _nowPlaying = State(initialValue: start.nowPlaying); _mode = State(initialValue: start.mode); _query = State(initialValue: start.query)
    }

    static let open = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let close = Animation.spring(response: 0.42, dampingFraction: 1)
    static let push = Animation.spring(response: 0.38, dampingFraction: 0.92)

    var body: some View {
        // Read here, not inside the reader, so a change re-evaluates this view.
        let tab = tab, view = view, route = route, nowPlaying = nowPlaying, mode = mode, pull = pull, edge = edge
        let playing = player.hasTrack
        return GeometryReader { proxy in
            let size = proxy.size
            let nav = PhoneNav(
                go: { r in withAnimation(Self.push) { self.route = r } },
                back: { withAnimation(Self.push) { self.route = nil } },
                tab: { t in withAnimation(Self.push) { if self.tab == t { self.route = nil } else { self.tab = t; self.route = nil } } })
            ZStack(alignment: .bottom) {
                // The tab's page stays under a pushed page, as on iOS: going back finds it where it
                // was scrolled, and an edge swipe shows it sliding in from a third of the way left.
                let covered = route != nil
                let under = covered ? -size.width * 0.3 * (1 - min(1, edge / max(1, size.width))) : 0
                Group {
                    switch tab {
                    case .library:
                        PhoneLibraryPage(player: player, library: library, width: size.width, view: view, nav: nav,
                                         choose: { v in withAnimation(Self.push) { self.view = v } })
                            .transition(.opacity.animation(.easeOut(duration: 0.16)))
                    case .playlists:
                        PhonePlaylistsPage(player: player, library: library, width: size.width, nav: nav)
                            .transition(.opacity.animation(.easeOut(duration: 0.16)))
                    case .search:
                        PhoneSearchPage(player: player, library: library, width: size.width, query: $query, nav: nav)
                            .transition(.opacity.animation(.easeOut(duration: 0.16)))
                    }
                }
                .frame(width: size.width, height: size.height)
                // Dimmed while covered, lifting as an edge swipe uncovers it.
                .overlay(Color(white: 0, opacity: covered ? 0.32 * (1 - min(1, edge / max(1, size.width))) : 0).allowsHitTesting(false))
                .offset(x: under)
                // Fully covered, it is not drawn.
                .opacity(covered && edge == 0 ? 0 : 1)
                .allowsHitTesting(!covered)
                .animation(Self.push, value: covered)
                if let route {
                    PhoneRoutePage(player: player, library: library, route: route, width: size.width, nav: nav)
                        .frame(width: size.width, height: size.height)
                        // Its own copy of the window's backdrop, cut to the page, so the page under it
                        // does not show through.
                        .background(ZStack { ink.ground; backdrop })
                        .clipped()
                        .overlay(HStack(spacing: 0) { ink.line.frame(width: edge > 0 ? 1 : 0); Spacer(minLength: 0) }.allowsHitTesting(false))
                        .offset(x: edge)
                        .transition(.move(edge: .trailing).animation(Self.push))
                }
                // Swiping from the left edge takes a pushed page back, following the finger.
                if route != nil && !nowPlaying {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: 22, height: size.height).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 6)
                                .onChanged { v in self.edge = max(0, v.translation.width) }
                                .onEnded { v in
                                    let fling = v.predictedEndLocation.x - v.location.x
                                    withAnimation(Self.push) {
                                        if v.translation.width > size.width * 0.3 || fling > 120 { self.route = nil }
                                        self.edge = 0
                                    }
                                })
                            .accessibilityIdentifier("phone-edge-back")
                        Spacer(minLength: 0)
                    }
                    .frame(width: size.width, height: size.height)
                }
                if !nowPlaying {
                    PhoneDock(player: player, tab: tab, width: size.width, playing: playing, nav: nav) {
                        withAnimation(Self.open) { self.nowPlaying = true; self.pull = 0 }
                    }
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: max(8, safe.bottom - 6), trailing: 0))
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
                }
                if nowPlaying {
                    PhoneNowPlaying(player: player, backdrop: backdrop, size: size, mode: mode,
                                    setMode: { m in withAnimation(Self.push) { self.mode = self.mode == m ? .art : m } },
                                    pulled: { dy in self.pull = max(0, dy) },
                                    released: { dy, speed in
                                        if dy > size.height * 0.2 || speed > 900 {
                                            withAnimation(Self.close) { self.nowPlaying = false; self.pull = 0 }
                                        } else {
                                            withAnimation(Self.open) { self.pull = 0 }
                                        }
                                    },
                                    dismiss: { withAnimation(Self.close) { self.nowPlaying = false; self.pull = 0 } },
                                    show: { r in withAnimation(Self.close) { self.nowPlaying = false; self.pull = 0; self.tab = .library; self.route = r } })
                        .offset(y: pull)
                        .transition(.move(edge: .bottom).animation(Self.open))
                }
            }
        }
    }
}

/// Moving between pages.
struct PhoneNav {
    let go: (PhoneRoute) -> Void
    let back: () -> Void
    let tab: (PhoneTab) -> Void
}

// MARK: Shared parts

/// A page's large title, as iOS draws it.
struct PhoneTitle: View {
    let text: String
    @Environment(\.phoneType) private var type
    @Environment(\.safeAreaInsets) private var safe
    var body: some View {
        Text(text).styledFont(type!.strong(34)).lineLimit(1)
            .padding(EdgeInsets(top: safe.top + 10, leading: 20, bottom: 14, trailing: 20))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A section's heading, with a quiet note or an action on the right.
struct PhoneSection: View {
    let title: String
    var note: String = ""
    var action: (title: String, run: () -> Void)? = nil
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        HStack(alignment: .bottom) {
            Text(title).styledFont(type!.strong(21)).lineLimit(1)
            Spacer(minLength: 8)
            if let action {
                Button(action: action.run) { Text(action.title).styledFont(type!.text(15)).foregroundStyle(ink!.accent) }
            } else if !note.isEmpty {
                Text(note).styledFont(type!.mono(12)).foregroundStyle(ink!.ink3).lineLimit(1)
            }
        }
        .padding(EdgeInsets(top: 26, leading: 20, bottom: 12, trailing: 20))
    }
}

/// A cover with the phone's rounding and a hairline round it.
struct PhoneCover: View {
    let library: MusicLibrary
    let key: String?
    let size: Double
    var radius = 10.0
    var round = false
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let r = round ? size / 2 : radius
        CoverView(library: library, key: key, size: size, type: PanelType(fonts: type!.fonts))
            .clipShape(RoundedRectangle(cornerRadius: r))
            .overlay(Color.clear.border(ink!.line, width: 1, cornerRadius: r).allowsHitTesting(false))
    }
}

/// A bare glyph with a finger-sized target (44 pt).
struct PhoneIconButton: View {
    let glyph: String
    let size: Double
    var tint: Color? = nil
    var box = 44.0
    let id: String
    let action: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        Button(action: action) {
            Text(glyph).styledFont(type!.icon(size))
                .foregroundStyle(tint ?? ink!.ink)
                .frame(width: max(44, box), height: max(44, box))
        }
        .accessibilityIdentifier(id)
    }
}

/// A capsule that reads as one choice among a few; filled in the ink when chosen.
struct PhoneChip: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        Button(action: action) {
            Text(title).styledFont(type!.strong(14))
                .foregroundStyle(on ? ink!.ground : ink!.ink)
                .padding(horizontal: 15, vertical: 0)
                .frame(height: 34)
                .background(ZStack {
                    RoundedRectangle(cornerRadius: 17).foregroundStyle(on ? ink!.ink : ink!.fill)
                    if !on { Color.clear.border(ink!.line, width: 1, cornerRadius: 17) }
                })
        }
        .accessibilityIdentifier("phone-chip-\(title.lowercased())")
    }
}

/// Glass of our own making: the solid ground, lifted, a hairline round it and a sheen on top.
struct PhoneGlass: View {
    let radius: Double
    @Environment(\.phoneInk) private var ink
    var body: some View {
        ZStack(alignment: .top) {
            BackdropBlur(radius: 28).clipShape(RoundedRectangle(cornerRadius: radius))
            RoundedRectangle(cornerRadius: radius).foregroundStyle(ink!.ground.opacity(0.62))
            RoundedRectangle(cornerRadius: radius).foregroundStyle(ink!.fill)
            Color.clear.border(ink!.line, width: 1, cornerRadius: radius)
        }
        .allowsHitTesting(false)
    }
}

enum PhoneTime {
    /// "3:07", or "1:02:45" past an hour.
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = s % 3600 / 60, r = s % 60
        let ss = r < 10 ? "0\(r)" : "\(r)"
        if h > 0 { return "\(h):" + (m < 10 ? "0\(m)" : "\(m)") + ":" + ss }
        return "\(m):" + ss
    }

    /// "2 hr 14 min" or "48 min".
    static func span(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60) hr \(m % 60) min" : "\(m) min"
    }
}

extension PhoneRoot {
    /// The desktop's menu look at finger size: 36 pt rows, 16.7 pt type, a 319 pt panel with
    /// round corners.
    static func touchMenu(_ look: MenuLook) -> MenuLook {
        var l = look
        l.scale = 1.45
        l.cornerRadius = 16
        return l
    }
}

/// A finger on a button dims it at once and it comes back softly when lifted: the touch
/// answer a phone gives, where a desktop shows hover.
struct PhonePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.22), value: configuration.isPressed)
    }
}
