// How a style reaches the screen: `.element(_:)` makes a part customizable (Polymer's
// `.customizable`: select, ⇧-click, drag to move, scroll to scale, hide) and adds the right-click
// menu; text inside it draws through `.styledFont(_:)`, which applies the element's family,
// weight, size, theme tone, lines and alignment. Panels apply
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
    /// The window's version, weight and slant of it.
    var variant = FontVariant()
    /// The text element this text belongs to, so it can note its design weight.
    var element: CustomElement?

    /// For views drawing many texts (table rows, the timeline): the font and colour without a
    /// wrapper view per text, so a row costs one body.
    @MainActor func font(_ base: Font, scale: Double = 1) -> Font { StyledText<EmptyView>.font(base, self, scale: scale) }
    func color(_ base: Color, _ colors: ThemeColors) -> Color { style.tone?.color(colors) ?? base }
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
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var store

    var body: some View {
        let s = look.style
        let _ = noteWeight()
        let styled = content.font(Self.font(base, look, scale: scale))
        if let tone = s.tone {
            lined(styled.foregroundStyle(tone.color(theme.colors)), s)
        } else {
            lined(styled, s)
        }
    }

    private func noteWeight() {
        if let e = look.element, let store, let w = Fonts.style(of: base.face)?.1 { store.noteDesignWeight(e, w) }
    }

    static func font(_ base: Font, _ look: TextLook, scale: Double = 1) -> Font {
        let s = look.style
        var face = base.face
        if s.font != nil || s.weight != nil || s.variant != nil || look.typeface != nil || !look.variant.isDefault,
           let (family, weight) = Fonts.style(of: base.face) {
            // A variant belongs to its typeface: a part with a font of its own does not take the window's.
            let variant = s.variant ?? (s.font == nil ? look.variant : FontVariant())
            // A weight chosen for the part is the weight it gets, also where the design is bold.
            let role = (s.variant?.weight ?? 0) != 0 ? TextWeight.regular : s.weight ?? weight
            face = Fonts.face(s.font ?? look.typeface ?? (variant.isDefault ? family : .plexSans), role, variant)
        }
        let size = base.size * look.textScale * scale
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
        case (nil, true): v.shadow(color: theme.colors.isLight ? Color(white: 1, opacity: 0.85) : Self.legibility, radius: 2, y: 1)
        case (let t?, true): v.tracking(t).shadow(color: theme.colors.isLight ? Color(white: 1, opacity: 0.85) : Self.legibility, radius: 2, y: 1)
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
            looked(store)
                // Every part keeps its layout place: panes move on the layout grid (the window's
                // pane drag), sections reorder and text aligns, but nothing takes a free pixel
                // offset that could push it over another part or out of its pane.
                .customizable(element.rawValue, freeMove: false)
                .polymerContextMenu { menu(store) }
        } else {
            content
        }
    }

    @ViewBuilder
    private func looked(_ store: CustomizeStore) -> some View {
        if element.kind == .text {
            content.environment(\.textLook, TextLook(style: store.style(element), textScale: look.textScale, typeface: look.typeface, variant: look.variant,
                                                    element: element))
        } else {
            let s = store.style(element)
            let tint = element.kind == .controls && s.tone == .accent ? theme.colors.accent : nil
            if let o = s.opacity { content.environment(\.controlTint, tint).opacity(max(0.4, o)) }
            else if let tint { content.environment(\.controlTint, tint) } else { content }
        }
    }

    private func menu(_ store: CustomizeStore) -> [MenuEntry] {
        guard store.isCustomizing else {
            let own = actions?.entries(for: element) ?? []
            let panes = CustomElement.panes.contains(element) || element == .sidebarToggle ? [store.panesMenu] : []
            return own + (own.isEmpty ? [] : [.divider]) + panes + [store.menuEntry(element)]
        }
        let targets = store.engine.isSelected(element.rawValue) ? store.selected : [element]
        let style = store.style(element)
        let sections = ElementStyle.Section.allCases.filter(style.has)
        return [
            .header(element.label),
            .action("Edit Style") { [element] in
                if !store.engine.isSelected(element.rawValue) { store.engine.select(element.rawValue) }
            },
            .action("Select All \(element.group.capitalizedFirst)") { [element] in
                let same = CustomElement.allCases.filter { $0.group == element.group && !CustomElement.panes.contains($0) }
                for (i, e) in same.enumerated() { store.engine.select(e.rawValue, modifiers: i == 0 ? [] : .shift) }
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

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
