// The studio's Style tab: every property of the selected parts, in sections that reset on their
// own. Text: family, size, weight, letter spacing, colour, opacity, alignment, lines, legibility
// shadow. Panels: fill, gradient, radius; border colour, width, sides, corner ticks; depth,
// padding, height. Controls: opacity and radius. Every kind: shown, scale and position.
import Polymer

struct StyleTab: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        if let e = store.primary {
            let s = store.style(e)
            VStack(alignment: .leading, spacing: 0) {
                summary(e)
                switch e.kind {
                case .text: TypeSection(store: store, ui: ui, s: s)
                case .panel: PanelSections(store: store, ui: ui, e: e, s: s)
                case .controls: ControlSection(store: store, ui: ui, s: s)
                }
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
            NothingSelected(store: store, ui: ui)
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
            ui.row("size") {
                ui.slider(s.sizeScale ?? 1, 0.6...2.5, text: ui.percent(s.sizeScale ?? 1), id: "size",
                          { v in store.edit(coalesce: "size") { $0.sizeScale = abs(v - 1) < 0.005 ? nil : (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            }
            ui.row("weight") {
                ui.segments(TextWeight.allCases.map { ($0, $0.rawValue) }, selected: s.weight ?? .regular) { w in store.edit { $0.weight = w == .regular ? nil : w } }
            }
            ui.row("letter spacing") {
                ui.slider(s.tracking ?? 0, -1...4, text: "\(Format.decimal(s.tracking ?? 0, places: 1)) pt", id: "tracking",
                          { v in store.edit(coalesce: "tracking") { $0.tracking = abs(v) < 0.05 ? nil : (v * 10).rounded() / 10 } },
                          ended: { store.engine.endGesture() })
            }
            ui.row("colour") { ColorField(ui: ui, id: "text", value: s.color, none: "theme") { c in store.edit { $0.color = c } } }
            ui.row("opacity") {
                ui.slider(s.opacity ?? 1, 0.1...1, text: ui.percent(s.opacity ?? 1), id: "opacity",
                          { v in store.edit(coalesce: "opacity") { $0.opacity = v > 0.995 ? nil : (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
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

private struct PanelSections: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let s: ElementStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ui.section("fill", id: "fill", reset: ui.when(s.has(.fill)) { store.edit { $0.clear(.fill) } })
            if s.gradient == nil {
                ui.row("colour") { ColorField(ui: ui, id: "fill", value: s.fill, none: "glass") { c in store.edit { $0.fill = c } } }
            } else {
                ui.row("from") { ColorField(ui: ui, id: "gradient-from", value: s.gradientFrom, none: "black") { c in store.edit { $0.gradientFrom = c } } }
            }
            if s.fill != nil || s.gradient != nil {
                ui.row("fill opacity") {
                    ui.slider(s.fillOpacity ?? 0.5, 0...1, text: ui.percent(s.fillOpacity ?? 0.5), id: "fill-opacity",
                              { v in store.edit(coalesce: "fill-opacity") { $0.fillOpacity = (v * 100).rounded() / 100 } },
                              ended: { store.engine.endGesture() })
                }
            }
            ui.row(s.gradient == nil ? "fade to" : "to") { ColorField(ui: ui, id: "gradient", value: s.gradient, none: "none") { c in store.edit { $0.setGradient(c) } } }
            if s.gradient != nil {
                ui.note("A gradient lies under the panel's glass: lower the glass on the Theme tab to show it stronger.")
                ui.row("direction") {
                    ui.segments(GradientAxis.allCases.map { ($0, $0 == .vertical ? "top to bottom" : "left to right") },
                                selected: s.gradientAxis ?? .vertical) { a in store.edit { $0.gradientAxis = a == .vertical ? nil : a } }
                }
            }
            ui.row("corner radius") {
                ui.slider(s.radius ?? 0, 0...24, step: 1, text: "\(Int(s.radius ?? 0)) pt", id: "radius",
                          { v in store.edit(coalesce: "radius") { $0.radius = v < 0.5 ? nil : v.rounded() } },
                          ended: { store.engine.endGesture() })
            }

            ui.section("border", id: "border", reset: ui.when(s.has(.border)) { store.edit { $0.clear(.border) } })
            ui.row("colour") { ColorField(ui: ui, id: "border", value: s.border, none: "theme") { c in store.edit { $0.border = c } } }
            if s.border != nil {
                ui.row("width") {
                    ui.segments([1.0, 2.0, 3.0, 4.0].map { ($0, "\(Int($0)) px") }, selected: s.borderWidth ?? 1) { w in store.edit { $0.borderWidth = w == 1 ? nil : w } }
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
                ui.toggleRow("Registration marks on this panel's corners", s.ticks ?? store.tokens.cornerTicks, id: "ticks") { on in
                    store.edit { $0.ticks = on == store.tokens.cornerTicks ? nil : on }
                }
            }

            ui.section("depth and spacing", id: "depth", reset: ui.when(s.has(.depth)) { store.edit { $0.clear(.depth) } })
            ui.row("shadow depth") {
                ui.segments([0, 1, 2, 3].map { ($0, $0 == 0 ? "flat" : "\($0)") }, selected: s.depth ?? 0) { d in store.edit { $0.depth = d == 0 ? nil : d } }
            }
            ui.row("padding") {
                ui.slider(s.padding ?? 0, 0...32, step: 1, text: "\(Int(s.padding ?? 0)) pt", id: "padding",
                          { v in store.edit(coalesce: "padding") { $0.padding = v < 0.5 ? nil : v.rounded() } },
                          ended: { store.engine.endGesture() })
            }
            if let base = Self.baseHeight(e) {
                ui.row("height") {
                    ui.slider(s.height ?? base, 20...140, step: 1, text: "\(Int(s.height ?? base)) pt", id: "height",
                              { v in store.edit(coalesce: "height") { $0.height = v.rounded() == base ? nil : v.rounded() } },
                              ended: { store.engine.endGesture() })
                }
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

/// Buttons, fields and other control groups: their opacity and corner radius.
private struct ControlSection: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let s: ElementStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ui.section("look", id: "look", reset: ui.when(s.opacity != nil || s.radius != nil || s.color != nil) {
                store.edit { $0.opacity = nil; $0.radius = nil; $0.color = nil }
            })
            ui.row("tint") { ColorField(ui: ui, id: "control-tint", value: s.color, none: "theme") { c in store.edit { $0.color = c } } }
            ui.row("opacity") {
                ui.slider(s.opacity ?? 1, 0.1...1, text: ui.percent(s.opacity ?? 1), id: "control-opacity",
                          { v in store.edit(coalesce: "opacity") { $0.opacity = v > 0.995 ? nil : (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            }
            ui.row("corner radius") {
                ui.slider(s.radius ?? 0, 0...24, step: 1, text: "\(Int(s.radius ?? 0)) pt", id: "control-radius",
                          { v in store.edit(coalesce: "radius") { $0.radius = v < 0.5 ? nil : v.rounded() } },
                          ended: { store.engine.endGesture() })
            }
            ui.note("Icon packs, icon size, button and window-button looks are on the Window tab.")
        }
    }
}

/// Shown, scale and position: the parts of a style the pointer also edits (drag, scroll).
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
            ui.row("scale") {
                ui.slider(c.scale, ElementCustomization.minScale...ElementCustomization.maxScale, text: ui.percent(c.scale), id: "scale",
                          { v in store.place(coalesce: "scale") { $0.scale = (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            }
            if pane != nil {
                ui.note("Panels snap to the layout grid. Drag a pane to swap columns or stack it above/below another; drag its edge to resize.")
            } else if e.isPositionPinned {
                ui.note("Pinned to its layout: the album cover, lyrics, lists and readouts keep their place so the composition always holds. Restyle and scale it here; drag other parts to arrange them.")
            } else {
                ui.row("position") {
                    HStack(spacing: 8) {
                        Text("x \(Int(c.offset.x))  y \(Int(c.offset.y)) pt").font(ui.body).foregroundStyle(ui.theme.colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ui.button("←") { store.nudge(dx: -1, dy: 0) }
                        ui.button("→") { store.nudge(dx: 1, dy: 0) }
                        ui.button("↑") { store.nudge(dx: 0, dy: -1) }
                        ui.button("↓") { store.nudge(dx: 0, dy: 1) }
                    }
                }
                if c.offset != .zero {
                    ui.button("Put Back") { store.place { $0.offset = .zero } }.padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                }
                ui.note("Drag a part to move it — it snaps to a grid, the panel's edges and centre, or back home, and can never leave its pane; the tag shows the snap. Scroll to scale; arrow keys nudge (⇧: 10 pt).")
            }
        }
    }
}
