// The Look panel's building blocks: choices drawn as small pictures of their result (looks,
// typefaces, density, surface, arrangements), colour dots, a − value + stepper and the folds
// that keep the fine controls out of the way. The pictures are drawn from the real values (a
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

    /// Relative luminance (sRGB weights), 0…1.
    static func luminance(_ h: UInt32) -> Double {
        let c = rgb(h)
        return 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2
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
        .padding(EdgeInsets(top: 2, leading: 0, bottom: 4, trailing: 0))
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

/// A row that opens and closes what is under it.
struct Fold<Content: View>: View {
    let ui: InspectorUI
    let title: String
    let id: String
    @Binding var open: Bool
    var level = 0
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            if level == 0 { ui.hairline.frame(height: 1) }
            HStack(spacing: 6) {
                Text(title).font(level == 0 ? ui.caption : ui.text)
                    .foregroundStyle(hovered || open ? c.textPrimary : c.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
                Text(open ? TweakIcon.chevron : TweakIcon.chevronRight).font(ui.smallIcon).foregroundStyle(c.textMuted)
            }
            .frame(height: level == 0 ? 36 : 30)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture { withAnimation(.easeOut(duration: 0.16)) { open.toggle() } }
            .accessibilityIdentifier("fold-\(id)")
            if open {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: level == 0 ? 10 : 6, trailing: 0))
            }
        }
    }
}

// MARK: Pictures

/// A theme as a small window: its backdrop, three panes of its glass with lines of text, the
/// cover in its accent and the progress line.
struct LookThumb: View, Equatable {
    let t: AppTheme

    var body: some View {
        let c = t.colors
        let art = t.backdrop == .art
        let back: Color = art ? LookArt.mix(c.background.hex, c.accent.hex, 0.3 * (1 - t.glass.backdropVeil) + 0.08) : c.background.color
        let line = t.lineWidth > 0 && t.pane != .bare ? c.line.color : Color.clear
        let panel = fill(max(0.3, t.glass.panelOpacity)), content = fill(max(0.4, t.glass.contentOpacity))
        let style = t.style ?? LookStyle()
        let radius = min(8, t.radius * 0.45), gap = min(5, style.gap * 0.45)
        ZStack(alignment: .topLeading) {
            back
            HStack(alignment: .top, spacing: gap) {
                VStack(alignment: .leading, spacing: 3) {
                    Color.clear.frame(height: 18).box(c.accent.color, radius: max(0, radius - 3))
                    bar(c.textPrimary.color, 0.8)
                    bar(c.textSecondary.color, 0.55)
                    Spacer(minLength: 0)
                }
                .padding(4)
                .frame(width: 27)
                .frame(maxHeight: .infinity)
                .box(panel, line: line, radius: radius)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Aa").font(Font(Fonts.face(style.typeface, .bold), size: 15, fallbacks: Fonts.fallbacks))
                        .foregroundStyle(c.textPrimary.color).lineLimit(1).frame(height: 17)
                    ForEach(0..<3) { i in bar(i == 0 ? c.accent.color : c.textSecondary.color, [0.85, 0.7, 0.5][i]) }
                    Spacer(minLength: 0)
                }
                .padding(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .box(content, line: line, radius: radius)
            }
            .padding(max(3, gap))
        }
    }

    /// A pane's fill as the look draws it: glass over the cover, solid, or none.
    private func fill(_ glass: Double) -> Color {
        switch t.pane {
        case .bare: .clear
        case .solid: t.colors.surface.color
        case .glass: t.colors.surface.color.opacity(t.backdrop == .art ? glass : 1)
        }
    }

    private func bar(_ color: Color, _ fraction: Double) -> some View {
        GeometryReader { p in
            color.frame(width: p.size.width * fraction, height: 1.5)
        }
        .frame(height: 1.5)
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
