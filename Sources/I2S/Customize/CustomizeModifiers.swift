// How a style reaches the screen: `.element(_:)` makes a part customizable (Polymer's
// `.customizable`: select, ⇧-click, drag to move, scroll to scale, hide) and adds the right-click
// menu and, while selected, the name tag; text inside it draws through `.styledFont(_:)`, which
// applies the element's family, weight, size, colour, opacity, lines and alignment. Panels apply
// their style in `PanelBox`.
import Polymer

private enum CustomizeStoreKey: EnvironmentKey { static var defaultValue: CustomizeStore? { nil } }
private enum TextLookKey: EnvironmentKey { static let defaultValue = TextLook() }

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
        return face === base.face && size == base.size ? base : Font(face, size: size)
    }

    @ViewBuilder
    private func lined<V: View>(_ v: V, _ s: ElementStyle) -> some View {
        switch (s.align, s.lines) {
        case (nil, nil): v
        case (nil, let n?): v.lineLimit(n)
        case (let a?, let n): v.lineLimit(n ?? 1).multilineTextAlignment(a.text).frame(maxWidth: .infinity, alignment: a.alignment)
        }
    }
}

extension TextAlign {
    var text: TextAlignment { switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing } }
    var alignment: Alignment { switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing } }
}

struct ElementView<Content: View>: View {
    let element: CustomElement
    let content: Content
    @Environment(\.customizeStore) private var store
    @Environment(\.textLook) private var look

    var body: some View {
        if let store {
            let editing = store.isCustomizing
            let selected = editing && store.engine.isSelected(element.rawValue)
            looked(store)
                .customizable(element.rawValue)
                .overlay(tag(selected))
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
            content
        }
    }

    /// The selected element's name and size, above its top-left corner.
    @ViewBuilder
    private func tag(_ shown: Bool) -> some View {
        if shown {
        GeometryReader { proxy in
        Text("\(element.label)  \(Int(proxy.size.width.rounded()))×\(Int(proxy.size.height.rounded()))")
            .font(Font(Fonts.face("GeistMono-Regular.otf"), size: 10))
            .foregroundStyle(Color(hex: 0xF5F3FE))
            .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
            .lineLimit(1)
            .background(Theme.i2s.colors.accent)
            .frame(width: 240, height: 15, alignment: .leading)
            .offset(x: 120 - proxy.size.width / 2, y: -15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .allowsHitTesting(false)
        }
    }

    private func menu(_ store: CustomizeStore) -> [MenuEntry] {
        guard store.isCustomizing else {
            return [.action("Customize \(element.label.capitalizedFirst)…") {
                store.isCustomizing = true
                store.engine.select(element.rawValue)
                store.tab = .element
            }]
        }
        let targets = store.engine.isSelected(element.rawValue) ? store.selected : [element]
        return [
            .header(element.label),
            .action("Hide") { targets.forEach(store.hide) },
            .action("Reset") { targets.forEach(store.reset) },
            .divider,
            .action("Copy Style") { store.copyStyle(element) },
            .action("Paste Style", enabled: store.clipboard != nil) { store.pasteStyle(to: targets) },
            .divider,
            .action("Done") { store.isCustomizing = false },
        ]
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
