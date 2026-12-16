// The studio's Elements, Theme, Window and Files tabs (Style is StudioStyleTab.swift).
import Polymer

// MARK: Elements

/// Every part of every window, grouped as `CustomElement.groups`; the pane columns first (Layers).
struct ElementsList: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let layout = store.layout
        VStack(alignment: .leading, spacing: 0) {
            ui.section("panes", id: "layout", reset: ui.when(layout != .standard) { store.setLayout(nil) })
            ForEach(0..<layout.columns.count) { k in
                let column = layout.columns[k]
                Text("column \(k + 1) · \(layout.isFlexible(k) ? "stretches" : column.width.map { "\(Int($0)) pt" } ?? "default width")")
                    .font(ui.label).foregroundStyle(ui.theme.colors.textMuted).frame(height: 22)
                ForEach(column.panes, id: \.self) { p in
                    ElementRow(store: store, ui: ui, e: p.element, indent: 12, hidden: layout.hidden.contains(p))
                }
            }
            ui.note("Drag a pane by its grip onto the grid to move it; drag its edge to resize.")
            ForEach(CustomElement.groups, id: \.self) { g in
                ui.section(g, id: "group-\(g)")
                ForEach(CustomElement.allCases.filter { $0.group == g && !CustomElement.panes.contains($0) }, id: \.self) { e in
                    ElementRow(store: store, ui: ui, e: e, indent: 0, hidden: nil)
                }
            }
        }
    }
}

/// One element: its name, a dot when customized, the eye to hide or show it.
private struct ElementRow: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let indent: Double
    /// Panes pass whether the layout hides them; other parts use their own override.
    let hidden: Bool?

    var body: some View {
        let selected = store.engine.isSelected(e.rawValue)
        let c = store.customization(e)
        let isHidden = hidden ?? c.isHidden
        let customized = !store.style(e).isEmpty || !c.isDefault
        HStack(spacing: 6) {
            Text(e.label).font(ui.field).foregroundStyle(isHidden ? ui.theme.colors.textMuted : ui.theme.colors.textPrimary).lineLimit(1)
            if customized { ui.theme.colors.accent.frame(width: 5, height: 5) }
            Spacer()
            Text(isHidden ? "\u{F0209}" : "\u{F0208}").font(ui.fonts.iconSmall)
                .foregroundStyle(isHidden ? ui.theme.colors.textMuted : ui.theme.colors.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .onTapGesture { if isHidden { store.unhide(e) } else { store.hide(e) } }
                .help(isHidden ? "Show" : "Hide")
                .accessibilityIdentifier("show-\(e.rawValue)")
        }
        .padding(EdgeInsets(top: 0, leading: indent + 8, bottom: 0, trailing: 2))
        .frame(height: 26)
        .background(selected ? ui.theme.colors.accent.opacity(0.16) : Color(white: 0, opacity: 0.0001))
        .overlay(HStack(spacing: 0) { (selected ? ui.theme.colors.accent : .clear).frame(width: 2); Spacer() })
        .contentShape(Rectangle())
        .onClick { click in store.engine.select(e.rawValue, modifiers: click.modifiers) }
        .accessibilityIdentifier("layer-\(e.rawValue)")
    }
}

// MARK: Theme

/// The theme creator: edits `AppTheme` live (the window is the preview), one undo step per edit.
/// Each section is its own view compared on the fields it shows, so a slider step re-evaluates
/// only its section.
/// The Theme popover: presets and saved themes with the swatches; the accent, the backdrop and
/// the glass (what most looks need); "All colours" opens surfaces, text and shape beside them.
struct ThemePopover: View {
    let themes: ThemeManager
    let ui: InspectorUI
    @State private var everything = false

    var body: some View {
        let t = themes.theme
        let accent = ui.theme.colors.accent
        ScrollView { columns(t, accent) }.frame(height: 560)
    }

    @ViewBuilder private func columns(_ t: AppTheme, _ accent: Color) -> some View {
        HStack(alignment: .top, spacing: 0) {
            PopoverColumn(ui: ui) {
                ThemeLibraryCard(themes: themes, ui: ui)
                ThemeSwatches(theme: t)
                    .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                if let palette = themes.coverPalette {
                    CoverPaletteRow(palette: palette, ui: ui)
                        .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                }
                ui.button(everything ? "Fewer Colours" : "All Colours…") { withAnimation(.easeOut(duration: 0.15)) { everything.toggle() } }
                    .padding(EdgeInsets(top: 16, leading: 0, bottom: 0, trailing: 0))
            }
            ui.theme.colors.textPrimary.opacity(0.08).frame(width: 1).frame(maxHeight: .infinity)
            PopoverColumn(ui: ui) {
                ThemeSection(part: .accent, t: t, accent: accent, themes: themes, ui: ui)
                ThemeSection(part: .backdrop, t: t, accent: accent, themes: themes, ui: ui)
                ThemeSection(part: .glass, t: t, accent: accent, themes: themes, ui: ui)
            }
            if everything {
                ui.theme.colors.textPrimary.opacity(0.08).frame(width: 1).frame(maxHeight: .infinity)
                PopoverColumn(ui: ui) {
                    ThemeSection(part: .surfaces, t: t, accent: accent, themes: themes, ui: ui)
                    ThemeSection(part: .text, t: t, accent: accent, themes: themes, ui: ui)
                    ThemeSection(part: .shape, t: t, accent: accent, themes: themes, ui: ui)
                }
            }
        }
    }
}

private struct ThemeSection: View, Equatable {
    enum Part: CaseIterable { case accent, backdrop, glass, surfaces, text, shape }
    let part: Part
    let t: AppTheme
    /// The studio's own accent (its toggles and buttons), so a change of it redraws the section.
    let accent: Color
    let themes: ThemeManager
    let ui: InspectorUI

    nonisolated static func == (a: ThemeSection, b: ThemeSection) -> Bool {
        guard a.part == b.part, a.accent == b.accent else { return false }
        let x = a.t, y = b.t
        switch a.part {
        case .accent: return x.accentMode == y.accentMode && x.colors.accent == y.colors.accent && x.colors.accentText == y.colors.accentText
            && x.glass.coverTint == y.glass.coverTint
        case .backdrop: return x.backdrop == y.backdrop && x.colors.background == y.colors.background && x.glass.backdropBlur == y.glass.backdropBlur
            && x.glass.backdropVeil == y.glass.backdropVeil && x.glass.backdropSaturation == y.glass.backdropSaturation
        case .glass: return x.glass.panelOpacity == y.glass.panelOpacity && x.glass.contentOpacity == y.glass.contentOpacity
            && x.glass.topHighlight == y.glass.topHighlight
        case .surfaces: return x.colors.surface == y.colors.surface && x.colors.surfaceElevated == y.colors.surfaceElevated && x.colors.line == y.colors.line
            && x.colors.tick == y.colors.tick && x.colors.rowAlt == y.colors.rowAlt && x.colors.hover == y.colors.hover
            && x.colors.selectionOpacity == y.colors.selectionOpacity
        case .text: return x.colors.textPrimary == y.colors.textPrimary && x.colors.textSecondary == y.colors.textSecondary
            && x.colors.textMuted == y.colors.textMuted && x.colors.textDisabled == y.colors.textDisabled
        case .shape: return x.lineWidth == y.lineWidth && x.radius == y.radius
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch part {
            case .accent: accentRows
            case .backdrop: backdropRows
            case .glass: glassRows
            case .surfaces: surfaceRows
            case .text: textRows
            case .shape: shapeRows
            }
        }
    }

    @ViewBuilder private var accentRows: some View {
        ui.section("accent", id: "theme-accent")
        ui.row("source") {
            ui.segments([(AppTheme.AccentMode.cover, "from the cover"), (.fixed, "fixed")], selected: t.accentMode) { m in themes.edit { $0.accentMode = m } }
        }
        ui.row(t.accentMode == .cover ? "accent until a cover plays" : "accent") { color(\.colors.accent, "accent") }
        ui.row("text on accent") { color(\.colors.accentText, "accent-text") }
        ui.row("cover tint") { slider(\.glass.coverTint, 0...1, "tint", step: 0.05, text: ui.percent(t.glass.coverTint)) }
        ui.note(t.accentMode == .cover
                ? "From the cover: the accent, surfaces, lines and text tones all derive from the cover's main colour; the tint sets how strongly they colour the window."
                : "A fixed theme uses its own colours; the tint adds the accent to the glass.")
    }

    @ViewBuilder private var backdropRows: some View {
        ui.section("backdrop", id: "theme-backdrop")
        ui.row("behind the panes") {
            ui.segments([(AppTheme.BackdropMode.art, "cover art"), (.solid, "solid")], selected: t.backdrop) { m in themes.edit { $0.backdrop = m } }
        }
        ui.row("background") { color(\.colors.background, "background") }
        if t.backdrop == .art {
            ui.row("blur") { slider(\.glass.backdropBlur, 0...20, "blur", step: 0.5, text: Format.decimal(t.glass.backdropBlur, places: 1)) }
            ui.row("brightness") {
                ui.slider(1 - t.glass.backdropVeil, 0...1, text: ui.percent(1 - t.glass.backdropVeil), id: "theme-brightness",
                          { v in themes.edit(coalesce: "brightness") { $0.glass.backdropVeil = ((1 - v) * 100).rounded() / 100 } },
                          ended: { themes.endGesture() })
            }
            ui.row("saturation") { slider(\.glass.backdropSaturation, 0...1.5, "saturation", text: ui.percent(t.glass.backdropSaturation)) }
        }
    }

    @ViewBuilder private var glassRows: some View {
        ui.section("glass", id: "theme-glass")
        ui.row("panels") { slider(\.glass.panelOpacity, 0...1, "panel-opacity", text: ui.percent(t.glass.panelOpacity)) }
        ui.row("library") { slider(\.glass.contentOpacity, 0...1, "content-opacity", text: ui.percent(t.glass.contentOpacity)) }
    }

    @ViewBuilder private var surfaceRows: some View {
        ui.section("surfaces", id: "theme-surfaces")
        ui.row("fields and buttons") { color(\.colors.surface, "surface") }
        ui.row("menus and popovers") { color(\.colors.surfaceElevated, "raised") }
        ui.row("lines") { color(\.colors.line, "line") }
        ui.row("alternate rows") { color(\.colors.rowAlt, "row-alt") }
        ui.row("hover") { color(\.colors.hover, "hover") }
        ui.row("selection strength") { slider(\.colors.selectionOpacity, 0...0.5, "selection", text: ui.percent(t.colors.selectionOpacity)) }
    }

    @ViewBuilder private var textRows: some View {
        ui.section("text", id: "theme-text")
        ui.row("primary") { color(\.colors.textPrimary, "text-primary") }
        ui.row("secondary") { color(\.colors.textSecondary, "text-secondary") }
        ui.row("muted") { color(\.colors.textMuted, "text-muted") }
        ui.row("disabled") { color(\.colors.textDisabled, "text-disabled") }
    }

    @ViewBuilder private var shapeRows: some View {
        ui.section("shape", id: "theme-shape")
        ui.row("panel lines") {
            ui.segments([(true, "1 px"), (false, "none")], selected: t.lineWidth > 0) { on in themes.edit { $0.lineWidth = on ? 1 : 0 } }
        }
        ui.row("corner radius") { slider(\.radius, 0...6, "radius", step: 1, text: "\(Int(t.radius)) pt") }
    }

    private func color(_ path: WritableKeyPath<AppTheme, ThemeColor>, _ id: String) -> some View {
        ColorField(ui: ui, id: "theme-\(id)", value: t[keyPath: path].hex, none: "default") { [themes] hex in
            themes.edit { t in
                let design = AppTheme()[keyPath: path]
                t[keyPath: path] = hex.map { ThemeColor($0, alpha: t[keyPath: path].alpha) } ?? design
            }
        }
    }

    private func slider(_ path: WritableKeyPath<AppTheme, Double>, _ range: ClosedRange<Double>, _ id: String, step: Double? = nil,
                        text: String) -> some View {
        ui.slider(t[keyPath: path], range, step: step, text: text, id: "theme-\(id)",
                  { [themes] v in themes.edit(coalesce: id) { $0[keyPath: path] = (v * 100).rounded() / 100 } },
                  ended: { [themes] in themes.endGesture() })
    }
}

/// The active theme's name (rename), the presets and saved themes, Save, Duplicate, Delete.
private struct ThemeLibraryCard: View {
    let themes: ThemeManager
    let ui: InspectorUI
    @State private var name = ""
    @State private var editing = false

    var body: some View {
        let t = themes.theme
        let isSaved = themes.saved.contains { $0.name == t.name }
        let entries: [MenuEntry] = [.header("presets")]
            + AppTheme.presets.map { p in .action(p.name, checked: p == t) { themes.apply(p) } }
            + (themes.saved.isEmpty ? [] : [.divider, .header("your themes")]
                + themes.saved.map { s in .action(s.name, checked: s == t) { themes.apply(s) } })
        VStack(alignment: .leading, spacing: 0) {
            ui.row("theme") {
                if editing {
                    PolymerTextField("Theme name", text: $name) { themes.renameCurrent(name); editing = false }
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("theme-name")
                } else {
                    ui.menu(t.name, note: isSaved ? (themes.saved.first { $0.name == t.name } == t ? "saved" : "edited")
                            : AppTheme.presets.contains(t) ? "preset" : "unsaved",
                            id: "themes", entries)
                }
            }
            HStack(spacing: 6) {
                ui.button("Save", prominent: !isSaved || themes.saved.first { $0.name == t.name } != t) { themes.saveCurrent() }
                ui.button("Duplicate") { themes.duplicateCurrent() }
                ui.button(editing ? "Cancel" : "Rename") { name = t.name; editing.toggle() }
                ui.button("Reset", enabled: t != AppTheme()) { themes.apply(AppTheme()) }
                ui.button("Delete", enabled: isSaved) { themes.deleteSaved(t.name) }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
        }
    }
}

/// The theme's colours side by side: a glance at the palette while the window shows it in use.
private struct ThemeSwatches: View, Equatable {
    let theme: AppTheme

    var body: some View {
        let c = theme.colors
        let swatches = [c.background, c.surface, c.surfaceElevated, c.line, c.textMuted, c.textSecondary, c.textPrimary, c.accent]
        HStack(spacing: 2) {
            ForEach(0..<swatches.count) { i in
                swatches[i].color.frame(maxWidth: .infinity).frame(height: 18)
            }
        }
        .border(Color(hex: 0x333333))
        .accessibilityIdentifier("theme-swatches")
    }
}

/// The palette derived from the playing cover (or the library's first cover when idle): the
/// surfaces, lines, text tones and accent that "From Cover" uses, shown live beside the theme.
private struct CoverPaletteRow: View, Equatable {
    let palette: CoverPalette
    let ui: InspectorUI

    nonisolated static func == (a: CoverPaletteRow, b: CoverPaletteRow) -> Bool {
        a.palette == b.palette && a.ui.theme == b.ui.theme
    }

    var body: some View {
        let swatches = [palette.background, palette.surface, palette.surfaceElevated, palette.glass,
                        palette.line, palette.textSecondary, palette.textPrimary, palette.accent]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("from the cover").font(ui.label).foregroundStyle(ui.theme.colors.textMuted)
                Spacer()
                Text("#" + Format.hex(UInt64(palette.dominantHex), width: 6))
                    .font(ui.label).foregroundStyle(ui.theme.colors.textMuted)
            }
            HStack(spacing: 2) {
                ForEach(0..<swatches.count) { i in
                    swatches[i].frame(maxWidth: .infinity).frame(height: 14)
                }
            }
            .border(Color(hex: 0x333333))
            .accessibilityIdentifier("cover-palette")
        }
    }
}

// MARK: Window

/// The window's type and spacing. Buttons, window buttons, icons and the track table live in
/// Settings (one home each); a link opens them there.
struct WindowTab: View {
    let store: CustomizeStore
    let ui: InspectorUI
    @Environment(\.appUI) private var app

    var body: some View {
        let t = store.tokens
        PopoverColumn(ui: ui) {
            ui.section("presets", id: "presets")
            HStack(spacing: 6) {
                ForEach(TokenPreset.allCases, id: \.self) { p in
                    ui.button(p.title, prominent: p.tokens(t) == t) { store.setTokens { $0 = p.tokens($0) } }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))

            ui.section("type", id: "tokens-type", reset: ui.when(t.textScale != 1 || t.typeface != nil) { store.setTokens { $0.textScale = 1; $0.typeface = nil } })
            ui.row("typeface") {
                ui.menu((t.typeface ?? .plexSans).label, note: (t.typeface ?? .plexSans).isMono ? "mono" : "sans", id: "typeface",
                        ui.fontEntries(t.typeface) { f in store.setTokens { $0.typeface = f } })
            }
            ui.row("text scale") {
                ui.slider(t.textScale, DesignTokens.textScaleRange, text: ui.percent(t.textScale), id: "text-scale",
                          { v in store.setTokens(coalesce: "text-scale") { $0.textScale = (v * 100).rounded() / 100 } }, ended: { store.engine.endGesture() })
            }
        }
        ui.theme.colors.textPrimary.opacity(0.08).frame(width: 1).frame(maxHeight: .infinity)
        PopoverColumn(ui: ui) {
            ui.section("panes", id: "tokens-grid", reset: ui.when(t.gap != DesignTokens().gap) { store.setTokens { $0.gap = DesignTokens().gap } })
            ui.row("gap between panes") {
                ui.slider(t.gap, DesignTokens.gapRange, step: 1, text: "\(Int(t.gap)) pt", id: "gap",
                          { v in store.setTokens(coalesce: "gap") { $0.gap = v.rounded() } }, ended: { store.engine.endGesture() })
            }
            ui.row("arrangement") {
                ui.button("Reset Pane Layout", enabled: store.layout != .standard) { store.setLayout(nil) }
            }
            ui.note("Drag a pane by its grip to move it; drag its edge to resize. Accent, glass and lines are in Theme.")
            ui.section("elsewhere", id: "elsewhere")
            ui.note("Buttons, window buttons and icons are in Settings → Appearance; the track table's density, lines and rows in Settings → Library Table.")
            HStack(spacing: 6) {
                ui.button("Appearance…") { app?.openSettings(.appearance) }
                ui.button("Library Table…") { app?.openSettings(.table) }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
        }
    }
}

extension ButtonContent {
    var shortLabel: String {
        switch self {
        case .iconAndText: "both"
        default: rawValue
        }
    }
}

/// Starting points for the window's tokens.
enum TokenPreset: CaseIterable, Sendable {
    case standard, compact, large

    var title: String {
        switch self {
        case .standard: "Standard"
        case .compact: "Compact"
        case .large: "Large"
        }
    }

    /// `t` with this preset's values (the accent and typeface stay).
    func tokens(_ t: DesignTokens) -> DesignTokens {
        var n = DesignTokens()
        n.accent = t.accent
        n.typeface = t.typeface
        switch self {
        case .standard: break
        case .compact: n.gap = 2; n.textScale = 0.9
        case .large: n.gap = 10; n.textScale = 1.2
        }
        return n
    }
}

// MARK: Files

/// Workspaces, style and theme files, reset everything.
struct FilesTab: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let ui: InspectorUI
    @State private var name = ""
    @State private var message: String? = nil

    var body: some View {
        PopoverColumn(ui: ui) {
            ui.section("looks", id: "workspaces")
            ui.note("A look keeps the pane layout, type, spacing and every part's style. The theme is saved on its own, in Theme.")
            HStack(spacing: 8) {
                PolymerTextField("Name this look", text: $name) { save() }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("workspace-name")
                ui.button("Save", enabled: !name.trimmingSpaces.isEmpty, prominent: true) { save() }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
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
        }
        ui.theme.colors.textPrimary.opacity(0.08).frame(width: 1).frame(maxHeight: .infinity)
        PopoverColumn(ui: ui) {
            ui.section("styles", id: "style-files")
            ui.note("Every style, the layout, tokens and workspaces as JSON. i2s and meimei files import.")
            HStack(spacing: 8) {
                ui.button("Export…") {
                    Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Styles", suggestedName: "i2s-styles.json")) { path in
                        guard let path else { return }
                        message = store.exportFile(path) ? "Styles exported." : "Could not write \(Path.fileName(path))."
                    }
                }
                ui.button("Import…") {
                    Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Styles", filters: [FileTypeFilter("JSON", extensions: ["json"])])) { paths in
                        guard let path = paths.first else { return }
                        message = store.importFile(path) ?? "Styles imported."
                    }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))

            ui.section("theme", id: "theme-files")
            ui.note("The active theme as JSON; importing makes it active (a theme.json adds its saved themes).")
            HStack(spacing: 8) {
                ui.button("Export…") {
                    Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Theme", suggestedName: "\(themes.theme.name).json")) { path in
                        guard let path else { return }
                        message = (try? Platform.files.writeAtomically(Array(themes.exportJSON().pretty.utf8), to: path)) != nil
                            ? "Theme exported." : "Could not write \(Path.fileName(path))."
                    }
                }
                ui.button("Import…") {
                    Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Theme", filters: [FileTypeFilter("JSON", extensions: ["json"])])) { paths in
                        guard let path = paths.first else { return }
                        guard let bytes = try? Platform.files.read(path), let json = try? JSON.parse(bytes) else {
                            message = "\(Path.fileName(path)) is not JSON."
                            return
                        }
                        message = themes.importJSON(json) ?? "Theme imported."
                    }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            if let message {
                Text(message).font(ui.label).foregroundStyle(ui.theme.colors.textSecondary)
                    .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            }
        }
        ui.theme.colors.textPrimary.opacity(0.08).frame(width: 1).frame(maxHeight: .infinity)
        PopoverColumn(ui: ui) {
            ui.section("everything", id: "everything")
            ui.button("Reset All Styles and Layout", enabled: !store.engine.document.isEmpty) { store.resetAll() }
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            ui.note("Undo brings them back. The theme stays; pick the i2s preset on the Theme tab for the design's.")
        }
    }

    private func save() {
        store.saveWorkspace(name)
        name = ""
    }
}
