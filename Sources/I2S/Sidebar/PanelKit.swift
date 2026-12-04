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

/// A panel's box: a faint dark fill, a 1px border and brighter corner ticks.
struct PanelBox<Content: View>: View {
    let content: Content
    @Environment(\.theme) private var theme

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .background(Color(white: 0, opacity: 0.55))
            .border(theme.colors.border)
            .overlay(ZStack {
                tick(.topLeading); tick(.topTrailing); tick(.bottomLeading); tick(.bottomTrailing)
            }.padding(-1))
    }

    private func tick(_ corner: Alignment) -> some View {
        let color = theme.colors.textSecondary
        return ZStack(alignment: corner) {
            color.frame(width: 6, height: 1)
            color.frame(width: 1, height: 6)
        }
        .frame(width: 6, height: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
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
struct CoverView: View {
    let library: MusicLibrary
    let key: String?
    let size: Double
    let type: PanelType
    /// Decode size; nil for the size on screen.
    var pixels: Int? = nil
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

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
