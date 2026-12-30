import Polymer

// Pieces the sidebar, library and right panels share: type, icons, the boxed panel frame and
// the generated album covers.

/// The panels' icons, through the icon pack like `Glyph`; the code is what the default pack draws.
@MainActor
enum PanelGlyph {
    static var note: String { IconTheme.shared.glyph("music.note", 0xF0387) }
    static var album: String { IconTheme.shared.glyph("opticaldisc", 0xF0025) }
    static var artist: String { IconTheme.shared.glyph("music.mic", 0xF0CE9) }
    static var heart: String { IconTheme.shared.glyph("heart", 0xF02D5) }
    static var heartFilled: String { IconTheme.shared.glyph("heart.fill", 0xF02D1) }
    static var clock: String { IconTheme.shared.glyph("clock.badge.checkmark", 0xF0150) }
    static var history: String { IconTheme.shared.glyph("clock.arrow.circlepath", 0xF02DA) }
    static var trending: String { IconTheme.shared.glyph("chart.line.uptrend", 0xF0535) }
    static var filter: String { IconTheme.shared.glyph("line.3.horizontal.decrease", 0xF0236) }
    static var group: String { IconTheme.shared.glyph("rectangle.3.group", 0xF11D8) }
    static var shuffle: String { IconTheme.shared.glyph("shuffle", 0xF049F) }
    static var play: String { IconTheme.shared.glyph("play.fill", 0xF04B) }
    static var speaker: String { IconTheme.shared.glyph("speaker.wave.2.fill", 0xF0580) }
    static var account: String { IconTheme.shared.glyph("person.crop.circle", 0xF0B55) }
    static var cog: String { IconTheme.shared.glyph("gearshape", 0xF08BB) }
    static var plus: String { IconTheme.shared.glyph("plus", 0xF0415) }
    static var rules: String { IconTheme.shared.glyph("slider.horizontal.3", 0xF062E) }
    static var clear: String { IconTheme.shared.glyph("xmark.circle.fill", 0xF0159) }
    static var search: String { IconTheme.shared.glyph("magnifyingglass", 0xF0349) }
    static var playlist: String { IconTheme.shared.glyph("music.note.list", 0xF0CB8) }
    static var genre: String { IconTheme.shared.glyph("guitars", 0xF0273) }
    static var chevronRight: String { IconTheme.shared.glyph("chevron.right", 0xF0142) }
    static var chevronDown: String { IconTheme.shared.glyph("chevron.down", 0xF0140) }
    static var minusCircle: String { IconTheme.shared.glyph("minus.circle", 0xF0377) }
    static var chooser: String { IconTheme.shared.glyph("chevron.up.chevron.down", 0xF054F) }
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
            : Fonts.style(of: fonts.mono.face).map { Fonts.face($0.0, d.headingWeight, fonts.variant) } ?? fonts.mono.face
        return Font(face, size: d.headingSize, fallbacks: fonts.mono.fallbacks)
    }
    func cover(_ size: Double) -> Font { Font(Self.sansBold, size: size) }
    func icon(_ size: Double) -> Font { Font(fonts.icon.face, size: size * fonts.iconScale, fallbacks: Fonts.icons) }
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

    /// The fixture square as pixels (its circle, no label), printed in two inks like `MusicLibrary.inked`; made once
    /// for each size and pair of inks.
    @MainActor static func inked(_ pixels: Int, light: UInt32, dark: UInt32) -> RenderImage {
        let n = max(1, pixels), id = "\(n) \(light) \(dark)"
        if let made = inkedFixtures[id] { return made }
        var b = Bitmap(width: n, height: n, fill: (0x2C, 0x17, 0x37, 0xFF))
        let cx = Double(n) * 0.505, cy = Double(n) * 0.511, r = Double(n) * 0.2
        for y in 0..<n {
            for x in 0..<n {
                let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                guard dx * dx + dy * dy <= r * r else { continue }
                let o = (y * n + x) * 4
                b.pixels[o] = 0x56; b.pixels[o + 1] = 0x67; b.pixels[o + 2] = 0x39
            }
        }
        let made = RenderImage(MusicLibrary.inked(b, light: light, dark: dark, cell: n >= 256 ? 2 : 1))
        if inkedFixtures.count > 64 { inkedFixtures.removeAll() }
        inkedFixtures[id] = made
        return made
    }
    @MainActor private static var inkedFixtures: [String: RenderImage] = [:]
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

private enum CoverInkKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// Covers are drawn in two colours, the accent and the background (Ink covers, `coverInk`).
    var coverInk: Bool {
        get { self[CoverInkKey.self] }
        set { self[CoverInkKey.self] = newValue }
    }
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
    /// Crop a picture that is not square instead of squeezing it.
    var crops = false
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale
    @Environment(\.coverInk) private var ink

    nonisolated static func == (a: CoverView, b: CoverView) -> Bool {
        a.library === b.library && a.key == b.key && a.size == b.size && a.pixels == b.pixels && a.crops == b.crops
    }

    var body: some View {
        // A square cover is not clipped at all.
        let corner = theme.coverCorner(size)
        if corner > 0 { cover.clipShape(RoundedRectangle(cornerRadius: corner)) } else { cover }
    }

    @ViewBuilder private var cover: some View {
        if let key, key.hasPrefix("rec:") {
            if ink {
                // The fixture square printed like any other cover, so screens show Ink covers as they look.
                let inks = inkColors, px = pixels ?? Int(size * max(scale, 1))
                Image(CoverArt.inked(px, light: inks.light, dark: inks.dark)).resizable().frame(width: size, height: size)
            } else {
                CoverArt(index: Int(key.dropFirst(4)) ?? 0, size: size, type: type)
            }
        } else if let image {
            let w = Double(image.bitmap.width), h = Double(image.bitmap.height), short = max(1, min(w, h))
            Image(image).resizable().frame(width: crops ? size * w / short : size, height: crops ? size * h / short : size)
                .frame(width: size, height: size).clipped()
        } else {
            theme.colors.surfaceElevated.frame(width: size, height: size)
        }
    }

    private var image: RenderImage? {
        _ = library.coverVersion                    // redraw when a decode finishes
        let decode = self.pixels ?? Int(size * max(scale, 1))
        guard ink else { return library.cover(key, pixels: decode) }
        let inks = inkColors
        return library.inkCover(key, pixels: decode, light: inks.light, dark: inks.dark)
    }

    /// Ink covers: the accent and the background, the lighter one where the picture is bright.
    private var inkColors: (light: UInt32, dark: UInt32) {
        let accent = theme.colors.accent, paper = theme.colors.background
        let accentLighter = AppTheme.luma(accent) > AppTheme.luma(paper)
        return ((accentLighter ? accent : paper).toHex(), (accentLighter ? paper : accent).toHex())
    }
}
