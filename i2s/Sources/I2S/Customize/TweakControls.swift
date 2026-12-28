// The Customize inspector's controls, on one scale: 28 pt rows with the property's name on the
// left (a fixed column, so controls line up) and its control on the right; controls 24 pt high;
// text 11.5 pt, icons 13 pt; 1 pt lines. Used by the whole panel.
import Polymer

/// Material Design codepoints in the bundled symbol font.
enum TweakIcon {
    static let layers = "\u{F0F59}", palette = "\u{F03D8}", font = "\u{F06D6}", layout = "\u{F0570}"
    static let buttons = "\u{F12A8}", window = "\u{F05AF}", settings = "\u{F08BB}", more = "\u{F01D8}"
    static let undo = "\u{F054C}", redo = "\u{F044E}", help = "\u{F0625}", check = "\u{F012C}"
    static let eye = "\u{F0208}", eyeOff = "\u{F0209}", copy = "\u{F018F}", paste = "\u{F0192}"
    static let reset = "\u{F099B}", grip = "\u{F01DD}", pin = "\u{F0403}", close = "\u{F0156}"
    static let alignLeft = "\u{F0262}", alignCenter = "\u{F0260}", alignRight = "\u{F0263}"
    static let tracking = "\u{F1956}", lines = "\u{F0278}", size = "\u{F027F}", shadow = "\u{F0637}"
    static let fill = "\u{F0266}", opacity = "\u{F05CC}", padding = "\u{F0EBB}", height = "\u{F084F}", width = "\u{F084E}"
    static let borderBottom = "\u{F08A2}", borderLeft = "\u{F08A3}"
    static let borderRight = "\u{F08A5}", borderTop = "\u{F08A6}"
    static let text = "\u{F0B34}", panel = "\u{F0574}", controls = "\u{F12A8}", table = "\u{F04EB}", plus = "\u{F0415}"
    static let chevron = "\u{F0140}", chevronRight = "\u{F0142}", chevronLeft = "\u{F0141}", image = "\u{F02E9}"

    static func kind(_ k: CustomElement.Kind) -> String {
        switch k {
        case .text: text
        case .panel: panel
        case .controls: controls
        }
    }
}

extension InspectorUI {
    /// The inspector's metrics.
    static let labelWidth = 78.0
    static let rowHeight = 28.0
    static let controlHeight = 24.0
    static let valueWidth = 40.0
    static let inset = 16.0

    var icon: Font { Font(fonts.iconSmall.face, size: 13) }
    var smallIcon: Font { Font(fonts.iconSmall.face, size: 12) }
    var text: Font { fonts.search }
    var caption: Font { Font(Fonts.face("IBMPlexSans-Bold.otf"), size: 11.5, fallbacks: Fonts.fallbacks) }
    var value: Font { Font(fonts.search.face, size: 11, fallbacks: Fonts.fallbacks) }
    var hairline: Color { theme.colors.textPrimary.opacity(0.08) }

    /// A "?" that explains on hover.
    func helpMark(_ text: String) -> some View {
        Text(TweakIcon.help).font(Font(fonts.iconSmall.face, size: 11)).foregroundStyle(theme.colors.textMuted)
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
            .help(text)
    }

    /// A section's heading: its title, an optional "?" and, when something in it is set, a reset.
    func sheetSection(_ title: String, id: String, help: String? = nil, reset: (@MainActor () -> Void)? = nil) -> some View {
        HStack(spacing: 4) {
            Text(title).font(caption).foregroundStyle(theme.colors.textPrimary).lineLimit(1).layoutPriority(1)
            if let help { helpMark(help) }
            Spacer()
            if let reset {
                Text(TweakIcon.reset).font(smallIcon).foregroundStyle(theme.colors.textSecondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
                    .onTapGesture { reset() }
                    .help("Reset")
                    .accessibilityIdentifier("reset-\(id)")
            }
        }
        .frame(height: 24)
        .padding(EdgeInsets(top: 14, leading: 0, bottom: 4, trailing: 0))
    }

    /// A property: its name in the label column, its control filling the rest.
    func prop<C: View>(_ name: String, help: String? = nil, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Text(name).font(text).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                if let help { helpMark(help) }
            }
            .frame(width: Self.labelWidth, alignment: .leading)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Self.rowHeight)
    }

    /// A property set with a slider, its value on the right.
    func propSlider(_ name: String, _ value: Double, _ range: ClosedRange<Double>, step: Double? = nil, text: String, id: String,
                    width: Double = LookPanel.sliderWidth, _ set: @escaping @MainActor (Double) -> Void,
                    ended: @escaping @MainActor () -> Void) -> some View {
        prop(name) {
            HStack(spacing: 8) {
                PolymerSlider(value: Binding(get: { value }, set: { set($0) }), in: range, step: step, width: width,
                              onEditingChanged: { if !$0 { ended() } })
                    .accessibilityIdentifier("slider-\(id)")
                Text(text).font(self.value).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                    .frame(width: Self.valueWidth, alignment: .trailing)
            }
        }
    }

    /// A property switched on and off.
    func propSwitch(_ name: String, _ on: Bool, id: String, help: String? = nil, _ set: @escaping @MainActor (Bool) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(name).font(text).foregroundStyle(theme.colors.textSecondary).lineLimit(1).layoutPriority(1)
            if let help { helpMark(help) }
            Spacer()
            toggle(on, id: id, set)
        }
        .frame(height: Self.rowHeight)
    }

    /// A property chosen from a list that drops down.
    func propMenu<T: Hashable>(_ name: String, _ options: [(T, String)], selected: T, id: String, _ pick: @escaping @MainActor (T) -> Void) -> some View {
        prop(name) {
            MenuField(ui: self, id: "\(id)-menu") {
                Text(options.first { $0.0 == selected }?.1 ?? "").font(text).foregroundStyle(theme.colors.textPrimary)
            } menu: {
                OptionList(ui: self, options: options, selected: selected, id: id, pick: pick)
            }
        }
    }

}

/// A segmented choice (icons or short text), the chosen one lit; `many:` lets several be on.
struct IconSegments<T: Hashable>: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.selected == b.selected && a.isText == b.isText && a.id == b.id && a.ui == b.ui && a.fit == b.fit && a.options.count == b.options.count
            && zip(a.options, b.options).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 && $0.2 == $1.2 }
    }

    let ui: InspectorUI
    let options: [(T, String, String)]
    let selected: Set<T>
    var isText = false
    var id: String
    /// Each segment 28 pt wide (icon segments) instead of sharing the row.
    var fit = false
    let pick: @MainActor (T) -> Void

    init(ui: InspectorUI, _ options: [(T, String, String)], selected: T?, isText: Bool = false, fit: Bool = false, id: String,
         _ pick: @escaping @MainActor (T) -> Void) {
        self.ui = ui; self.options = options; self.selected = Set(selected.map { [$0] } ?? []); self.isText = isText; self.fit = fit
        self.id = id; self.pick = pick
    }

    init(ui: InspectorUI, _ options: [(T, String, String)], many: Set<T>, isText: Bool = false, fit: Bool = false, id: String,
         _ pick: @escaping @MainActor (T) -> Void) {
        self.ui = ui; self.options = options; self.selected = many; self.isText = isText; self.fit = fit; self.id = id; self.pick = pick
    }

    var body: some View {
        let c = ui.theme.colors
        let h = InspectorUI.controlHeight - 2
        HStack(spacing: 0) {
            ForEach(0..<options.count) { i in
                let (value, glyph, name) = options[i]
                let on = selected.contains(value)
                if fit {
                    segment(glyph, on: on, c).frame(width: 28, height: h)
                        .box(on ? c.textPrimary.opacity(0.14) : Color(white: 0, opacity: 0.0001))
                        .contentShape(Rectangle()).onTapGesture { pick(value) }.help(name)
                        .accessibilityIdentifier("\(id)-\(name.idSlug)")
                } else {
                    segment(glyph, on: on, c).frame(maxWidth: .infinity).frame(height: h)
                        .box(on ? c.textPrimary.opacity(0.14) : Color(white: 0, opacity: 0.0001))
                        .contentShape(Rectangle()).onTapGesture { pick(value) }.help(name)
                        .accessibilityIdentifier("\(id)-\(name.idSlug)")
                }
            }
        }
        .padding(1)
        .box(c.textPrimary.opacity(0.04), line: c.textPrimary.opacity(0.1))
    }

    private func segment(_ glyph: String, on: Bool, _ c: ThemeColors) -> some View {
        Text(glyph).font(isText ? ui.value : ui.icon).foregroundStyle(on ? c.textPrimary : c.textMuted).lineLimit(1)
            .padding(horizontal: isText ? 6 : 0)
    }
}

/// A field that opens a popover: its current value (drawn by `label`) and a chevron.
struct MenuField<Label: View, Menu: View>: View {
    let ui: InspectorUI
    let id: String
    /// A pick in the popover closes it.
    var closesOnTap = true
    @ViewBuilder let label: () -> Label
    @ViewBuilder let menu: () -> Menu
    @State private var hovered = false

    var body: some View {
        let c = ui.theme.colors
        HStack(spacing: 6) {
            label().lineLimit(1)
            Spacer(minLength: 0)
            Text(TweakIcon.chevron).font(ui.smallIcon).foregroundStyle(c.textMuted)
        }
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 4))
        .frame(height: InspectorUI.controlHeight)
        .box(c.textPrimary.opacity(hovered ? 0.08 : 0.04), line: c.textPrimary.opacity(0.1))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .studioPopover(closesOnTap: closesOnTap) { menu() }
        .accessibilityIdentifier(id)
    }
}

/// A dropdown's choices, the chosen one checked.
struct OptionList<T: Hashable>: View {
    let ui: InspectorUI
    let options: [(T, String)]
    let selected: T
    let id: String
    let pick: @MainActor (T) -> Void

    var body: some View {
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<options.count) { i in
                let (value, title) = options[i]
                let on = value == selected
                HStack(spacing: 8) {
                    Text(TweakIcon.check).font(ui.smallIcon).foregroundStyle(on ? c.accent : Color(white: 0, opacity: 0)).frame(width: 14)
                    Text(title).font(ui.text).foregroundStyle(on ? c.textPrimary : c.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(horizontal: 6)
                .frame(height: 26)
                .box(on ? c.textPrimary.opacity(0.08) : Color(white: 0, opacity: 0.0001))
                .contentShape(Rectangle())
                .onTapGesture { pick(value) }
                .accessibilityIdentifier("\(id)-\(title.idSlug)")
            }
        }
        .padding(4)
        .frame(width: 190)
    }
}

/// Every bundled family, each named in its own face, the window's typeface first.
struct FontList: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.current == b.current && a.base == b.base && a.weight == b.weight && a.id == b.id && a.ui == b.ui && a.offersDefault == b.offersDefault
    }

    let ui: InspectorUI
    let current: AppFontFamily?
    let base: AppFontFamily
    var weight: TextWeight = .regular
    var id = "font"
    /// "Default" follows the window's typeface.
    var offersDefault = true
    let pick: @MainActor (AppFontFamily?) -> Void

    var body: some View {
        let all: [AppFontFamily?] = (offersDefault ? [nil] : []) + AppFontFamily.available.map { Optional($0) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<all.count) { i in row(all[i]) }
        }
    }

    private func row(_ f: AppFontFamily?) -> some View {
        let c = ui.theme.colors
        let on = f == current
        return HStack(spacing: 8) {
            Text(TweakIcon.check).font(ui.smallIcon).foregroundStyle(on ? c.accent : Color(white: 0, opacity: 0)).frame(width: 14)
            Text(f.map(\.label) ?? "Default").font(Font(Fonts.face(f ?? base, weight), size: 12.5, fallbacks: Fonts.fallbacks))
                .foregroundStyle(on ? c.textPrimary : c.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
            if f == nil {
                Text(base.label).font(ui.value).foregroundStyle(c.textMuted).lineLimit(1)
            }
        }
        .padding(horizontal: 6)
        .frame(height: 26)
        .box(on ? c.textPrimary.opacity(0.08) : Color(white: 0, opacity: 0.0001))
        .contentShape(Rectangle())
        .onTapGesture { pick(f) }
        .accessibilityIdentifier("\(id)-\(f?.rawValue ?? "default")")
    }
}

/// The styles inside a typeface, behind one button: its versions, weights and italics, each drawn as itself. Shown
/// only where the typeface has more than one (`AppFontFamily.hasVariants`).
struct VariantField: View {
    let ui: InspectorUI
    let family: AppFontFamily
    let variant: FontVariant
    let id: String
    let pick: @MainActor (FontVariant) -> Void

    var body: some View {
        // Stays open: a version, a weight and italics are often picked in one go.
        MenuField(ui: ui, id: id + "-menu", closesOnTap: false) {
            Text(family.describe(variant)).font(face(variant, 12)).foregroundStyle(ui.theme.colors.textPrimary)
        } menu: {
            VariantList(ui: ui, family: family, variant: variant, id: id, pick: pick).frame(width: 220).padding(4)
        }
    }

    private func face(_ v: FontVariant, _ size: Double) -> Font { Font(Fonts.face(family, .regular, v), size: size, fallbacks: Fonts.fallbacks) }
}

private struct VariantList: View {
    let ui: InspectorUI
    let family: AppFontFamily
    let id: String
    let pick: @MainActor (FontVariant) -> Void
    /// Kept here while the list is open: the popover holds the view it opened with.
    @State private var variant: FontVariant

    init(ui: InspectorUI, family: AppFontFamily, variant: FontVariant, id: String, pick: @escaping @MainActor (FontVariant) -> Void) {
        self.ui = ui; self.family = family; self.id = id; self.pick = pick
        _variant = State(initialValue: variant)
    }

    private func choose(_ v: FontVariant) {
        variant = v
        pick(v)
    }

    var body: some View {
        let cuts = family.cuts, cut = family.cut(variant.cut), now = cut.weight(for: .regular, regular: variant.weight)
        VStack(alignment: .leading, spacing: 0) {
            if cuts.count > 1 {
                heading("Version")
                ForEach(cuts) { c in
                    // Another version keeps the weight and slant as far as it has them.
                    row(c.label, FontVariant(cut: c.id, weight: variant.weight, italic: variant.italic && c.italics), on: c.id == cut.id,
                        id: "version-" + (c.id.isEmpty ? "default" : c.id))
                }
            }
            if cut.weights.count > 1 {
                heading("Weight")
                ForEach(cut.weights, id: \.self) { w in
                    row(AppFontFamily.weightName(w), FontVariant(cut: cut.id, weight: w == 400 ? 0 : w, italic: variant.italic), on: w == now, id: "weight-\(w)")
                }
            }
            if cut.italics {
                HStack(spacing: 8) {
                    Text("Italic").font(Font(Fonts.face(family, .regular, FontVariant(cut: cut.id, weight: variant.weight, italic: true)), size: 12.5, fallbacks: Fonts.fallbacks))
                        .foregroundStyle(ui.theme.colors.textPrimary)
                    Spacer(minLength: 0)
                    ui.toggle(variant.italic, id: id + "-italic") { on in
                        var v = variant
                        v.italic = on
                        choose(v)
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 28, bottom: 2, trailing: 6))
                .frame(height: 32)
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(ui.value).foregroundStyle(ui.theme.colors.textMuted).padding(EdgeInsets(top: 6, leading: 6, bottom: 2, trailing: 6))
    }

    private func row(_ title: String, _ v: FontVariant, on: Bool, id part: String) -> some View {
        let c = ui.theme.colors
        return HStack(spacing: 8) {
            Text(TweakIcon.check).font(ui.smallIcon).foregroundStyle(on ? c.accent : Color(white: 0, opacity: 0)).frame(width: 14)
            Text(title).font(Font(Fonts.face(family, .regular, v), size: 12.5, fallbacks: Fonts.fallbacks))
                .foregroundStyle(on ? c.textPrimary : c.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(horizontal: 6)
        .frame(height: 24)
        .box(on ? c.textPrimary.opacity(0.08) : Color(white: 0, opacity: 0.0001))
        .contentShape(Rectangle())
        .onTapGesture { choose(v) }
        .accessibilityIdentifier(id + "-" + part)
    }
}

/// A round colour swatch; when chosen, a ring around it with a gap. No fill draws an empty ring.
struct Swatch: View, Equatable {
    let fill: Color?
    let on: Bool
    let ring: Color
    var size = 16.0

    var body: some View {
        ZStack {
            if on {
                Circle().foregroundStyle(ring).frame(width: size + 6, height: size + 6)
                Circle().foregroundStyle(Color(white: 0.06)).frame(width: size + 3, height: size + 3)
            }
            Circle().foregroundStyle(Color(white: 1, opacity: fill == nil ? 0.35 : 0.2)).frame(width: size, height: size)
            Circle().foregroundStyle(fill ?? Color(white: 0.08)).frame(width: size - 2, height: size - 2)
        }
        .frame(width: size + 6, height: size + 6)
        .contentShape(Rectangle())
    }
}

/// The theme's four text tones as swatches.
struct ToneDots: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.selected == b.selected && a.options == b.options && a.id == b.id && a.ui == b.ui }

    let ui: InspectorUI
    let selected: StyleTone
    var options: [StyleTone] = StyleTone.allCases
    var id = "tone"
    let pick: @MainActor (StyleTone) -> Void

    var body: some View {
        let c = ui.theme.colors
        HStack(spacing: 2) {
            ForEach(0..<options.count) { i in
                let t = options[i]
                Swatch(fill: t.color(c), on: t == selected, ring: c.textPrimary)
                    .onTapGesture { pick(t) }
                    .help(t.label.capitalizedFirst)
                    .accessibilityIdentifier("\(id)-\(t.rawValue)")
            }
        }
    }
}

/// A colour as swatches: none, a palette, and any colour by hex.
struct ColorDots: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.value == b.value && a.none == b.none && a.id == b.id && a.ui == b.ui }

    let ui: InspectorUI
    let value: UInt32?
    let none: String
    var id = "fill"
    let pick: @MainActor (UInt32?) -> Void

    static let palette: [UInt32] = [0xFFFFFF, 0x939393, 0x7961DE, 0x4F7CFF, 0x2FB5A8, 0x5BBF4A, 0xE3B341, 0xE5793A, 0xE0475B]

    var body: some View {
        let c = ui.theme.colors
        let custom = value.map { !Self.palette.contains($0) } ?? false
        HStack(spacing: 0) {
            Swatch(fill: nil, on: value == nil, ring: c.textPrimary)
                .onTapGesture { pick(nil) }.help(none.capitalizedFirst).accessibilityIdentifier("\(id)-none")
            ForEach(0..<Self.palette.count) { i in
                let v = Self.palette[i]
                Swatch(fill: Color(hex: v), on: v == value, ring: c.textPrimary)
                    .onTapGesture { pick(v) }.help(ColorField.hexString(v)).accessibilityIdentifier("\(id)-\(ColorField.hexString(v))")
            }
            ZStack {
                if custom, let value {
                    Swatch(fill: Color(hex: value), on: true, ring: c.textPrimary)
                } else {
                    Text(TweakIcon.plus).font(ui.smallIcon).foregroundStyle(c.textSecondary).frame(width: 22, height: 22)
                }
            }
            .contentShape(Rectangle())
            .studioPopover {
                PopoverColumn(ui: ui) {
                    ColorField(ui: ui, id: "\(id)-custom", value: value, none: none, startOpen: true) { pick($0) }
                        .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                }
            }
            .help("Custom color")
            .accessibilityIdentifier("\(id)-custom")
        }
    }
}
