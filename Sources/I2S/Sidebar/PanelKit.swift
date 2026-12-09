import Polymer

// Pieces the sidebar, library and right panels share: type, icons, the boxed panel frame and
// the generated album covers.

/// Nerd Symbols codepoints used by the panels.
enum PanelGlyph {
    static let note = "\u{F0387}", album = "\u{F0025}", artist = "\u{F0CE9}", heart = "\u{F02D5}", heartFilled = "\u{F02D1}"
    static let clock = "\u{F0150}", history = "\u{F02DA}", trending = "\u{F0535}"
    static let filter = "\u{F0236}", group = "\u{F11D8}", shuffle = "\u{F049F}", play = "\u{F04B}"
    static let speaker = "\u{F0580}", account = "\u{F0B55}", cog = "\u{F08BB}", plus = "\u{F0415}"
}

/// Type for the panels: Geist Mono throughout, bold for headings, Geist Bold on covers.
@MainActor
struct PanelType {
    let fonts: UIFonts
    private static let monoBold = Fonts.face("GeistMono-Bold.otf")
    private static let sansBold = Fonts.face("Geist-Bold.otf")

    func mono(_ size: Double) -> Font { Font(fonts.mono.face, size: size) }
    func bold(_ size: Double) -> Font { Font(Self.monoBold, size: size) }
    func cover(_ size: Double) -> Font { Font(Self.sansBold, size: size) }
    func icon(_ size: Double) -> Font { Font(fonts.icon.face, size: size) }
}

/// A panel's box: a faint dark fill, a 1px border and brighter corner ticks. With an `element`
/// it is customizable and takes that element's style (padding, fill, borders per side, ticks,
/// depth, height) and the window's tokens (panel opacity, border width, ticks).
struct PanelBox<Content: View>: View {
    let element: CustomElement?
    let height: Double?
    let content: Content
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var store

    init(_ element: CustomElement? = nil, height: Double? = nil, @ViewBuilder content: () -> Content) {
        self.element = element
        self.height = height
        self.content = content()
    }

    var body: some View {
        let s = element.flatMap { store?.style($0) } ?? ElementStyle()
        let t = store?.tokens ?? DesignTokens()
        let depth = Double(s.depth ?? 0)
        let box = content
            .padding(s.padding ?? 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .background(ZStack {
                Color(white: 0, opacity: t.panelOpacity)
                if let fill = s.fill { Color(hex: fill, opacity: s.fillOpacity ?? 0.5) }
            })
            .border(theme.colors.border, width: t.borderWidth)
            .overlay(ZStack {
                if let border = s.border {
                    EdgeBorder(sides: s.borderSides ?? .all, width: s.borderWidth ?? 1, color: Color(hex: border))
                }
                if s.ticks ?? t.cornerTicks {
                    tick(.topLeading, t.tickLength); tick(.topTrailing, t.tickLength)
                    tick(.bottomLeading, t.tickLength); tick(.bottomTrailing, t.tickLength)
                }
            }.padding(-1).allowsHitTesting(false))
            .background(depth > 0 ? Color(white: 0, opacity: 0.35 + depth * 0.1).offset(y: depth * 3).padding(-depth * 2) : nil)
            .frame(height: s.height ?? height)
        if let element { box.element(element) } else { box }
    }

    private func tick(_ corner: Alignment, _ length: Double) -> some View {
        let color = theme.colors.textSecondary
        return ZStack(alignment: corner) {
            color.frame(width: length, height: 1)
            color.frame(width: 1, height: length)
        }
        .frame(width: length, height: length)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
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

/// "22 hr 38 min" / "38 min" for a total length in seconds.
func panelDuration(_ seconds: Int) -> String {
    let h = seconds / 3600, m = seconds % 3600 / 60
    return h > 0 ? "\(h) hr \(m) min" : "\(m) min"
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
