// The Customize hot bar: while customizing it takes the search field's place in the title strip,
// so the window keeps its size and nothing is covered. Left, what is selected (a click opens
// Layers, every part of the window); then the few controls that matter for that kind of part
// (text: family, weight, tone, size, legibility shadow; panels: fill, line, spacing; controls:
// colour and strength), each opening a glass popover under it, and "Style" with every property;
// right, Theme, Layout, the ⋯ menu (looks, files, reset), undo, redo and Done. A control that
// holds a change shows an accent dot; a click on the dot resets just that.
// Photoshop's contextual task bar and Procreate's "simple surface, depth behind it": the bar is
// short, the popovers hold the power.
import Polymer

struct CustomizeHotBar: View {
    let store: CustomizeStore
    let fonts: UIFonts
    let themes: ThemeManager
    let settings: AppSettings
    @Environment(\.theme) private var theme

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        let c = theme.colors
        HStack(spacing: 4) {
            SelectionChip(store: store, ui: ui)
            Divider(ui)
            if let e = store.primary {
                ContextControls(store: store, ui: ui, e: e)
            } else {
                Text("Click any part of the window to style it")
                    .font(fonts.search).foregroundStyle(c.textMuted).lineLimit(1)
                    .padding(horizontal: 6)
            }
            Divider(ui)
            HotButton(ui: ui, title: "Theme", id: "hot-theme") {
                ThemePopover(themes: themes, ui: ui)
            }
            HotButton(ui: ui, title: "Layout", id: "hot-layout",
                      reset: ui.when(store.layout != .standard || store.tokens != DesignTokens()) {
                          store.setLayout(nil); store.setTokens { $0 = DesignTokens() }
                      }) {
                LayoutPopover(store: store, ui: ui)
            }
            HotButton(ui: ui, glyph: "\u{F01D8}", id: "hot-more") {
                HStack(alignment: .top, spacing: 0) { FilesTab(store: store, themes: themes, ui: ui) }
            }
            Divider(ui)
            ui.square("\u{F054C}", enabled: store.canUndoAll) { store.undoAll() }
                .help("Undo (⌘Z)").accessibilityIdentifier("customize-undo")
            ui.square("\u{F044E}", enabled: store.canRedoAll) { store.redoAll() }
                .help("Redo (⇧⌘Z)").accessibilityIdentifier("customize-redo")
            Button { store.isCustomizing = false } label: {
                Text("Done").font(fonts.search).foregroundStyle(c.accentText)
                    .padding(horizontal: 10).frame(height: 22).background(c.accent)
            }
            .help("Finish customizing (esc)")
            .accessibilityIdentifier("customize-done")
        }
        .padding(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 3))
        .frame(height: 30)
        .background(c.textPrimary.opacity(0.06))
        .border(c.accent.opacity(0.6))
        .accessibilityIdentifier("customize-hotbar")
    }
}

/// A 1px rule between the bar's groups.
private struct Divider: View, Equatable {
    let color: Color
    init(_ ui: InspectorUI) { color = ui.theme.colors.textPrimary.opacity(0.14) }
    var body: some View {
        color.frame(width: 1, height: 16).padding(horizontal: 4)
    }
}

/// What is selected; a click opens Layers.
private struct SelectionChip: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let n = store.engine.selection.count
        let c = ui.theme.colors
        let title = n > 1 ? "\(n) parts" : store.primary?.label.capitalizedFirst ?? "Nothing selected"
        HotButton(ui: ui, id: "hot-layers", help: "Layers: every part of the window") {
            HStack(spacing: 6) {
                Circle().foregroundStyle(n > 0 ? c.accent : c.textMuted).frame(width: 6, height: 6)
                Text(title).font(ui.fonts.search).foregroundStyle(n > 0 ? c.textPrimary : c.textSecondary).lineLimit(1)
                if n == 1, let kind = store.primary?.kind.name {
                    Text(kind).font(ui.label).foregroundStyle(c.textMuted)
                }
            }
        } popover: {
            LayersPopover(store: store, ui: ui)
        }
    }
}

/// The controls for the selected kind of part.
private struct ContextControls: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement

    var body: some View {
        let s = store.style(e)
        let c = ui.theme.colors
        HStack(spacing: 4) {
            switch e.kind {
            case .text:
                HotButton(ui: ui, title: (s.font ?? store.tokens.typeface ?? .plexSans).label, id: "hot-font", menu: true,
                          reset: ui.when(s.font != nil) { store.edit { $0.font = nil } }) {
                    PolymerMenuPanel(ui.fontEntries(s.font, design: "the window's") { f in store.edit { $0.font = f } }, width: 220)
                }
                HotButton(ui: ui, title: (s.weight ?? .regular).rawValue, id: "hot-weight", menu: true,
                          reset: ui.when(s.weight != nil) { store.edit { $0.weight = nil } }) {
                    PolymerMenuPanel(TextWeight.allCases.map { w in
                        .action(w.rawValue.capitalizedFirst, checked: (s.weight ?? .regular) == w) { store.edit { $0.weight = w == .regular ? nil : w } }
                    }, width: 160)
                }
                ToneButton(store: store, ui: ui, tone: s.tone, id: "hot-tone") { t in store.edit { $0.tone = t == .primary ? nil : t } }
                SizeStepper(store: store, ui: ui, e: e)
                HotToggle(ui: ui, glyph: "Shadow", on: s.shadow == true, id: "hot-shadow", help: "Legibility shadow") {
                    store.edit { $0.shadow = $0.shadow == true ? nil : true }
                }
            case .panel:
                HotButton(ui: ui, id: "hot-fill", help: "Fill: a tint under the glass",
                          reset: ui.when(s.has(.fill)) { store.edit { $0.clear(.fill) } }) {
                    HotTitle(ui: ui, text: "Fill", glyph: nil)
                        .padding(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 0))
                        .overlay(ZStack(alignment: .leading) {
                            Color.clear
                            (s.fill.map { Color(hex: $0) } ?? Color.clear).frame(width: 12, height: 12).border(c.textPrimary.opacity(0.3))
                        })
                } popover: {
                    PopoverColumn(ui: ui) { PanelSections(store: store, ui: ui, e: e, s: s, only: .fill) }
                }
                HotButton(ui: ui, title: "Line", id: "hot-line",
                          reset: ui.when(s.has(.border)) { store.edit { $0.clear(.border) } }) {
                    PopoverColumn(ui: ui) { PanelSections(store: store, ui: ui, e: e, s: s, only: .border) }
                }
                HotButton(ui: ui, title: "Spacing", id: "hot-spacing",
                          reset: ui.when(s.has(.spacing)) { store.edit { $0.clear(.spacing) } }) {
                    PopoverColumn(ui: ui) { PanelSections(store: store, ui: ui, e: e, s: s, only: .spacing) }
                }
            case .controls:
                HotButton(ui: ui, title: s.tone == .accent ? "Accent" : "Theme colour", id: "hot-control-colour", menu: true,
                          reset: ui.when(s.tone != nil) { store.edit { $0.tone = nil } }) {
                    PolymerMenuPanel([
                        .action("Theme colour", checked: s.tone != .accent) { store.edit { $0.tone = nil } },
                        .action("Accent", checked: s.tone == .accent) { store.edit { $0.tone = .accent } },
                    ], width: 180)
                }
                SizeStepper(store: store, ui: ui, e: e)
            }
            HotButton(ui: ui, title: "Style", id: "hot-style", help: "Every property of the selection",
                      reset: ui.when(!s.isEmpty || !store.customization(e).isDefault) { store.selected.forEach(store.reset) }) {
                HStack(alignment: .top, spacing: 0) { StyleTab(store: store, ui: ui) }
            }
        }
    }
}

/// A bar button: a title (or glyph or label view) that opens `popover` under it; with `reset`, an
/// accent dot in its corner that resets what it changed.
struct HotButton<Label: View, Popover: View>: View {
    let ui: InspectorUI
    let id: String
    var help: String? = nil
    /// The popover is a menu: it closes after a pick.
    var menu = false
    var reset: (@MainActor () -> Void)? = nil
    @ViewBuilder let label: () -> Label
    @ViewBuilder let popover: () -> Popover
    @State private var hovered = false

    var body: some View {
        let c = ui.theme.colors
        HStack(spacing: 4) {
            label()
            Text("\u{F0140}").font(Font(ui.fonts.iconSmall.face, size: 10)).foregroundStyle(c.textMuted)
        }
        .padding(horizontal: 7)
        .frame(height: 24)
        .background(hovered ? c.textPrimary.opacity(0.08) : Color(white: 0, opacity: 0.0001))
        .overlay(ZStack(alignment: .topTrailing) {
            Color.clear
            if let reset {
                // The changed-value dot; a click resets just this control.
                c.accent.frame(width: 5, height: 5)
                    .padding(EdgeInsets(top: 2, leading: 6, bottom: 6, trailing: 2))
                    .contentShape(Rectangle())
                    .onTapGesture { reset() }
                    .help("Changed: click to reset")
                    .accessibilityIdentifier("\(id)-reset")
            }
        })
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovered = h } }
        .studioPopover(menu: menu) { popover() }
        .help(help ?? "")
        .accessibilityIdentifier(id)
        // Titles are never cut: the hint text gives way first.
        .layoutPriority(1)
    }
}

extension HotButton where Label == HotTitle {
    init(ui: InspectorUI, title: String, id: String, help: String? = nil, menu: Bool = false,
         reset: (@MainActor () -> Void)? = nil, @ViewBuilder popover: @escaping () -> Popover) {
        self.init(ui: ui, id: id, help: help, menu: menu, reset: reset, label: { HotTitle(ui: ui, text: title, glyph: nil) }, popover: popover)
    }

    init(ui: InspectorUI, glyph: String, id: String, help: String? = nil,
         @ViewBuilder popover: @escaping () -> Popover) {
        self.init(ui: ui, id: id, help: help, label: { HotTitle(ui: ui, text: nil, glyph: glyph) }, popover: popover)
    }
}

struct HotTitle: View, Equatable {
    let text: String
    let font: Font
    let color: Color
    init(ui: InspectorUI, text: String?, glyph: String?) {
        self.text = glyph ?? text ?? ""
        font = glyph != nil ? ui.fonts.iconSmall : ui.fonts.search
        color = ui.theme.colors.textSecondary
    }
    var body: some View {
        Text(text).font(font).foregroundStyle(color).lineLimit(1)
    }
}

/// An on/off glyph button (the legibility shadow).
private struct HotToggle: View {
    let ui: InspectorUI
    let glyph: String
    let on: Bool
    let id: String
    let help: String
    let action: @MainActor () -> Void

    var body: some View {
        let c = ui.theme.colors
        Button(action: action) {
            Text(glyph).font(ui.fonts.search).foregroundStyle(on ? c.accentText : c.textSecondary)
                .padding(horizontal: 7).frame(height: 22)
                .background(on ? c.accent : Color(white: 0, opacity: 0.0001))
        }
        .help(help + (on ? ": on" : ": off"))
        .accessibilityIdentifier(id)
    }
}

/// The text tone: a swatch of the current one; the popover shows the theme's four.
private struct ToneButton: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let tone: StyleTone?
    let id: String
    let pick: @MainActor (StyleTone) -> Void

    var body: some View {
        let c = ui.theme.colors
        HotButton(ui: ui, id: id, help: "Colour, from the theme", menu: true,
                  reset: ui.when(tone != nil) { pick(.primary) }) {
            (tone ?? .primary).color(c).frame(width: 12, height: 12).border(c.textPrimary.opacity(0.3))
        } popover: {
            PolymerMenuPanel(StyleTone.allCases.map { t in
                .action(t.label.capitalizedFirst, icon: nil, checked: (tone ?? .primary) == t) { pick(t) }
            }, width: 160)
        }
    }
}

/// Size: − the scale +, 5 % a step (scrolling over the part does the same).
private struct SizeStepper: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement

    var body: some View {
        let scale = store.customization(e).scale
        let c = ui.theme.colors
        HStack(spacing: 0) {
            step("−", -0.05, scale).accessibilityIdentifier("hot-size-down")
            Text("\(Int((scale * 100).rounded()))%").font(ui.label).foregroundStyle(scale == 1 ? c.textSecondary : c.accent)
                .frame(width: 38)
                .onTapGesture { store.engine.setScale(1, for: e.rawValue) }
                .help("Size: click for 100%")
            step("+", 0.05, scale).accessibilityIdentifier("hot-size-up")
        }
        .frame(height: 24)
    }

    private func step(_ label: String, _ by: Double, _ scale: Double) -> some View {
        Button {
            let next = min(ElementCustomization.maxScale, max(ElementCustomization.minScale, ((scale + by) * 20).rounded() / 20))
            for t in store.selected { store.engine.setScale(next, for: t.rawValue) }
        } label: {
            Text(label).font(ui.fonts.search).foregroundStyle(ui.theme.colors.textSecondary).frame(width: 18, height: 22)
        }
    }
}

/// Every part of the window: the panes' columns and each group, with search; a click selects
/// (⇧-click adds), the eye hides.
private struct LayersPopover: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PolymerTextField("Search parts", text: Binding(get: { store.search }, set: { store.search = $0 })) {
                if let first = CustomElement.search(store.search).first { store.reveal(first) }
            }
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
            .accessibilityIdentifier("studio-search")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if store.search.trimmingSpaces.isEmpty {
                        ElementsList(store: store, ui: ui)
                    } else {
                        SearchResults(store: store, ui: ui)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 16, bottom: 14, trailing: 16))
            }
            .frame(height: 440)
        }
        .frame(width: InspectorUI.width + 32)
    }
}

/// Type and spacing presets, the pane layout, and where the rest lives.
private struct LayoutPopover: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            WindowTab(store: store, ui: ui)
        }
        .frame(height: 330, alignment: .top)
    }
}

/// A popover column: the inspector's width, its own padding.
struct PopoverColumn<Content: View>: View {
    let ui: InspectorUI
    var width = InspectorUI.width
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 16, trailing: 16))
            .frame(width: width + 32, alignment: .topLeading)
    }
}

/// meimei's menu surface for popovers: frosted glass in the window's tint, a hairline and top
/// highlight, a soft shadow; fades in like a menu.
struct GlassPopover<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.theme) private var theme
    @State private var shown = false

    var body: some View {
        content()
            .background(ZStack {
                BackdropBlur(radius: theme.glass.blurRadius)
                theme.glass.tint
            })
            .overlay(Color(white: 1, opacity: 0.08).frame(height: 1).padding(horizontal: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).allowsHitTesting(false))
            .border(Color(white: 1, opacity: 0.16), width: 1)
            .shadow(color: Color(white: 0, opacity: 0.5), radius: 16, y: 8)
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : -3)
            .onChange(of: true, initial: true) { _, _ in withAnimation(.easeOut(duration: 0.13)) { shown = true } }
    }
}

extension View {
    /// Opens `content` under the view on a click, in glass. A popover stays while its controls are
    /// used (`menu`: it closes after a pick, as a menu does).
    func studioPopover<C: View>(menu: Bool = false, @ViewBuilder _ content: @escaping () -> C) -> some View {
        popupMenu {
            // The popover is Customize's own tool, not a part of the window to style: its
            // controls take clicks while customizing.
            Group {
                if menu { content() } else { GlassPopover(content: content) }
            }
            .environment(\.customizeState, nil)
        }
        .environment(\.drawsMenuSurface, false)
        .environment(\.menuClosesOnTap, menu)
    }
}
