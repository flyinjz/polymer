// Customize helpers shared by the Look panel (LookPanel.swift): the search results over every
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
                    Text(e.label.capitalizedFirst).font(ui.field).foregroundStyle(ui.theme.colors.textPrimary).lineLimit(1)
                    Spacer()
                    Text(e.group.capitalizedFirst).font(ui.label).foregroundStyle(ui.theme.colors.textMuted).lineLimit(1)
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
    func section(_ title: String, id: String, help: String? = nil, reset: (@MainActor () -> Void)? = nil) -> some View {
        sheetSection(title.capitalizedFirst, id: id, help: help, reset: reset)
    }

    /// `action` when `on`, else nil (a section's Reset shows only when it has something to reset).
    func when(_ on: Bool, _ action: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)? { on ? action : nil }

    func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}

// Customize's popovers: the glass surface the dropdowns and colour pickers open in (MenuField,
// ColorField, the Look panel's menus), and a padded column for their content.

/// A popover column: the inspector's width, its own padding.
struct PopoverColumn<Content: View>: View {
    let ui: InspectorUI
    /// The popover's whole width (the sheet's, unless it needs more).
    var width = LookPanel.width
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(EdgeInsets(top: 0, leading: InspectorUI.inset, bottom: 10, trailing: InspectorUI.inset))
            .frame(width: width, alignment: .topLeading)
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
    func studioPopover<C: View>(menu: Bool = false, closesOnTap: Bool? = nil, @ViewBuilder _ content: @escaping () -> C) -> some View {
        popupMenu {
            // The popover is Customize's own tool, not a part of the window to style: its
            // controls take clicks while customizing.
            Group {
                if menu { content() } else { GlassPopover(content: content) }
            }
            .environment(\.customizeState, nil)
        }
        .environment(\.drawsMenuSurface, false)
        .environment(\.menuClosesOnTap, closesOnTap ?? menu)
    }
}
