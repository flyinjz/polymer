// The Customize studio, docked on the right while customizing (the brush, or "Customize…" at the
// end of any right-click menu). Header: what is selected, undo and redo (theme edits on the Theme
// tab, styles elsewhere), and a search over every element. Five tabs:
//   Style     every property of the selection (type, fill and gradient, radius, border, depth,
//             spacing, placement), each section with its own reset; edits reach all selected parts.
//   Elements  every part of every window, grouped; click selects (⇧-click adds), the eye hides;
//             the pane columns and their reset.
//   Theme     the theme creator on `AppTheme`: presets and named themes (save, duplicate, rename,
//             delete), accent and cover tint, backdrop blur, brightness and saturation, glass,
//             surfaces, text colours, lines and radius; the real window is the live preview.
//   Window    the window's tokens (accent override, text scale, typeface, gap, panel opacity,
//             borders, ticks), icons, buttons, window buttons and the track table.
//   Files     workspaces, style and theme JSON import and export, reset everything.
// The studio sits outside the customized tree, so its own controls stay live. Each tab is its
// own view reading only what it shows, so an edit re-evaluates the tab and the edited parts.
import Polymer

typealias CustomizeInspector = CustomizeStudio

struct CustomizeStudio: View {
    let store: CustomizeStore
    let fonts: UIFonts
    /// The window's theme and settings (`current`: the newest, the ones the window draws with).
    var themes: ThemeManager = ThemeManager.current ?? ThemeManager()
    var settings: AppSettings = AppSettings.current ?? AppSettings()
    @Environment(\.theme) private var theme

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        VStack(alignment: .leading, spacing: 0) {
            StudioHeader(store: store, themes: themes, ui: ui)
            theme.colors.border.frame(height: 1)
            StudioSearchField(store: store, ui: ui)
            StudioTabs(store: store, ui: ui)
            theme.colors.border.frame(height: 1)
            StudioBody(store: store, themes: themes, settings: settings, ui: ui)
        }
        .background(Color(hex: 0x050505))
        .border(Color(hex: 0x3A3A3A))
        .accessibilityIdentifier("inspector")
    }
}

/// The selection's name, undo and redo.
private struct StudioHeader: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let ui: InspectorUI

    var body: some View {
        let n = store.engine.selection.count
        let onTheme = store.tab == .theme
        let title = onTheme ? "theme · \(themes.theme.name)" : n > 1 ? "\(n) selected" : store.primary?.label ?? "nothing selected"
        let canUndo = onTheme ? themes.canUndo : store.engine.canUndo
        let canRedo = onTheme ? themes.canRedo : store.engine.canRedo
        return HStack(spacing: 6) {
            Text(title).font(ui.bold).foregroundStyle(n == 0 && !onTheme ? ui.theme.colors.textMuted : ui.theme.colors.textPrimary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            ui.square("\u{F054C}", enabled: canUndo) { onTheme ? themes.undo() : store.undo() }
                .help(onTheme ? "Undo the last theme edit" : "Undo").accessibilityIdentifier("customize-undo")
            ui.square("\u{F044E}", enabled: canRedo) { onTheme ? themes.redo() : store.redo() }
                .help(onTheme ? "Redo the theme edit" : "Redo").accessibilityIdentifier("customize-redo")
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
        .frame(height: 37)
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
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 0, trailing: 10))
        .accessibilityIdentifier("studio-search")
    }
}

private struct StudioTabs: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        ui.segments(InspectorTab.allCases.map { ($0, $0.title) }, selected: store.tab, font: ui.label) { store.tab = $0 }
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 10, trailing: 10))
    }
}

private struct StudioBody: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !store.search.trimmingSpaces.isEmpty {
                    SearchResults(store: store, ui: ui)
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
            .padding(EdgeInsets(top: 4, leading: 12, bottom: 14, trailing: 12))
        }
        .frame(maxHeight: .infinity)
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
