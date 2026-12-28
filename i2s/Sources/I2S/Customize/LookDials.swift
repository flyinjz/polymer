// The panel's building blocks: choices drawn as small pictures of their result (themes, flavors,
// typefaces, density, surface, arrangements), color dots and a − value + stepper. The pictures are drawn from the real values (a
// theme's colours and glass, a layout's pane geometry), never from stand-in art.
import Polymer

extension Rect {
    /// The two rectangles share some area.
    func intersects(_ o: Rect) -> Bool {
        min(maxX, o.maxX) > max(minX, o.minX) && min(maxY, o.maxY) > max(minY, o.minY)
    }
}

// MARK: Colour arithmetic for the pictures

enum LookArt {
    static func rgb(_ h: UInt32) -> (Double, Double, Double) {
        (Double((h >> 16) & 0xFF) / 255, Double((h >> 8) & 0xFF) / 255, Double(h & 0xFF) / 255)
    }

    /// `a` moved `t` of the way to `b`.
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        let x = rgb(a), y = rgb(b)
        return Color(red: x.0 + (y.0 - x.0) * t, green: x.1 + (y.1 - x.1) * t, blue: x.2 + (y.2 - x.2) * t)
    }

    /// A translucent line color laid over a background.
    static func over(_ line: ThemeColor, _ back: UInt32) -> Color { mix(back, line.hex, min(1, line.alpha * 1.6)) }

    /// Relative luminance (sRGB weights), 0…1.
    static func luminance(_ h: UInt32) -> Double {
        let c = rgb(h)
        return 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2
    }

    /// A switch's thumb: white, or near black on a light accent, where white would vanish.
    static func switchThumb(_ on: Bool, accent a: Color) -> Color {
        guard on else { return Color(hex: 0xB8B8BE) }
        return 0.2126 * a.red + 0.7152 * a.green + 0.0722 * a.blue > 0.72 ? Color(hex: 0x141416) : .white
    }

    /// WCAG contrast of two colors, 1…21.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func linear(_ v: Double) -> Double { let x = (v + 0.055) / 1.055; return v <= 0.04045 ? v / 12.92 : x * x * (0.6 * x + 0.4) }
        func l(_ h: UInt32) -> Double { let c = rgb(h); return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2) }
        return (max(l(a), l(b)) + 0.05) / (min(l(a), l(b)) + 0.05)
    }

    /// Text that reads on an accent of this colour.
    static func textOn(_ h: UInt32) -> UInt32 { luminance(h) > 0.6 ? 0x111111 : 0xF5F3FE }
}

// MARK: Layout of a dial

extension InspectorUI {
    static let tileSpacing = 6.0

    /// Tiles across the panel, three to a row unless told otherwise.
    func tiles<C: View>(columns: Int = 3, @ViewBuilder _ content: () -> C) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.tileSpacing), count: columns), spacing: 10) {
            content()
        }
        .padding(EdgeInsets(top: 2, leading: 0, bottom: 8, trailing: 0))
    }
}

/// A choice shown as a picture of its result, its name under it; the chosen one framed in the accent.
struct PictureTile<Picture: View>: View {
    let ui: InspectorUI
    let title: String
    let on: Bool
    let id: String
    var height = 44.0
    let action: @MainActor () -> Void
    @ViewBuilder let picture: () -> Picture
    @State private var hovered = false

    var body: some View {
        let c = ui.theme.colors
        VStack(spacing: 5) {
            picture()
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .padding(2)
                .ring(on ? c.accent : c.textPrimary.opacity(hovered ? 0.3 : 0.1), width: on ? 2 : 1)
            Text(title).font(ui.value).foregroundStyle(on ? c.textPrimary : c.textSecondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { action() }
        .help(title)
        .accessibilityIdentifier(id)
    }
}

/// − value +: a number changed in steps (type sizes, spacing), the value in the middle.
struct StepField: View {
    let ui: InspectorUI
    let text: String
    let id: String
    let canDown: Bool
    let canUp: Bool
    let down: @MainActor () -> Void
    let up: @MainActor () -> Void

    static let minus = "\u{F0374}"

    var body: some View {
        let c = ui.theme.colors
        HStack(spacing: 0) {
            step(Self.minus, enabled: canDown, id: "\(id)-down", down)
            c.textPrimary.opacity(0.1).frame(width: 1)
            Text(text).font(ui.value).foregroundStyle(c.textPrimary).lineLimit(1).frame(maxWidth: .infinity)
                .accessibilityIdentifier("\(id)-value")
            c.textPrimary.opacity(0.1).frame(width: 1)
            step(TweakIcon.plus, enabled: canUp, id: "\(id)-up", up)
        }
        .frame(height: InspectorUI.controlHeight)
        .box(c.textPrimary.opacity(0.04), line: c.textPrimary.opacity(0.1))
    }

    private func step(_ glyph: String, enabled: Bool, id: String, _ run: @escaping @MainActor () -> Void) -> some View {
        let c = ui.theme.colors
        return Text(glyph).font(ui.smallIcon).foregroundStyle(enabled ? c.textSecondary : c.textMuted.opacity(0.4))
            .frame(width: 30, height: InspectorUI.controlHeight)
            .contentShape(Rectangle())
            .onTapGesture { if enabled { run() } }
            .accessibilityIdentifier(id)
    }
}

// MARK: Pictures

/// A theme as a small window, from its real values: its panes where its layout puts them, the
/// player in its place, its corners, spacing, type and colors.
struct LookThumb: View, Equatable {
    let t: AppTheme

    static let model = 1240.0

    var body: some View {
        let c = t.colors, style = t.style ?? LookStyle()
        let art = t.backdrop == .art
        let back: Color = art ? LookArt.mix(c.background.hex, c.accent.hex, 0.3 * (1 - t.glass.backdropVeil) + 0.08) : c.background.color
        GeometryReader { p in
            let k = p.size.width / Self.model
            // At no spacing the panes stand one point apart over the line color: one line each.
            let touching = style.gap == 0 && t.lineWidth > 0, gap = touching ? 1 : max(t.pane == .bare ? 3 : 0, style.gap * 0.32)
            let bar = (style.playerBar.height * 0.16).rounded(), h = p.size.height
            let area = Size(width: p.size.width - (touching ? 0 : 2 * gap), height: h - bar - (touching ? 1 : 3 * gap))
            let top = style.playerPosition == .top ? bar + (touching ? 1 : 2 * gap) : (touching ? 0 : gap), left = touching ? 0 : gap
            let frames = PaneGeometry.frames(style.layout, size: Size(width: area.width / k, height: area.height / k), gap: gap / k, info: 89)
            ZStack(alignment: .topLeading) {
                touching ? LookArt.over(c.line, c.background.hex) : back
                player(style, width: area.width, height: bar, touching: touching)
                    .offset(x: left, y: style.playerPosition == .top ? (touching ? 0 : gap) : h - bar - (touching ? 0 : gap))
                ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { pane in
                    let f = frames[pane]!
                    content(pane, style, width: f.width * k, height: f.height * k)
                        .frame(width: max(1, f.width * k), height: max(1, f.height * k), alignment: .topLeading)
                        .clipped()
                        .box(fill(pane == .library ? t.glass.contentOpacity : t.glass.panelOpacity), line: line(touching), radius: radius)
                        .offset(x: left + f.minX * k, y: top + f.minY * k)
                }
            }
        }
    }

    private var radius: Double { min(6, t.radius * 0.32) }
    private func line(_ touching: Bool) -> Color? { touching || t.lineWidth == 0 || t.pane == .bare ? nil : t.colors.line.color }

    /// A pane's fill as the theme draws it: glass over the cover, solid, or none.
    private func fill(_ glass: Double) -> Color {
        switch t.pane {
        case .bare: .clear
        case .solid: t.colors.surface.color
        case .glass: t.colors.surface.color.opacity(t.backdrop == .art ? max(0.35, glass) : 1)
        }
    }

    private func player(_ style: LookStyle, width: Double, height: Double, touching: Bool) -> some View {
        let c = t.colors
        return HStack(spacing: 4) {
            c.accent.color.frame(width: height - 4, height: height - 4)
            c.textSecondary.color.opacity(0.6).frame(width: width * 0.12, height: 1.5)
            Spacer(minLength: 0)
            c.textPrimary.color.opacity(0.7).frame(width: width * (style.playerBar == .compact ? 0.2 : 0.38), height: 1.5)
            if style.playerBar != .compact { Spacer(minLength: 0) }
            c.textMuted.color.frame(width: width * 0.1, height: 1.5)
        }
        .padding(horizontal: 2)
        .frame(width: width, height: height)
        .box(fill(t.glass.panelOpacity), line: line(touching), radius: radius)
    }

    @ViewBuilder private func content(_ pane: PaneID, _ style: LookStyle, width: Double, height: Double) -> some View {
        let c = t.colors
        switch pane {
        case .nowPlaying:
            let side = max(4, min(width - 4, height - 8))
            VStack(alignment: .leading, spacing: 2) {
                Color.clear.frame(width: side, height: side).box(c.accent.color, radius: max(0, radius - 2))
                c.textPrimary.color.opacity(0.8).frame(width: side * 0.7, height: 1.5)
            }
            .padding(2)
        case .library:
            let step: Double = switch style.density { case .compact: 2; case .comfortable: 3; case .spacious: 4.5 }
            VStack(alignment: .leading, spacing: step) {
                Text("Aa").font(Font(Fonts.face(style.typeface, style.headingWeight, style.variant), size: min(17, max(8, style.headingSize * 0.42)), fallbacks: Fonts.fallbacks))
                    .foregroundStyle(c.textPrimary.color).lineLimit(1).fixedSize()
                ForEach(0..<10) { i in
                    (i == 0 ? c.accent.color : c.textSecondary.color.opacity(0.55)).frame(width: max(1, (width - 8) * [0.9, 0.7, 0.8, 0.6][i % 4]), height: 1.5)
                }
            }
            .padding(EdgeInsets(top: 2, leading: 4, bottom: 0, trailing: 4))
        default:
            VStack(alignment: .leading, spacing: 3) {
                ForEach(0..<8) { i in
                    c.textSecondary.color.opacity(i == 0 ? 0.9 : 0.45).frame(width: max(1, (width - 6) * [0.75, 0.55, 0.65][i % 3]), height: 1.5)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 3, bottom: 0, trailing: 3))
        }
    }
}

/// A flavor: its background, a surface with text on it, and the accent.
struct FlavorPicture: View, Equatable {
    let colors: AppTheme.Colors
    let accent: Color

    var body: some View {
        ZStack {
            colors.background.color
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 3) {
                    colors.textPrimary.color.frame(width: 26, height: 2)
                    colors.textSecondary.color.frame(width: 18, height: 2)
                }
                Spacer(minLength: 0)
                Circle().foregroundStyle(accent).frame(width: 12, height: 12)
            }
            .padding(horizontal: 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .box(colors.surface.color)
            .padding(4)
        }
    }
}

/// Lines of a list at a density.
struct DensityPicture: View, Equatable {
    let density: LayoutDensity
    let color: Color

    var body: some View {
        let gap: Double = switch density { case .compact: 3; case .comfortable: 5; case .spacious: 8 }
        VStack(spacing: gap) {
            ForEach(0..<4) { i in
                HStack(spacing: 4) {
                    color.opacity(0.55).frame(width: 18, height: 1.5)
                    color.opacity(0.3).frame(maxWidth: .infinity).frame(height: 1.5)
                }
                .opacity(i == 3 && density == .spacious ? 0 : 1)
            }
        }
        .padding(horizontal: 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What sits behind the panes: the cover through glass, the cover dimmed, or a solid colour.
enum SurfaceChoice: CaseIterable {
    case cover, dim, solid

    var title: String {
        switch self {
        case .cover: "Cover"
        case .dim: "Dim cover"
        case .solid: "Solid"
        }
    }

    static func of(_ t: AppTheme) -> SurfaceChoice {
        t.backdrop == .solid ? .solid : t.glass.backdropVeil >= 0.5 ? .dim : .cover
    }

    static let dimVeil = 0.62, coverVeil = 0.32

    func apply(_ t: inout AppTheme) {
        switch self {
        case .cover:
            t.backdrop = .art
            if t.glass.backdropVeil >= 0.5 { t.glass.backdropVeil = Self.coverVeil }
        case .dim:
            t.backdrop = .art
            t.glass.backdropVeil = Self.dimVeil
        case .solid:
            t.backdrop = .solid
        }
    }
}

struct SurfacePicture: View, Equatable {
    let choice: SurfaceChoice
    let background: UInt32
    let accent: UInt32
    let surface: Color

    var body: some View {
        let back: Color = switch choice {
        case .cover: LookArt.mix(background, accent, 0.5)
        case .dim: LookArt.mix(background, accent, 0.2)
        case .solid: Color(hex: background)
        }
        ZStack {
            back
            HStack(spacing: 3) {
                surface.opacity(choice == .solid ? 1 : 0.5).frame(width: 16)
                surface.opacity(choice == .solid ? 1 : 0.6)
            }
            .padding(5)
        }
    }
}

/// The main window's arrangements of panes, each a layout of its own.
enum Arrangement: String, CaseIterable {
    case standard, lyrics, fourColumns, twoColumns, focus, listOnly

    var title: String {
        switch self {
        case .standard: "Standard"
        case .lyrics: "Lyrics"
        case .fourColumns: "Four columns"
        case .twoColumns: "Two columns"
        case .focus: "Focus"
        case .listOnly: "List only"
        }
    }

    var layout: PaneLayout {
        switch self {
        case .standard: .standard
        case .lyrics: PaneLayout(columns: [PaneColumn(panes: [.nowPlaying, .browse]), PaneColumn(panes: [.library]),
                                           PaneColumn(panes: [.lyrics, .playlists])])
        case .fourColumns: PaneLayout(columns: [PaneColumn(panes: [.nowPlaying], width: 288), PaneColumn(panes: [.browse], width: 220),
                                                PaneColumn(panes: [.library]), PaneColumn(panes: [.lyrics, .playlists], width: 272)])
        case .twoColumns: PaneLayout(columns: PaneLayout.standard.columns, hidden: [.lyrics, .playlists])
        case .focus: PaneLayout(columns: PaneLayout.standard.columns, hidden: [.nowPlaying, .lyrics, .playlists])
        case .listOnly: PaneLayout(columns: PaneLayout.standard.columns, hidden: [.nowPlaying, .browse, .lyrics, .playlists])
        }
    }

    /// Which panes show, column by column: what makes two layouts the same arrangement.
    static func shape(_ l: PaneLayout) -> [[PaneID]] { l.visibleColumns.map(\.panes) }

    static func of(_ l: PaneLayout) -> Arrangement? { allCases.first { shape($0.layout) == shape(l) } }
}

/// A layout drawn from its real pane geometry, scaled to the tile.
struct ArrangementPicture: View, Equatable {
    let layout: PaneLayout
    let color: Color

    static let model = Size(width: 1100, height: 640)

    var body: some View {
        let frames = PaneGeometry.frames(layout, size: Self.model, gap: 18, info: 89)
        GeometryReader { p in
            let sx = p.size.width / Self.model.width, sy = p.size.height / Self.model.height
            ZStack(alignment: .topLeading) {
                ForEach(PaneID.allCases.filter { frames[$0] != nil }, id: \.self) { pane in
                    let f = frames[pane]!
                    color.opacity(pane == .library ? 0.3 : 0.14)
                        .frame(width: max(1, f.width * sx), height: max(1, f.height * sy))
                        .offset(x: f.minX * sx, y: f.minY * sy)
                }
            }
        }
        .padding(4)
    }
}
