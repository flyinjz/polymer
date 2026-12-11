import Polymer

// Ported from meimei macOS/Views/Controls/CustomColorPicker.swift: saved colours, the colour row
// and well, and the picker panel (saturation/brightness field, hue strip, hex entry, RGB channels,
// saved colours). Differences: the saved colours live in settings.json (`savedColors`) instead of
// UserDefaults; the field and the hue strip are small bitmaps drawn once per hue (no gradients in
// the drawing API), scaled up.

/// HSB ⇄ 24-bit RGB (meimei used NSColor for this).
enum HSB {
    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> UInt32 {
        let hh = (h - h.rounded(.down)) * 6, i = Int(hh.rounded(.down)) % 6, f = hh - hh.rounded(.down)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        let (r, g, b): (Double, Double, Double) = switch i {
        case 0: (v, t, p)
        case 1: (q, v, p)
        case 2: (p, v, t)
        case 3: (p, q, v)
        case 4: (t, p, v)
        default: (v, p, q)
        }
        func ch(_ x: Double) -> UInt32 { UInt32(min(255, max(0, (x * 255).rounded()))) }
        return (ch(r) << 16) | (ch(g) << 8) | ch(b)
    }

    static func hsb(_ hex: UInt32) -> (h: Double, s: Double, b: Double) {
        let r = Double((hex >> 16) & 0xFF) / 255, g = Double((hex >> 8) & 0xFF) / 255, b = Double(hex & 0xFF) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = (g - b) / d } else if mx == g { h = 2 + (b - r) / d } else { h = 4 + (r - g) / d }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx > 0 ? d / mx : 0, mx)
    }

    /// The saturation (x) × brightness (y) field for a hue, 32×32, cached per hue step.
    @MainActor static func field(_ hue: Double) -> RenderImage {
        let key = Int((hue * 359).rounded())
        if let image = fields[key] { return image }
        var bitmap = Bitmap(width: 32, height: 32)
        for y in 0..<32 {
            for x in 0..<32 {
                let c = rgb(Double(key) / 359, Double(x) / 31, 1 - Double(y) / 31), i = (y * 32 + x) * 4
                bitmap.pixels[i] = UInt8(c >> 16); bitmap.pixels[i + 1] = UInt8((c >> 8) & 0xFF); bitmap.pixels[i + 2] = UInt8(c & 0xFF)
                bitmap.pixels[i + 3] = 255
            }
        }
        if fields.count > 64 { fields.removeAll() }
        let image = RenderImage(bitmap)
        fields[key] = image
        return image
    }

    /// The full hue spectrum, 128×1.
    @MainActor static let strip: RenderImage = {
        var bitmap = Bitmap(width: 128, height: 1)
        for x in 0..<128 {
            let c = rgb(Double(x) / 127, 1, 1)
            bitmap.pixels[x * 4] = UInt8(c >> 16); bitmap.pixels[x * 4 + 1] = UInt8((c >> 8) & 0xFF); bitmap.pixels[x * 4 + 2] = UInt8(c & 0xFF)
            bitmap.pixels[x * 4 + 3] = 255
        }
        return RenderImage(bitmap)
    }()

    @MainActor private static var fields: [Int: RenderImage] = [:]
}

/// Up to 32 colours the user keeps, shared by every picker (meimei `SavedColors`).
enum SavedColors {
    static let capacity = 32

    /// Saves `hex` at the front (or moves it there); false when full.
    @discardableResult
    static func save(_ hex: UInt32, in colors: inout [UInt32]) -> Bool {
        if let i = colors.firstIndex(of: hex) { colors.remove(at: i) } else if colors.count >= capacity { return false }
        colors.insert(hex, at: 0)
        return true
    }
}

/// One theme colour: swatch, name and hex, expanding into the picker.
struct ColorFieldRow: View {
    var label: String
    @Binding var hex: UInt32
    var id: String
    @State private var isExpanded = false
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() } } label: {
                HStack(spacing: 10) {
                    ColorChip(hex: hex, width: 30, height: 20)
                    Text(label).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                    Spacer()
                    Text(ColorField.hexString(hex)).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
                    Text(Glyph.role(isExpanded ? "chevron.up" : "chevron.down")).font(SettingsType.icon(8)).foregroundStyle(skin.textTertiary)
                }
                .padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings-\(id)")
            if isExpanded {
                CustomColorPickerPanel(hex: $hex, id: id)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                    .transition(.opacity)
            }
        }
    }
}

/// An optional colour: a well showing it (or "none") and its hex, a clear button, and the
/// picker inline below when opened.
struct ColorWell: View {
    @Binding var value: UInt32?
    var noneLabel = "none"
    var placeholder: UInt32 = 0xFFFFFF
    var id: String
    @State private var open = false
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                    HStack(spacing: 8) {
                        if let value {
                            ColorChip(hex: value, width: 18, height: 18)
                            Text(ColorField.hexString(value)).styledFont(SettingsType.font(11)).foregroundStyle(skin.textPrimary)
                        } else {
                            NoneChip().frame(width: 18, height: 18)
                            Text(noneLabel).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
                        }
                        Spacer(minLength: 4)
                        Text(Glyph.role(open ? "chevron.up" : "chevron.down")).font(SettingsType.icon(8)).foregroundStyle(skin.textTertiary)
                    }
                    .padding(horizontal: 6)
                    .frame(height: 28)
                    .background(skin.textPrimary.opacity(open ? 0.07 : 0.04))
                    .border(open ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.16), width: 1)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("settings-\(id)")
                if value != nil {
                    Button { withAnimation(.easeOut(duration: 0.15)) { value = nil } } label: {
                        Text(Glyph.role("window.close")).font(SettingsType.icon(12)).foregroundStyle(skin.textSecondary)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .help("Back to \(noneLabel)")
                    .accessibilityIdentifier("settings-\(id)-clear")
                }
            }
            if open {
                CustomColorPickerPanel(hex: Binding(get: { value ?? placeholder }, set: { value = $0 }), id: id)
                    .transition(.opacity)
            }
        }
    }
}

/// Saturation/brightness field, hue strip, hex entry, RGB channels and the saved colours.
struct CustomColorPickerPanel: View {
    @Binding var hex: UInt32
    var id: String
    @State private var hue = 0.0
    @State private var saturation = 0.0
    @State private var brightness = 0.0
    @State private var hexText = ""
    @State private var didInit = false
    @Environment(\.skin) private var skin
    @Environment(\.appSettings) private var settings
    @Environment(\.textClipboard) private var clipboard

    var body: some View {
        let saved = settings?.data.savedColors ?? []
        VStack(alignment: .leading, spacing: 10) {
            SaturationBrightnessField(hue: hue, saturation: saturation, brightness: brightness) { s, b in
                saturation = s; brightness = b; pushHSBToHex()
            }
            .frame(height: 120)
            .accessibilityIdentifier("settings-\(id)-field")
            HueSlider(hue: hue) { hue = $0; pushHSBToHex() }
                .frame(height: 12)
                .accessibilityIdentifier("settings-\(id)-hue")
            HStack(spacing: 6) {
                ColorChip(hex: hex, width: 28, height: 24)
                HStack(spacing: 2) {
                    Text("#").foregroundStyle(skin.textTertiary)
                    PolymerTextField("", text: $hexText) { commitHexText() }
                        .foregroundStyle(skin.textPrimary)
                        .accessibilityIdentifier("settings-\(id)-hex")
                }
                .styledFont(SettingsType.font(11.5))
                .padding(horizontal: 7)
                .frame(height: 24)
                .background(Color(white: 0, opacity: 0.35))
                .border(skin.textPrimary.opacity(0.16), width: 1)
                square("doc.on.doc", help: "Copy hex") { clipboard.setString(ColorField.hexString(hex)) }
                square("plus", help: saved.count >= SavedColors.capacity ? "Saved colors are full (32)" : "Save this color",
                       enabled: saved.count < SavedColors.capacity || saved.contains(hex)) {
                    guard let settings else { return }
                    SavedColors.save(hex, in: &settings.data.savedColors)
                }
            }
            VStack(spacing: 5) {
                channel("r", 16)
                channel("g", 8)
                channel("b", 0)
            }
            savedGrid(saved)
        }
        .padding(10)
        .background(Color(white: 0, opacity: 0.35))
        .border(skin.textPrimary.opacity(0.14), width: 1)
        .onChange(of: 0, initial: true) { _, _ in
            guard !didInit else { return }
            syncFromHex()
            didInit = true
        }
        .onChange(of: hex) { _, _ in
            if HSB.rgb(hue, saturation, brightness) != hex { syncFromHex() }
        }
    }

    private func square(_ role: String, help: String, enabled: Bool = true, _ action: @escaping @MainActor () -> Void) -> some View {
        Button { if enabled { action() } } label: {
            Text(Glyph.role(role)).font(SettingsType.icon(12)).foregroundStyle(skin.textSecondary)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .opacity(enabled ? 1 : 0.4)
        .help(help)
    }

    private func savedGrid(_ saved: [UInt32]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("saved")
                Spacer()
                Text("\(saved.count)/\(SavedColors.capacity)")
            }
            .styledFont(SettingsType.font(10))
            .foregroundStyle(skin.textTertiary)
            if saved.isEmpty {
                Text("+ saves the current color here, for every picker.").styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 14), spacing: 4), count: 8), spacing: 4) {
                    ForEach(saved, id: \.self) { color in
                        Color(hex: color)
                            .frame(height: 22)
                            .border(color == hex ? skin.accent : skin.textPrimary.opacity(0.2), width: color == hex ? 2 : 1)
                            .contentShape(Rectangle())
                            .onTapGesture { hex = color; syncFromHex() }
                            .help(ColorField.hexString(color) + " · right-click to remove")
                            .polymerContextMenu {
                                [.header(ColorField.hexString(color)),
                                 .action("Remove", destructive: true) { settings?.data.savedColors.removeAll { $0 == color } }]
                            }
                    }
                }
            }
        }
    }

    private func channel(_ label: String, _ shift: UInt32) -> some View {
        let value = Double((hex >> shift) & 0xFF)
        return HStack(spacing: 6) {
            Text(label).styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary).frame(width: 10)
            ByteSlider(value: value) { v in
                let byte = UInt32(min(255, max(0, v.rounded())))
                hex = (hex & ~(0xFF << shift)) | (byte << shift)
                syncFromHex()
            }
            .frame(height: 10)
            .accessibilityIdentifier("settings-\(id)-\(label)")
            Text("\(Int(value))").styledFont(SettingsType.font(10)).foregroundStyle(skin.textSecondary).frame(width: 24, alignment: .trailing)
        }
    }

    private func pushHSBToHex() {
        hex = HSB.rgb(hue, saturation, brightness)
        hexText = Self.digits(hex)
    }

    private func syncFromHex() {
        let c = HSB.hsb(hex)
        // Greys have no hue; keep the strip where it was.
        if c.s > 0.001 { hue = c.h }
        saturation = c.s
        brightness = c.b
        hexText = Self.digits(hex)
    }

    private func commitHexText() {
        guard let parsed = ColorField.parse(hexText) else { hexText = Self.digits(hex); return }
        hex = parsed
        syncFromHex()
    }

    static func digits(_ hex: UInt32) -> String { String(ColorField.hexString(hex).dropFirst()) }
}

/// A colour square with a 1px frame.
struct ColorChip: View {
    var hex: UInt32
    var width: Double
    var height: Double
    @Environment(\.skin) private var skin
    var body: some View {
        Color(hex: hex).frame(width: width, height: height).border(skin.textPrimary.opacity(0.22), width: 1)
    }
}

/// "No colour": an empty square struck through.
private struct NoneChip: View {
    @Environment(\.skin) private var skin
    var body: some View {
        let c = skin.textTertiary
        Canvas { ctx, size in
            var p = Path()
            p.move(to: Point(x: 2, y: size.height - 2))
            p.line(to: Point(x: size.width - 2, y: 2))
            ctx.stroke(p, with: .color(c), lineWidth: 1)
        }
        .border(skin.textPrimary.opacity(0.22), width: 1)
    }
}

/// A square thumb: white with a dark ring, legible on any colour.
private struct SquareThumb: View {
    var size: Double
    var body: some View {
        Color.clear.frame(width: size, height: size).border(Color(white: 1), width: 2)
            .padding(1).border(Color(white: 0, opacity: 0.6), width: 1)
    }
}

/// A 0–255 channel slider.
private struct ByteSlider: View {
    var value: Double
    var set: @MainActor (Double) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, f = min(1, max(0, value / 255))
            ZStack(alignment: .leading) {
                skin.textPrimary.opacity(0.08)
                skin.textPrimary.opacity(0.45).frame(width: w * f)
                skin.textPrimary.frame(width: 2, height: geo.size.height + 4).offset(x: max(0, min(w - 2, w * f - 1)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                set(w > 0 ? min(max(0, drag.location.x), w) / w * 255 : 0)
            })
        }
    }
}

/// Saturation (x) by brightness (y) for a fixed hue.
private struct SaturationBrightnessField: View {
    var hue: Double
    var saturation: Double
    var brightness: Double
    var set: @MainActor (Double, Double) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Image(HSB.field(hue)).resizable().interpolation(.bilinear)
                Color.clear.border(skin.textPrimary.opacity(0.14), width: 1)
                SquareThumb(size: 12).offset(x: saturation * geo.size.width - 8, y: (1 - brightness) * geo.size.height - 8)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let w = geo.size.width, h = geo.size.height
                set(w > 0 ? min(max(0, drag.location.x), w) / w : 0, h > 0 ? 1 - min(max(0, drag.location.y), h) / h : 0)
            })
        }
        .clipped()
    }
}

/// The full hue spectrum with a square thumb.
private struct HueSlider: View {
    var hue: Double
    var set: @MainActor (Double) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Image(HSB.strip).resizable().interpolation(.bilinear).border(skin.textPrimary.opacity(0.14), width: 1)
                SquareThumb(size: geo.size.height + 4).offset(x: hue * geo.size.width - (geo.size.height + 8) / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                set(geo.size.width > 0 ? min(max(0, drag.location.x), geo.size.width) / geo.size.width : 0)
            })
        }
    }
}
