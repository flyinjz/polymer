// How a style reaches the screen: `.element(_:)` makes a part customizable (Polymer's
// `.customizable`: select, ⇧-click, drag to move, scroll to scale, hide) and adds the right-click
// menu and, while selected, the name tag; text inside it draws through `.styledFont(_:)`, which
// applies the element's family, weight, size, colour, opacity, lines and alignment. Panels apply
// their style in `PanelBox`.
import Polymer

private enum CustomizeStoreKey: EnvironmentKey { static var defaultValue: CustomizeStore? { nil } }
private enum TextLookKey: EnvironmentKey { static let defaultValue = TextLook() }
private enum ControlTintKey: EnvironmentKey { static var defaultValue: Color? { nil } }

/// The text style in force: the enclosing text element's style and the window's tokens.
struct TextLook: Equatable {
    var style = ElementStyle()
    var textScale = 1.0
    var typeface: AppFontFamily?

    /// For views drawing many texts (table rows, the timeline): the font and colour without a
    /// wrapper view per text, so a row costs one body.
    @MainActor func font(_ base: Font, scale: Double = 1) -> Font { StyledText<EmptyView>.font(base, self, scale: scale) }
    func color(_ base: Color) -> Color { (style.color.map { Color(hex: $0) } ?? base).opacity(style.opacity ?? 1) }
}

extension EnvironmentValues {
    /// A controls element's tint (its style colour): the resting colour of its icons and buttons.
    var controlTint: Color? {
        get { self[ControlTintKey.self] }
        set { self[ControlTintKey.self] = newValue }
    }

    var customizeStore: CustomizeStore? {
        get { self[CustomizeStoreKey.self] }
        set { self[CustomizeStoreKey.self] = newValue }
    }

    var textLook: TextLook {
        get { self[TextLookKey.self] }
        set { self[TextLookKey.self] = newValue }
    }
}

extension View {
    /// A customizable part of the window, addressed as `#<element>`.
    func element(_ element: CustomElement) -> some View { ElementView(element: element, content: self) }

    /// `font` with the enclosing text element's style applied.
    func styledFont(_ font: Font) -> some View { StyledText(base: font, content: self) }
}

struct StyledText<Content: View>: View {
    let base: Font
    let content: Content
    @Environment(\.textLook) private var look
    @Environment(\.customizeScale) private var scale

    var body: some View {
        let s = look.style
        let styled = content.font(Self.font(base, look, scale: scale))
        if let c = s.color {
            lined(styled.foregroundStyle(Color(hex: c)).opacity(s.opacity ?? 1), s)
        } else if let o = s.opacity {
            lined(styled.opacity(o), s)
        } else {
            lined(styled, s)
        }
    }

    static func font(_ base: Font, _ look: TextLook, scale: Double = 1) -> Font {
        let s = look.style
        var face = base.face
        if s.font != nil || s.weight != nil || look.typeface != nil, let (family, weight) = Fonts.style(of: base.face) {
            face = Fonts.face(s.font ?? look.typeface ?? family, s.weight ?? weight)
        }
        let size = base.size * (s.sizeScale ?? 1) * look.textScale * scale
        return face === base.face && size == base.size ? base : Font(face, size: size, fallbacks: base.fallbacks)
    }

    @ViewBuilder
    private func lined<V: View>(_ v: V, _ s: ElementStyle) -> some View {
        switch (s.align, s.lines) {
        case (nil, nil): spaced(v, s)
        case (nil, let n?): spaced(v.lineLimit(n), s)
        case (let a?, let n): spaced(v.lineLimit(n ?? 1).multilineTextAlignment(a.text).frame(maxWidth: .infinity, alignment: a.alignment), s)
        }
    }

    /// Letter spacing and the legibility shadow (a soft dark shadow for busy backdrops).
    @ViewBuilder
    private func spaced<V: View>(_ v: V, _ s: ElementStyle) -> some View {
        switch (s.tracking, s.shadow == true) {
        case (nil, false): v
        case (let t?, false): v.tracking(t)
        case (nil, true): v.shadow(color: Self.legibility, radius: 2, y: 1)
        case (let t?, true): v.tracking(t).shadow(color: Self.legibility, radius: 2, y: 1)
        }
    }

    static var legibility: Color { Color(white: 0, opacity: 0.75) }
}

extension TextAlign {
    var text: TextAlignment { switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing } }
    var alignment: Alignment { switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing } }
}

struct ElementView<Content: View>: View {
    let element: CustomElement
    let content: Content
    @Environment(\.customizeStore) private var store
    @Environment(\.theme) private var theme
    @Environment(\.textLook) private var look
    @Environment(\.appActions) private var actions

    var body: some View {
        if let store {
            let editing = store.isCustomizing
            let selected = editing && store.engine.isSelected(element.rawValue)
            let drag = selected ? store.engine.dragInfo : nil
            let dragInfo = drag?.key == element.rawValue ? drag : nil
            looked(store)
                // Every part keeps its layout place: panes move on the layout grid (the window's
                // pane drag), sections reorder and text aligns, but nothing takes a free pixel
                // offset that could push it over another part or out of its pane.
                .customizable(element.rawValue, freeMove: false)
                .overlay(tag(selected, drag: dragInfo))
                .polymerContextMenu { menu(store) }
        } else {
            content
        }
    }

    @ViewBuilder
    private func looked(_ store: CustomizeStore) -> some View {
        if element.kind == .text {
            content.environment(\.textLook, TextLook(style: store.style(element), textScale: look.textScale, typeface: look.typeface))
        } else {
            let s = store.style(element)
            let tint = element.kind == .controls ? s.color.map { Color(hex: $0) } : nil
            if s.gradient == nil && s.radius == nil && s.opacity == nil {
                if let tint { content.environment(\.controlTint, tint) } else { content }
            } else {
                shaped(s).environment(\.controlTint, tint)
            }
        }
    }

    /// Panels and controls: the gradient behind (glass panels draw theirs over the glass, in
    /// `PanelBox`), the corner radius, the opacity.
    private func shaped(_ s: ElementStyle) -> some View {
        content
            .background(GradientFill(from: s.gradientFrom ?? s.fill ?? 0x000000, to: element.isGlassBox ? nil : s.gradient,
                                     axis: s.gradientAxis ?? .vertical, opacity: s.fillOpacity ?? 0.5))
            .clipShape(RoundedRectangle(cornerRadius: s.radius ?? 0))
            .opacity(s.opacity ?? 1)
    }

    /// The selected element's name and size above its top-left corner; while dragging, its
    /// snapped position and what it snapped to (grid, edge, centre, home).
    @ViewBuilder
    private func tag(_ shown: Bool, drag: CustomizeState.DragInfo?) -> some View {
        if shown {
        GeometryReader { proxy in
        Text(drag.map { "\(element.label)  x \(Int($0.position.x.rounded()))  y \(Int($0.position.y.rounded()))" + ($0.label.isEmpty ? "" : "  ·  \($0.label)") }
             ?? "\(element.label)  \(Int(proxy.size.width.rounded()))×\(Int(proxy.size.height.rounded()))")
            .font(Font(Fonts.face("IBMPlexSans-Regular.otf"), size: 10, fallbacks: Fonts.fallbacks))
            .foregroundStyle(theme.colors.accentText)
            .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
            .lineLimit(1)
            .background(theme.colors.accent)
            .frame(width: 240, height: 15, alignment: .leading)
            .offset(x: 120 - proxy.size.width / 2, y: -15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .allowsHitTesting(false)
        .transition(AnyTransition.opacity.animation(.easeOut(duration: 0.10)))
        }
    }

    private func menu(_ store: CustomizeStore) -> [MenuEntry] {
        guard store.isCustomizing else {
            let own = actions?.entries(for: element) ?? []
            return own + (own.isEmpty ? [] : [.divider]) + [store.menuEntry(element)]
        }
        let targets = store.engine.isSelected(element.rawValue) ? store.selected : [element]
        let style = store.style(element)
        let sections = ElementStyle.Section.allCases.filter(style.has)
        return [
            .header(element.label),
            .action("Edit Style") { [element] in
                if !store.engine.isSelected(element.rawValue) { store.engine.select(element.rawValue) }
                store.tab = .style
            },
            .action("Select All \(element.group.capitalizedFirst)") { [element] in
                let same = CustomElement.allCases.filter { $0.group == element.group && !CustomElement.panes.contains($0) }
                for (i, e) in same.enumerated() { store.engine.select(e.rawValue, modifiers: i == 0 ? [] : .shift) }
                store.tab = .style
            },
            .divider,
            .action("Hide") { targets.forEach(store.hide) },
            .submenu("Reset", [.action("Everything") { targets.forEach(store.reset) }]
                + sections.map { s in .action(s.title) { store.edit(targets) { $0.clear(s) } } }),
            .divider,
            .action("Copy Style") { store.copyStyle(element) },
            .action("Paste Style", enabled: store.clipboard != nil) { store.pasteStyle(to: targets) },
            .divider,
            .action("Done") { store.isCustomizing = false },
        ]
    }
}

/// A two-colour fade in bands (Polymer's Canvas fills flat colours; 48 bands read as smooth).
struct GradientFill: View, Equatable {
    let from: UInt32
    let to: UInt32?
    let axis: GradientAxis
    let opacity: Double

    var body: some View {
        if let to {
            Canvas { ctx, size in
                let n = 48
                let a = Color(hex: from), b = Color(hex: to)
                for i in 0..<n {
                    let t = Double(i) / Double(n - 1)
                    let c = Color(red: a.red + (b.red - a.red) * t, green: a.green + (b.green - a.green) * t,
                                  blue: a.blue + (b.blue - a.blue) * t, opacity: opacity)
                    let r = axis == .vertical
                        ? Rect(x: 0, y: (size.height * Double(i) / Double(n)).rounded(.down), width: size.width, height: (size.height / Double(n)).rounded(.up) + 1)
                        : Rect(x: (size.width * Double(i) / Double(n)).rounded(.down), y: 0, width: (size.width / Double(n)).rounded(.up) + 1, height: size.height)
                    ctx.fill(Path(rect: r), with: .color(c))
                }
            }
            .allowsHitTesting(false)
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
