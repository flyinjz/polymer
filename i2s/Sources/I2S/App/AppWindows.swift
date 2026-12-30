// The app's windows besides the main one (`I2S.windows`): Equalizer, Mini Player and Settings. They
// share the one `Player`, `Equalizer`, `CustomizeStore` and `AppSettings`, so a change in one shows
// in every open window.
import Polymer

@MainActor
enum AppWindows {
    static let equalizer = "equalizer", mini = "mini", settings = "settings", library = "library"

    /// The Library window (title bar's library icon, ⇧⌘L): folders, scanning, missing files, metadata, upkeep.
    static func libraryWindow(_ manager: LibraryManager, player: Player, browser: Browser, settings: AppSettings, themes: ThemeManager, fonts: UIFonts, customize: CustomizeStore) -> Window {
        Window("Library", id: library, defaultSize: LibraryManagerView.size, minSize: LibraryManagerView.minSize,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts, themes: themes, settings: settings) { LibraryManagerView(manager: manager, player: player, browser: browser, fonts: fonts, settings: settings) }
        }
    }

    static func equalizerWindow(_ eq: Equalizer, fonts: UIFonts, customize: CustomizeStore, themes: ThemeManager? = nil, settings: AppSettings? = nil) -> Window {
        Window("Equalizer", id: equalizer, defaultSize: EqualizerView.size, minSize: Size(width: 760, height: 520),
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts, themes: themes, settings: settings) { EqualizerView(eq: eq, fonts: fonts) }
        }
    }

    static func miniWindow(_ player: Player, fonts: UIFonts, customize: CustomizeStore, themes: ThemeManager? = nil, settings: AppSettings? = nil) -> Window {
        Window("Mini Player", id: mini, defaultSize: MiniPlayerView.size, resizable: false, floating: true,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: customize, fonts: fonts, themes: themes, settings: settings) { MiniPlayerView(player: player, fonts: fonts) }
        }
    }

    /// Settings (⌘,): the pages over the live preferences, theme and Customize store.
    static func settingsWindow(_ models: SettingsModels, fonts: UIFonts) -> Window {
        Window("Settings", id: settings, defaultSize: SettingsView.size, minSize: SettingsView.minSize,
               titleBarHidden: true, windowButtonsHidden: true, cornerStyle: .square) {
            WindowRoot(customize: models.customize, fonts: fonts, themes: models.themes, settings: models.settings) { SettingsView(models: models) }
        }
    }
}

/// What every i2s window sets up: theme (with the Customize accent), type, Customize; with
/// `themes`, the cover-derived skin as the main window has it.
struct WindowRoot<Content: View>: View {
    let customize: CustomizeStore
    let fonts: UIFonts
    var themes: ThemeManager? = nil
    /// The window's corners and its own buttons follow these.
    var settings: AppSettings? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let t = customize.tokens
        let skin = themes?.skin(tokens: t)
        let theme = skin.map { Theme.i2s($0) } ?? Theme.i2s
        ZStack(alignment: .topLeading) {
            content()
            if customize.isCustomizing {
                CustomizeSnapGuides(state: customize.engine)
            }
        }
            .environment(\.skin, skin ?? .stock)
            .environment(\.appSettings, settings)
            .background(WindowGlass(skin: skin ?? .stock, corners: (settings?.data ?? AppSettingsData()).windowCorners(skin?.radius ?? 0)))
            .environment(\.textLook, TextLook(textScale: t.textScale, typeface: t.typeface, variant: t.variant))
            .customizeState(customize.engine)
            .environment(\.customizeStore, customize)
            .font(Font(fonts.mono.face, size: 12))
            .environment(\.menuLook, Self.menuLook(t.typeface ?? .plexSans, t.variant))
            .foregroundStyle(theme.colors.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .theme(theme)
    }
}

/// What a window besides the main one is made of: the theme's glass over whatever is behind the
/// window, at the panes' tint and strength (Customize's glass controls change it with them); the
/// solid background in a look without glass, and on a system that cannot blur behind a window.
struct WindowGlass: View {
    let skin: Skin
    let corners: WindowCornerStyle
    @Environment(\.windowControl) private var window

    var body: some View {
        let glass = skin.pane == .glass
        ZStack {
            if !glass || !window.canBlurBehind { skin.bgVoid }
            if glass { skin.glassTint.opacity(skin.panelOpacity) }
        }
        .overlay(Color.clear.border(skin.hairline, width: skin.borderWidth, cornerRadius: corners.radius))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .onChange(of: glass ? (skin.isLight ? WindowBlur.light : .dark) : nil, initial: true) { _, blur in window.setBlurBehind(blur) }
        .onChange(of: corners, initial: true) { _, style in window.setCornerStyle(style) }
    }
}

extension WindowRoot {
    /// Menus in the window's typeface with the icon pack's glyphs (meimei `AppMenu`).
    static func menuLook(_ family: AppFontFamily, _ variant: FontVariant = FontVariant()) -> MenuLook {
        let key = UIFonts.Key(family: family, variant: variant)
        let scale = IconTheme.shared.drawnScale
        if let cached = MenuLooks.cache[key], cached.scale == scale { return cached.look }
        let look = MenuLook(iconFont: Font.icon(11),
                            textFace: Fonts.face(family, .regular, variant), boldFace: Fonts.face(family, .bold, variant)) { role in
            IconTheme.shared.code(for: role)?.glyphString
        }
        MenuLooks.cache[key] = (scale, look)
        return look
    }
}

@MainActor private enum MenuLooks {
    static var cache: [UIFonts.Key: (scale: Double, look: MenuLook)] = [:]
}

/// The app's own window buttons (meimei `WindowControls`): close, minimise and (optionally) zoom,
/// or close alone, drawn as Settings → Window Buttons asks (outline, filled or icon only; square,
/// rounded or circle; the theme's, the accent's or each button's own colour; glyphs on hover).
struct WindowSquares: View {
    var zoom = false
    var closeOnly = false
    /// Prefix of the buttons' ids (`<prefix>-close`, `-minimize`, `-zoom`).
    let prefix: String
    @Environment(\.windowControl) private var window
    @Environment(\.appSettings) private var settings
    @Environment(\.theme) private var theme
    @State private var hoveringGroup = false

    enum Kind: String { case close, minimize, zoom }

    var body: some View {
        let d = settings?.data ?? AppSettingsData()
        var kinds: [Kind] = closeOnly ? [.close] : zoom ? [.close, .minimize, .zoom] : [.close, .minimize]
        if d.windowControlCloseLast { kinds = kinds.filter { $0 != .close } + [.close] }
        let glyphs: Bool = switch (d.windowControlStyle, d.windowControlGlyphs) {
        case (.bare, _), (_, .always): true
        case (_, .hover): hoveringGroup
        case (_, .never): false
        }
        return HStack(spacing: d.windowControlStyle == .bare ? d.windowControlSpacing + 2 : d.windowControlSpacing) {
            ForEach(kinds, id: \.self) { kind in
                WindowControlButton(id: "\(prefix)-\(kind.rawValue)", kind: kind, data: d, showsGlyph: glyphs,
                                    ink: theme.colors.textPrimary, accent: theme.colors.accent) { perform(kind) }
            }
        }
        .onHover { hoveringGroup = $0 }
        .animation(Motion.hover, value: glyphs)
        .element(.windowControls)
    }

    private func perform(_ kind: Kind) {
        switch kind {
        case .close: window.close()
        case .minimize: window.minimize()
        case .zoom: window.zoom()
        }
    }
}

private struct WindowControlButton: View {
    let id: String
    let kind: WindowSquares.Kind
    let data: AppSettingsData
    let showsGlyph: Bool
    /// The theme's primary text and accent (meimei: `skin.textPrimary`, `skin.accent`).
    let ink: Color
    let accent: Color
    let action: @MainActor () -> Void
    @State private var hovering = false

    private static let icons = Fonts.face("SymbolsNerdFont-Regular.ttf")

    var body: some View {
        let side = data.windowControlSide, style = data.windowControlStyle
        let iconScale = style == .bare ? min(1, data.windowControlIconScale * 1.35) : data.windowControlIconScale
        let width = style == .outline ? data.windowControlBorder : 0
        Button(action: action) {
            ZStack {
                shape.foregroundStyle(fill)
                if width > 0 { ring(width).foregroundStyle(border) }
                Text(Glyph.role("window." + kind.rawValue))
                    .font(Font(Self.icons, size: side * iconScale, fallbacks: Fonts.icons))
                    .foregroundStyle(glyphColor)
                    .opacity(showsGlyph ? 1 : 0)
            }
            .frame(width: side, height: side)
            .animation(Motion.hover, value: hovering)
            .frame(width: side + 6, height: side + 6)
            .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
        .help(kind == .close ? "Close" : kind == .minimize ? "Minimize" : "Zoom")
    }

    /// The button's own colour at rest.
    private var base: Color {
        switch data.windowControlColoring {
        case .accent: accent
        case .custom: data.windowControlColors[kind.rawValue].map { Color(hex: $0) } ?? ink
        case .theme: data.windowControlAccent ? accent : ink
        }
    }

    private var hoverColor: Color { data.windowControlHover == .accent ? accent : base }
    private var rest: Double { data.windowControlRestOpacity }

    private var glyphColor: Color {
        switch data.windowControlStyle {
        case .bare: return hovering ? hoverColor : base.opacity(rest)
        case .outline, .filled:
            guard hovering else { return base.opacity(min(1, rest + 0.3)) }
            if data.windowControlHover == .brighten { return base }
            return 0.2126 * hoverColor.red + 0.7152 * hoverColor.green + 0.0722 * hoverColor.blue > 0.55 ? Color.black.opacity(0.85) : .white
        }
    }

    private var fill: Color {
        switch data.windowControlStyle {
        case .bare: return .clear
        case .outline: return hovering ? (data.windowControlHover == .brighten ? base.opacity(0.18) : hoverColor) : base.opacity(0.06)
        case .filled: return hovering ? (data.windowControlHover == .brighten ? base.opacity(0.6) : hoverColor) : base.opacity(rest * 0.5)
        }
    }

    private var border: Color { hovering ? hoverColor : base.opacity(rest * 0.6) }

    private var radius: Double {
        switch data.windowControlShape {
        case .square: 0
        case .rounded: data.windowControlSide * 0.28
        case .circle: data.windowControlSide / 2
        }
    }

    @ViewBuilder
    private var shape: some View {
        if data.windowControlShape == .circle { Circle() } else { RoundedRectangle(cornerRadius: radius) }
    }

    /// The outline: the shape's edge less the same shape `width` inside it (wound the other way).
    private func ring(_ width: Double) -> some View {
        let side = data.windowControlSide
        var p = Path()
        for contour in [Self.contour(inset: 0, side: side, radius: radius),
                        Self.contour(inset: width, side: side, radius: max(0, radius - width)).reversed()] {
            p.move(to: contour[0])
            for q in contour.dropFirst() { p.line(to: q) }
            p.close()
        }
        return p
    }

    /// A rounded square `inset` inside a `side` box, clockwise, corners sampled as arcs.
    private static func contour(inset: Double, side: Double, radius: Double) -> [Point] {
        let lo = inset, hi = side - inset, r = min(radius, (hi - lo) / 2)
        var points: [Point] = []
        let corners = [(hi - r, lo + r, -0.5), (hi - r, hi - r, 0.0), (lo + r, hi - r, 0.5), (lo + r, lo + r, 1.0)]
        for (cx, cy, start) in corners {
            for k in 0...8 {
                let a = (start + Double(k) / 16) * Double.pi
                points.append(Point(x: cx + r * Math.cos(a), y: cy + r * Math.sin(a)))
            }
        }
        return points
    }
}
