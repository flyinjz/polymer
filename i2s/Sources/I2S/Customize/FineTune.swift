// The panel's editors for what belongs to the whole window rather than one part: buttons,
// window buttons and icons. Each is also the part level of its part (the library toolbar's
// buttons, the window buttons), on the inspector's grid.
import Polymer

/// The look of the app's buttons: fill, content, size, and the accent for primary actions.
struct ButtonsEditor: View {
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        let d = settings.data
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                PillButton(title: "Play", glyph: "play.fill", prominent: true, id: "button-sample-play") {}
                PillButton(title: "Shuffle", glyph: "shuffle", id: "button-sample-shuffle") {}
                PillButton(title: "Grouped", glyph: "rectangle.3.group", isActive: true, id: "button-sample-grouped") {}
            }
            .allowsHitTesting(false)
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
            ui.prop("Fill") {
                IconSegments(ui: ui, ButtonFill.allCases.map { ($0, $0.short, $0.label) }, selected: d.buttonFill, isText: true,
                             id: "button-fill") { settings.data.buttonFill = $0 }
            }
            ui.propMenu("Shows", ButtonContent.allCases.map { ($0, $0.label) }, selected: d.buttonContent, id: "button-content") {
                settings.data.buttonContent = $0
            }
            ui.prop("Size") {
                IconSegments(ui: ui, ButtonSize.allCases.map { ($0, $0.short, $0.label) }, selected: d.buttonSize, isText: true,
                             id: "button-size") { settings.data.buttonSize = $0 }
            }
            ui.propSwitch("Accent for primary", d.buttonAccentPrimary, id: "button-accent",
                          help: "Play and other main actions fill with the accent.") { settings.data.buttonAccentPrimary = $0 }
        }
    }
}

/// The window's own buttons (close, minimize, zoom), or the system frame instead.
struct WindowButtonsEditor: View {
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        let d = settings.data
        VStack(alignment: .leading, spacing: 0) {
            ui.propSwitch("System frame", d.systemWindowFrame, id: "system-frame",
                          help: "Rounded corners and the system's own window buttons.") { settings.data.systemWindowFrame = $0 }
            if !d.systemWindowFrame {
                HStack(spacing: 18) {
                    WindowSquares(zoom: true, prefix: "look-preview")
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
                .frame(height: 30)
                ui.prop("Style") {
                    IconSegments(ui: ui, WindowControlStyle.allCases.map { ($0, $0.short, $0.label) }, selected: d.windowControlStyle,
                                 isText: true, id: "window-style") { settings.data.windowControlStyle = $0 }
                }
                if d.windowControlStyle != .bare {
                    ui.prop("Shape") {
                        IconSegments(ui: ui, WindowControlShape.allCases.map { ($0, $0.short, $0.label) }, selected: d.windowControlShape,
                                     isText: true, id: "window-shape") { settings.data.windowControlShape = $0 }
                    }
                    ui.propMenu("Icons", WindowControlGlyphs.allCases.map { ($0, $0.label) }, selected: d.windowControlGlyphs,
                                id: "window-glyphs") { settings.data.windowControlGlyphs = $0 }
                }
                ui.propSlider("Size", d.windowControlSide, 9...24, step: 1, text: "\(Int(d.windowControlSide)) pt", id: "window-size",
                              { settings.data.windowControlSide = $0.rounded() }, ended: {})
                ui.propSlider("Icon size", d.windowControlIconScale, 0.4...1, text: ui.percent(d.windowControlIconScale), id: "window-icon-size",
                              { settings.data.windowControlIconScale = ($0 * 100).rounded() / 100 }, ended: {})
                ui.propSlider("Spacing", d.windowControlSpacing, 2...16, step: 1, text: "\(Int(d.windowControlSpacing)) pt", id: "window-spacing",
                              { settings.data.windowControlSpacing = $0.rounded() }, ended: {})
                if d.windowControlStyle == .outline {
                    ui.propSlider("Border", d.windowControlBorder, 0.5...3, step: 0.5,
                                  text: Format.decimal(d.windowControlBorder, places: 1) + " pt", id: "window-border",
                                  { settings.data.windowControlBorder = ($0 * 2).rounded() / 2 }, ended: {})
                }
                ui.propSlider("At rest", d.windowControlRestOpacity, 0.2...1, text: ui.percent(d.windowControlRestOpacity), id: "window-rest",
                              { settings.data.windowControlRestOpacity = ($0 * 100).rounded() / 100 }, ended: {})
                ui.propMenu("Color", WindowControlColoring.allCases.map { ($0, $0.label) }, selected: d.windowControlColoring,
                            id: "window-colour") { settings.data.windowControlColoring = $0 }
                if d.windowControlColoring == .custom {
                    ForEach(["close", "minimize", "zoom"], id: \.self) { kind in
                        ui.prop(kind.capitalizedFirst) {
                            ColorField(ui: ui, id: "window-\(kind)", value: d.windowControlColors[kind], none: "Theme") { v in
                                settings.data.windowControlColors[kind] = v
                            }
                        }
                    }
                }
                ui.propMenu("Hover", WindowControlHover.allCases.map { ($0, $0.label) }, selected: d.windowControlHover,
                            id: "window-hover") { settings.data.windowControlHover = $0 }
                ui.propSwitch("Close button last", d.windowControlCloseLast, id: "window-close-last") { settings.data.windowControlCloseLast = $0 }
            }
        }
    }
}

/// The icon pack, the icons' size, and single icons changed by hand.
struct IconsEditor: View {
    let settings: AppSettings
    let ui: InspectorUI
    @State private var editing = false

    var body: some View {
        let d = settings.data
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            ui.propMenu("Pack", IconPack.allCases.map { ($0, $0.label) }, selected: d.iconPack, id: "icon-pack") { settings.data.iconPack = $0 }
            HStack(spacing: 0) {
                ForEach(IconPreview.roles, id: \.self) { role in
                    Text((d.iconPack.table[role] ?? IconPackTables.material[role] ?? 0x25A1).glyphString)
                        .font(Font(ui.fonts.iconSmall.face, size: 14 * d.iconScale * d.iconPack.opticalScale, fallbacks: Fonts.icons))
                        .foregroundStyle(c.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 30)
            .box(c.textPrimary.opacity(0.03), line: c.textPrimary.opacity(0.08))
            .padding(EdgeInsets(top: 2, leading: 0, bottom: 4, trailing: 0))
            .accessibilityIdentifier("icon-preview")
            ui.propSlider("Size", d.iconScale, 0.8...1.25, text: ui.percent(d.iconScale), id: "icon-size",
                          { settings.data.iconScale = ($0 * 100).rounded() / 100 }, ended: {})
            ui.prop("Single") {
                HStack(spacing: 8) {
                    ui.button("Edit Icons…") { editing = true }
                    Text(d.iconOverrides.isEmpty ? "" : "\(d.iconOverrides.count) changed").font(ui.value).foregroundStyle(c.textMuted)
                }
            }
        }
        .polymerSheet(isPresented: $editing, title: "Icons", width: 820, buttons: [SheetButton("Done", role: .primary)]) {
            IconOverridesSheet(settings: settings)
        }
    }
}
