// Small visual controls for the Customize hot bar and the point-and-tweak sheet: icon segments,
// "Aa" font tiles in their own face, tone and colour dots, icon sliders and toggles, and a "?"
// that explains on hover. They show what they set instead of naming it.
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
    static let borderAll = "\u{F08A1}", borderBottom = "\u{F08A2}", borderLeft = "\u{F08A3}"
    static let borderRight = "\u{F08A5}", borderTop = "\u{F08A6}"
    static let text = "\u{F0B34}", panel = "\u{F0574}", controls = "\u{F12A8}", table = "\u{F04EB}", plus = "\u{F0415}"

    static func kind(_ k: CustomElement.Kind) -> String {
        switch k {
        case .text: text
        case .panel: panel
        case .controls: controls
        }
    }
}

extension InspectorUI {
    var icon: Font { Font(fonts.iconSmall.face, size: 14) }
    var smallIcon: Font { Font(fonts.iconSmall.face, size: 12) }
    var text: Font { fonts.search }

    /// A "?" that explains on hover.
    func helpMark(_ text: String) -> some View {
        Text(TweakIcon.help).font(Font(fonts.iconSmall.face, size: 11)).foregroundStyle(theme.colors.textMuted)
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
            .help(text)
    }

    /// A sheet section: its title, an optional "?" and a reset icon when something is set.
    func sheetSection(_ title: String, id: String, help: String? = nil, reset: (@MainActor () -> Void)? = nil) -> some View {
        HStack(spacing: 4) {
            Text(title).font(bold).foregroundStyle(theme.colors.textPrimary).layoutPriority(1)
            if let help { helpMark(help) }
            Spacer()
            if let reset {
                Text(TweakIcon.reset).font(smallIcon).foregroundStyle(theme.colors.accent)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
                    .onTapGesture { reset() }
                    .help("Reset \(title.lowercased())")
                    .accessibilityIdentifier("reset-\(id)")
            }
        }
        .padding(EdgeInsets(top: 14, leading: 0, bottom: 6, trailing: 0))
    }

    /// One line: an icon naming the property (its tooltip says which), the control, the value.
    func line<C: View>(_ glyph: String, _ name: String, value: String? = nil, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(glyph).font(icon).foregroundStyle(theme.colors.textSecondary)
                .frame(width: 20, height: 24).help(name)
            control()
            if let value {
                Text(value).font(label).foregroundStyle(theme.colors.textSecondary).lineLimit(1).frame(width: 42, alignment: .trailing)
            }
        }
        .frame(height: 28)
    }

    /// A slider on one line with an icon and its value.
    func iconSlider(_ glyph: String, _ name: String, _ value: Double, _ range: ClosedRange<Double>, step: Double? = nil, text: String,
                    id: String, width: Double = 190, _ set: @escaping @MainActor (Double) -> Void, ended: @escaping @MainActor () -> Void) -> some View {
        line(glyph, name, value: text) {
            PolymerSlider(value: Binding(get: { value }, set: { set($0) }), in: range, step: step, width: width)
                .accessibilityIdentifier("slider-\(id)")
        }
    }

    /// A named switch on one line.
    func switchLine(_ glyph: String?, _ name: String, _ on: Bool, id: String, help: String? = nil, _ set: @escaping @MainActor (Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            if let glyph { Text(glyph).font(icon).foregroundStyle(theme.colors.textSecondary).frame(width: 20, height: 24) }
            Text(name).font(text).foregroundStyle(theme.colors.textSecondary).lineLimit(1).layoutPriority(1)
            if let help { helpMark(help) }
            Spacer()
            toggle(on, id: id, set)
        }
        .frame(height: 28)
    }
}

/// Choices shown as icons (or short text), the chosen one lit.
struct IconSegments<T: Hashable>: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.selected == b.selected && a.isText == b.isText && a.id == b.id && a.ui == b.ui && a.options.count == b.options.count
            && zip(a.options, b.options).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 && $0.2 == $1.2 }
    }

    let ui: InspectorUI
    let options: [(T, String, String)]
    let selected: Set<T>
    var isText = false
    var id: String
    let pick: @MainActor (T) -> Void

    init(ui: InspectorUI, _ options: [(T, String, String)], selected: T?, isText: Bool = false, id: String, _ pick: @escaping @MainActor (T) -> Void) {
        self.ui = ui; self.options = options; self.selected = Set(selected.map { [$0] } ?? []); self.isText = isText; self.id = id; self.pick = pick
    }

    init(ui: InspectorUI, _ options: [(T, String, String)], many: Set<T>, isText: Bool = false, id: String, _ pick: @escaping @MainActor (T) -> Void) {
        self.ui = ui; self.options = options; self.selected = many; self.isText = isText; self.id = id; self.pick = pick
    }

    var body: some View {
        let c = ui.theme.colors
        HStack(spacing: 2) {
            ForEach(0..<options.count) { i in
                let (value, glyph, name) = options[i]
                let on = selected.contains(value)
                Text(glyph).font(isText ? ui.text : ui.icon).foregroundStyle(on ? c.textPrimary : c.textMuted).lineLimit(1)
                    .padding(horizontal: isText ? 8 : 0)
                    .frame(minWidth: 30, maxWidth: .infinity).frame(height: 26)
                    .background(on ? c.textPrimary.opacity(0.14) : Color(white: 0, opacity: 0.0001))
                    .border(on ? c.textPrimary.opacity(0.3) : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture { pick(value) }
                    .help(name)
                    .accessibilityIdentifier("\(id)-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))")
            }
        }
        .padding(2)
        .background(c.textPrimary.opacity(0.05))
    }
}

/// "Aa" in each bundled family, and the window's own typeface first.
struct FontTiles: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.current == b.current && a.base == b.base && a.weight == b.weight && a.id == b.id && a.ui == b.ui
    }

    let ui: InspectorUI
    let current: AppFontFamily?
    let base: AppFontFamily
    var weight: TextWeight = .regular
    var id = "font"
    let pick: @MainActor (AppFontFamily?) -> Void

    var body: some View {
        let all: [AppFontFamily?] = [nil] + AppFontFamily.allCases.map { Optional($0) }
        let rows = stride(from: 0, to: all.count, by: 4).map { Array(all[$0..<min($0 + 4, all.count)]) }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(0..<rows.count) { r in
                HStack(spacing: 4) {
                    ForEach(0..<rows[r].count) { k in tile(rows[r][k]) }
                    if rows[r].count < 4 { ForEach(0..<(4 - rows[r].count)) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                }
            }
        }
    }

    private func tile(_ f: AppFontFamily?) -> some View {
        let c = ui.theme.colors
        let on = f == current
        let family = f ?? base
        return VStack(spacing: 2) {
            Text("Aa").font(Font(Fonts.face(family, weight), size: 18, fallbacks: Fonts.fallbacks))
                .foregroundStyle(on ? c.textPrimary : c.textSecondary)
            Text(f?.label ?? "Default").font(Font(ui.fonts.mono.face, size: 8.5)).foregroundStyle(c.textMuted).lineLimit(1)
        }
        .frame(maxWidth: .infinity).frame(height: 46)
        .background(on ? c.textPrimary.opacity(0.14) : c.textPrimary.opacity(0.04))
        .border(on ? c.textPrimary.opacity(0.5) : c.textPrimary.opacity(0.1))
        .contentShape(Rectangle())
        .onTapGesture { pick(f) }
        .help(f?.label ?? "The window's typeface (\(base.label))")
        .accessibilityIdentifier("\(id)-\(f?.rawValue ?? "default")")
    }
}

/// The theme's four text tones as dots.
struct ToneDots: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.selected == b.selected && a.options == b.options && a.id == b.id && a.ui == b.ui }

    let ui: InspectorUI
    let selected: StyleTone
    var options: [StyleTone] = StyleTone.allCases
    var id = "tone"
    let pick: @MainActor (StyleTone) -> Void

    var body: some View {
        let c = ui.theme.colors
        HStack(spacing: 10) {
            ForEach(0..<options.count) { i in
                let t = options[i]
                Circle().foregroundStyle(t.color(c)).frame(width: 18, height: 18)
                    .padding(3)
                    .border(t == selected ? c.textPrimary : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture { pick(t) }
                    .help(t.label.capitalizedFirst)
                    .accessibilityIdentifier("\(id)-\(t.rawValue)")
            }
            Spacer()
        }
    }
}

/// A colour as dots: none, a palette, and any colour by hex.
struct ColorDots: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.value == b.value && a.none == b.none && a.id == b.id && a.ui == b.ui }

    let ui: InspectorUI
    let value: UInt32?
    let none: String
    var id = "fill"
    let pick: @MainActor (UInt32?) -> Void

    static let palette: [UInt32] = [0xFFFFFF, 0x939393, 0x2A2A2A, 0x7961DE, 0x4F7CFF, 0x2FB5A8, 0x5BBF4A, 0xE3B341, 0xE5793A, 0xE0475B]

    var body: some View {
        let c = ui.theme.colors
        let custom = value.map { !Self.palette.contains($0) } ?? false
        HStack(spacing: 5) {
            dot(nil).help(none.capitalizedFirst)
            ForEach(0..<Self.palette.count) { i in dot(Self.palette[i]).help(ColorField.hexString(Self.palette[i])) }
            ZStack {
                if custom, let value { Color(hex: value) } else { Text(TweakIcon.plus).font(ui.smallIcon).foregroundStyle(c.textSecondary) }
            }
            .frame(width: 18, height: 18)
            .border(custom ? c.textPrimary : c.textPrimary.opacity(0.25))
            .contentShape(Rectangle())
            .studioPopover {
                PopoverColumn(ui: ui) {
                    ColorField(ui: ui, id: "\(id)-custom", value: value, none: none, startOpen: true) { pick($0) }
                        .padding(EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0))
                }
            }
            .help("Any colour")
            .accessibilityIdentifier("\(id)-custom")
        }
    }

    private func dot(_ v: UInt32?) -> some View {
        let c = ui.theme.colors
        let on = v == value
        return ZStack {
            if let v { Color(hex: v) } else { Text("╱").font(ui.body).foregroundStyle(c.textMuted) }
        }
        .frame(width: 18, height: 18)
        .border(on ? c.textPrimary : c.textPrimary.opacity(0.25), width: on ? 2 : 1)
        .contentShape(Rectangle())
        .onTapGesture { pick(v) }
        .accessibilityIdentifier("\(id)-\(v.map(ColorField.hexString) ?? "none")")
    }
}
