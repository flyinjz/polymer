import Polymer

/// Space Grotesk for words, Geist Mono for numbers.
@MainActor
enum Face {
    private static func load(_ name: String) -> FontFace {
        if let path = Platform.resource(named: Path.join("Fonts", name)), let bytes = try? Platform.files.read(path), let face = try? FontFace(data: bytes) { return face }
        Platform.process.writeStandardError("Polymer Studio: cannot find Fonts/\(name) in \(Platform.resourcesPath).\n")
        Platform.process.exit(1)
    }
    private static let regular = load("SpaceGrotesk-Regular.otf"), strong = load("SpaceGrotesk-Bold.otf"), thin = load("SpaceGrotesk-Light.otf"), code = load("GeistMono-Regular.otf")
    static func text(_ size: Double = 13) -> Font { Font(regular, size: size, fallbacks: [code]) }
    static func bold(_ size: Double = 13) -> Font { Font(strong, size: size, fallbacks: [code]) }
    static func light(_ size: Double) -> Font { Font(thin, size: size, fallbacks: [code]) }
    static func mono(_ size: Double = 11) -> Font { Font(code, size: size, fallbacks: [regular]) }
}

/// Warm white on near-black, and one colour per instrument.
enum Ink {
    static let ground = Color(hex: 0x0B0A0C), pane = Color(hex: 0x110F12), bone = Color(hex: 0xEFE8DC)
    static let soft = Color(hex: 0xA69F95), faint = Color(hex: 0x7C766F), line = Color(hex: 0xEFE8DC, opacity: 0.13), wash = Color(hex: 0xEFE8DC, opacity: 0.06)
    static func of(_ k: Kind) -> Color {
        switch k {
        case .kick: Color(hex: 0xFF6A4D); case .snare: Color(hex: 0xFFC49A); case .clap: Color(hex: 0xFF9466); case .hats: Color(hex: 0xFFD45E); case .perc: Color(hex: 0xF7A03C); case .breaks: Color(hex: 0xFF8A5C)
        case .sub: Color(hex: 0x6D8BFF); case .reese: Color(hex: 0x9A78FF); case .acid: Color(hex: 0xC6F03E); case .growl: Color(hex: 0xB583FF)
        case .chords: Color(hex: 0x4FD6B8); case .lead: Color(hex: 0x74D7FF); case .hoover: Color(hex: 0x3FC7E8); case .string: Color(hex: 0x9BE59A); case .siren: Color(hex: 0xFF5F7E)
        case .voice: Color(hex: 0xFF8FC7); case .grains: Color(hex: 0xE7B6FF); case .metal: Color(hex: 0xBFD0E0); case .bounce: Color(hex: 0xFFE98A); case .chaos: Color(hex: 0xFF4FA0)
        }
    }
}

extension Theme {
    static func studio(_ accent: Color) -> Theme {
        Theme.pgr.withAccent(accent, accentText: Ink.ground).withColors {
            $0.background = Ink.ground; $0.surface = Ink.pane; $0.surfaceElevated = Color(hex: 0x19161A)
            $0.textPrimary = Ink.bone; $0.textSecondary = Ink.soft; $0.textMuted = Ink.faint
            $0.border = Ink.line; $0.hairline = Ink.line; $0.separator = Ink.line
            $0.selection = accent.opacity(0.18)
        }
    }
}

/// Where a press or drag is, in the view's own coordinates.
struct Touch {
    var start: Point, at: Point, size: Size
    var first: Bool
    var distance: Double { let d = at - start; return (d.x * d.x + d.y * d.y).squareRoot() }
}

/// Content that is pressed and dragged directly.
struct Surface<Content: View>: View {
    let onTouch: @MainActor (Touch) -> Void
    let onRelease: @MainActor (Touch) -> Void
    let content: Content
    @State private var down = false

    init(onTouch: @escaping @MainActor (Touch) -> Void, onRelease: @escaping @MainActor (Touch) -> Void = { _ in }, @ViewBuilder content: () -> Content) {
        self.onTouch = onTouch; self.onRelease = onRelease; self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            content.frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let o = proxy.frame(in: .global).origin
                        let t = Touch(start: v.startLocation - o, at: v.location - o, size: proxy.size, first: !down)
                        down = true
                        onTouch(t)
                    }
                    .onEnded { v in
                        let o = proxy.frame(in: .global).origin
                        down = false
                        onRelease(Touch(start: v.startLocation - o, at: v.location - o, size: proxy.size, first: false))
                    })
        }
    }
}

/// A row you drag sideways: the name, the amount, and a bar that fills behind them.
struct Pull: View {
    let title: String
    let value: Double
    var shows: String?
    var tint: Color
    var hint = ""
    /// How far the knob moves by itself, when it does.
    var moves: Double?
    let studio: Studio
    let set: @MainActor (Double) -> Void
    @State private var from = 0.0
    @State private var hovered = false

    var body: some View {
        Surface(onTouch: { t in
            if t.first { studio.grab(); from = value }
            // Relative, so a press alone never makes the value jump.
            if t.at != t.start { set(min(max(from + (t.at.x - t.start.x) / t.size.width, 0), 1)) }
        }, onRelease: { _ in studio.letGo() }) {
            Canvas { c, s in
                c.fill(Path(rect: Rect(x: 0, y: 0, width: s.width, height: s.height)), with: .color(hovered ? Ink.wash.opacity(1.6) : Ink.wash))
                if let moves {
                    let reach = abs(moves * 2 - 1) * 0.5, a = max(0, value - reach) * s.width, b = min(1, value + reach) * s.width
                    c.fill(Path(rect: Rect(x: a, y: s.height - 5, width: b - a, height: 2)), with: .color(Ink.bone.opacity(0.7)))
                }
                let w = (s.width * value).rounded()
                if w > 0 {
                    c.fill(Path(rect: Rect(x: 0, y: 0, width: w, height: s.height)), with: .color(tint.opacity(0.2)))
                    c.fill(Path(rect: Rect(x: 0, y: s.height - 2, width: w, height: 2)), with: .color(tint))
                }
            }
            .overlay(HStack(spacing: 6) {
                Text(title).font(Face.text(13)).foregroundStyle(Ink.bone).lineLimit(1)
                Spacer(minLength: 0)
                Text(shows ?? "\(Int((value * 100).rounded()))").font(Face.mono(11)).foregroundStyle(Ink.soft).lineLimit(1)
            }.padding(horizontal: 9).allowsHitTesting(false))
        }
        .frame(height: 28)
        .onHover { hovered = $0 }
        .help(hint)
        .accessibilityIdentifier("pull." + title.lowercased())
    }
}

struct Push: View {
    let title: String
    var on = false
    var tint = Ink.bone
    var filled = false
    var wide = false
    var height = 28.0
    var hint = ""
    let action: @MainActor () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, on: Bool = false, tint: Color = Ink.bone, filled: Bool = false, wide: Bool = false, height: Double = 28, hint: String = "", action: @escaping @MainActor () -> Void) {
        self.title = title; self.on = on; self.tint = tint; self.filled = filled; self.wide = wide; self.height = height; self.hint = hint; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(filled ? Face.bold(13) : Face.text(13)).lineLimit(1)
                .foregroundStyle(filled ? Ink.ground : on ? tint : Ink.bone)
                .padding(horizontal: 11)
                .frame(maxWidth: wide ? .infinity : nil).frame(height: height)
                .background(filled ? tint.opacity(hovered ? 0.85 : 1) : on ? tint.opacity(0.16) : hovered ? Ink.wash.opacity(1.6) : Color.clear)
                .border(filled ? Color.clear : on ? tint : Ink.line)
        }
        .opacity(enabled ? 1 : 0.35)
        .onHover { hovered = $0 }
        .help(hint)
    }
}

/// A small heading over a group.
struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Face.bold(13)).foregroundStyle(Ink.bone).lineLimit(1) }
}
