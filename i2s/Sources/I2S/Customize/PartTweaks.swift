// A part's own editing, shown by the Look panel when the part is selected (LookPanel.swift):
// everything its kind has (type, colour, size, spacing, fill, lines) under Fine-tune, and the
// preferences that belong to it (the player bar's buttons, the table's rows and columns, the
// status bar's readouts).
import Polymer

/// Everything the part has, by kind, then its own preferences.
struct TweakContent: View {
    let store: CustomizeStore
    let settings: AppSettings
    let ui: InspectorUI
    let e: CustomElement

    var body: some View {
        let s = store.style(e)
        VStack(alignment: .leading, spacing: 0) {
            switch e.kind {
            case .text: TextTweaks(store: store, ui: ui, e: e, s: s)
            case .panel: PanelTweaks(store: store, ui: ui, e: e, s: s)
            case .controls: ControlTweaks(store: store, ui: ui, e: e, s: s)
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

extension InspectorUI {
    /// The part's size (scrolling over it does the same).
    @MainActor func sizeRow(_ store: CustomizeStore, _ e: CustomElement) -> some View {
        let scale = store.customization(e).scale
        return propSlider("Size", scale, ElementCustomization.minScale...ElementCustomization.maxScale, text: percent(scale), id: "scale",
                          { v in store.place(coalesce: "scale") { $0.scale = (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
    }

    /// A section with a hairline above it.
    func group<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
    }
}

private struct TextTweaks: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let s: ElementStyle

    var body: some View {
        let base = store.tokens.typeface ?? .plexSans
        let scale = store.customization(e).scale
        let weight = s.weight ?? .regular
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Text", id: "type", reset: ui.when(s.font != nil || s.weight != nil || s.tone != nil || scale != 1) {
                store.edit { $0.font = nil; $0.weight = nil; $0.tone = nil }
                store.place(coalesce: "scale") { $0.scale = 1 }
            })
            ui.prop("Font") {
                MenuField(ui: ui, id: "font-menu") {
                    Text(s.font?.label ?? "Default").font(Font(Fonts.face(s.font ?? base, weight), size: 12, fallbacks: Fonts.fallbacks))
                        .foregroundStyle(ui.theme.colors.textPrimary)
                } menu: {
                    FontList(ui: ui, current: s.font, base: base, weight: weight) { f in store.edit { $0.font = f } }
                        .frame(width: 220).padding(4)
                }
            }
            ui.prop("Weight") {
                IconSegments(ui: ui, TextWeight.allCases.map { ($0, $0.rawValue.capitalizedFirst, $0.rawValue.capitalizedFirst) },
                             selected: weight, isText: true, id: "weight") { w in store.edit { $0.weight = w == .regular ? nil : w } }
            }
            ui.sizeRow(store, e)
            ui.prop("Colour", help: "Text colours come from the theme, so text stays readable on any cover.") {
                ToneDots(ui: ui, selected: s.tone ?? .primary) { t in store.edit { $0.tone = t == .primary ? nil : t } }
            }

            ui.sheetSection("Paragraph", id: "text-layout", reset: ui.when(s.tracking != nil || s.align != nil || s.lines != nil || s.shadow != nil) {
                store.edit { $0.tracking = nil; $0.align = nil; $0.lines = nil; $0.shadow = nil }
            })
            ui.propSlider("Spacing", s.tracking ?? 0, -1...4, text: "\(Format.decimal(s.tracking ?? 0, places: 1)) pt", id: "tracking",
                          { v in store.edit(coalesce: "tracking") { $0.tracking = abs(v) < 0.05 ? nil : (v * 10).rounded() / 10 } },
                          ended: { store.engine.endGesture() })
            ui.prop("Align") {
                IconSegments(ui: ui, [(TextAlign.leading, TweakIcon.alignLeft, "Left"), (.center, TweakIcon.alignCenter, "Centre"),
                                      (.trailing, TweakIcon.alignRight, "Right")],
                             selected: s.align ?? .leading, id: "align") { a in store.edit { $0.align = a == .leading ? nil : a } }
            }
            ui.prop("Lines") {
                IconSegments(ui: ui, [1, 2, 3, 4].map { ($0, "\($0)", "\($0) line\($0 == 1 ? "" : "s")") }, selected: s.lines ?? 1, isText: true,
                             id: "lines") { n in store.edit { $0.lines = n == 1 ? nil : n } }
            }
            ui.propSwitch("Legibility shadow", s.shadow == true, id: "shadow",
                          help: "Keeps text readable over a busy cover.") { on in store.edit { $0.shadow = on ? true : nil } }
        }
    }
}

private struct PanelTweaks: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let s: ElementStyle

    var body: some View {
        let sides = s.borderSides ?? .all
        let scale = store.customization(e).scale
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Fill", id: "fill", help: "A tint under the glass.", reset: ui.when(s.has(.fill)) { store.edit { $0.clear(.fill) } })
            ColorDots(ui: ui, value: s.fill, none: "None") { c in store.edit { $0.fill = c } }
                .frame(height: InspectorUI.rowHeight)
            if s.fill != nil {
                ui.propSlider("Strength", s.fillOpacity ?? 0.3, 0.05...0.5, text: ui.percent(s.fillOpacity ?? 0.3), id: "fill-opacity",
                              { v in store.edit(coalesce: "fill-opacity") { $0.fillOpacity = (v * 100).rounded() / 100 } },
                              ended: { store.engine.endGesture() })
            }

            ui.sheetSection("Outline", id: "border", reset: ui.when(s.has(.border)) { store.edit { $0.clear(.border) } })
            ui.prop("Colour") {
                IconSegments(ui: ui, [(StyleTone?.none, "Theme", "Theme"), (Optional(StyleTone.primary), "Bright", "Bright"),
                                      (Optional(StyleTone.accent), "Accent", "Accent")],
                             selected: s.border, isText: true, id: "border") { t in store.edit { $0.border = t; if t == nil { $0.borderSides = nil } } }
            }
            if s.border != nil {
                ui.prop("Sides") {
                    IconSegments(ui: ui, [(BorderSides.top, TweakIcon.borderTop, "Top"), (.trailing, TweakIcon.borderRight, "Right"),
                                          (.bottom, TweakIcon.borderBottom, "Bottom"), (.leading, TweakIcon.borderLeft, "Left")],
                                 many: Set([BorderSides.top, .trailing, .bottom, .leading].filter { sides.contains($0) }), fit: true, id: "side") { side in
                        store.edit { st in
                            var v = st.borderSides ?? .all
                            if v.contains(side) { v.remove(side) } else { v.insert(side) }
                            st.borderSides = v == .all ? nil : v
                        }
                    }
                }
            }

            ui.sheetSection("Layout", id: "spacing", reset: ui.when(s.has(.spacing) || scale != 1) {
                store.edit { $0.clear(.spacing) }
                store.place(coalesce: "scale") { $0.scale = 1 }
            })
            ui.propSlider("Padding", s.padding ?? 0, 0...24, step: 2, text: "\(Int(s.padding ?? 0)) pt", id: "padding",
                          { v in store.edit(coalesce: "padding") { $0.padding = v < 1 ? nil : v.rounded() } },
                          ended: { store.engine.endGesture() })
            if let base = TweakContent.baseHeight(e) {
                ui.propSlider("Height", s.height ?? base, base * 0.8...base * 1.6, step: 1, text: "\(Int(s.height ?? base)) pt", id: "height",
                              { v in store.edit(coalesce: "height") { $0.height = v.rounded() == base ? nil : v.rounded() } },
                              ended: { store.engine.endGesture() })
            }
            ui.sizeRow(store, e)
        }
    }
}

private struct ControlTweaks: View {
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let s: ElementStyle

    var body: some View {
        let scale = store.customization(e).scale
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Appearance", id: "look", reset: ui.when(s.opacity != nil || s.tone != nil || scale != 1) {
                store.edit { $0.opacity = nil; $0.tone = nil }
                store.place(coalesce: "scale") { $0.scale = 1 }
            })
            ui.prop("Colour") {
                IconSegments(ui: ui, [(false, "Theme", "Theme"), (true, "Accent", "Accent")], selected: s.tone == .accent, isText: true,
                             id: "control-colour") { on in store.edit { $0.tone = on ? .accent : nil } }
            }
            ui.propSlider("Strength", s.opacity ?? 1, 0.4...1, text: ui.percent(s.opacity ?? 1), id: "control-opacity",
                          { v in store.edit(coalesce: "opacity") { $0.opacity = v > 0.995 ? nil : (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
            ui.sizeRow(store, e)
        }
    }
}

/// The preferences that belong to the part. Settings stays their home; this edits the same values.
struct TweakOptions: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { Self.group(a.e) == Self.group(b.e) && a.ui == b.ui }

    let settings: AppSettings
    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement

    enum Group { case player, nowPlaying, table, status, toolbar, windowButtons, lyrics, grid }

    static func group(_ e: CustomElement) -> Group? {
        switch e {
        case .playerBar, .transportButtons, .playerSideButtons, .playerTitle, .playerSubtitle, .playerTimes: .player
        case .nowPlayingPanel, .nowPlayingCover, .nowPlayingTitle, .nowPlayingArtist, .nowPlayingDetails: .nowPlaying
        case .libraryPanel, .tableText, .tableHeader, .tableHeaderText: .table
        case .statusBar, .statusText: .status
        case .libraryToolbar: .toolbar
        case .windowControls: .windowButtons
        case .lyricsPanel, .lyricsText: .lyrics
        case .albumsList, .albumsRecent, .albumsLatest, .artistsCards: .grid
        default: nil
        }
    }

    static func settingsSection(_ e: CustomElement) -> SettingsSection? {
        switch group(e) {
        case .player?, .nowPlaying?, .status?, .lyrics?: .panels
        case .table?: .table
        case .toolbar?, .grid?: .layout
        case .windowButtons?: nil
        case nil: nil
        }
    }

    private func segments<T: Hashable>(_ name: String, _ all: [T], _ label: (T) -> String, _ selected: T, id: String,
                                       _ set: @escaping @MainActor (T) -> Void) -> some View {
        ui.prop(name) {
            IconSegments(ui: ui, all.map { ($0, label($0), label($0)) }, selected: selected, isText: true, id: id, set)
        }
    }

    var body: some View {
        let d = settings.data
        VStack(alignment: .leading, spacing: 0) {
            switch Self.group(e) {
            case .player?:
                ui.sheetSection("Player bar", id: "options-player")
                segments("Position", PlayerBarPosition.allCases, \.label, d.playerBarPosition, id: "player-position") { settings.data.playerBarPosition = $0 }
                segments("Style", PlayerBarStyle.allCases, \.label, d.playerBarStyle, id: "player-style") { settings.data.playerBarStyle = $0 }
                ui.prop("Buttons") {
                    IconSegments(ui: ui, [(\AppSettingsData.showShuffleRepeat as WritableKeyPath<AppSettingsData, Bool>, Glyph.shuffle, "Shuffle and repeat"),
                                          (\AppSettingsData.showLyricsButton, Glyph.lyrics, "Lyrics"),
                                          (\AppSettingsData.showQueueButton, Glyph.queue, "Up next"),
                                          (\AppSettingsData.showEQToggle, Glyph.equalizer, "Equalizer"),
                                          (\AppSettingsData.showMiniPlayerButton, TweakIcon.window, "Mini player")],
                                 many: Set<WritableKeyPath<AppSettingsData, Bool>>([\AppSettingsData.showShuffleRepeat, \.showLyricsButton, \.showQueueButton, \.showEQToggle,
                                            \.showMiniPlayerButton].filter { d[keyPath: $0] }), fit: true, id: "player-button") { k in settings.data[keyPath: k].toggle() }
                }
                ui.propSlider("Controls", d.transportButtonScale, 0.85...1.3, text: ui.percent(d.transportButtonScale), id: "control-size",
                              { settings.data.transportButtonScale = ($0 * 100).rounded() / 100 }, ended: {})
                ui.propSlider("Volume", d.volumeSliderWidth, 50...160, text: "\(Int(d.volumeSliderWidth)) pt", id: "volume-width",
                              { settings.data.volumeSliderWidth = $0.rounded() }, ended: {})
                ui.propSwitch("Accent progress", d.accentProgress, id: "accent-progress") { settings.data.accentProgress = $0 }
            case .nowPlaying?:
                ui.sheetSection("Now playing", id: "options-now-playing")
                ui.propSwitch("Format and quality", d.showFormatStrip, id: "format-strip") { settings.data.showFormatStrip = $0 }
                ui.propSwitch("Album and year", d.showNowPlayingSubtitle, id: "now-playing-subtitle") { settings.data.showNowPlayingSubtitle = $0 }
            case .table?:
                ui.sheetSection("Rows", id: "options-rows")
                ui.propMenu("Density", LayoutDensity.allCases.map { ($0, $0.label) }, selected: d.density, id: "density") { settings.data.density = $0 }
                ui.propMenu("Group by", TableGroupMode.allCases.map { ($0, $0.label) }, selected: d.groupBy, id: "group") { settings.data.groupBy = $0 }
                ui.propSwitch("Alternating rows", d.tableAlternatingRows, id: "stripes") { settings.data.tableAlternatingRows = $0 }
                ui.propSwitch("Column lines", d.tableShowGridLines, id: "grid-lines") { settings.data.tableShowGridLines = $0 }
                ui.propSwitch("Hi-Res badge", d.showHiResBadge, id: "hires-badge") { settings.data.showHiResBadge = $0 }
                ui.sheetSection("Columns", id: "options-columns", help: "Drag a header to move a column; drag its edge to resize it.")
                ColumnChips(ui: ui, settings: settings)
            case .status?:
                ui.sheetSection("Status bar", id: "options-status")
                ui.propSwitch("Selection count", d.statusBarShowSelectionCount, id: "selection-count") { settings.data.statusBarShowSelectionCount = $0 }
                ui.propSwitch("Scan progress", d.statusBarShowScanProgress, id: "scan-progress") { settings.data.statusBarShowScanProgress = $0 }
            case .toolbar?:
                ui.sheetSection("Buttons", id: "options-buttons")
                ButtonsEditor(settings: settings, ui: ui)
                ui.sheetSection("Filter field", id: "options-filter")
                ui.propSwitch("Show", d.showSearchField, id: "filter-field") { settings.data.showSearchField = $0 }
                if d.showSearchField {
                    ui.propSlider("Width", d.searchFieldWidth, 140...320, text: "\(Int(d.searchFieldWidth)) pt", id: "filter-width",
                                  { settings.data.searchFieldWidth = $0.rounded() }, ended: {})
                }
            case .windowButtons?:
                ui.sheetSection("Window buttons", id: "options-window", reset: ui.when(WindowControlSettingsEditor.isCustomized(d)) {
                    WindowControlSettingsEditor.reset(settings)
                })
                WindowButtonsEditor(settings: settings, ui: ui)
            case .lyrics?:
                ui.sheetSection("Lyrics", id: "options-lyrics")
                ui.propSlider("Offset", d.lyricsOffset, -5...5, step: 0.1,
                              text: (d.lyricsOffset < 0 ? "−" : "+") + Format.decimal(abs(d.lyricsOffset), places: 1) + " s", id: "lyrics-offset",
                              { settings.data.lyricsOffset = ($0 * 10).rounded() / 10 }, ended: {})
            case .grid?:
                ui.sheetSection("Covers", id: "options-grid")
                ui.propSlider("Size", d.albumGridTileSize, 110...240, text: "\(Int(d.albumGridTileSize)) pt", id: "cover-size",
                              { settings.data.albumGridTileSize = $0.rounded() }, ended: {})
            case nil:
                EmptyView()
            }
        }
    }
}

/// The table's columns as chips.
private struct ColumnChips: View {
    let ui: InspectorUI
    let settings: AppSettings

    var body: some View {
        let shown = Set(settings.data.visibleColumns)
        ColumnFlow(ui: ui, items: TrackColumnKind.allCases.map { ($0, $0.label) }, lit: shown, id: "column") { settings.toggleColumn($0) }
    }
}

/// Short text chips in rows of three, lit when on.
private struct ColumnFlow<T: Hashable>: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.lit == b.lit && a.id == b.id && a.ui == b.ui && a.items.map(\.1) == b.items.map(\.1)
    }
    let ui: InspectorUI
    let items: [(T, String)]
    let lit: Set<T>
    let id: String
    let pick: @MainActor (T) -> Void

    var body: some View {
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        let c = ui.theme.colors
        VStack(alignment: .leading, spacing: 4) {
            ForEach(0..<rows.count) { r in
                HStack(spacing: 4) {
                    ForEach(0..<rows[r].count) { k in
                        let (value, title) = rows[r][k]
                        let on = lit.contains(value)
                        Text(title).font(ui.value).foregroundStyle(on ? c.textPrimary : c.textMuted).lineLimit(1)
                            .frame(maxWidth: .infinity).frame(height: InspectorUI.controlHeight)
                            .background(on ? c.textPrimary.opacity(0.14) : c.textPrimary.opacity(0.04))
                            .border(c.textPrimary.opacity(on ? 0.2 : 0.08))
                            .contentShape(Rectangle())
                            .onTapGesture { pick(value) }
                            .accessibilityIdentifier("\(id)-\(title.idSlug)")
                    }
                    if rows[r].count < 3 { ForEach(0..<(3 - rows[r].count)) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                }
            }
        }
        .padding(EdgeInsets(top: 2, leading: 0, bottom: 4, trailing: 0))
    }
}
