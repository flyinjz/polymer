import Polymer

// Ported from meimei macOS/Views/Library/LibraryChrome.swift: the Library pages' and editors'
// shared parts (titles, boxed groups, tags, joined buttons, form fields, toolbar buttons, editor
// table headers and cells). Sizes and copy as meimei; colours from the skin in the environment.
// meimei's `LibrarySection` view is `LibraryGroupBox` here (`LibrarySection` is what the
// centre column shows). `ToolbarMenu` takes Polymer menu entries instead of PopUpMenuButton items.

/// A Library page's title: plain text on the grid, no icon tile.
struct LibraryHeader<Trailing: View>: View {
    var title: String
    /// A status line (counts, state), not an explanation: that goes in `help`.
    var subtitle: String? = nil
    var help: String? = nil
    var trailing: Trailing
    @Environment(\.skin) private var skin

    init(title: String, subtitle: String? = nil, help: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.subtitle = subtitle; self.help = help; self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).styledFont(DialogType.font(17, bold: true)).foregroundStyle(skin.textPrimary)
                    if let help { HelpMark(help, size: 12) }
                }
                if let subtitle {
                    Text(subtitle).styledFont(DialogType.font(11)).foregroundStyle(skin.textTertiary)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
    }
}

extension LibraryHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, help: String? = nil) {
        self.init(title: title, subtitle: subtitle, help: help) { EmptyView() }
    }
}

/// A group on a Library page: a label over a 1px panel with corner ticks, like the rest of the
/// interface (meimei `LibrarySection`).
struct LibraryGroupBox<Content: View>: View {
    var title: String?
    /// Stretch the box to the height offered (side-by-side groups of equal height).
    var fillsHeight = false
    var content: Content
    @Environment(\.skin) private var skin

    init(title: String? = nil, fillsHeight: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.fillsHeight = fillsHeight; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title.capitalizedFirst).styledFont(DialogType.font(10.5)).foregroundStyle(skin.textTertiary)
            }
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
                .background(skin.textPrimary.opacity(0.03))
                .border(skin.textPrimary.opacity(0.12), width: 1)
                .fuiCorners(skin)
        }
    }
}

/// A bracketed tag: "[offline]", "[3 missing]".
struct LibraryTag: View {
    var text: String
    var accent = false
    @Environment(\.skin) private var skin

    var body: some View {
        Text(text.capitalizedFirst).styledFont(DialogType.font(10)).foregroundStyle(accent ? skin.accent : skin.textTertiary).lineLimit(1)
            .padding(horizontal: 5).frame(height: 16)
            .border(accent ? skin.accent.opacity(0.6) : skin.textPrimary.opacity(0.16), width: 1)
    }
}

// MARK: - Editor controls

/// Joined buttons in one bordered strip (cover actions).
struct SegmentBar: View {
    struct Item {
        var title: String?
        var glyph: String?
        var enabled = true
        var help = ""
        var action: @MainActor () -> Void

        init(title: String, enabled: Bool = true, help: String = "", action: @escaping @MainActor () -> Void) {
            self.title = title; self.enabled = enabled; self.help = help; self.action = action
        }

        init(glyph: String, enabled: Bool = true, help: String = "", action: @escaping @MainActor () -> Void) {
            self.glyph = glyph; self.enabled = enabled; self.help = help; self.action = action
        }
    }

    var items: [Item]
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<items.count) { i in
                if i > 0 { skin.textPrimary.opacity(0.12).frame(width: 1) }
                SegmentButton(item: items[i]).frame(maxWidth: .infinity)
            }
        }
        .frame(height: 28)
        .border(skin.textPrimary.opacity(0.14), width: 1)
    }
}

private struct SegmentButton: View {
    var item: SegmentBar.Item
    @Environment(\.skin) private var skin
    @State private var hovering = false

    var body: some View {
        Button(action: item.action) {
            Group {
                if let glyph = item.glyph {
                    Text(glyph).font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 11))
                } else {
                    Text(item.title ?? "").styledFont(DialogType.font(11)).lineLimit(1)
                }
            }
            .foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(hovering ? skin.textPrimary.opacity(0.07) : Color(white: 0, opacity: 0.0001))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.35)
        .onHover { hovering = $0 }
        .help(item.help)
    }
}

/// A labeled text field for forms: label above, 1px box that lights up in the accent while
/// editing, optional accessory on the right.
struct FormField<Accessory: View>: View {
    var title: String
    @Binding var text: String
    var placeholder = ""
    var accessory: Accessory
    @Environment(\.skin) private var skin
    @FocusState private var focused: Bool

    init(title: String, text: Binding<String>, placeholder: String = "", @ViewBuilder accessory: () -> Accessory) {
        self.title = title; self._text = text; self.placeholder = placeholder; self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).styledFont(DialogType.font(10.5)).foregroundStyle(skin.textTertiary)
            HStack(spacing: 0) {
                TextField(placeholder, text: $text)
                    .styledFont(DialogType.font(12.5))
                    .foregroundStyle(skin.textPrimary)
                    .focused($focused)
                    .padding(horizontal: 10)
                accessory
            }
            .frame(height: 30)
            .background(skin.textPrimary.opacity(focused ? 0.07 : 0.045))
            .border(focused ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.12), width: 1)
        }
    }
}

extension FormField where Accessory == EmptyView {
    init(title: String, text: Binding<String>, placeholder: String = "") {
        self.init(title: title, text: text, placeholder: placeholder) { EmptyView() }
    }
}

/// A toolbar button: text, no box of its own (the toolbar is the box).
struct ToolbarAction: View {
    var title: String
    var action: @MainActor () -> Void
    @Environment(\.skin) private var skin
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).styledFont(DialogType.font(11.5)).lineLimit(1)
                .foregroundStyle(hovering && isEnabled ? skin.textPrimary : skin.textSecondary)
                .padding(horizontal: 12)
                .frame(maxHeight: .infinity)
                .background(hovering && isEnabled ? skin.textPrimary.opacity(0.06) : Color(white: 0, opacity: 0.0001))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { hovering = $0 }
    }
}

/// A toolbar button that opens a menu of actions.
struct ToolbarMenu: View {
    var title: String
    var entries: [MenuEntry]
    @Environment(\.skin) private var skin
    @State private var hovering = false

    var body: some View {
        let entries = entries
        HStack(spacing: 6) {
            Text(title).styledFont(DialogType.font(11.5)).lineLimit(1)
            Text(PanelGlyph.chevronDown).font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 7)).opacity(0.7)
        }
        .foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
        .padding(horizontal: 12)
        .frame(maxHeight: .infinity)
        .background(hovering ? skin.textPrimary.opacity(0.06) : Color(white: 0, opacity: 0.0001))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .popupMenu { PolymerMenuPanel(entries, width: 220) }
        .environment(\.drawsMenuSurface, false)
    }
}

struct ToolbarDivider: View {
    @Environment(\.skin) private var skin
    var body: some View { skin.textPrimary.opacity(0.12).frame(width: 1) }
}

/// A column title in an editor table.
struct TrackColumnHeader: View {
    var title: String
    var width: Double? = nil
    var trailing = false
    @Environment(\.skin) private var skin

    var body: some View {
        Text(title).styledFont(DialogType.font(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
            .padding(horizontal: width == nil ? 10 : 6)
            .frame(width: width, alignment: trailing ? .trailing : .leading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: trailing ? .trailing : .leading)
    }
}

/// A borderless cell editor for tables; boxed in the accent while editing.
struct InlineField: View {
    @Binding var text: String
    var trailing = false
    var inset = 10.0
    @Environment(\.skin) private var skin
    @FocusState private var focused: Bool
    @State private var hovering = false

    var body: some View {
        TextField("", text: $text)
            .styledFont(DialogType.font(12))
            .foregroundStyle(skin.textPrimary)
            .multilineTextAlignment(trailing ? .trailing : .leading)
            .focused($focused)
            .padding(horizontal: inset)
            .frame(maxHeight: .infinity)
            .background(focused ? skin.textPrimary.opacity(0.07) : hovering ? skin.textPrimary.opacity(0.035) : Color(white: 0, opacity: 0.0001))
            .border(focused ? skin.accent.opacity(0.8) : Color.clear, width: 1)
            .onHover { hovering = $0 }
    }
}
