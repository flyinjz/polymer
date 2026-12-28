import Polymer

// Pieces the sidebar, library and right panels share: type, icons, the boxed panel frame and
// the generated album covers.

/// Nerd Symbols codepoints used by the panels.
enum PanelGlyph {
    static let note = "\u{F0387}", album = "\u{F0025}", artist = "\u{F0CE9}", heart = "\u{F02D5}", heartFilled = "\u{F02D1}"
    static let clock = "\u{F0150}", history = "\u{F02DA}", trending = "\u{F0535}"
    static let filter = "\u{F0236}", group = "\u{F11D8}", shuffle = "\u{F049F}", play = "\u{F04B}"
    static let speaker = "\u{F0580}", account = "\u{F0B55}", cog = "\u{F08BB}", plus = "\u{F0415}"
    static let rules = "\u{F062E}", clear = "\u{F0159}", search = "\u{F0349}", playlist = "\u{F0CB8}", genre = "\u{F0273}"
    static let chevronRight = "\u{F0142}", chevronDown = "\u{F0140}", minusCircle = "\u{F0377}", chooser = "\u{F054F}"
}

/// Type for the panels: the window's typeface, bold for headings, Plex Bold on the drawn covers.
@MainActor
struct PanelType {
    let fonts: UIFonts
    private static let sansBold = Fonts.face("IBMPlexSans-Bold.otf")

    func mono(_ size: Double) -> Font { Font(fonts.mono.face, size: size) }
    func bold(_ size: Double) -> Font { Font(fonts.bold.face, size: size) }
    /// The page's heading, at the size and weight the theme sets.
    func heading(_ d: AppSettingsData) -> Font {
        let face = d.headingWeight == .bold ? fonts.bold.face
            : Fonts.style(of: fonts.mono.face).map { Fonts.face($0.0, d.headingWeight) } ?? fonts.mono.face
        return Font(face, size: d.headingSize, fallbacks: fonts.mono.fallbacks)
    }
    func cover(_ size: Double) -> Font { Font(Self.sansBold, size: size) }
    func icon(_ size: Double) -> Font { Font(fonts.icon.face, size: size) }
}

/// A panel's box: the theme's glass (Theme/Glass.swift: dark fill, 1px line, top highlight,
/// corner ticks). With an `element` it is customizable and takes that element's style (padding,
/// fill, 1px borders per side, height); the window's tokens arrive through the skin.
struct PanelBox<Content: View>: View {
    let element: CustomElement?
    let height: Double?
    let content: Content
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var store
    @Environment(\.panelSeams) private var seams

    init(_ element: CustomElement? = nil, height: Double? = nil, @ViewBuilder content: () -> Content) {
        self.element = element
        self.height = height
        self.content = content()
    }

    var body: some View {
        let s = element.flatMap { store?.style($0) } ?? ElementStyle()
        // A fill tints the glass; it never covers it (at most half strength).
        let fill = s.fill.map { Color(hex: $0, opacity: min(0.5, s.fillOpacity ?? 0.3)) }
        let inner = content
            .padding(s.padding ?? 0)
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)   // content wider than the pane is cut, never the pane's edge
            .clipped()
        // The library and the EQ graph are the content layer (meimei `contentSurface`); the rest glass.
        let box = Group {
            if element == .libraryPanel || element == .eqGraph {
                inner.contentSurface(skin, fill: fill, border: !seams)
            } else {
                inner.glassSurface(skin, fill: fill, border: !seams)
            }
        }
        .overlay(ZStack {
            if let border = s.border {
                EdgeBorder(sides: s.borderSides ?? .all, width: 1, color: border.color(theme.colors))
            }
        }.allowsHitTesting(false))
        .frame(height: s.height ?? height)
        if let element { box.element(element) } else { box }
    }
}

/// A border on chosen sides only.
private struct EdgeBorder: View {
    let sides: BorderSides
    let width: Double
    let color: Color

    var body: some View {
        ZStack {
            if sides.contains(.top) { color.frame(height: width).frame(maxHeight: .infinity, alignment: .top) }
            if sides.contains(.bottom) { color.frame(height: width).frame(maxHeight: .infinity, alignment: .bottom) }
            if sides.contains(.leading) { color.frame(width: width).frame(maxWidth: .infinity, alignment: .leading) }
            if sides.contains(.trailing) { color.frame(width: width).frame(maxWidth: .infinity, alignment: .trailing) }
        }
    }
}

/// A generated cover: a dark purple square, "REC n" in the corner and a green disc.
struct CoverArt: View {
    let index: Int
    let size: Double
    let type: PanelType

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(hex: 0x2C1737)
            Circle().foregroundStyle(Color(hex: 0x566739)).frame(width: size * 0.4, height: size * 0.4)
                .offset(x: size * 0.005, y: size * 0.011)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("REC \(index)").font(type.cover(size * 0.052)).foregroundStyle(Color(white: 1, opacity: 0.42))
                .padding(EdgeInsets(top: size * 0.036, leading: size * 0.05, bottom: 0, trailing: 0))
        }
        .frame(width: size, height: size)
    }
}

extension View {
    /// The chosen row of a list, as the theme shows it (`SelectionStyle`): a fill, a bar at its
    /// edge, or nothing here (its words take the accent).
    func rowSelection(_ on: Bool, _ skin: Skin, rest: Color = Color(white: 0, opacity: 0.0001)) -> some View {
        let style = skin.selectionStyle
        return box(on ? (style == .fill ? skin.selection : style == .bar ? skin.textPrimary.opacity(0.05) : rest) : rest)
            .overlay(Group { if on, style == .bar { skin.accent.frame(width: 2) } }
                .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false))
    }
}

extension Theme {
    /// How round a cover of this size is: with the theme, less on small covers.
    func coverCorner(_ size: Double) -> Double { min(radii.medium, size * 0.14) }
}

/// A track's, album's or artist's cover at `size` points: the decoded embedded picture (decoded
/// once off the main actor at the bucketed size, then cached by the library), the generated
/// square for fixture keys ("rec:n"), or a plain square until it's ready or when there is none.
struct CoverView: View, Equatable {
    let library: MusicLibrary
    let key: String?
    let size: Double
    let type: PanelType
    /// Decode size; nil for the size on screen.
    var pixels: Int? = nil
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    nonisolated static func == (a: CoverView, b: CoverView) -> Bool {
        a.library === b.library && a.key == b.key && a.size == b.size && a.pixels == b.pixels
    }

    var body: some View {
        // A square cover is not clipped at all.
        let corner = theme.coverCorner(size)
        if corner > 0 { cover.clipShape(RoundedRectangle(cornerRadius: corner)) } else { cover }
    }

    @ViewBuilder private var cover: some View {
        if let key, key.hasPrefix("rec:") {
            CoverArt(index: Int(key.dropFirst(4)) ?? 0, size: size, type: type)
        } else if let image {
            Image(image).resizable().frame(width: size, height: size)
        } else {
            theme.colors.surfaceElevated.frame(width: size, height: size)
        }
    }

    private var image: RenderImage? {
        _ = library.coverVersion                    // redraw when a decode finishes
        return library.cover(key, pixels: pixels ?? Int(size * max(scale, 1)))
    }
}
