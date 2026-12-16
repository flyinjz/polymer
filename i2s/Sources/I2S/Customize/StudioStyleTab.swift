// The studio's Style tab: every property of the selected parts, in sections that reset on their
// own. Text: family, weight, tone, letter spacing, alignment, lines, legibility shadow. Panels:
// fill under the glass; a 1px border in a theme tone on chosen sides; padding, height. Controls:
// accent or theme, strength. Every kind: shown and size. Colours come from the theme so a part
// stays readable over any cover.
import Polymer

struct StyleTab: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        if let e = store.primary {
            let s = store.style(e)
            PopoverColumn(ui: ui) {
                summary(e)
                switch e.kind {
                case .text: TypeSection(store: store, ui: ui, s: s)
                case .panel: PanelSections(store: store, ui: ui, e: e, s: s)
                case .controls: ControlSection(store: store, ui: ui, s: s)
                }
            }
            PopoverColumn(ui: ui) {
                PlacementSection(store: store, ui: ui, e: e)
                HStack(spacing: 8) {
                    ui.button("Copy Style") { store.copyStyle(e) }
                    ui.button("Paste", enabled: store.clipboard != nil) { store.pasteStyle(to: store.selected) }
                    Spacer()
                    ui.button("Reset Element", enabled: !s.isEmpty || !store.customization(e).isDefault) { store.selected.forEach(store.reset) }
                }
                .padding(EdgeInsets(top: 18, leading: 0, bottom: 0, trailing: 0))
            }
        } else {
            PopoverColumn(ui: ui, width: 420) { NothingSelected(store: store, ui: ui) }
        }
    }

    private func summary(_ e: CustomElement) -> some View {
        let n = store.selected.count
        return Text(n > 1 ? "\(n) parts: \(store.selected.map(\.label).joined(separator: ", "))" : "\(e.group == e.kind.name ? e.group : "\(e.group) · \(e.kind.name)") · #\(e.rawValue)")
            .font(ui.label).foregroundStyle(ui.theme.colors.textMuted).lineLimit(2)
            .padding(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
    }
}

extension CustomElement.Kind {
    var name: String {
        switch self {
        case .panel: "panel"
        case .text: "text"
        case .controls: "controls"
        }
    }
}

/// With nothing selected: how to pick a part, and the parts already customized.
private struct NothingSelected: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let changed = store.engine.targetKeys.compactMap(CustomElement.from(key:))
        VStack(alignment: .leading, spacing: 0) {
            Text("Click any part of the window to style it; ⇧-click adds to the selection. Right-click a part for its menu, or search above.")
                .font(ui.body).foregroundStyle(ui.theme.colors.textMuted).lineLimit(4)
                .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            if !changed.isEmpty {
                ui.section("customized", id: "customized")
                ForEach(changed, id: \.self) { e in
                    Text(e.label).font(ui.field).foregroundStyle(ui.theme.colors.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                        .contentShape(Rectangle())
                        .onTapGesture { store.reveal(e) }
                        .accessibilityIdentifier("customized-\(e.rawValue)")
                }
            }
        }
    }
}

private struct TypeSection: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let s: ElementStyle

    var body: some View {
        let family = s.font ?? store.tokens.typeface ?? .plexSans
        VStack(alignment: .leading, spacing: 0) {
            ui.section("type", id: "type", reset: ui.when(s.has(.type)) { store.edit { $0.clear(.type) } })
            ui.row("font") {
                ui.menu(family.label, note: family.isMono ? "mono" : "sans", id: "font",
                        ui.fontEntries(s.font, design: "typeface") { f in store.edit { $0.font = f } })
            }
            ui.row("weight") {
                ui.segments(TextWeight.allCases.map { ($0, $0.rawValue) }, selected: s.weight ?? .regular) { w in store.edit { $0.weight = w == .regular ? nil : w } }
            }
            ui.row("letter spacing") {
                ui.slider(s.tracking ?? 0, -1...4, text: "\(Format.decimal(s.tracking ?? 0, places: 1)) pt", id: "tracking",
                          { v in store.edit(coalesce: "tracking") { $0.tracking = abs(v) < 0.05 ? nil : (v * 10).rounded() / 10 } },
                          ended: { store.engine.endGesture() })
            }
            ui.row("tone") {
                ui.segments(StyleTone.allCases.map { ($0, $0.label) }, selected: s.tone ?? .primary) { t in store.edit { $0.tone = t == .primary ? nil : t } }
            }
            ui.row("alignment") {
                ui.segments(TextAlign.allCases.map { ($0, $0.rawValue) }, selected: s.align ?? .leading) { a in store.edit { $0.align = a == .leading ? nil : a } }
            }
            ui.row("lines") {
                ui.segments([1, 2, 3, 4].map { ($0, "\($0)") }, selected: s.lines ?? 1) { n in store.edit { $0.lines = n == 1 ? nil : n } }
            }
            ui.row("legibility shadow") {
                ui.toggleRow("Soft shadow for busy backdrops", s.shadow == true, id: "shadow") { on in
                    store.edit { $0.shadow = on ? true : nil }
                }
            }
        }
    }
}

struct PanelSections: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let s: ElementStyle
    /// One section only (the hot bar's Fill, Line and Spacing); nil: all three.
    var only: ElementStyle.Section? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if only == nil || only == .fill { fill }
            if only == nil || only == .border { border }
            if only == nil || only == .spacing { spacing }
        }
    }

    @ViewBuilder private var fill: some View {
            ui.section("fill", id: "fill", reset: ui.when(s.has(.fill)) { store.edit { $0.clear(.fill) } })
            ui.row("colour") { ColorField(ui: ui, id: "fill", value: s.fill, none: "glass") { c in store.edit { $0.fill = c } } }
            if s.fill != nil {
                ui.row("strength") {
                    ui.slider(s.fillOpacity ?? 0.3, 0.05...0.5, text: ui.percent(s.fillOpacity ?? 0.3), id: "fill-opacity",
                              { v in store.edit(coalesce: "fill-opacity") { $0.fillOpacity = (v * 100).rounded() / 100 } },
                              ended: { store.engine.endGesture() })
                }
                ui.note("A fill tints the panel's glass and never hides it.")
            }
    }

    @ViewBuilder private var border: some View {
            ui.section("border", id: "border", reset: ui.when(s.has(.border)) { store.edit { $0.clear(.border) } })
            ui.row("line") {
                ui.segments([(StyleTone?.none, "theme")] + [StyleTone.primary, .accent].map { (Optional($0), $0.label) }, selected: s.border) { t in
                    store.edit { $0.border = t; if t == nil { $0.borderSides = nil } }
                }
            }
            if s.border != nil {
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
    }

    @ViewBuilder private var spacing: some View {
            ui.section("spacing", id: "spacing", reset: ui.when(s.has(.spacing)) { store.edit { $0.clear(.spacing) } })
            ui.row("padding") {
                ui.slider(s.padding ?? 0, 0...24, step: 2, text: "\(Int(s.padding ?? 0)) pt", id: "padding",
                          { v in store.edit(coalesce: "padding") { $0.padding = v < 1 ? nil : v.rounded() } },
                          ended: { store.engine.endGesture() })
            }
            if let base = Self.baseHeight(e) {
                ui.row("height") {
                    ui.slider(s.height ?? base, base * 0.8...base * 1.6, step: 1, text: "\(Int(s.height ?? base)) pt", id: "height",
                              { v in store.edit(coalesce: "height") { $0.height = v.rounded() == base ? nil : v.rounded() } },
                              ended: { store.engine.endGesture() })
                }
            }
    }

    /// The bars whose height can change, and their design height.
    static func baseHeight(_ e: CustomElement) -> Double? {
        switch e {
        case .playerBar: 58
        case .statusBar, .tableHeader: 26
        default: nil
        }
    }
}

/// Buttons, fields and other control groups: the accent or the theme's colour, and strength.
private struct ControlSection: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let s: ElementStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ui.section("look", id: "look", reset: ui.when(s.opacity != nil || s.tone != nil) {
                store.edit { $0.opacity = nil; $0.tone = nil }
            })
            ui.row("colour") {
                ui.segments([(false, "theme"), (true, "accent")], selected: s.tone == .accent) { on in store.edit { $0.tone = on ? .accent : nil } }
            }
            ui.row("strength") {
                ui.slider(s.opacity ?? 1, 0.4...1, text: ui.percent(s.opacity ?? 1), id: "control-opacity",
                          { v in store.edit(coalesce: "opacity") { $0.opacity = v > 0.995 ? nil : (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            }
            ui.note("Buttons, window buttons and icons are in Settings → Appearance.")
        }
    }
}

/// Shown and size: what the pointer also edits (scroll).
private struct PlacementSection: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement

    var body: some View {
        let c = store.customization(e)
        let pane = PaneID.allCases.first { $0.element == e }
        let hidden = pane.map { store.layout.hidden.contains($0) } ?? c.isHidden
        VStack(alignment: .leading, spacing: 0) {
            ui.section("placement", id: "placement", reset: ui.when(!c.isDefault) { store.place { $0 = .default } })
            ui.row("shown") {
                ui.toggleRow(pane != nil ? "The pane shows in its column" : "Drawn in the window", !hidden, id: "shown") { on in
                    for e in store.selected { if on { store.unhide(e) } else { store.hide(e) } }
                }
            }
            ui.row("size") {
                ui.slider(c.scale, ElementCustomization.minScale...ElementCustomization.maxScale, text: ui.percent(c.scale), id: "scale",
                          { v in store.place(coalesce: "scale") { $0.scale = (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            }
            if pane != nil {
                ui.note("Panels snap to the layout grid. Drag a pane to swap columns or stack it above/below another; drag its edge to resize.")
            } else {
                ui.note("Parts keep their place in the layout, so nothing can overlap or leave its pane. Arrange the window by dragging panes. Scroll over a part to size it.")
            }
        }
    }
}
