// The studio's small controls (rows, segments, sliders, toggles, buttons, menus, colour fields).
// The controls inside the Customize hot bar's popovers (HotBar.swift).
import Polymer

/// Fonts, colours and the small controls every tab uses.
@MainActor
struct InspectorUI: Equatable {
    let fonts: UIFonts
    let theme: Theme

    nonisolated static func == (a: InspectorUI, b: InspectorUI) -> Bool { a.theme == b.theme && a.fonts == b.fonts }
    var body: Font { Font(fonts.mono.face, size: 11) }
    var bold: Font { Font(Fonts.face("IBMPlexSans-Bold.otf"), size: 12, fallbacks: Fonts.fallbacks) }
    var label: Font { Font(fonts.mono.face, size: 10) }
    var field: Font { Font(fonts.mono.face, size: 12) }
    static let fieldFill = Color(hex: 0x111111)
    static let width = 280.0

    /// A property: its name in the label column, its control beside it.
    func row<C: View>(_ name: String, @ViewBuilder _ control: () -> C) -> some View {
        prop(name.capitalizedFirst, control)
    }

    /// A segmented choice in text.
    func segments<T: Hashable>(_ options: [(T, String)], selected: T?, font: Font? = nil, _ pick: @escaping @MainActor (T) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<options.count) { i in
                let o = options[i]
                SegmentChip(title: o.1, on: o.0 == selected, font: font ?? value, theme: theme) { pick(o.0) }
            }
        }
        .padding(1)
        .background(theme.colors.textPrimary.opacity(0.04))
        .border(theme.colors.textPrimary.opacity(0.1))
    }

    /// A slider and its value, to sit beside a label.
    func slider(_ value: Double, _ range: ClosedRange<Double>, step: Double? = nil, text: String, id: String,
                _ set: @escaping @MainActor (Double) -> Void, ended: @escaping @MainActor () -> Void) -> some View {
        HStack(spacing: 8) {
            PolymerSlider(value: Binding(get: { value }, set: { set($0) }), in: range, step: step, width: TweakSheet.sliderWidth,
                          onEditingChanged: { if !$0 { ended() } })
                .accessibilityIdentifier("slider-\(id)")
            Text(text).font(self.value).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
    }

    /// A rounded pill on/off switch (`Capsule` track + `Circle` thumb, per Polymer controls UX).
    func toggle(_ on: Bool, id: String, _ set: @escaping @MainActor (Bool) -> Void) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .foregroundStyle(on ? theme.colors.accent : theme.colors.textPrimary.opacity(0.16))
                .frame(width: 28, height: 16)
                .animation(.easeOut(duration: 0.14), value: on)
            Circle()
                .foregroundStyle(on ? Color.white : Color(hex: 0xB8B8BE))
                .frame(width: 12, height: 12)
                .offset(x: on ? 14 : 2, y: 0)
                .animation(.easeOut(duration: 0.14), value: on)
        }
        .frame(width: 28, height: 16)
        .contentShape(Rectangle())
        .onTapGesture { set(!on) }
        .accessibilityIdentifier("toggle-\(id)")
    }

    /// A text button with a thin border.
    func button(_ title: String, enabled: Bool = true, prominent: Bool = false, stretch: Bool = false,
                _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(value).lineLimit(1)
                .frame(maxWidth: stretch ? .infinity : nil)
                .foregroundStyle(prominent ? theme.colors.accentText : enabled ? theme.colors.textPrimary : theme.colors.textMuted)
                .padding(horizontal: 10).frame(height: Self.controlHeight)
                .background(prominent ? theme.colors.accent : theme.colors.textPrimary.opacity(enabled ? 0.06 : 0.02))
                .border(prominent ? theme.colors.accent : theme.colors.textPrimary.opacity(enabled ? 0.14 : 0.06))
        }
        .disabled(!enabled)
        .accessibilityIdentifier("button-\(title)")
    }

    /// A square icon button (undo, redo).
    func square(_ glyph: String, enabled: Bool, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(glyph).font(fonts.iconSmall).foregroundStyle(enabled ? theme.colors.textPrimary : theme.colors.textMuted)
                .frame(width: 22, height: 22).border(Color(hex: 0x444444))
        }
        .disabled(!enabled)
    }

    /// A box showing a choice, opening `entries` below it.
    func menu(_ title: String, note: String? = nil, id: String, _ entries: [MenuEntry]) -> some View {
        HStack(spacing: 6) {
            Text(title).font(text).foregroundStyle(theme.colors.textPrimary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note { Text(note).font(value).foregroundStyle(theme.colors.textMuted) }
            Text("\u{F0140}").font(smallIcon).foregroundStyle(theme.colors.textMuted)
        }
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 4))
        .frame(height: Self.controlHeight)
        .background(theme.colors.textPrimary.opacity(0.04))
        .border(theme.colors.textPrimary.opacity(0.1))
        .contentShape(Rectangle())
        .popupMenu { PolymerMenuPanel(entries, width: Self.width) }
        .environment(\.drawsMenuSurface, false)
        .accessibilityIdentifier("menu-\(id)")
    }

    /// The bundled families, each in its own face.
    func fontEntries(_ current: AppFontFamily?, design: String = "design", _ pick: @escaping @MainActor (AppFontFamily?) -> Void) -> [MenuEntry] {
        [.action(design.capitalizedFirst, checked: current == nil) { pick(nil) }, .divider]
            + AppFontFamily.allCases.map { f in
                .action(f.label, shortcut: f.isMono ? "mono" : "sans", checked: current == f,
                        font: Font(Fonts.face(f, .regular), size: 12)) { pick(f) }
            }
    }
}

/// A colour: a field with its swatch and hex that opens a palette, a hex field and "none".
/// `startOpen` draws the palette alone (inside a popover of its own).
struct ColorField: View {
    let ui: InspectorUI
    let id: String
    let value: UInt32?
    let none: String
    var startOpen = false
    let set: @MainActor (UInt32?) -> Void
    @State private var hex = ""

    static let palette: [UInt32] = [0xFFFFFF, 0xEBEBEB, 0xB0B0B0, 0x939393, 0x606060, 0x2A2A2A, 0x121212, 0x000000,
                                    0x7961DE, 0x4F7CFF, 0x2FB5A8, 0x5BBF4A, 0xE3B341, 0xE5793A, 0xE0475B, 0xC24FC9]

    var body: some View {
        if startOpen { panel } else { field }
    }

    private var field: some View {
        let c = ui.theme.colors
        return HStack(spacing: 8) {
            swatch(value).frame(width: 14, height: 14)
            Text(value.map(Self.hexString) ?? none.capitalizedFirst).font(ui.value).foregroundStyle(c.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\u{F0140}").font(ui.smallIcon).foregroundStyle(c.textMuted)
        }
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 4))
        .frame(height: InspectorUI.controlHeight)
        .background(c.textPrimary.opacity(0.04))
        .border(c.textPrimary.opacity(0.1))
        .contentShape(Rectangle())
        .studioPopover {
            PopoverColumn(ui: ui, width: 244) {
                ColorField(ui: ui, id: id, value: value, none: none, startOpen: true, set: set)
                    .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .accessibilityIdentifier("color-\(id)")
    }

    private var panel: some View {
        let c = ui.theme.colors
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach([0, 8], id: \.self) { start in
                    HStack(spacing: 4) {
                        ForEach(Self.palette[start..<start + 8], id: \.self) { v in
                            swatch(v).frame(width: 22, height: 22)
                                .border(v == value ? c.textPrimary : c.textPrimary.opacity(0.12), width: v == value ? 2 : 1)
                                .contentShape(Rectangle())
                                .onTapGesture { set(v) }
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                PolymerTextField(value.map(Self.hexString) ?? "#RRGGBB", text: $hex) { if let v = Self.parse(hex) { set(v) } }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("hex-\(id)")
                ui.button("Set", enabled: Self.parse(hex) != nil) { if let v = Self.parse(hex) { set(v) } }
                ui.button(none.capitalizedFirst) { set(nil) }
            }
        }
    }

    @ViewBuilder
    private func swatch(_ c: UInt32?) -> some View {
        if let c {
            Color(hex: c)
        } else {
            ZStack {
                Color.clear
                Text("╱").font(ui.body).foregroundStyle(ui.theme.colors.textMuted)
            }
            .border(ui.theme.colors.border)
        }
    }

    static func hexString(_ c: UInt32) -> String {
        let s = String(c & 0xFFFFFF, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: max(0, 6 - s.count)) + s
    }

    /// "#7961DE", "7961de" or "#76D" as RGB; nil otherwise.
    static func parse(_ text: String) -> UInt32? {
        var s = Substring(text.trimmingSpaces)
        if s.first == "#" { s = s.dropFirst() }
        if s.count == 3 { s = Substring(s.map { "\($0)\($0)" }.joined()) }
        guard s.count == 6 else { return nil }
        return UInt32(s, radix: 16)
    }
}

/// One segment inside Customize Studio's tab bar or segmented controls, with smooth hover & selection fades.
private struct SegmentChip: View, Equatable {
    let title: String
    let on: Bool
    let font: Font
    let theme: Theme
    let pick: @MainActor () -> Void
    @State private var hovered = false

    nonisolated static func == (a: SegmentChip, b: SegmentChip) -> Bool {
        a.title == b.title && a.on == b.on && a.font == b.font && a.theme == b.theme
    }

    var body: some View {
        let fill = on ? theme.colors.textPrimary.opacity(0.14) : (hovered ? theme.colors.textPrimary.opacity(0.05) : Color(white: 0, opacity: 0.0001))
        let fg = on ? theme.colors.textPrimary : (hovered ? theme.colors.textSecondary : theme.colors.textMuted)
        Text(title.capitalizedFirst).font(font).foregroundStyle(fg)
            .animation(.easeOut(duration: 0.10), value: on)
            .animation(.easeOut(duration: 0.10), value: hovered)
            .lineLimit(1)
            .frame(maxWidth: .infinity).frame(height: InspectorUI.controlHeight - 2)
            .background(fill.animation(.easeOut(duration: 0.10), value: on).animation(.easeOut(duration: 0.10), value: hovered))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: pick)
            .accessibilityIdentifier("seg-\(title)")
    }
}
