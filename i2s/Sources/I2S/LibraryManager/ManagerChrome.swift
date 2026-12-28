// Ported from meimei macOS/Views/Library/LibraryChrome.swift (the editor pieces the Library window
// uses): page header, bracketed tag, segment bar, form field, toolbar actions and menus, column
// headers, inline cell editor, thin progress bar, stat tile. Named `Manager*` so they never clash
// with the library pages' own chrome (wave 2). meimei's `LibrarySection` is `SettingsCard`.
import Polymer

/// A Library page's title and what it is for, as in Settings.
struct ManagerHeader: View {
    var title: String
    var subtitle: String? = nil
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).styledFont(SettingsType.font(20, bold: true)).foregroundStyle(skin.textPrimary)
            if let subtitle { Text(subtitle).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
    }
}

/// A small word on a soft fill: "Offline", "Paused".
struct ManagerTag: View {
    var text: String
    var accent = false
    var size = 10.0
    @Environment(\.skin) private var skin

    var body: some View {
        Text(text.capitalizedFirst).styledFont(SettingsType.font(size)).foregroundStyle(accent ? skin.accent : skin.textSecondary).lineLimit(1)
            .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
            .box((accent ? skin.accent : skin.textPrimary).opacity(0.1))
    }
}

/// Small grey text (meimei's many `.font(AppFont.ui(10.5)).foregroundStyle(skin.textTertiary)`).
struct ManagerNote: View {
    var text: String
    var size = 10.5
    var accent = false
    var secondary = false
    @Environment(\.skin) private var skin

    var body: some View {
        Text(text).styledFont(SettingsType.font(size))
            .foregroundStyle(accent ? skin.accent : secondary ? skin.textSecondary : skin.textTertiary)
    }
}

/// Joined glyph buttons in one bordered strip (cover actions).
struct ManagerSegmentBar: View {
    struct Item {
        var glyph: String
        var enabled = true
        var help: String
        var id: String
        var action: @MainActor () -> Void
    }
    var items: [Item]
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<items.count) { i in
                let item = items[i]
                if i > 0 { skin.textPrimary.opacity(0.12).frame(width: 1) }
                Button { if item.enabled { item.action() } } label: {
                    Text(Glyph.role(item.glyph)).font(SettingsType.icon(11)).foregroundStyle(skin.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .opacity(item.enabled ? 1 : 0.35)
                .help(item.help)
                .accessibilityIdentifier(item.id)
                .polymerContextMenu { [.action(item.help, enabled: item.enabled) { item.action() }] }
            }
        }
        .frame(height: 28)
        .ring(skin.textPrimary.opacity(0.14), width: 1)
    }
}

/// A labeled text field for forms: label above, 1px box, optional menu of suggestions on the right.
struct ManagerField: View {
    var title: String
    @Binding var text: String
    var placeholder = ""
    var id: String
    var suggestions: [String] = []
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
            HStack(spacing: 0) {
                TextField(placeholder, text: $text)
                    .styledFont(SettingsType.font(12.5))
                    .foregroundStyle(skin.textPrimary)
                    .padding(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                    .accessibilityIdentifier(id)
                if !suggestions.isEmpty {
                    let binding = $text
                    Text(Glyph.role("chevron.down")).font(SettingsType.icon(9)).foregroundStyle(skin.textSecondary)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                        .popupMenu { PolymerMenuPanel(suggestions.map { s in MenuEntry.action(s, checked: s == binding.wrappedValue) { binding.wrappedValue = s } }, width: 220) }
                        .help("Genres in your library")
                }
            }
            .frame(height: 30)
            .box(skin.textPrimary.opacity(0.045), line: skin.textPrimary.opacity(0.12))
        }
        .polymerContextMenu { [.action("Clear", enabled: !text.isEmpty) { text = "" }] }
    }
}

/// A toolbar button: text, no box of its own (the toolbar is the box).
struct ManagerToolbarAction: View {
    var title: String
    var enabled = true
    var help = ""
    var id: String
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button { if enabled { action() } } label: {
            Text(title).styledFont(SettingsType.font(11.5)).lineLimit(1).layoutPriority(1)
                .foregroundStyle(hovering && enabled ? skin.textPrimary : skin.textSecondary)
                .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                .frame(maxHeight: .infinity)
                .box(hovering && enabled ? skin.textPrimary.opacity(0.06) : Color.clear)
                .contentShape(Rectangle())
        }
        .opacity(enabled ? 1 : 0.35)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityIdentifier(id)
        .polymerContextMenu { [.action(title, enabled: enabled) { action() }] }
    }
}

/// A toolbar button that opens a menu of actions.
struct ManagerToolbarMenu: View {
    var title: String
    var entries: [MenuEntry]
    var id: String
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        let entries = entries
        HStack(spacing: 6) {
            Text(title).styledFont(SettingsType.font(11.5)).lineLimit(1).layoutPriority(1)
            Text(Glyph.role("chevron.down")).font(SettingsType.icon(7)).opacity(0.7)
        }
        .foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
        .frame(maxHeight: .infinity)
        .box(hovering ? skin.textPrimary.opacity(0.06) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .popupMenu { PolymerMenuPanel(entries, width: 260) }
        .polymerContextMenu { entries }
        .accessibilityIdentifier(id)
    }
}

struct ManagerToolbarDivider: View {
    @Environment(\.skin) private var skin
    var body: some View { skin.textPrimary.opacity(0.12).frame(width: 1) }
}

/// A column title in an editor table.
struct ManagerColumnHeader: View {
    var title: String
    var width: Double? = nil
    var trailing = false
    @Environment(\.skin) private var skin

    var body: some View {
        let text = Text(title).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
            .padding(EdgeInsets(top: 0, leading: width == nil ? 10 : 6, bottom: 0, trailing: width == nil ? 10 : 6))
        if let width {
            text.frame(width: width, alignment: trailing ? .trailing : .leading)
        } else {
            text.frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
        }
    }
}

/// A borderless cell editor for tables.
struct ManagerInlineField: View {
    @Binding var text: String
    var trailing = false
    var inset = 10.0
    var id: String
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        TextField("", text: $text)
            .styledFont(SettingsType.font(12))
            .foregroundStyle(skin.textPrimary)
            .multilineTextAlignment(trailing ? .trailing : .leading)
            .padding(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            .frame(maxHeight: .infinity)
            .background(hovering ? skin.textPrimary.opacity(0.035) : Color.clear)
            .onHover { hovering = $0 }
            .accessibilityIdentifier(id)
    }
}

/// A thin progress bar (meimei CapsuleProgress); nil draws an indeterminate stripe.
struct ManagerProgress: View {
    var fraction: Double?
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                skin.textPrimary.opacity(0.1)
                skin.textPrimary.opacity(0.85)
                    .frame(width: geo.size.width * (fraction.map { min(1, max(0, $0)) } ?? 0.28))
                    .offset(x: fraction == nil ? geo.size.width * 0.36 : 0)
            }
        }
        .frame(height: 3)
    }
}

/// A large number over its label (Overview).
struct ManagerStatTile: View {
    var label: String
    var value: String
    var accent = false
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).styledFont(SettingsType.font(22, bold: true)).foregroundStyle(accent ? skin.accent : skin.textPrimary).lineLimit(1)
            Text(label.capitalizedFirst).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("library-stat-" + settingsSlug(label))
        .polymerContextMenu { [.action("Copy “\(value) \(label)”") { Platform.clipboard.setString("\(value) \(label)") }] }
    }
}
