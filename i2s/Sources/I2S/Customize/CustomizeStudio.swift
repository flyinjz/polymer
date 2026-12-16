// Customize helpers shared by the hot bar's popovers (HotBar.swift): the search results over every
// part, the tabs' titles, and InspectorUI's section, note and toggle rows. The popovers' content
// lives in StudioStyleTab.swift (a selection's style) and StudioTabs.swift (layers, theme,
// layout, files).
import Polymer

/// Elements matching the search; a click selects one and shows its style.
struct SearchResults: View {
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
