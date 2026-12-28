import Polymer

// Ported from meimei macOS/Views/Settings/SettingsComponents.swift: switches, sliders, segmented
// pickers and cards drawn in the theme, so Settings looks like the rest of the app rather than a
// system form. Sizes and copy as meimei (AppFont.ui is the bundled mono through `styledFont`, so
// the Customize typeface reaches Settings too). Every row carries an id (`settings-<name>`) and a
// right-click menu with "Reset to Default" when it edits one setting.

/// Text in Settings: the bundled mono at meimei's size; `bold` stands for its semibold.
@MainActor
enum SettingsType {
    /// Every row in a card, so switches, sliders and values share one rhythm.
    static let rowHeight = 36.0
    static func font(_ size: Double, bold: Bool = false) -> Font { DialogType.font(size, bold: bold) }
    static func icon(_ size: Double) -> Font { Font.icon(size) }

    /// `text` in `font`, with ⌘ and ⌥ (which Geist Mono lacks; macOS drew them from a fallback
    /// face) in JetBrains Mono at the same size.
    static func keys(_ text: String, _ font: Font) -> Text {
        let text = KeyShortcut.label(text)
        guard text.contains(where: { $0 == "⌘" || $0 == "⌥" }) else { return Text(text).font(font) }
        let symbols = Font(Fonts.face(.jetBrainsMono, .regular), size: font.size)
        var out: Text?, run = "", runIsSymbol = false
        func flush() {
            guard !run.isEmpty else { return }
            let part = Text(run).font(runIsSymbol ? symbols : font)
            out = out.map { $0 + part } ?? part
            run = ""
        }
        for c in text {
            let symbol = c == "⌘" || c == "⌥"
            if symbol != runIsSymbol { flush(); runIsSymbol = symbol }
            run.append(c)
        }
        flush()
        return out ?? Text("")
    }
}

/// "Filter width" → "filter-width": the id part of a row title.
func settingsSlug(_ title: String) -> String {
    var out = "", dash = false
    for c in title.lowercased() {
        if c.isLetter || c.isNumber { out.append(c); dash = false } else if !dash, !out.isEmpty { out.append("-"); dash = true }
    }
    return out.hasSuffix("-") ? String(out.dropLast()) : out
}

extension AppSettings {
    /// A binding to one setting.
    func binding<T>(_ key: WritableKeyPath<AppSettingsData, T>) -> Binding<T> {
        Binding(get: { self.data[keyPath: key] }, set: { self.data[keyPath: key] = $0 })
    }

    /// Puts one setting back to its default.
    func reset<T>(_ key: WritableKeyPath<AppSettingsData, T>) { data[keyPath: key] = AppSettingsData()[keyPath: key] }
}

extension View {
    /// The row's id and its right-click menu (Reset to Default when it edits one setting).
    func settingsRow(_ id: String, reset: (@MainActor () -> Void)?) -> some View {
        accessibilityIdentifier("settings-" + id)
            .settingsMenu(reset)
    }

    /// Just the right-click menu (the row's id is on its control).
    func settingsMenu(_ reset: (@MainActor () -> Void)?) -> some View {
        polymerContextMenu { reset.map { r in [MenuEntry.action("Reset to Default") { r() }] } ?? [] }
    }
}

/// A pill switch in the accent colour.
struct SettingsToggleSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } } label: {
            // The app's switch (as in Customize): a pill track, a round thumb.
            ZStack(alignment: .leading) {
                Capsule().foregroundStyle(isOn ? skin.accent : skin.textPrimary.opacity(0.16))
                    .frame(width: 28, height: 16)
                Circle().foregroundStyle(LookArt.switchThumb(isOn, accent: skin.accent))
                    .frame(width: 12, height: 12)
                    .offset(x: isOn ? 14 : 2, y: 0)
            }
            .frame(width: 28, height: 16)
            .contentShape(Rectangle())
        }
    }
}

/// Title, a "?" with the explanation when there is one, and a switch.
struct SettingsToggleRow: View {
    var title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var id: String? = nil
    var reset: (@MainActor () -> Void)? = nil
    @Environment(\.skin) private var skin
    @Environment(\.textLook) private var look

    var body: some View {
        HStack(spacing: 6) {
            Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1).layoutPriority(1)
            if let subtitle { HelpMark(subtitle) }
            Spacer(minLength: 10)
            SettingsToggleSwitch(isOn: $isOn).accessibilityIdentifier("settings-" + (id ?? settingsSlug(title)))
        }
        .frame(minHeight: SettingsType.rowHeight)
        .contentShape(Rectangle())
        .settingsMenu(reset)
    }
}

/// A flat segmented picker.
struct SettingsSegmented<T: Hashable>: View {
    var options: [T]
    @Binding var selection: T
    var label: (T) -> String
    var id: String = "segments"
    var reset: (@MainActor () -> Void)? = nil
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        // The chosen segment sits inside the track: its corners are the track's less the gap.
        let inner = max(0, theme.radii.small - 2)
        return HStack(spacing: 2) {
            // Index loop avoids Swift 6.2 release-mode Array(enumerated()) SIGSEGV on generic enum arrays.
            ForEach(0..<options.count) { i in
                let option = options[i]
                let isSelected = option == selection
                Button { selection = option } label: {
                    Text(label(option))
                        .styledFont(SettingsType.font(11, bold: isSelected))
                        .foregroundStyle(isSelected ? skin.textPrimary : skin.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .box(isSelected ? skin.textPrimary.opacity(0.14) : Color.clear, radius: inner)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("settings-\(id)-\(i)")
            }
        }
        .padding(2)
        .box(skin.textPrimary.opacity(0.06))
        .settingsRow(id, reset: reset)
    }
}

/// Title, "?" and a slider with its value written out.
struct SettingsSliderRow: View {
    var title: String
    var subtitle: String? = nil
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var text: (Double) -> String
    var reset: (@MainActor () -> Void)? = nil
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 6) {
            Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1).layoutPriority(1)
            if let subtitle { HelpMark(subtitle) }
            Spacer(minLength: 10)
            PolymerSlider(value: $value, in: range, step: step, width: 200)
                .accessibilityIdentifier("settings-" + settingsSlug(title))
            Text(text(value)).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary).lineLimit(1)
                .frame(width: 62, alignment: .trailing)
        }
        .frame(minHeight: SettingsType.rowHeight)
        .contentShape(Rectangle())
        .settingsMenu(reset)
    }
}

/// Title, "?" and a field that opens the choices in a menu.
struct SettingsChoiceRow<T: Hashable>: View {
    var title: String
    var subtitle: String? = nil
    var options: [T]
    @Binding var selection: T
    var label: (T) -> String
    var width = 220.0
    var reset: (@MainActor () -> Void)? = nil
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        let options = options, label = label, binding = $selection
        HStack(spacing: 6) {
            Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1).layoutPriority(1)
            if let subtitle { HelpMark(subtitle) }
            Spacer(minLength: 10)
            HStack(spacing: 8) {
                Text(label(selection)).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textPrimary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(Glyph.role("chevron.down")).font(SettingsType.icon(9)).foregroundStyle(skin.textSecondary)
            }
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 8))
            .frame(width: width, height: 26)
            .box(skin.textPrimary.opacity(hovering ? 0.1 : 0.06))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .popupMenu {
                PolymerMenuPanel(options.map { o in MenuEntry.action(label(o), checked: o == binding.wrappedValue) { binding.wrappedValue = o } }, width: width)
            }
            .accessibilityIdentifier("settings-" + settingsSlug(title))
        }
        .frame(minHeight: SettingsType.rowHeight)
        .contentShape(Rectangle())
        .settingsMenu(reset)
    }
}

/// A titled group of related rows (meimei `LibrarySection`): the title carries the hierarchy and
/// a soft fill does the grouping, so the card needs no outline.
struct SettingsCard<Content: View>: View {
    var title: String?
    var content: Content
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.capitalizedFirst).styledFont(SettingsType.font(12, bold: true)).foregroundStyle(skin.textSecondary)
            }
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .box(skin.textPrimary.opacity(0.045), radius: min(14, theme.radii.medium))
        }
    }
}

/// A hairline between rows inside a card.
struct SettingsRowDivider: View {
    @Environment(\.skin) private var skin
    var body: some View { Hairline(color: skin.hairline, inset: 0).padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)) }
}

/// Small grey text under a control.
struct SettingsNote: View {
    var text: String
    var top = 0.0
    @Environment(\.skin) private var skin
    var body: some View {
        Text(text).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
            .padding(EdgeInsets(top: top, leading: 0, bottom: 0, trailing: 0))
    }
}

/// A label above a control ("Style", "Position").
struct SettingsLabel: View {
    var text: String
    var size = 12.0
    var secondary = false
    @Environment(\.skin) private var skin
    var body: some View {
        Text(text).styledFont(SettingsType.font(size)).foregroundStyle(secondary ? skin.textSecondary : skin.textPrimary)
    }
}

/// A navigation row (Settings sections, the Panels list): icon, label, optional trailing status.
struct SettingsNavRow: View {
    var icon: String
    var title: String
    var isSelected: Bool
    var trailingText: String? = nil
    var trailingIsOn = false
    var id: String
    var action: @MainActor () -> Void
    @State private var isHovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(Glyph.role(icon)).font(SettingsType.icon(12))
                    .foregroundStyle(isSelected ? skin.accent : skin.textSecondary)
                    .frame(width: 16)
                Text(title)
                    .styledFont(SettingsType.font(12, bold: isSelected))
                    .foregroundStyle(isSelected ? skin.textPrimary : skin.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer()
                if let trailingText {
                    Text(trailingText).styledFont(SettingsType.font(9.5))
                        .foregroundStyle(trailingIsOn ? skin.accent : skin.textTertiary)
                        .lineLimit(1)
                        .layoutPriority(2)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
            .frame(height: 30)
            .box(isSelected ? skin.selection.opacity(0.55) : (isHovering ? skin.hover : Color.clear))
            .contentShape(Rectangle())
        }
        .onHover { isHovering = $0 }
        .accessibilityIdentifier(id)
    }
}

/// meimei `PillButtonStyle` as a button: the Buttons settings (fill, content, size, accent).
struct PillButton: View {
    var title: String
    var glyph: String? = nil
    var prominent = false
    var isActive = false
    var compact = false
    var enabled = true
    var id: String? = nil
    var action: @MainActor () -> Void
    @Environment(\.skin) private var skin
    @Environment(\.appSettings) private var settings

    var body: some View {
        let d = settings?.data ?? AppSettingsData()
        let accent = isActive || (prominent && d.buttonAccentPrimary)
        let size = (compact ? 11 : 12) + d.buttonSize.delta / 3
        // meimei's hover fades over 0.12 s and the 1 pt press (PillHover); a disabled pill stays put.
        PillHover(action: { if enabled { action() } }) { hover in
            let look = ButtonLook(fill: d.buttonFill, accent: accent, hovering: hover && enabled, skin: skin)
            HStack(spacing: 5) {
                if let glyph, d.buttonContent != .text {
                    Text(Glyph.role(glyph)).font(SettingsType.icon(size))
                }
                if glyph == nil || d.buttonContent != .icon {
                    Text(title).styledFont(SettingsType.font(size, bold: accent))
                }
            }
            .foregroundStyle(look.foreground)
            .padding(EdgeInsets(top: 0, leading: d.buttonFill == .text ? 4 : (compact ? 8 : 11), bottom: 0,
                                trailing: d.buttonFill == .text ? 4 : (compact ? 8 : 11)))
            .frame(height: (compact ? 22 : 26) + d.buttonSize.delta)
            .box(look.background, line: look.border)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .accessibilityIdentifier("settings-" + (id ?? settingsSlug(title)))
        .help(glyph != nil && d.buttonContent == .icon ? title : "")
    }
}

/// Colours for a button in the chosen fill: solid fills the accent ones, outline draws only the
/// frame, text draws neither (meimei `ButtonLook`).
struct ButtonLook {
    var fill: ButtonFill
    var accent: Bool
    var hovering: Bool
    var skin: Skin

    var foreground: Color {
        switch (fill, accent) {
        case (.solid, true): skin.textOnAccent
        case (_, true): skin.accent
        default: hovering ? skin.textPrimary : skin.textSecondary
        }
    }

    var background: Color {
        switch fill {
        case .solid: accent ? skin.accent.opacity(hovering ? 1 : 0.9) : skin.textPrimary.opacity(hovering ? 0.08 : 0.02)
        case .outline: hovering ? (accent ? skin.accent : skin.textPrimary).opacity(0.08) : .clear
        case .text: .clear
        }
    }

    var border: Color {
        switch fill {
        case .solid: accent ? skin.accent : skin.textPrimary.opacity(hovering ? 0.55 : 0.22)
        case .outline: accent ? skin.accent.opacity(hovering ? 1 : 0.8) : skin.textPrimary.opacity(hovering ? 0.55 : 0.28)
        case .text: .clear
        }
    }
}

private enum AppSettingsKey: EnvironmentKey { static var defaultValue: AppSettings? { nil } }

extension EnvironmentValues {
    /// The live preferences (`<data>/settings.json`); nil in views drawn without them.
    var appSettings: AppSettings? {
        get { self[AppSettingsKey.self] }
        set { self[AppSettingsKey.self] = newValue }
    }
}
