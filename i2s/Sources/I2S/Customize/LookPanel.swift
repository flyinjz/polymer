// Customize's panel: one column docked at the window's right edge. The window moves over to make
// room, so the panel never covers what it edits.
//
// A labelled rail holds every section, each one click away and nothing folded: whole themes and
// their flavors, then what they are made of (color, type, shape, layout), the player, the library
// and the controls, every part of the window, and saved setups. Clicking a part of the window
// narrows the panel to that part; the back arrow or the rail steps out again.
// The quick bar on the selected part (QuickBar.swift) holds the few edits made most often.
import Polymer

struct LookPanel: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    static let railWidth = 68.0
    static let contentWidth = 292.0
    static let width = railWidth + contentWidth
    /// The slider beside a label and a value: the width minus the insets, label column and value.
    static let sliderWidth = contentWidth - 2 * InspectorUI.inset - InspectorUI.labelWidth - 8 - 8 - InspectorUI.valueWidth
    /// The title strip's height, so the panel's header lines up with it.
    static let headerHeight = 46.0

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        let c = theme.colors
        VStack(spacing: 0) {
            LookPanelHeader(store: store, ui: ui, hasPart: store.primary != nil, canUndo: store.canUndoAll, canRedo: store.canRedoAll)
            ui.hairline.frame(height: 1)
            HStack(spacing: 0) {
                PanelRail(store: store, ui: ui)
                ui.hairline.frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let e = store.primary {
                            PartLevel(store: store, settings: settings, ui: ui, e: e)
                        } else {
                            SectionPage(store: store, themes: themes, settings: settings, ui: ui)
                        }
                    }
                    .padding(EdgeInsets(top: 0, leading: InspectorUI.inset, bottom: 24, trailing: InspectorUI.inset))
                    .frame(width: Self.contentWidth - 1, alignment: .topLeading)
                }
                .frame(maxHeight: .infinity)
                .id(store.primary == nil ? store.shownTab.rawValue : "part")
            }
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

}

// MARK: - Sections

/// Every section, its icon over its name.
private struct PanelRail: View {
    let store: CustomizeStore
    let ui: InspectorUI

    var body: some View {
        let shown: InspectorTab = store.primary == nil ? store.shownTab : .parts
        ScrollView {
            VStack(spacing: 2) {
                ForEach(InspectorTab.allCases, id: \.self) { tab in
                    RailItem(tab: tab, on: tab == shown, ui: ui) {
                        store.engine.clearSelection()
                        store.search = ""
                        store.tab = tab
                    }
                }
            }
            .padding(6)
        }
        .frame(width: LookPanel.railWidth)
        .frame(maxHeight: .infinity)
    }
}

private struct RailItem: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.tab == b.tab && a.on == b.on && a.ui == b.ui }
    let tab: InspectorTab
    let on: Bool
    let ui: InspectorUI
    let action: @MainActor () -> Void
    @State private var hovered = false

    var body: some View {
        let c = ui.theme.colors
        VStack(spacing: 4) {
            Text(tab.icon).font(Font(ui.fonts.iconSmall.face, size: 17)).foregroundStyle(on ? c.accent : c.textSecondary)
            Text(tab.title).font(Font(ui.value.face, size: 10.5, fallbacks: Fonts.fallbacks))
                .foregroundStyle(on ? c.textPrimary : c.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity).frame(height: 48)
        .box(c.textPrimary.opacity(on ? 0.1 : hovered ? 0.05 : 0.0001))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { action() }
        .accessibilityIdentifier("tab-\(tab.rawValue)")
    }
}

private struct SectionPage: View {
    let store: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch store.shownTab {
            case .themes: LookSection(themes: themes, settings: settings, ui: ui)
            case .color: ColorSection(themes: themes, ui: ui)
            case .type:
                TypeSection(store: store, ui: ui)
                HeadingSection(settings: settings, ui: ui)
            case .shape:
                ThemeControls(parts: [.shape], themes: themes, ui: ui)
                CornerSection(themes: themes, ui: ui)
                WindowShapeSection(themes: themes, settings: settings, ui: ui)
                DensitySection(settings: settings, ui: ui)
                SelectionSection(settings: settings, ui: ui)
            case .layout:
                LayoutSection(store: store, ui: ui)
                PanesSection(store: store, settings: settings, ui: ui)
                options([.status])
            case .player: options([.player, .nowPlaying, .spectrum, .lyrics])
            case .library: options([.table, .filter, .covers])
            case .controls: options([.buttons, .windowButtons, .icons])
            case .animations: AnimationsSection(settings: settings, ui: ui)
            case .parts:
                ui.sheetSection("Parts", id: "parts", help: "Click a part here or in the window to style it.")
                PolymerTextField("Search parts", text: Binding(get: { store.search }, set: { store.search = $0 })) {
                    if let first = CustomElement.search(store.search).first { store.reveal(first) }
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("studio-search")
                if store.search.trimmingSpaces.isEmpty { ElementsList(store: store, ui: ui) } else { SearchResults(store: store, ui: ui) }
            case .saved: FilesTab(store: store, themes: themes, ui: ui)
            }
        }
    }

    private func options(_ groups: [OptionGroup.Group]) -> some View {
        ForEach(groups, id: \.self) { OptionGroup(settings: settings, ui: ui, group: $0) }
    }
}

/// Whole themes, each drawn as its own window, and the flavors that recolor the one in use; a
/// menu to save, rename, delete, export and import.
private struct LookSection: View {
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        let t = themes.theme
        let c = ui.theme.colors
        let flavor = Flavor.of(t)
        let light = t.isLight, matches = settings.data.matchSystemAppearance
        // Every built-in theme comes light and dark; the tiles show, and apply, the one in use.
        let presets = AppTheme.presets.map { $0.lit(light) }
        let all = presets + themes.saved
        // The theme in use, in whichever flavor: a flavor recolors a theme, it does not edit it.
        let current = all.first { $0.sameTheme(as: t) } ?? all.first { l in l.name == t.name && flavor.map { l.flavored($0).sameTheme(as: t) } ?? false }
        let now = themes.captureStyle?()
        let edited = current.map { l in l.style != nil && now != nil && l.style != now } ?? true
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(t.name).font(Font(Fonts.face("IBMPlexSans-Bold.otf"), size: 14, fallbacks: Fonts.fallbacks)).foregroundStyle(c.textPrimary).lineLimit(1)
                    .accessibilityIdentifier("look-name")
                if edited { Text("Edited").font(ui.value).foregroundStyle(c.textMuted).lineLimit(1) }
                Spacer(minLength: 0)
                if edited {
                    Text("Save").font(ui.value).foregroundStyle(c.textPrimary)
                        .padding(horizontal: 10).frame(height: 22)
                        .box(c.textPrimary.opacity(0.1))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if AppTheme.presets.contains(where: { $0.name == t.name }) { themes.duplicateCurrent() } else { themes.saveCurrent() }
                        }
                        .help("Keep these changes as your own theme")
                        .accessibilityIdentifier("look-save")
                }
                Text(TweakIcon.more).font(ui.smallIcon).foregroundStyle(c.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .studioPopover(menu: true) { PolymerMenuPanel(menu(t), width: 210) }
                    .help("Save, rename, export")
                    .accessibilityIdentifier("look-menu")
            }
            .frame(height: 24)
            .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
            Text(AppTheme.blurbs[t.name] ?? "Your own theme").font(ui.value).foregroundStyle(c.textMuted).lineLimit(1)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
            if renaming {
                PolymerTextField("Theme name", text: $name) { themes.renameCurrent(name); renaming = false }
                    .frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
                    .accessibilityIdentifier("look-rename")
            }
            ui.prop("Appearance") {
                IconSegments(ui: ui, Appearance.allCases.map { ($0, $0.label, $0.label) }, selected: matches ? .system : light ? .light : .dark, isText: true,
                             id: "appearance") { pick($0) }
            }
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
            tiles(presets, current?.name)
            ui.sheetSection("Flavor", id: "flavor", help: "The same theme in other colors.")
            ui.tiles {
                ForEach(Flavor.allCases, id: \.self) { f in
                    PictureTile(ui: ui, title: f.title, on: f == flavor, id: "flavor-\(f.rawValue)", height: 34,
                                action: { themes.edit { f.apply(to: &$0) } }) {
                        FlavorPicture(colors: f.colors(light: light), accent: f == .album ? ui.theme.colors.accent : f.colors(light: light).accent.color)
                    }
                }
            }
            if !themes.saved.isEmpty {
                ui.sheetSection("Your themes", id: "saved-themes")
                tiles(themes.saved, current?.name)
            }
        }
    }

    private enum Appearance: CaseIterable {
        case dark, light, system
        var label: String { switch self { case .dark: "Dark"; case .light: "Light"; case .system: "System" } }
    }

    private func pick(_ a: Appearance) {
        if settings.data.matchSystemAppearance != (a == .system) { settings.data.matchSystemAppearance = a == .system }
        themes.setLight(a == .system ? SystemLook.shared.preferences.colorScheme == .light : a == .light)
    }

    private func tiles(_ list: [AppTheme], _ current: String?) -> some View {
        ui.tiles(columns: 2) {
            ForEach(0..<list.count) { i in
                let look = list[i]
                PictureTile(ui: ui, title: look.name, on: look.name == current, id: "look-\(look.name.idSlug)", height: 76,
                            action: { themes.apply(look) }) {
                    LookThumb(t: look)
                }
            }
        }
    }

    private func menu(_ t: AppTheme) -> [MenuEntry] {
        let isPreset = AppTheme.presets.contains { $0.name == t.name }
        let saved = themes.saved.first { $0.name == t.name }
        var out: [MenuEntry] = []
        if !isPreset { out.append(.action(saved == nil ? "Save Theme" : "Save Changes") { themes.saveCurrent() }) }
        out.append(.action("Save as New Theme") { themes.duplicateCurrent() })
        if !isPreset { out.append(.action("Rename…") { name = t.name; renaming = true }) }
        if saved != nil { out.append(.action("Delete Theme", destructive: true) { themes.deleteSaved(t.name) }) }
        out.append(.divider)
        out.append(.action("Export…") {
            Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Theme", suggestedName: "\(t.name).json")) { path in
                guard let path else { return }
                _ = try? Platform.files.writeAtomically(Array(themes.exportJSON().pretty.utf8), to: path)
            }
        })
        out.append(.action("Import…") {
            Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Theme", filters: [FileTypeFilter("JSON", extensions: ["json"])])) { paths in
                guard let path = paths.first, let bytes = try? Platform.files.read(path), let json = try? JSON.parse(bytes) else { return }
                _ = themes.importJSON(json)
            }
        })
        return out
    }
}

/// The accent, what sits behind the panes, then every color of the theme.
private struct ColorSection: View {
    let themes: ThemeManager
    let ui: InspectorUI

    var body: some View {
        let t = themes.theme
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Accent", id: "color")
            AccentRow(themes: themes, ui: ui, fixed: t.accentMode == .fixed, accent: t.colors.accent.hex, cover: themes.coverAccent)
            ThemeControls(parts: [.accent], themes: themes, ui: ui)
            SurfaceSection(themes: themes, ui: ui)
            ThemeControls(parts: t.pane == .glass ? [.backdrop, .glass, .surfaces, .text] : [.backdrop, .surfaces, .text], themes: themes, ui: ui)
        }
    }
}

/// The accent choices. Compared by what it shows, so dragging another dial leaves it alone.
private struct AccentRow: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.fixed == b.fixed && a.accent == b.accent && a.cover == b.cover && a.ui == b.ui
    }

    let themes: ThemeManager
    let ui: InspectorUI
    let fixed: Bool
    let accent: UInt32
    let cover: Color?

    static let palette: [UInt32] = [0x7961DE, 0x4F7CFF, 0x2FB5A8, 0x5BBF4A, 0xE3B341, 0xE5793A, 0xE0475B, 0xD8D8D8]

    var body: some View {
        let c = ui.theme.colors
        let custom = fixed && !Self.palette.contains(accent)
        HStack(spacing: 2) {
            ZStack {
                Swatch(fill: cover ?? Color(hex: accent), on: !fixed, ring: c.textPrimary, size: 16)
                Text(TweakIcon.image).font(Font(ui.fonts.iconSmall.face, size: 10)).foregroundStyle(Color(white: 1, opacity: 0.9))
            }
            .contentShape(Rectangle())
            .onTapGesture { themes.edit { $0.accentMode = .cover } }
            .help("From the playing cover")
            .accessibilityIdentifier("accent-cover")
            c.textPrimary.opacity(0.12).frame(width: 1, height: 16).padding(horizontal: 3)
            ForEach(0..<Self.palette.count) { i in
                let v = Self.palette[i]
                Swatch(fill: Color(hex: v), on: fixed && accent == v, ring: c.textPrimary, size: 16)
                    .onTapGesture { pick(v) }
                    .help(ColorField.hexString(v))
                    .accessibilityIdentifier("accent-\(ColorField.hexString(v))")
            }
            ZStack {
                if custom {
                    Swatch(fill: Color(hex: accent), on: true, ring: c.textPrimary, size: 16)
                } else {
                    Text(TweakIcon.plus).font(ui.smallIcon).foregroundStyle(c.textSecondary).frame(width: 22, height: 22)
                }
            }
            .contentShape(Rectangle())
            .studioPopover {
                PopoverColumn(ui: ui) {
                    ColorField(ui: ui, id: "accent-any", value: fixed ? accent : nil, none: "From cover", startOpen: true) { v in
                        if let v { pick(v) } else { themes.edit { $0.accentMode = .cover } }
                    }
                    .padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                }
            }
            .help("Any color")
            .accessibilityIdentifier("accent-custom")
        }
        .frame(height: 30)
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
    @MainActor static var featured: [AppFontFamily] {
        Array([.plexSans, .satoshi, .snPro, .inter, .geist, .jetBrainsMono, .spaceGrotesk].filter(\.isInstalled).prefix(6))
    }
}

/// The window's typeface and text size.
private struct TypeSection: View {
    let store: CustomizeStore
    let ui: InspectorUI

    /// Another typeface starts from its own regular: versions and weights don't carry over.
    private func choose(_ f: AppFontFamily, _ current: AppFontFamily) {
        store.setTokens {
            $0.typeface = f == .plexSans ? nil : f
            if f != current { $0.variant = FontVariant() }
        }
    }

    var body: some View {
        let t = store.tokens
        let current = t.typeface ?? .plexSans
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Type", id: "type-dial", reset: ui.when(t.typeface != nil || !t.variant.isDefault || t.textScale != 1) {
                store.setTokens { $0.typeface = nil; $0.variant = FontVariant(); $0.textScale = 1 }
            })
            ui.tiles {
                ForEach(AppFontFamily.featured, id: \.self) { f in
                    PictureTile(ui: ui, title: f.shortLabel, on: current == f, id: "typeface-\(f.rawValue)",
                                action: { choose(f, current) }) {
                        Text("Aa").font(Font(Fonts.face(f, .regular), size: 21, fallbacks: Fonts.fallbacks)).foregroundStyle(c.textPrimary)
                    }
                }
            }
            ui.prop("More faces") {
                MenuField(ui: ui, id: "typeface-menu") {
                    Text(current.shortLabel).font(Font(Fonts.face(current, .regular), size: 12, fallbacks: Fonts.fallbacks))
                        .foregroundStyle(c.textPrimary)
                } menu: {
                    FontList(ui: ui, current: t.typeface, base: .plexSans, id: "typeface", offersDefault: false) { f in
                        choose(f ?? .plexSans, current)
                    }
                    .frame(width: 220).padding(4)
                }
            }
            if current.drawn.hasVariants {
                ui.prop("Variant", help: "The version, weight and slant of the typeface. Bold text stays heavier than the rest.") {
                    VariantField(ui: ui, family: current.drawn, variant: t.variant, id: "variant") { v in store.setTokens { $0.variant = v } }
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

/// How round everything is, from square to pill-like, or to the point.
private struct CornerSection: View {
    let themes: ThemeManager
    let ui: InspectorUI
    static let choices: [(String, Double)] = [("Square", 0), ("Soft", 6), ("Round", 12), ("Full", 20)]

    var body: some View {
        let now = themes.theme.radius
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Corners", id: "corners-dial")
            ui.tiles(columns: 4) {
                ForEach(0..<Self.choices.count) { i in
                    let (title, r) = Self.choices[i]
                    PictureTile(ui: ui, title: title, on: now == r, id: "corners-\(title.idSlug)", height: 36,
                                action: { themes.edit { $0.radius = r } }) {
                        Color.clear.frame(width: 30, height: 20)
                            .box(c.textPrimary.opacity(0.16), line: c.textPrimary.opacity(0.4), radius: r * 0.5)
                    }
                }
            }
            ui.propSlider("Radius", now, 0...20, step: 1, text: "\(Int(now)) pt", id: "theme-radius",
                          { v in themes.edit(coalesce: "radius") { $0.radius = v.rounded() } }, ended: { themes.endGesture() })
        }
    }
}

/// How round the windows themselves are: with the theme's corners, or their own.
private struct WindowShapeSection: View {
    let themes: ThemeManager
    let settings: AppSettings
    let ui: InspectorUI
    /// Nil follows the theme.
    static let choices: [(String, Double?)] = [("Match", nil), ("Square", 0), ("Rounded", 10), ("Round", 22)]

    var body: some View {
        let d = settings.data
        let radius = d.windowCorners(themes.theme.radius).radius
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Window", id: "window-dial", help: "The corners of every window. Match follows the theme's.")
            ui.tiles(columns: 4) {
                ForEach(0..<Self.choices.count) { i in
                    let (title, r) = Self.choices[i]
                    PictureTile(ui: ui, title: title, on: r == nil ? d.windowCornersFollowTheme : !d.windowCornersFollowTheme && d.windowRadius == r,
                                id: "window-corners-\(title.idSlug)", height: 36, action: { choose(r) }) {
                        VStack(spacing: 0) {
                            HStack(spacing: 2) {
                                ForEach(0..<3) { _ in Circle().foregroundStyle(c.textPrimary.opacity(0.5)).frame(width: 2.5, height: 2.5) }
                                Spacer(minLength: 0)
                            }
                            .padding(EdgeInsets(top: 5, leading: 6, bottom: 0, trailing: 0))
                            Spacer(minLength: 0)
                        }
                        .frame(width: 38, height: 25)
                        .box(c.textPrimary.opacity(0.1), line: c.textPrimary.opacity(0.4),
                             radius: (r ?? d.following(themes.theme.radius)) * 0.42)
                    }
                }
            }
            ui.propSlider("Radius", radius, 0...30, step: 1, text: "\(Int(radius)) pt", id: "window-radius", { choose($0.rounded()) }, ended: {})
        }
    }

    private func choose(_ r: Double?) {
        var d = settings.data
        d.windowCornersFollowTheme = r == nil
        if let r { d.windowRadius = r }
        settings.data = d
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

/// How a list marks its chosen row.
private struct SelectionSection: View {
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Selected rows", id: "selection-dial")
            IconSegments(ui: ui, SelectionStyle.allCases.map { ($0, $0.label, $0.label) }, selected: settings.data.selectionStyle, isText: true,
                         id: "selection") { settings.data.selectionStyle = $0 }
        }
    }
}

/// The size and weight of page headings.
private struct HeadingSection: View {
    let settings: AppSettings
    let ui: InspectorUI

    var body: some View {
        let d = settings.data
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Headings", id: "headings")
            ui.propSlider("Size", d.headingSize, 14...48, step: 1, text: "\(Int(d.headingSize)) pt", id: "heading-size",
                          { settings.data.headingSize = $0.rounded() }, ended: {})
            ui.prop("Weight") {
                IconSegments(ui: ui, TextWeight.allCases.map { ($0, $0.rawValue.capitalizedFirst, $0.rawValue.capitalizedFirst) },
                             selected: d.headingWeight, isText: true, id: "heading-weight") { settings.data.headingWeight = $0 }
            }
        }
    }
}

/// Which panes the window shows.
private struct PanesSection: View {
    let store: CustomizeStore
    let settings: AppSettings
    let ui: InspectorUI

    static let panes: [PaneID] = [.nowPlaying, .browse, .playlists, .lyrics] + PaneID.extras

    var body: some View {
        let d = settings.data, hidden = store.layout.hidden
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Panes", id: "panes")
            ForEach(Self.panes, id: \.self) { pane in
                // Two older settings also hide panes; showing one here clears them.
                let allowed = pane == .playlists ? d.showAlbumGrid : ![.nowPlaying, .browse].contains(pane) || d.showSidebar
                ui.propSwitch(pane.title, allowed && !hidden.contains(pane), id: "pane-\(pane.rawValue)") { on in
                    if on, !allowed {
                        if pane == .playlists { settings.data.showAlbumGrid = true } else { settings.data.showSidebar = true }
                    }
                    if on == store.layout.hidden.contains(pane) { store.togglePane(pane) }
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

/// The theme's own values, a heading each.
private struct ThemeControls: View {
    let parts: [ThemeSection.Part]
    let themes: ThemeManager
    let ui: InspectorUI

    var body: some View {
        let t = themes.theme
        let accent = ui.theme.colors.accent
        VStack(alignment: .leading, spacing: 0) {
            ForEach(parts, id: \.self) { part in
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleRow
            TweakContent(store: store, ui: ui, e: e)
            ForEach(OptionGroup.groups(e), id: \.self) { OptionGroup(settings: settings, ui: ui, group: $0) }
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

/// The panel's title strip, apart from the panel so an edit, which runs the panel's body (it reads the
/// store), rebuilds the strip's buttons only when what they show changes. It reads nothing of the store
/// in its body, only in its actions, so it is skipped while its values stay equal.
private struct LookPanelHeader: View, Equatable {
    let store: CustomizeStore
    let ui: InspectorUI
    let hasPart: Bool
    let canUndo: Bool
    let canRedo: Bool

    nonisolated static func == (a: LookPanelHeader, b: LookPanelHeader) -> Bool {
        a.store === b.store && a.ui == b.ui && a.hasPart == b.hasPart && a.canUndo == b.canUndo && a.canRedo == b.canRedo
    }

    var body: some View {
        let c = ui.theme.colors
        return ZStack {
            WindowDragArea { Color(white: 0, opacity: 0.0001).frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack(spacing: 2) {
                if hasPart {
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
                square(ui, TweakIcon.undo, "Undo (⌘Z)", enabled: canUndo, id: "customize-undo") { store.undoAll() }
                square(ui, TweakIcon.redo, "Redo (⇧⌘Z)", enabled: canRedo, id: "customize-redo") { store.redoAll() }
                Button { store.isCustomizing = false } label: {
                    Text("Done").font(ui.text).foregroundStyle(c.accentText)
                        .frame(width: 58, height: 24).box(c.accent)
                }
                .help("Finish customizing (esc)")
                .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0))
                .accessibilityIdentifier("customize-done")
            }
            .padding(EdgeInsets(top: 0, leading: InspectorUI.inset, bottom: 0, trailing: InspectorUI.inset))
        }
        .frame(height: LookPanel.headerHeight - 1)
    }

    private func square(_ ui: InspectorUI, _ glyph: String, _ help: String, enabled: Bool, id: String,
                        _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(glyph).font(ui.icon).foregroundStyle(enabled ? ui.theme.colors.textSecondary : ui.theme.colors.textMuted.opacity(0.45))
                .frame(width: 26, height: 24)
        }
        .disabled(!enabled)
        .help(help)
        .accessibilityIdentifier(id)
    }
}
