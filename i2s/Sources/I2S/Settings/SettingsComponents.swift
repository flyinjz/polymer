import Polymer

// Ported from meimei macOS/Views/Settings/SettingsComponents.swift: switches, sliders, segmented
// pickers and cards drawn in the theme, so Settings looks like the rest of the app rather than a
// system form. Sizes and copy as meimei (AppFont.ui is the bundled mono through `styledFont`, so
// the Customize typeface reaches Settings too). Every row carries an id (`settings-<name>`) and a
// right-click menu with "Reset to Default" when it edits one setting.

/// Text in Settings: the bundled mono at meimei's size; `bold` stands for its semibold.
@MainActor
enum SettingsType {
    static func font(_ size: Double, bold: Bool = false) -> Font { DialogType.font(size, bold: bold) }
    static func icon(_ size: Double) -> Font { Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: size) }

    /// `text` in `font`, with ⌘ and ⌥ (which Geist Mono lacks; macOS drew them from a fallback
    /// face) in JetBrains Mono at the same size.
    static func keys(_ text: String, _ font: Font) -> Text {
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
            ZStack(alignment: isOn ? .trailing : .leading) {
                (isOn ? skin.accent : Color.clear)
                    .border(isOn ? skin.accent : skin.textPrimary.opacity(0.3), width: 1)
                (isOn ? skin.textOnAccent : skin.textSecondary)
                    .frame(width: 12, height: 12)
                    .padding(3)
            }
            .frame(width: 34, height: 18)
            .contentShape(Rectangle())
        }
    }
}

/// Title, optional subtitle, and a switch.
struct SettingsToggleRow: View {
    var title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var id: String? = nil
    var reset: (@MainActor () -> Void)? = nil
    @Environment(\.skin) private var skin
    @Environment(\.textLook) private var look

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                if let subtitle {
                    SettingsType.keys(subtitle, look.font(SettingsType.font(10.5))).foregroundStyle(skin.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsToggleSwitch(isOn: $isOn).accessibilityIdentifier("settings-" + (id ?? settingsSlug(title)))
        }
        .padding(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
        .contentShape(Rectangle())
        .settingsMenu(reset)
    }
}

/// Title, current value, and the app's own slider.
struct SettingsSliderRow: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var id: String? = nil
    var reset: (@MainActor () -> Void)? = nil
    var format: (Double) -> String
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                Spacer()
                Text(format(value)).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textSecondary)
            }
            GeometryReader { proxy in
                BarSlider(value: value, range: range, width: max(proxy.size.width, 1)) { value = $0 }
            }
            .frame(height: 16)
        }
        .padding(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
        .contentShape(Rectangle())
        .settingsRow(id ?? settingsSlug(title), reset: reset)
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

    var body: some View {
        HStack(spacing: 2) {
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
                        .frame(height: 24)
                        .background(isSelected ? skin.textPrimary.opacity(0.16) : Color.clear)
                        .border(isSelected ? Color(white: 1, opacity: 0.1) : Color.clear, width: 0.5)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("settings-\(id)-\(i)")
            }
        }
        .padding(2)
        .background(skin.textPrimary.opacity(0.06))
        .settingsRow(id, reset: reset)
    }
}

/// A titled card grouping related rows (meimei `LibrarySection`: lower-case title, ticks).
struct SettingsCard<Content: View>: View {
    var title: String?
    var content: Content
    @Environment(\.skin) private var skin

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title.lowercased()).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
            }
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(skin.textPrimary.opacity(0.03))
                .border(skin.textPrimary.opacity(0.12), width: 1)
                .fuiCorners(skin)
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

/// The icon + title + description header (Panels master-detail).
struct SettingsPageHeader: View {
    var icon: String
    var title: String
    var subtitle: String
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 12) {
            Text(Glyph.role(icon)).font(SettingsType.icon(18)).foregroundStyle(skin.accent)
                .frame(width: 38, height: 38)
                .background(skin.accentDim.opacity(0.28))
                .border(skin.accent.opacity(0.35), width: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).styledFont(SettingsType.font(15, bold: true)).foregroundStyle(skin.textPrimary)
                Text(subtitle).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
            }
            Spacer()
        }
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
            .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
            .background(isSelected ? skin.selection.opacity(0.55) : (isHovering ? skin.hover : Color.clear))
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
            .background(look.background)
            .border(look.border, width: 1)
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
