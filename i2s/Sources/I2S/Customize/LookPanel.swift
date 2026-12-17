// The Look panel: Customize's one place, a column docked at the window's right edge. The window
// moves over to make room, so the panel never covers what it edits.
//
// Three levels, the same place every time:
//   Everything: looks (whole themes, drawn from their own colours), then the dials (colour, type,
//     density, surface, layout), each shown as pictures of the result.
//   A part: clicking any part of the window narrows the panel to it (its weight, colour, size,
//     its own preferences); "‹ Customize" steps back up.
//   Fine-tune: at both levels, a fold with every raw control (theme colours, glass, buttons,
//     window buttons, icons, saved setups and files; a part's spacing, lines, fill, padding).
// The quick bar on the selected part (QuickBar.swift) holds the few edits made most often.
import Polymer

struct LookPanel: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let fonts: UIFonts
    @Environment(\.theme) private var theme
    @State private var folds: Set<String> = []

    static let width = 280.0
    /// The slider beside a label and a value: the width minus the insets, label column and value.
    static let sliderWidth = width - 2 * InspectorUI.inset - InspectorUI.labelWidth - 8 - 8 - InspectorUI.valueWidth
    /// The title strip's height, so the panel's header lines up with it.
    static let headerHeight = 46.0

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        let c = theme.colors
        VStack(spacing: 0) {
            header(ui)
            ui.hairline.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let e = store.primary {
                        PartLevel(store: store, settings: settings, ui: ui, e: e, fold: fold)
                    } else {
                        EverythingLevel(store: store, themes: themes, settings: settings, ui: ui, fold: fold)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: InspectorUI.inset, bottom: 20, trailing: InspectorUI.inset))
                .frame(width: Self.width, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(ZStack {
            BackdropBlur(radius: theme.glass.blurRadius)
            theme.glass.tint
        })
        .overlay(c.textPrimary.opacity(0.12).frame(width: 1).frame(maxHeight: .infinity)
            .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false))
        // The panel is Customize's tool, not a part of the window to style: its controls take clicks.
        .environment(\.customizeState, nil)
        .accessibilityIdentifier("look-panel")
    }

    /// Open-or-closed for a fold, kept while the panel is open.
    private func fold(_ id: String) -> Binding<Bool> {
        Binding(get: { folds.contains(id) }, set: { on in if on { folds.insert(id) } else { folds.remove(id) } })
    }

    private func header(_ ui: InspectorUI) -> some View {
        let c = theme.colors
        return ZStack {
            WindowDragArea { Color(white: 0, opacity: 0.0001).frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack(spacing: 2) {
                if store.primary != nil {
                    HStack(spacing: 2) {
                        Text(TweakIcon.chevronLeft).font(ui.icon)
                        Text("Customize").font(ui.text)
                    }
                    .foregroundStyle(c.textSecondary)
                    .frame(width: 96, height: 24, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { store.engine.clearSelection() }
                    .help("Back to everything (esc)")
                    .accessibilityIdentifier("look-back")
                } else {
                    Text("Customize").font(Font(Fonts.face("IBMPlexSans-Bold.otf"), size: 13, fallbacks: Fonts.fallbacks))
                        .foregroundStyle(c.textPrimary)
                        .accessibilityIdentifier("look-title")
                }
                Spacer(minLength: 0)
                square(ui, TweakIcon.undo, "Undo (⌘Z)", enabled: store.canUndoAll, id: "customize-undo") { store.undoAll() }
                square(ui, TweakIcon.redo, "Redo (⇧⌘Z)", enabled: store.canRedoAll, id: "customize-redo") { store.redoAll() }
                Button { store.isCustomizing = false } label: {
                    Text("Done").font(ui.text).foregroundStyle(c.accentText)
                        .frame(width: 58, height: 24).background(c.accent)
                }
                .help("Finish customizing (esc)")
                .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0))
                .accessibilityIdentifier("customize-done")
            }
            .padding(EdgeInsets(top: 0, leading: InspectorUI.inset, bottom: 0, trailing: InspectorUI.inset))
        }
        .frame(height: Self.headerHeight - 1)
    }

    private func square(_ ui: InspectorUI, _ glyph: String, _ help: String, enabled: Bool, id: String,
                        _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(glyph).font(ui.icon).foregroundStyle(enabled ? theme.colors.textSecondary : theme.colors.textMuted.opacity(0.45))
                .frame(width: 26, height: 24)
        }
        .disabled(!enabled)
        .help(help)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Everything

private struct EverythingLevel: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI
    let fold: (String) -> Binding<Bool>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PolymerTextField("Search parts", text: Binding(get: { store.search }, set: { store.search = $0 })) {
                if let first = CustomElement.search(store.search).first { store.reveal(first) }
            }
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            .accessibilityIdentifier("studio-search")
            if !store.search.trimmingSpaces.isEmpty {
                SearchResults(store: store, ui: ui)
            } else {
                LookSection(themes: themes, ui: ui)
                ColourSection(themes: themes, ui: ui)
                TypeSection(store: store, ui: ui)
                DensitySection(settings: settings, ui: ui)
                SurfaceSection(themes: themes, ui: ui)
                LayoutSection(store: store, ui: ui)
                Fold(ui: ui, title: "All parts", id: "parts", open: fold("parts")) {
                    ElementsList(store: store, ui: ui)
                }
                .padding(EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0))
                Fold(ui: ui, title: "Fine-tune", id: "fine", open: fold("fine")) {
                    Fold(ui: ui, title: "Colours and glass", id: "fine-colours", open: fold("fine-colours"), level: 1) {
                        ThemeColours(themes: themes, ui: ui)
                    }
                    Fold(ui: ui, title: "Buttons", id: "fine-buttons", open: fold("fine-buttons"), level: 1) {
                        ButtonsEditor(settings: settings, ui: ui)
                    }
                    Fold(ui: ui, title: "Window buttons", id: "fine-window", open: fold("fine-window"), level: 1) {
                        WindowButtonsEditor(settings: settings, ui: ui)
                    }
                    Fold(ui: ui, title: "Icons", id: "fine-icons", open: fold("fine-icons"), level: 1) {
                        IconsEditor(settings: settings, ui: ui)
                    }
                    Fold(ui: ui, title: "Setups and files", id: "fine-files", open: fold("fine-files"), level: 1) {
                        FilesTab(store: store, themes: themes, ui: ui)
                    }
                }
            }
        }
    }
}

/// Whole looks: the presets and the user's own, each drawn in its colours; a menu to save,
/// rename, delete, export and import.
private struct LookSection: View {
    let themes: ThemeManager
    let ui: InspectorUI
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        let t = themes.theme
        let c = ui.theme.colors
        let looks = AppTheme.presets + themes.saved
        let known = looks.contains(t)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Look").font(ui.caption).foregroundStyle(c.textPrimary)
                Spacer(minLength: 0)
                Text(known ? t.name : "\(t.name), edited").font(ui.value).foregroundStyle(c.textMuted).lineLimit(1)
                    .accessibilityIdentifier("look-name")
                Text(TweakIcon.more).font(ui.smallIcon).foregroundStyle(c.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .studioPopover(menu: true) { PolymerMenuPanel(menu(t), width: 210) }
                    .help("Save, rename, export")
                    .accessibilityIdentifier("look-menu")
            }
            .frame(height: 24)
            .padding(EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 0))
            if renaming {
                PolymerTextField("Look name", text: $name) { themes.renameCurrent(name); renaming = false }
                    .frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                    .accessibilityIdentifier("look-rename")
            }
            ui.tiles {
                ForEach(0..<looks.count) { i in
                    let look = looks[i]
                    PictureTile(ui: ui, title: look.name, on: look == t, id: "look-\(Self.slug(look.name))", height: 46,
                                action: { themes.apply(look) }) {
                        LookThumb(t: look)
                    }
                }
            }
        }
    }

    static func slug(_ s: String) -> String { s.idSlug }

    private func menu(_ t: AppTheme) -> [MenuEntry] {
        let isPreset = AppTheme.presets.contains { $0.name == t.name }
        let saved = themes.saved.first { $0.name == t.name }
        var out: [MenuEntry] = []
        if !isPreset { out.append(.action(saved == nil ? "Save Look" : "Save Changes") { themes.saveCurrent() }) }
        out.append(.action("Save as New Look") { themes.duplicateCurrent() })
        if !isPreset { out.append(.action("Rename…") { name = t.name; renaming = true }) }
        if saved != nil { out.append(.action("Delete Look", destructive: true) { themes.deleteSaved(t.name) }) }
        out.append(.divider)
        out.append(.action("Export…") {
            Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Look", suggestedName: "\(t.name).json")) { path in
                guard let path else { return }
                _ = try? Platform.files.writeAtomically(Array(themes.exportJSON().pretty.utf8), to: path)
            }
        })
        out.append(.action("Import…") {
            Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Look", filters: [FileTypeFilter("JSON", extensions: ["json"])])) { paths in
                guard let path = paths.first, let bytes = try? Platform.files.read(path), let json = try? JSON.parse(bytes) else { return }
                _ = themes.importJSON(json)
            }
        })
        return out
    }
}

/// The accent: from the playing cover, a fixed colour, or any colour.
private struct ColourSection: View {
    let themes: ThemeManager
    let ui: InspectorUI

    static let palette: [UInt32] = [0x7961DE, 0x4F7CFF, 0x2FB5A8, 0x5BBF4A, 0xE3B341, 0xE5793A, 0xE0475B, 0xD8D8D8]

    var body: some View {
        let t = themes.theme
        let c = ui.theme.colors
        let fixed = t.accentMode == .fixed
        let custom = fixed && !Self.palette.contains(t.colors.accent.hex)
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Colour", id: "colour")
            HStack(spacing: 2) {
                ZStack {
                    Swatch(fill: themes.coverAccent ?? t.colors.accent.color, on: !fixed, ring: c.textPrimary, size: 16)
                    Text(TweakIcon.image).font(Font(ui.fonts.iconSmall.face, size: 10)).foregroundStyle(Color(white: 1, opacity: 0.9))
                }
                .contentShape(Rectangle())
                .onTapGesture { themes.edit { $0.accentMode = .cover } }
                .help("From the playing cover")
                .accessibilityIdentifier("accent-cover")
                c.textPrimary.opacity(0.12).frame(width: 1, height: 16).padding(horizontal: 3)
                ForEach(0..<Self.palette.count) { i in
                    let v = Self.palette[i]
                    Swatch(fill: Color(hex: v), on: fixed && t.colors.accent.hex == v, ring: c.textPrimary, size: 16)
                        .onTapGesture { pick(v) }
                        .help(ColorField.hexString(v))
                        .accessibilityIdentifier("accent-\(ColorField.hexString(v))")
                }
                ZStack {
                    if custom {
                        Swatch(fill: t.colors.accent.color, on: true, ring: c.textPrimary, size: 16)
                    } else {
                        Text(TweakIcon.plus).font(ui.smallIcon).foregroundStyle(c.textSecondary).frame(width: 22, height: 22)
                    }
                }
                .contentShape(Rectangle())
                .studioPopover {
                    PopoverColumn(ui: ui) {
                        ColorField(ui: ui, id: "accent-any", value: fixed ? t.colors.accent.hex : nil, none: "From cover", startOpen: true) { v in
                            if let v { pick(v) } else { themes.edit { $0.accentMode = .cover } }
                        }
                        .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                    }
                }
                .help("Any colour")
                .accessibilityIdentifier("accent-custom")
            }
            .frame(height: 30)
        }
    }

    private func pick(_ v: UInt32) {
        themes.edit {
            $0.accentMode = .fixed
            $0.colors.accent = ThemeColor(v)
            $0.colors.accentText = ThemeColor(LookArt.textOn(v))
        }
    }
}

extension AppFontFamily {
    /// A name that fits a tile.
    var shortLabel: String {
        switch self {
        case .plexSans: "Plex Sans"
        case .jetBrainsMono: "JetBrains"
        case .monaspiceNeon: "Monaspice"
        default: label
        }
    }

    /// The families offered as tiles; the rest are one menu away.
    static let featured: [AppFontFamily] = [.plexSans, .inter, .geist, .spaceGrotesk, .geistMono, .jetBrainsMono]
}

/// The window's typeface and text size.
private struct TypeSection: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let t = store.tokens
        let current = t.typeface ?? .plexSans
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Type", id: "type-dial", reset: ui.when(t.typeface != nil || t.textScale != 1) {
                store.setTokens { $0.typeface = nil; $0.textScale = 1 }
            })
            ui.tiles {
                ForEach(AppFontFamily.featured, id: \.self) { f in
                    PictureTile(ui: ui, title: f.shortLabel, on: current == f, id: "typeface-\(f.rawValue)",
                                action: { store.setTokens { $0.typeface = f == .plexSans ? nil : f } }) {
                        Text("Aa").font(Font(Fonts.face(f, .regular), size: 21, fallbacks: Fonts.fallbacks)).foregroundStyle(c.textPrimary)
                    }
                }
            }
            ui.prop("Typeface") {
                MenuField(ui: ui, id: "typeface-menu") {
                    Text(current.shortLabel).font(Font(Fonts.face(current, .regular), size: 12, fallbacks: Fonts.fallbacks))
                        .foregroundStyle(c.textPrimary)
                } menu: {
                    FontList(ui: ui, current: t.typeface, base: .plexSans, id: "typeface", offersDefault: false) { f in
                        store.setTokens { $0.typeface = f == .plexSans ? nil : f }
                    }
                    .frame(width: 220).padding(4)
                }
            }
            ui.prop("Text size") {
                let range = DesignTokens.textScaleRange
                StepField(ui: ui, text: ui.percent(t.textScale), id: "text-scale",
                          canDown: t.textScale > range.lowerBound + 0.001, canUp: t.textScale < range.upperBound - 0.001,
                          down: { store.setTokens { $0.textScale = max(range.lowerBound, (($0.textScale - 0.05) * 100).rounded() / 100) } },
                          up: { store.setTokens { $0.textScale = min(range.upperBound, (($0.textScale + 0.05) * 100).rounded() / 100) } })
            }
        }
    }
}

/// How tightly rows and bars sit.
private struct DensitySection: View {
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        let d = settings.data.density
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Density", id: "density-dial")
            ui.tiles {
                ForEach(LayoutDensity.allCases, id: \.self) { x in
                    PictureTile(ui: ui, title: x.label, on: d == x, id: "density-\(x.rawValue)", height: 36,
                                action: { settings.data.density = x }) {
                        DensityPicture(density: x, color: ui.theme.colors.textPrimary)
                    }
                }
            }
        }
    }
}

/// What shows behind the panes.
private struct SurfaceSection: View {
    let themes: ThemeManager
    let ui: InspectorUI

    var body: some View {
        let t = themes.theme
        let now = SurfaceChoice.of(t)
        let accent = t.colors.accent.hex
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Surface", id: "surface-dial")
            ui.tiles {
                ForEach(SurfaceChoice.allCases, id: \.self) { s in
                    PictureTile(ui: ui, title: s.title, on: now == s, id: "surface-\(s)", height: 36,
                                action: { themes.edit { s.apply(&$0) } }) {
                        SurfacePicture(choice: s, background: t.colors.background.hex, accent: accent, surface: t.colors.surface.color)
                    }
                }
            }
        }
    }
}

/// Which panes show where, and the space between them. Panes also move by dragging them and
/// resize by dragging their edges.
private struct LayoutSection: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let t = store.tokens
        let now = Arrangement.of(store.layout)
        let gapDefault = DesignTokens().gap
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Layout", id: "layout-dial", help: "Drag a pane to move it; drag the space between panes to resize them.",
                            reset: ui.when(store.layout != .standard || t.gap != gapDefault) {
                                store.setLayout(nil); store.setTokens { $0.gap = gapDefault }
                            })
            ui.tiles {
                ForEach(Arrangement.allCases, id: \.self) { a in
                    PictureTile(ui: ui, title: a.title, on: now == a, id: "arrangement-\(a.rawValue)", height: 40,
                                action: { store.setLayout(a == .standard ? nil : a.layout) }) {
                        ArrangementPicture(layout: a.layout, color: ui.theme.colors.textPrimary)
                    }
                }
            }
            ui.prop("Spacing") {
                let r = DesignTokens.gapRange
                StepField(ui: ui, text: "\(Int(t.gap)) pt", id: "gap",
                          canDown: t.gap > r.lowerBound, canUp: t.gap < r.upperBound,
                          down: { store.setTokens { $0.gap = max(r.lowerBound, $0.gap - 2) } },
                          up: { store.setTokens { $0.gap = min(r.upperBound, $0.gap + 2) } })
            }
        }
    }
}

/// Every theme colour, the backdrop and the glass, as raw controls.
private struct ThemeColours: View {
    let themes: ThemeManager
    let ui: InspectorUI

    var body: some View {
        let t = themes.theme
        let accent = ui.theme.colors.accent
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ThemeSection.Part.allCases, id: \.self) { part in
                ThemeSection(part: part, t: t, accent: accent, themes: themes, ui: ui)
            }
        }
    }
}

// MARK: - A part

private struct PartLevel: View {
    let store: CustomizeStore
    let settings: AppSettings
    let ui: InspectorUI
    let e: CustomElement
    let fold: (String) -> Binding<Bool>
    @Environment(\.appUI) private var app

    var body: some View {
        let s = store.style(e)
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            titleRow
            switch e.kind {
            case .text: textChoices(s)
            case .panel: panelChoices(s)
            case .controls: controlChoices(s)
            }
            sizeRow
            TweakOptions(settings: settings, store: store, ui: ui, e: e)
            Fold(ui: ui, title: "Fine-tune", id: "part-fine", open: fold("part-fine")) {
                TweakContent(store: store, settings: settings, ui: ui, e: e)
            }
            .padding(EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0))
            if let section = TweakOptions.settingsSection(e) {
                ui.hairline.frame(height: 1)
                HStack(spacing: 6) {
                    Text("More in Settings").font(ui.text)
                    Spacer()
                    Text(TweakIcon.settings).font(ui.smallIcon)
                }
                .foregroundStyle(c.textSecondary)
                .frame(height: 36)
                .contentShape(Rectangle())
                .onTapGesture { app?.openSettings(section) }
                .accessibilityIdentifier("tweak-settings")
            }
        }
    }

    private var titleRow: some View {
        let c = ui.theme.colors
        let n = store.selected.count
        let pane = PaneID.allCases.first { $0.element == e }
        let hidden = pane.map { store.layout.hidden.contains($0) } ?? store.customization(e).isHidden
        let changed = !store.style(e).isEmpty || !store.customization(e).isDefault
        return HStack(spacing: 0) {
            Text(TweakIcon.kind(e.kind)).font(ui.icon).foregroundStyle(c.textMuted).frame(width: 20, alignment: .leading)
            Text(n > 1 ? "\(n) parts" : e.label.capitalizedFirst)
                .font(Font(Fonts.face("IBMPlexSans-Bold.otf"), size: 14, fallbacks: Fonts.fallbacks))
                .foregroundStyle(c.textPrimary).lineLimit(1)
                .help(n > 1 ? store.selected.map { $0.label.capitalizedFirst }.joined(separator: ", ") : "")
                .accessibilityIdentifier("tweak-title")
                .layoutPriority(1)
            Spacer(minLength: 6)
            action(TweakIcon.copy, "Copy style", id: "copy") { store.copyStyle(e) }
            action(TweakIcon.paste, "Paste style", id: "paste", enabled: store.clipboard != nil) { store.pasteStyle(to: store.selected) }
            action(hidden ? TweakIcon.eyeOff : TweakIcon.eye, hidden ? "Show" : "Hide", id: "hide") {
                for x in store.selected { if hidden { store.unhide(x) } else { store.hide(x) } }
            }
            action(TweakIcon.reset, "Reset all", id: "reset", enabled: changed) { store.selected.forEach(store.reset) }
        }
        .frame(height: 48)
    }

    private func action(_ glyph: String, _ name: String, id: String, enabled: Bool = true,
                        _ run: @escaping @MainActor () -> Void) -> some View {
        let c = ui.theme.colors
        return Text(glyph).font(ui.smallIcon)
            .foregroundStyle(enabled ? c.textSecondary : c.textMuted.opacity(0.45))
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
            .onTapGesture { if enabled { run() } }
            .help(name)
            .accessibilityIdentifier("tweak-\(id)")
    }

    @ViewBuilder private func textChoices(_ s: ElementStyle) -> some View {
        let c = ui.theme.colors
        let base = store.tokens.typeface ?? .plexSans
        let weight = store.weight(e)
        let design = store.designWeight(e)
        ui.sheetSection("Weight", id: "weight-dial")
        ui.tiles {
            ForEach(TextWeight.allCases, id: \.self) { w in
                PictureTile(ui: ui, title: w.rawValue.capitalizedFirst, on: weight == w, id: "weight-\(w.rawValue)", height: 34,
                            action: { store.edit { $0.weight = w == design ? nil : w } }) {
                    Text("Aa").font(Font(Fonts.face(s.font ?? base, w), size: 19, fallbacks: Fonts.fallbacks)).foregroundStyle(c.textPrimary)
                }
            }
        }
        ui.prop("Colour", help: "Text colours come from the theme, so text stays readable on any cover.") {
            ToneDots(ui: ui, selected: s.tone ?? .primary) { t in store.edit { $0.tone = t == .primary ? nil : t } }
        }
        ui.prop("Align") {
            IconSegments(ui: ui, [(TextAlign.leading, TweakIcon.alignLeft, "Left"), (.center, TweakIcon.alignCenter, "Centre"),
                                  (.trailing, TweakIcon.alignRight, "Right")],
                         selected: s.align ?? .leading, id: "align") { a in store.edit { $0.align = a == .leading ? nil : a } }
        }
    }

    @ViewBuilder private func panelChoices(_ s: ElementStyle) -> some View {
        let c = ui.theme.colors
        let now = PanelFillChoice.of(s)
        ui.sheetSection("Surface", id: "panel-surface")
        ui.tiles {
            ForEach(PanelFillChoice.allCases, id: \.self) { f in
                PictureTile(ui: ui, title: f.title, on: now == f, id: "panel-\(f)", height: 34,
                            action: { store.edit { f.apply(&$0) } }) {
                    ZStack {
                        c.textPrimary.opacity(0.1)
                        f.overlay
                    }
                }
            }
        }
        ui.prop("Outline") {
            IconSegments(ui: ui, [(StyleTone?.none, "Theme", "Theme"), (Optional(StyleTone.primary), "Bright", "Bright"),
                                  (Optional(StyleTone.accent), "Accent", "Accent")],
                         selected: s.border, isText: true, id: "border") { t in store.edit { $0.border = t; if t == nil { $0.borderSides = nil } } }
        }
    }

    @ViewBuilder private func controlChoices(_ s: ElementStyle) -> some View {
        ui.sheetSection("Appearance", id: "control-look")
        ui.prop("Colour") {
            IconSegments(ui: ui, [(false, "Theme", "Theme"), (true, "Accent", "Accent")], selected: s.tone == .accent, isText: true,
                         id: "control-colour") { on in store.edit { $0.tone = on ? .accent : nil } }
        }
    }

    private var sizeRow: some View {
        let scale = store.customization(e).scale
        let lo = ElementCustomization.minScale, hi = ElementCustomization.maxScale
        return ui.prop("Size") {
            StepField(ui: ui, text: ui.percent(scale), id: "scale", canDown: scale > lo + 0.001, canUp: scale < hi - 0.001,
                      down: { store.place { $0.scale = max(lo, (($0.scale - 0.05) * 100).rounded() / 100) } },
                      up: { store.place { $0.scale = min(hi, (($0.scale + 0.05) * 100).rounded() / 100) } })
        }
    }
}

/// A pane's fill, as three looks.
enum PanelFillChoice: CaseIterable {
    case glass, darker, lighter

    var title: String {
        switch self {
        case .glass: "Glass"
        case .darker: "Darker"
        case .lighter: "Lighter"
        }
    }

    static func of(_ s: ElementStyle) -> PanelFillChoice? {
        switch s.fill {
        case nil: .glass
        case 0x000000?: .darker
        case 0xFFFFFF?: .lighter
        default: nil
        }
    }

    func apply(_ s: inout ElementStyle) {
        switch self {
        case .glass: s.fill = nil; s.fillOpacity = nil
        case .darker: s.fill = 0x000000; s.fillOpacity = 0.3
        case .lighter: s.fill = 0xFFFFFF; s.fillOpacity = 0.06
        }
    }

    var overlay: Color {
        switch self {
        case .glass: Color.clear
        case .darker: Color(white: 0, opacity: 0.45)
        case .lighter: Color(white: 1, opacity: 0.12)
        }
    }
}

extension String {
    /// Lowercased with spaces as hyphens, for accessibility identifiers ("Window buttons" -> "window-buttons").
    var idSlug: String { String(lowercased().map { $0 == " " ? "-" : $0 }) }
}
