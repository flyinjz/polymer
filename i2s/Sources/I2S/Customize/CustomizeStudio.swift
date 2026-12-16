// The Customize studio: a band across the top of the window while customizing (the brush, or
// "Customize…" at the end of any right-click menu), between the title strip and the player bar.
// The window below it gets shorter, so the studio never covers a part of it. On the left: what is
// selected, undo and redo (theme edits on the Theme tab, styles elsewhere), a search over every
// element and the tabs; on the right the tab, in columns side by side that scroll on their own.
// Five tabs:
//   Style     every property of the selection (type, fill, 1px border, spacing, size), each
//             section with its own reset; edits reach all selected parts.
//   Elements  every part of every window, grouped; click selects (⇧-click adds), the eye hides;
//             the pane columns and their reset.
//   Theme     the theme creator on `AppTheme`: presets and named themes (save, duplicate, rename,
//             delete), accent and cover tint, backdrop blur, brightness and saturation, glass,
//             surfaces, text colours, lines and radius; the real window is the live preview.
//   Window    the window's type and gap; links to where buttons, icons and the table live.
//   Files     workspaces, style and theme JSON import and export, reset everything.
// The studio sits outside the customized tree, so its own controls stay live. Each tab is its
// own view reading only what it shows, so an edit re-evaluates the tab and the edited parts.
import Polymer

typealias CustomizeInspector = CustomizeStudio

struct CustomizeStudio: View {
    let store: CustomizeStore
    let fonts: UIFonts
    /// The window's theme and settings, passed in by the window that draws with them.
    let themes: ThemeManager
    let settings: AppSettings
    @Environment(\.theme) private var theme

    @Environment(\.skin) private var skin

    /// The band's height; the window below gives it up.
    static let height = 288.0
    static let railWidth = 280.0

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(store: store, themes: themes, ui: ui)
                Color(white: 1, opacity: 0.08).frame(height: 1)
                StudioSearchField(store: store, ui: ui)
                StudioTabs(store: store, ui: ui)
                Spacer(minLength: 0)
            }
            .frame(width: Self.railWidth)
            .frame(maxHeight: .infinity)
            skin.hairline.frame(width: 1)
            StudioBody(store: store, themes: themes, settings: settings, ui: ui)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: Self.height)
        .glassSurface(skin)
        .accessibilityIdentifier("inspector")
    }
}

/// The selection's name, element kind chip, undo/redo, and Done.
private struct StudioHeader: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let ui: InspectorUI

    var body: some View {
        let n = store.engine.selection.count
        let onTheme = store.tab == .theme
        let title = onTheme ? themes.theme.name : n > 1 ? "\(n) selected" : store.primary?.label ?? "Customize Studio"
        let badge: String? = onTheme ? "theme" : (n == 1 ? store.primary.map {
            switch $0.kind { case .text: "text"; case .panel: "panel"; case .controls: "controls" }
        } : nil)
        return HStack(spacing: 7) {
            Circle()
                .foregroundStyle(n > 0 || onTheme ? ui.theme.colors.accent : ui.theme.colors.textMuted)
                .frame(width: 6, height: 6)
            Text(title).font(ui.bold)
                .foregroundStyle(n == 0 && !onTheme ? ui.theme.colors.textSecondary : ui.theme.colors.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let badge {
                Text(badge).font(ui.label).foregroundStyle(ui.theme.colors.textSecondary)
                    .padding(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                    .background(Color(white: 1, opacity: 0.07))
            }
            ui.square("\u{F054C}", enabled: store.canUndoAll) { store.undoAll() }
                .help("Undo (⌘Z): the last style or theme edit").accessibilityIdentifier("customize-undo")
            ui.square("\u{F044E}", enabled: store.canRedoAll) { store.redoAll() }
                .help("Redo (⇧⌘Z)").accessibilityIdentifier("customize-redo")
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 10))
        .frame(height: 42)
        .background(Color(white: 1, opacity: 0.025))
    }
}

private struct StudioSearchField: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        PolymerTextField("Search elements", text: Binding(get: { store.search }, set: { store.search = $0 })) {
            if let first = CustomElement.search(store.search).first { store.reveal(first) }
        }
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 6, trailing: 12))
        .accessibilityIdentifier("studio-search")
    }
}

/// Icon + label tab rail with smooth hover and a crisp 2 px accent underline on the active tab.
private struct StudioTabs: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let tabs = InspectorTab.allCases
        HStack(spacing: 2) {
            ForEach(0..<tabs.count) { i in
                let tab = tabs[i]
                StudioTabButton(tab: tab, active: store.tab == tab, ui: ui) { store.tab = tab }
            }
        }
        .padding(EdgeInsets(top: 2, leading: 10, bottom: 0, trailing: 10))
    }
}

private struct StudioTabButton: View, Equatable {
    let tab: InspectorTab
    let active: Bool
    let ui: InspectorUI
    let action: @MainActor () -> Void
    @State private var hovered = false

    nonisolated static func == (a: StudioTabButton, b: StudioTabButton) -> Bool {
        a.tab == b.tab && a.active == b.active && a.ui.theme == b.ui.theme
    }

    private var glyph: String {
        switch tab {
        case .style: return "\u{F03E6}"     // palette/brush
        case .elements: return "\u{F0328}"  // layers
        case .theme: return "\u{F050E}"     // theme/sun
        case .window: return "\u{F05AF}"    // window
        case .files: return "\u{F024B}"     // folder/files
        }
    }

    var body: some View {
        let fg = active ? ui.theme.colors.textPrimary : (hovered ? ui.theme.colors.textPrimary : ui.theme.colors.textMuted)
        let bg = active ? Color(white: 1, opacity: 0.06) : (hovered ? Color(white: 1, opacity: 0.035) : Color(white: 0, opacity: 0.0001))
        VStack(spacing: 3) {
            Text(glyph).font(ui.fonts.iconSmall).foregroundStyle(active ? ui.theme.colors.accent : fg)
                .animation(.easeOut(duration: 0.12), value: active)
            Text(tab.title).font(ui.label).foregroundStyle(fg).lineLimit(1)
                .animation(.easeOut(duration: 0.12), value: active)
                .animation(.easeOut(duration: 0.12), value: hovered)
            (active ? ui.theme.colors.accent : Color.clear).frame(height: 2)
                .animation(.easeOut(duration: 0.14), value: active)
        }
        .padding(EdgeInsets(top: 6, leading: 2, bottom: 0, trailing: 2))
        .frame(maxWidth: .infinity)
        .background(bg.animation(.easeOut(duration: 0.12), value: active).animation(.easeOut(duration: 0.12), value: hovered))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: action)
        .accessibilityIdentifier("seg-\(tab.title)")
    }
}

private struct StudioBody: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                if !store.search.trimmingSpaces.isEmpty {
                    StudioColumn(ui: ui) { SearchResults(store: store, ui: ui) }
                } else {
                    switch store.tab {
                    case .style: StyleTab(store: store, ui: ui)
                    case .elements: ElementsTab(store: store, ui: ui)
                    case .theme: ThemeTab(themes: themes, ui: ui)
                    case .window: WindowTab(store: store, settings: settings, ui: ui)
                    case .files: FilesTab(store: store, themes: themes, ui: ui)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity)
    }
}

/// One column of a tab in the studio band: the inspector's width, scrolling on its own, a hairline
/// on its right.
struct StudioColumn<Content: View>: View {
    let ui: InspectorUI
    var width = InspectorUI.width
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .padding(EdgeInsets(top: 0, leading: 16, bottom: 16, trailing: 16))
                    .frame(width: width + 32, alignment: .topLeading)
            }
            .frame(width: width + 32)
            .frame(maxHeight: .infinity)
            Color(white: 1, opacity: 0.06).frame(width: 1)
        }
    }
}

/// Elements matching the search; a click selects one and shows its style.
private struct SearchResults: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let found = CustomElement.search(store.search)
        VStack(alignment: .leading, spacing: 0) {
            Text(found.isEmpty ? "No element matches “\(store.search.trimmingSpaces)”." : "\(found.count) \(found.count == 1 ? "element" : "elements")")
                .font(ui.label).foregroundStyle(ui.theme.colors.textMuted)
                .padding(EdgeInsets(top: 10, leading: 0, bottom: 4, trailing: 0))
            ForEach(found, id: \.self) { e in
                HStack(spacing: 6) {
                    Text(e.label).font(ui.field).foregroundStyle(ui.theme.colors.textPrimary).lineLimit(1)
                    Spacer()
                    Text(e.group).font(ui.label).foregroundStyle(ui.theme.colors.textMuted).lineLimit(1)
                }
                .frame(height: 26)
                .contentShape(Rectangle())
                .onClick { click in
                    if click.modifiers.contains(.shift) || click.modifiers.contains(.command) {
                        store.engine.select(e.rawValue, modifiers: click.modifiers)
                    } else {
                        store.reveal(e)
                    }
                }
                .accessibilityIdentifier("result-\(e.rawValue)")
            }
        }
    }
}

extension InspectorTab {
    var title: String {
        switch self {
        case .style: "Style"
        case .elements: "Elements"
        case .theme: "Theme"
        case .window: "Window"
        case .files: "Files"
        }
    }
}

extension InspectorUI {
    /// A section's title with, when it holds changes, a Reset for just that section.
    func section(_ title: String, id: String, reset: (@MainActor () -> Void)? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title).font(bold).foregroundStyle(theme.colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let reset {
                Text("Reset").font(label).foregroundStyle(theme.colors.accent)
                    .onTapGesture { reset() }
                    .accessibilityIdentifier("reset-\(id)")
            }
        }
        .padding(EdgeInsets(top: 18, leading: 0, bottom: 2, trailing: 0))
        .overlay(theme.colors.border.frame(height: 1).frame(maxHeight: .infinity, alignment: .top).padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0)))
    }

    /// A line of explanation under a control.
    func note(_ text: String) -> some View {
        Text(text).font(label).foregroundStyle(theme.colors.textMuted).lineLimit(3)
            .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
    }

    /// A switch with its description on the left.
    func toggleRow(_ text: String, _ on: Bool, id: String, _ set: @escaping @MainActor (Bool) -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(body).foregroundStyle(theme.colors.textSecondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            toggle(on, id: id, set)
        }
    }

    /// `action` when `on`, else nil (a section's Reset shows only when it has something to reset).
    func when(_ on: Bool, _ action: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)? { on ? action : nil }

    func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}
