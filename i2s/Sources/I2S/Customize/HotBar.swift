// The Customize hot bar: while customizing it takes the search field's place in the title strip,
// so the window keeps its size and nothing is covered. It holds what is global, as icons with
// tooltips: Layers (every part, with search), Theme, Type, Layout, Buttons, Window buttons,
// Settings, the ⋯ menu (looks, files, reset), undo, redo, help and Done. Each opens a glass
// popover under it. What belongs to one part is on that part's own sheet (TweakSheet.swift).
import Polymer

struct CustomizeHotBar: View {
    let store: CustomizeStore
    let fonts: UIFonts
    let themes: ThemeManager
    let settings: AppSettings
    @Environment(\.theme) private var theme
    @Environment(\.appUI) private var app

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        let c = theme.colors
        let t = store.tokens
        HStack(spacing: 2) {
            HotButton(ui: ui, glyph: TweakIcon.layers, id: "hot-layers", help: "Layers: every part of the window") {
                LayersPopover(store: store, ui: ui)
            }
            Divider(ui)
            HotButton(ui: ui, glyph: TweakIcon.palette, id: "hot-theme", help: "Theme: colours, backdrop and glass") {
                ThemePopover(themes: themes, ui: ui)
            }
            HotButton(ui: ui, glyph: TweakIcon.font, id: "hot-type", help: "Type: the window's typeface and text size",
                      reset: ui.when(t.typeface != nil || t.textScale != 1) { store.setTokens { $0.typeface = nil; $0.textScale = 1 } }) {
                TypePopover(store: store, ui: ui)
            }
            HotButton(ui: ui, glyph: TweakIcon.layout, id: "hot-layout", help: "Layout: spacing, density and panes",
                      reset: ui.when(store.layout != .standard || t.gap != DesignTokens().gap) {
                          store.setLayout(nil); store.setTokens { $0.gap = DesignTokens().gap }
                      }) {
                LayoutPopover(store: store, settings: settings, ui: ui)
            }
            HotButton(ui: ui, glyph: TweakIcon.buttons, id: "hot-buttons", help: "Buttons: fill, content and size") {
                PopoverColumn(ui: ui, width: 340) {
                    ui.sheetSection("Buttons", id: "buttons")
                    ButtonSettingsEditor(settings: settings)
                }
            }
            HotButton(ui: ui, glyph: TweakIcon.window, id: "hot-window-buttons", help: "Window buttons",
                      reset: ui.when(WindowControlSettingsEditor.isCustomized(settings.data)) { WindowControlSettingsEditor.reset(settings) }) {
                PopoverColumn(ui: ui, width: 440) {
                    ui.sheetSection("Window buttons", id: "window-buttons")
                    WindowControlSettingsEditor(settings: settings)
                }
            }
            Divider(ui)
            HotButton(ui: ui, glyph: TweakIcon.settings, id: "hot-settings", help: "Settings", menu: true) {
                PolymerMenuPanel([.title("Settings", subtitle: nil)] + SettingsSection.allCases.map { section in
                    .action(section.label, icon: section.icon) { app?.openSettings(section) }
                }, width: 220)
            }
            HotButton(ui: ui, glyph: TweakIcon.more, id: "hot-more", help: "Looks, files and reset") {
                HStack(alignment: .top, spacing: 0) { FilesTab(store: store, themes: themes, ui: ui) }
            }
            Divider(ui)
            square(ui, TweakIcon.undo, "Undo (⌘Z)", enabled: store.canUndoAll, id: "customize-undo") { store.undoAll() }
            square(ui, TweakIcon.redo, "Redo (⇧⌘Z)", enabled: store.canRedoAll, id: "customize-redo") { store.redoAll() }
            Divider(ui)
            ui.helpMark("Click any part of the window to edit it; ⇧-click adds more. Drag a pane's grip to move it, its edge to resize. Scroll over a part to size it.")
                .padding(horizontal: 4)
            Button { store.isCustomizing = false } label: {
                HStack(spacing: 4) {
                    Text(TweakIcon.check).font(ui.smallIcon)
                    Text("Done").font(fonts.search)
                }
                .foregroundStyle(c.accentText)
                .padding(horizontal: 9).frame(height: 22).background(c.accent)
            }
            .help("Finish customizing (esc)")
            .accessibilityIdentifier("customize-done")
        }
        .padding(EdgeInsets(top: 0, leading: 3, bottom: 0, trailing: 3))
        .frame(height: 30)
        .background(c.textPrimary.opacity(0.06))
        .border(c.accent.opacity(0.6))
        .accessibilityIdentifier("customize-hotbar")
    }

    private func square(_ ui: InspectorUI, _ glyph: String, _ help: String, enabled: Bool, id: String,
                        _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(glyph).font(ui.icon).foregroundStyle(enabled ? theme.colors.textSecondary : theme.colors.textMuted.opacity(0.5))
                .frame(width: 28, height: 24)
        }
        .disabled(!enabled)
        .help(help)
        .accessibilityIdentifier(id)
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

/// A bar button: an icon that opens `popover` under it; with `reset`, an accent dot in its corner
/// that resets what it changed.
struct HotButton<Popover: View>: View {
    let ui: InspectorUI
    let glyph: String
    let id: String
    var help: String
    /// The popover is a menu: it closes after a pick.
    var menu = false
    var reset: (@MainActor () -> Void)? = nil
    @ViewBuilder let popover: () -> Popover
    @State private var hovered = false

    init(ui: InspectorUI, glyph: String, id: String, help: String, menu: Bool = false, reset: (@MainActor () -> Void)? = nil,
         @ViewBuilder popover: @escaping () -> Popover) {
        self.ui = ui; self.glyph = glyph; self.id = id; self.help = help; self.menu = menu; self.reset = reset; self.popover = popover
    }

    var body: some View {
        let c = ui.theme.colors
        Text(glyph).font(ui.icon).foregroundStyle(hovered ? c.textPrimary : c.textSecondary)
            .frame(width: 30, height: 24)
            .background(hovered ? c.textPrimary.opacity(0.08) : Color(white: 0, opacity: 0.0001))
            .overlay(ZStack(alignment: .topTrailing) {
                Color.clear
                if let reset {
                    // The changed-value dot; a click resets just this.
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
            .help(help)
            .accessibilityIdentifier(id)
    }
}

/// Every part of the window: the panes' columns and each group, with search; a click selects
/// (⇧-click adds), the eye hides.
struct LayersPopover: View {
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

/// The window's typeface (as tiles, each in its own face) and text size.
private struct TypePopover: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let t = store.tokens
        PopoverColumn(ui: ui) {
            ui.sheetSection("Typeface", id: "typeface", reset: ui.when(t.typeface != nil) { store.setTokens { $0.typeface = nil } })
            FontTiles(ui: ui, current: t.typeface, base: .plexSans, id: "typeface") { f in store.setTokens { $0.typeface = f } }
            ui.sheetSection("Text size", id: "text-scale", reset: ui.when(t.textScale != 1) { store.setTokens { $0.textScale = 1 } })
            ui.iconSlider(TweakIcon.size, "Text size", t.textScale, DesignTokens.textScaleRange, text: ui.percent(t.textScale), id: "text-scale",
                          { v in store.setTokens(coalesce: "text-scale") { $0.textScale = (v * 100).rounded() / 100 } }, ended: { store.engine.endGesture() })
        }
    }
}

/// Presets, density, the gap between panes, and the pane arrangement.
private struct LayoutPopover: View {
    let store: CustomizeStore
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        let t = store.tokens
        PopoverColumn(ui: ui) {
            ui.sheetSection("Presets", id: "presets")
            IconSegments(ui: ui, TokenPreset.allCases.map { ($0, $0.title, $0.title) }, selected: TokenPreset.allCases.first { $0.tokens(t) == t },
                         isText: true, id: "preset") { p in store.setTokens { $0 = p.tokens($0) } }
            ui.sheetSection("Density", id: "density", help: "Row height, bar height and type size.")
            IconSegments(ui: ui, LayoutDensity.allCases.map { ($0, $0.label, $0.label) }, selected: settings.data.density, isText: true,
                         id: "density") { settings.data.density = $0 }
            ui.sheetSection("Panes", id: "tokens-grid", help: "Drag a pane by its grip to move it; drag its edge to resize.",
                            reset: ui.when(t.gap != DesignTokens().gap || store.layout != .standard) {
                                store.setTokens { $0.gap = DesignTokens().gap }; store.setLayout(nil)
                            })
            ui.iconSlider(TweakIcon.width, "Gap between panes", t.gap, DesignTokens.gapRange, step: 1, text: "\(Int(t.gap)) pt", id: "gap",
                          { v in store.setTokens(coalesce: "gap") { $0.gap = v.rounded() } }, ended: { store.engine.endGesture() })
            ui.button("Reset Pane Layout", enabled: store.layout != .standard) { store.setLayout(nil) }
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
        }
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
