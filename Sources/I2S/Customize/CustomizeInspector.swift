// The Customize inspector, docked on the right while customizing: the selection's name with undo
// and redo, then four tabs. Element edits the selection's style (text: font, size, weight,
// colour, opacity, letter spacing, alignment, lines, shadow; panels: padding, height, fill,
// borders per side, ticks, depth); Layers lists bars, columns and text to select, show or hide;
// Global holds the window's tokens; Spaces saves and applies workspaces and imports or exports
// style files. It sits outside the customized tree, so its own controls stay live.
import Polymer

struct CustomizeInspector: View {
    let store: CustomizeStore
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        VStack(alignment: .leading, spacing: 0) {
            header(ui)
            theme.colors.border.frame(height: 1)
            tabs(ui).padding(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
            theme.colors.border.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch store.tab {
                    case .element: ElementTab(store: store, ui: ui)
                    case .layers: LayersTab(store: store, ui: ui)
                    case .global: GlobalTab(store: store, ui: ui)
                    case .spaces: SpacesTab(store: store, ui: ui)
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 12, bottom: 14, trailing: 12))
            }
            .frame(maxHeight: .infinity)
        }
        .background(Color(hex: 0x050505, opacity: 0.96))
        .border(Color(hex: 0x3A3A3A))
        .accessibilityIdentifier("inspector")
    }

    private func header(_ ui: InspectorUI) -> some View {
        let n = store.engine.selection.count
        let title = n > 1 ? "\(n) selected" : store.primary?.label ?? "nothing selected"
        return HStack(spacing: 6) {
            Text(title).font(ui.bold).foregroundStyle(n == 0 ? theme.colors.textMuted : theme.colors.textPrimary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            ui.square("\u{F054C}", enabled: store.engine.canUndo) { store.undo() }.accessibilityIdentifier("customize-undo")
            ui.square("\u{F044E}", enabled: store.engine.canRedo) { store.redo() }.accessibilityIdentifier("customize-redo")
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
        .frame(height: 37)
    }

    private func tabs(_ ui: InspectorUI) -> some View {
        ui.segments(InspectorTab.allCases.map { ($0, $0.rawValue.capitalizedFirst) }, selected: store.tab, font: ui.body) { store.tab = $0 }
    }
}

/// Fonts, colours and the small controls every tab uses.
@MainActor
struct InspectorUI {
    let fonts: UIFonts
    let theme: Theme
    var body: Font { Font(fonts.mono.face, size: 11) }
    var bold: Font { Font(Fonts.face("GeistMono-Bold.otf"), size: 12) }
    var label: Font { Font(fonts.mono.face, size: 10) }
    var field: Font { Font(fonts.mono.face, size: 12) }
    static let fieldFill = Color(hex: 0x111111)
    static let width = 280.0

    /// A property: its name above its control.
    func row<C: View>(_ name: String, @ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(label).foregroundStyle(theme.colors.textMuted)
            control()
        }
        .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
    }

    /// A segmented choice: a dark strip, the chosen one lighter and outlined.
    func segments<T: Hashable>(_ options: [(T, String)], selected: T?, font: Font? = nil, _ pick: @escaping @MainActor (T) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.0 == selected
                Text(o.1).font(font ?? body).foregroundStyle(on ? theme.colors.textPrimary : theme.colors.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(on ? Color(hex: 0x2A2A2A) : Color(white: 0, opacity: 0.0001))
                    .border(on ? Color(hex: 0x444444) : .clear)
                    .onTapGesture { pick(o.0) }
                    .accessibilityIdentifier("seg-\(o.1)")
            }
        }
        .padding(2)
        .background(Self.fieldFill)
    }

    /// A slider with its value in a box on the right.
    func slider(_ value: Double, _ range: ClosedRange<Double>, step: Double? = nil, text: String, id: String,
                _ set: @escaping @MainActor (Double) -> Void, ended: @escaping @MainActor () -> Void) -> some View {
        HStack(spacing: 8) {
            PolymerSlider(value: Binding(get: { value }, set: { set($0) }), in: range, step: step, width: Self.width - 68)
                .accessibilityIdentifier("slider-\(id)")
            Text(text).font(field).foregroundStyle(theme.colors.textPrimary).lineLimit(1)
                .frame(width: 60, height: 22).background(Self.fieldFill)
        }
    }

    /// A small on/off switch: a box with the knob left (off) or right in the accent (on).
    func toggle(_ on: Bool, id: String, _ set: @escaping @MainActor (Bool) -> Void) -> some View {
        HStack(spacing: 0) {
            if on { Spacer() }
            (on ? Color.white : Color(hex: 0x8A8A8A)).frame(width: 12, height: 12)
            if !on { Spacer() }
        }
        .padding(3)
        .frame(width: 34, height: 18)
        .background(on ? theme.colors.accent : Color(hex: 0x1A1A1A))
        .border(theme.colors.border)
        .onTapGesture { set(!on) }
        .accessibilityIdentifier("toggle-\(id)")
    }

    /// A text button with a thin border.
    func button(_ title: String, enabled: Bool = true, prominent: Bool = false, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(body)
                .foregroundStyle(prominent ? theme.colors.accentText : enabled ? theme.colors.textPrimary : theme.colors.textMuted)
                .padding(horizontal: 8).frame(height: 22)
                .background(prominent ? theme.colors.accent : Color(white: 0, opacity: 0.0001))
                .border(prominent ? theme.colors.accent : enabled ? Color(hex: 0x555555) : theme.colors.border)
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
            Text(title).font(field).foregroundStyle(theme.colors.textPrimary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note { Text(note).font(label).foregroundStyle(theme.colors.textMuted) }
            Text("\u{F0140}").font(fonts.iconSmall).foregroundStyle(theme.colors.textMuted)
        }
        .padding(horizontal: 8)
        .frame(height: 28)
        .background(Self.fieldFill)
        .border(theme.colors.border)
        .contentShape(Rectangle())
        .popupMenu { PolymerMenuPanel(entries, width: Self.width) }
        .environment(\.drawsMenuSurface, false)
        .accessibilityIdentifier("menu-\(id)")
    }

    /// The bundled families, each in its own face.
    func fontEntries(_ current: AppFontFamily?, design: String = "design", _ pick: @escaping @MainActor (AppFontFamily?) -> Void) -> [MenuEntry] {
        [.action(design.capitalizedFirst, checked: current == nil) { pick(nil) }, .divider]
            + AppFontFamily.allCases.map { f in .action(f.label, shortcut: f.isMono ? "mono" : "sans", checked: current == f) { pick(f) } }
    }
}

/// A colour row: a swatch and its hex (or "none"); open, a palette, a hex field and "none".
struct ColorField: View {
    let ui: InspectorUI
    let id: String
    let value: UInt32?
    let none: String
    let set: @MainActor (UInt32?) -> Void
    @State private var open = false
    @State private var hex = ""

    static let palette: [UInt32] = [0xFFFFFF, 0xEBEBEB, 0xB0B0B0, 0x939393, 0x606060, 0x2A2A2A, 0x121212, 0x000000,
                                    0x7961DE, 0x4F7CFF, 0x2FB5A8, 0x5BBF4A, 0xE3B341, 0xE5793A, 0xE0475B, 0xC24FC9]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                swatch(value).frame(width: 18, height: 18)
                Text(value.map(Self.hexString) ?? none).font(ui.body).foregroundStyle(ui.theme.colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(open ? "\u{F0143}" : "\u{F0140}").font(ui.fonts.iconSmall).foregroundStyle(ui.theme.colors.textMuted)
            }
            .padding(horizontal: 8)
            .frame(height: 28)
            .background(InspectorUI.fieldFill)
            .border(ui.theme.colors.border)
            .contentShape(Rectangle())
            .onTapGesture { open.toggle(); hex = value.map(Self.hexString) ?? "" }
            .accessibilityIdentifier("color-\(id)")
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach([0, 8], id: \.self) { start in
                        HStack(spacing: 4) {
                            ForEach(Self.palette[start..<start + 8], id: \.self) { c in
                                swatch(c).frame(width: 30, height: 18)
                                    .border(c == value ? ui.theme.colors.accent : ui.theme.colors.border)
                                    .onTapGesture { set(c) }
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        PolymerTextField("#RRGGBB", text: $hex) { if let c = Self.parse(hex) { set(c) } }
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("hex-\(id)")
                        ui.button("Set", enabled: Self.parse(hex) != nil) { if let c = Self.parse(hex) { set(c) } }
                        ui.button(none.capitalizedFirst) { set(nil) }
                    }
                }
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

// MARK: Element

private struct ElementTab: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        if let e = store.primary {
            let s = store.style(e)
            switch e.kind {
            case .text: text(e, s)
            case .panel: panel(e, s)
            case .controls: EmptyView()
            }
            common(e)
            HStack(spacing: 8) {
                ui.button("Copy") { store.copyStyle(e) }
                ui.button("Paste", enabled: store.clipboard != nil) { store.pasteStyle(to: store.selected) }
                Spacer()
                ui.button("Reset", enabled: !s.isEmpty || !store.customization(e).isDefault) { store.selected.forEach(store.reset) }
            }
            .padding(EdgeInsets(top: 16, leading: 0, bottom: 0, trailing: 0))
        } else {
            Text("Click a part of the window to style it. ⇧-click adds to the selection.")
                .font(ui.body).foregroundStyle(ui.theme.colors.textMuted).lineLimit(3)
                .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    @ViewBuilder
    private func text(_ e: CustomElement, _ s: ElementStyle) -> some View {
        ui.row("font") {
            ui.menu((s.font ?? store.tokens.typeface ?? .geistMono).label, note: (s.font ?? store.tokens.typeface ?? .geistMono).isMono ? "[mono]" : "[sans]",
                    id: "font", ui.fontEntries(s.font, design: "typeface") { f in store.edit { $0.font = f } })
        }
        ui.row("size") {
            ui.slider(s.sizeScale ?? 1, 0.6...2.5, text: pct(s.sizeScale ?? 1), id: "size",
                      { v in store.edit(coalesce: "size") { $0.sizeScale = abs(v - 1) < 0.005 ? nil : (v * 100).rounded() / 100 } },
                      ended: { store.engine.endGesture() })
        }
        ui.row("weight") {
            ui.segments(TextWeight.allCases.map { ($0, $0.rawValue) }, selected: s.weight ?? .regular) { w in store.edit { $0.weight = w == .regular ? nil : w } }
        }
        ui.row("color") { ColorField(ui: ui, id: "text", value: s.color, none: "none") { c in store.edit { $0.color = c } } }
        ui.row("opacity") {
            ui.slider(s.opacity ?? 1, 0.1...1, text: pct(s.opacity ?? 1), id: "opacity",
                      { v in store.edit(coalesce: "opacity") { $0.opacity = v > 0.995 ? nil : (v * 100).rounded() / 100 } },
                      ended: { store.engine.endGesture() })
        }
        ui.row("letter spacing") {
            ui.slider(s.tracking ?? 0, -1...4, text: "\(Format.decimal(s.tracking ?? 0, places: 1)) pt", id: "tracking",
                      { v in store.edit(coalesce: "tracking") { $0.tracking = abs(v) < 0.05 ? nil : (v * 10).rounded() / 10 } },
                      ended: { store.engine.endGesture() })
        }
        ui.row("alignment") {
            ui.segments(TextAlign.allCases.map { ($0, $0.rawValue) }, selected: s.align ?? .leading) { a in store.edit { $0.align = a == .leading ? nil : a } }
        }
        ui.row("lines") {
            ui.segments([1, 2, 3].map { ($0, "\($0)") }, selected: s.lines ?? 1) { n in store.edit { $0.lines = n == 1 ? nil : n } }
        }
        ui.row("legibility shadow") {
            HStack(alignment: .top, spacing: 8) {
                Text("Soft shadow behind the text, for busy backdrops").font(ui.body).foregroundStyle(ui.theme.colors.textSecondary)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                ui.toggle(s.shadow == true, id: "shadow") { on in store.edit { $0.shadow = on ? true : nil } }
            }
        }
    }

    @ViewBuilder
    private func panel(_ e: CustomElement, _ s: ElementStyle) -> some View {
        ui.row("padding") {
            ui.slider(s.padding ?? 0, 0...32, step: 1, text: "\(Int(s.padding ?? 0)) pt", id: "padding",
                      { v in store.edit(coalesce: "padding") { $0.padding = v < 0.5 ? nil : v.rounded() } },
                      ended: { store.engine.endGesture() })
        }
        if e == .playerBar || e == .statusBar || e == .tableHeader {
            ui.row("height") {
                ui.slider(s.height ?? (e == .playerBar ? 58 : 26), 20...140, step: 1, text: "\(Int(s.height ?? (e == .playerBar ? 58 : 26))) pt", id: "height",
                          { v in store.edit(coalesce: "height") { $0.height = v.rounded() } },
                          ended: { store.engine.endGesture() })
            }
        }
        ui.row("fill") { ColorField(ui: ui, id: "fill", value: s.fill, none: "glass") { c in store.edit { $0.fill = c } } }
        if s.fill != nil {
            ui.row("fill opacity") {
                ui.slider(s.fillOpacity ?? 0.5, 0...1, text: pct(s.fillOpacity ?? 0.5), id: "fill-opacity",
                          { v in store.edit(coalesce: "fill-opacity") { $0.fillOpacity = (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            }
        }
        ui.row("border") { ColorField(ui: ui, id: "border", value: s.border, none: "design") { c in store.edit { $0.border = c } } }
        if s.border != nil {
            ui.row("border width") {
                ui.segments([1.0, 2.0, 3.0].map { ($0, "\(Int($0)) px") }, selected: s.borderWidth ?? 1) { w in store.edit { $0.borderWidth = w == 1 ? nil : w } }
            }
            ui.row("sides") {
                let sides = s.borderSides ?? .all
                HStack(spacing: 4) {
                    ForEach([(BorderSides.top, "top"), (.bottom, "bottom"), (.leading, "left"), (.trailing, "right")], id: \.1) { side, name in
                        ui.button(name, prominent: sides.contains(side)) {
                            store.edit { s in
                                var v = s.borderSides ?? .all
                                if v.contains(side) { v.remove(side) } else { v.insert(side) }
                                s.borderSides = v == .all ? nil : v
                            }
                        }
                    }
                }
            }
        }
        ui.row("corner ticks") {
            HStack(spacing: 8) {
                Text("Registration marks on this panel's corners").font(ui.body).foregroundStyle(ui.theme.colors.textSecondary)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                ui.toggle(s.ticks ?? store.tokens.cornerTicks, id: "ticks") { on in store.edit { $0.ticks = on == store.tokens.cornerTicks ? nil : on } }
            }
        }
        ui.row("depth") {
            ui.segments([0, 1, 2, 3].map { ($0, $0 == 0 ? "flat" : "\($0)") }, selected: s.depth ?? 0) { d in store.edit { $0.depth = d == 0 ? nil : d } }
        }
    }

    /// Every kind: visible and the scale (the scroll wheel's) and move (a drag's) it has.
    @ViewBuilder
    private func common(_ e: CustomElement) -> some View {
        let c = store.customization(e)
        ui.row("scale") {
            ui.slider(c.scale, ElementCustomization.minScale...ElementCustomization.maxScale, text: pct(c.scale), id: "scale",
                      { v in store.engine.update(store.engine.selection, coalesce: "scale") { $0.scale = (v * 100).rounded() / 100 } },
                      ended: { store.engine.endGesture() })
        }
        if c.offset != .zero {
            ui.row("moved") {
                HStack(spacing: 8) {
                    Text("\(Int(c.offset.x)), \(Int(c.offset.y)) pt").font(ui.body).foregroundStyle(ui.theme.colors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ui.button("Put Back") { store.engine.update(store.engine.selection) { $0.offset = .zero } }
                }
            }
        }
    }
}

// MARK: Layers

private struct LayersTab: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let layout = store.layout
        VStack(alignment: .leading, spacing: 0) {
            heading("bars")
            item(.playerBar, note: "top")
            item(.statusBar)
            heading("columns")
            ForEach(Array(layout.columns.enumerated()), id: \.offset) { k, column in
                Text("col \(k + 1) · \(layout.isFlexible(k) ? "stretches" : column.width == nil ? "default width" : "\(Int(column.width!)) pt")")
                    .font(ui.label).foregroundStyle(ui.theme.colors.textMuted).frame(height: 22)
                ForEach(column.panes, id: \.self) { p in
                    item(p.element, indent: 22, visible: !layout.hidden.contains(p)) {
                        var l = store.layout
                        if l.hidden.contains(p) { l.hidden.remove(p) } else { l.hidden.insert(p) }
                        store.setLayout(l)
                    }
                }
            }
            ui.button("Reset layout", enabled: layout != .standard) { store.setLayout(nil) }
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            heading("text")
            ForEach(CustomElement.texts, id: \.self) { item($0) }
            heading("controls")
            ForEach([CustomElement.sidebarToggle, .searchField, .toolbarButtons, .transportButtons, .playerSideButtons, .libraryToolbar, .tableHeader], id: \.self) { item($0) }
            heading("window")
            item(.windowControls)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(ui.label).foregroundStyle(ui.theme.colors.textMuted)
            .padding(EdgeInsets(top: 14, leading: 0, bottom: 4, trailing: 0))
    }

    private func item(_ e: CustomElement, note: String? = nil, indent: Double = 12, visible: Bool? = nil,
                      toggle: (@MainActor () -> Void)? = nil) -> some View {
        let selected = store.engine.isSelected(e.rawValue)
        let hidden = store.customization(e).isHidden
        return HStack(spacing: 6) {
            Text(e.label).font(ui.field).foregroundStyle(hidden ? ui.theme.colors.textMuted : ui.theme.colors.textPrimary)
            if let note { Text(note).font(ui.label).foregroundStyle(ui.theme.colors.textMuted) }
            Spacer()
            if hidden {
                Text("hidden").font(ui.label).foregroundStyle(ui.theme.colors.textMuted)
                    .onTapGesture { store.engine.unhide(e.rawValue) }
            }
            if let visible, let toggle {
                Text(visible ? "\u{F0133}" : "\u{F0130}").font(ui.fonts.icon)
                    .foregroundStyle(visible ? ui.theme.colors.accent : ui.theme.colors.textMuted)
                    .onTapGesture { toggle() }
                    .accessibilityIdentifier("show-\(e.rawValue)")
            }
        }
        .padding(EdgeInsets(top: 0, leading: indent, bottom: 0, trailing: 8))
        .frame(height: 26)
        .background(selected ? Color(hex: 0x1A1530) : Color(white: 0, opacity: 0.0001))
        .overlay(HStack(spacing: 0) { (selected ? ui.theme.colors.accent : .clear).frame(width: 2); Spacer() })
        .onClick { click in
            store.engine.select(e.rawValue, modifiers: click.modifiers)
        }
        .accessibilityIdentifier("layer-\(e.rawValue)")
    }
}

// MARK: Global

private struct GlobalTab: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let t = store.tokens
        VStack(alignment: .leading, spacing: 0) {
            ui.row("accent") { ColorField(ui: ui, id: "accent", value: t.accent, none: "theme") { c in store.setTokens { $0.accent = c } } }
            ui.row("gray tone") {
                ui.segments(GrayTone.allCases.map { ($0, $0.rawValue) }, selected: t.tone) { g in store.setTokens { $0.tone = g } }
            }
            ui.row("text scale") {
                ui.slider(t.textScale, DesignTokens.textScaleRange, text: "\(Int((t.textScale * 100).rounded()))%", id: "text-scale",
                          { v in store.setTokens(coalesce: "text-scale") { $0.textScale = (v * 100).rounded() / 100 } }, ended: { store.engine.endGesture() })
            }
            ui.row("grid gap") {
                ui.slider(t.gap, DesignTokens.gapRange, step: 1, text: "\(Int(t.gap)) pt", id: "gap",
                          { v in store.setTokens(coalesce: "gap") { $0.gap = v.rounded() } }, ended: { store.engine.endGesture() })
            }
            ui.row("panel opacity") {
                ui.slider(t.panelOpacity, 0...1, text: "\(Int((t.panelOpacity * 100).rounded()))%", id: "panel-opacity",
                          { v in store.setTokens(coalesce: "panel-opacity") { $0.panelOpacity = (v * 100).rounded() / 100 } }, ended: { store.engine.endGesture() })
            }
            ui.row("border width") {
                ui.segments([(0.0, "none"), (1.0, "1 px"), (2.0, "2 px")], selected: t.borderWidth) { w in store.setTokens { $0.borderWidth = w } }
            }
            ui.row("corner ticks") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Registration marks on panel corners").font(ui.body).foregroundStyle(ui.theme.colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ui.toggle(t.cornerTicks, id: "corner-ticks") { on in store.setTokens { $0.cornerTicks = on } }
                    }
                    ui.slider(t.tickLength, 2...16, step: 1, text: "\(Int(t.tickLength)) pt", id: "tick-length",
                              { v in store.setTokens(coalesce: "tick") { $0.tickLength = v.rounded() } }, ended: { store.engine.endGesture() })
                }
            }
            ui.row("typeface") {
                ui.menu((t.typeface ?? .geistMono).label, note: (t.typeface ?? .geistMono).isMono ? "[mono]" : "[sans]", id: "typeface",
                        ui.fontEntries(t.typeface) { f in store.setTokens { $0.typeface = f } })
            }
            ui.button("Reset everything", enabled: !store.engine.document.isEmpty) { store.resetAll() }
                .padding(EdgeInsets(top: 16, leading: 0, bottom: 0, trailing: 0))
        }
    }
}

// MARK: Spaces

private struct SpacesTab: View {
    let store: CustomizeStore
    let ui: InspectorUI
    @State private var name = ""
    @State private var message: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A workspace keeps a layout, its tokens, and every style.").font(ui.body)
                .foregroundStyle(ui.theme.colors.textSecondary).lineLimit(3)
                .padding(EdgeInsets(top: 12, leading: 0, bottom: 14, trailing: 0))
            HStack(spacing: 8) {
                PolymerTextField("Workspace name", text: $name) { save() }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("workspace-name")
                ui.button("Save", enabled: !name.trimmingSpaces.isEmpty, prominent: true) { save() }
            }
            ForEach(store.engine.workspaceNames, id: \.self) { n in
                HStack(spacing: 8) {
                    Text(n).font(ui.field).foregroundStyle(store.engine.activeWorkspace == n ? ui.theme.colors.accent : ui.theme.colors.textPrimary)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    ui.button("Apply") { store.applyWorkspace(n) }
                    ui.button("Delete") { store.deleteWorkspace(n) }
                }
                .frame(height: 30)
                .accessibilityIdentifier("workspace-\(n)")
            }
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            ui.theme.colors.border.frame(height: 1).padding(EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0))
            Text("style files").font(ui.label).foregroundStyle(ui.theme.colors.textMuted)
                .padding(EdgeInsets(top: 14, leading: 0, bottom: 8, trailing: 0))
            HStack(spacing: 8) {
                ui.button("Export…") {
                    Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Styles", suggestedName: "i2s-styles.json")) { path in
                        guard let path else { return }
                        message = store.exportFile(path) ? "Exported." : "Could not write \(Path.fileName(path))."
                    }
                }
                ui.button("Import…") {
                    Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Styles", filters: [FileTypeFilter("JSON", extensions: ["json"])])) { paths in
                        guard let path = paths.first else { return }
                        message = store.importFile(path) ?? "Imported."
                    }
                }
            }
            if let message {
                Text(message).font(ui.label).foregroundStyle(ui.theme.colors.textSecondary)
                    .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            }
        }
    }

    private func save() {
        store.saveWorkspace(name)
        name = ""
    }
}
