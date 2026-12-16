// Point and tweak: while customizing, the selected part gets a glass sheet beside it with every
// option it has: its style (type, colour, size, spacing, fill, lines) and the preferences that
// belong to it (the player bar's buttons, the table's columns and rows, the status bar's
// readouts), so the hot bar keeps only what is global.
//
// Where it goes (`TweakPlacement`): beside the part, never over it, inside the window and below
// the title strip. It stays put while used. When the pointer rests on another part the sheet
// covers (0.45 s, so crossing a part on the way to the sheet does nothing), it slides to where
// that part shows; moving into the sheet before then cancels the move. Dragging its grip places
// it by hand; the pin keeps it there across selections.
import Polymer

/// Where the sheet goes: pure geometry, so it can be checked without a window.
enum TweakPlacement {
    static let gap = 10.0

    /// The sheet's top-left. `keep` is where it is now: kept while it covers neither the part nor
    /// what to avoid. Otherwise the first place beside the part (right, left, below, above, then
    /// the window's corners) that covers neither; failing that, the one covering least.
    static func place(size: Size, target: Rect, avoid: Rect? = nil, in bounds: Rect, keep: Point? = nil) -> Point {
        func rect(_ p: Point) -> Rect { Rect(origin: clamp(p, size, bounds), size: size) }
        func cost(_ r: Rect) -> Double {
            overlap(r, target.insetBy(dx: -4, dy: -4)) * 4 + (avoid.map { overlap(r, $0) } ?? 0)
        }
        if let keep, cost(rect(keep)) == 0 { return clamp(keep, size, bounds) }
        let candidates = [
            Point(x: target.maxX + gap, y: target.minY),
            Point(x: target.minX - gap - size.width, y: target.minY),
            Point(x: target.minX, y: target.maxY + gap),
            Point(x: target.minX, y: target.minY - gap - size.height),
            Point(x: bounds.maxX - size.width, y: bounds.minY),
            Point(x: bounds.maxX - size.width, y: bounds.maxY - size.height),
            Point(x: bounds.minX, y: bounds.minY),
            Point(x: bounds.minX, y: bounds.maxY - size.height),
        ].map(rect)
        let best = candidates.first { cost($0) == 0 } ?? candidates.min { cost($0) < cost($1) }!
        return best.origin
    }

    static func clamp(_ p: Point, _ size: Size, _ b: Rect) -> Point {
        Point(x: max(b.minX, min(p.x, b.maxX - size.width)), y: max(b.minY, min(p.y, b.maxY - size.height)))
    }

    static func overlap(_ a: Rect, _ b: Rect) -> Double {
        let w = min(a.maxX, b.maxX) - max(a.minX, b.minX), h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return w > 0 && h > 0 ? w * h : 0
    }

    /// How long the pointer rests on a covered part before the sheet moves off it.
    static let dwell = 0.45
    /// The clock the dwell is measured on (tests set it).
    @MainActor static var now: () -> Double = {
        let d = Platform.clock.uptime.components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
}

private extension Rect {
    func insetBy(dx: Double, dy: Double) -> Rect {
        Rect(origin: Point(x: origin.x + dx, y: origin.y + dy), size: Size(width: max(0, size.width - 2 * dx), height: max(0, size.height - 2 * dy)))
    }
    func intersects(_ o: Rect) -> Bool { TweakPlacement.overlap(self, o) > 0 }
}

/// The layer over the window that holds the sheet. It draws and takes clicks only on the sheet.
struct TweakLayer: View {
    let store: CustomizeStore
    let settings: AppSettings
    let fonts: UIFonts
    /// Below the title strip (the hot bar stays visible).
    static let top = 50.0
    @State private var origin: Point? = nil
    @State private var size = Size(width: TweakSheet.width, height: 420)
    @State private var pinned = false
    /// Moved by hand: no automatic moves until another part is selected.
    @State private var manual = false
    @State private var dodge: (from: Point, at: Double)? = nil
    @State private var dragStart: Point? = nil
    /// The window area the sheet keeps to, from the last layout.
    @State private var area: Rect? = nil
    /// The current place was chosen knowing where the part is.
    @State private var placed = false
    @Environment(\.theme) private var theme

    static func bounds(_ s: Size) -> Rect {
        Rect(origin: Point(x: 6, y: top), size: Size(width: max(0, s.width - 12), height: max(0, s.height - top - 6)))
    }

    var body: some View {
        let bounds = area ?? Self.bounds(Size(width: 1240, height: 780))
        let p = origin ?? place(bounds, keep: nil)
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            TweakSheet(store: store, settings: settings, fonts: fonts, maxHeight: bounds.size.height, pinned: pinned,
                       onPin: { pinned.toggle(); manual = pinned },
                       onDrag: { t in
                           let start = dragStart ?? p
                           if dragStart == nil { dragStart = p }
                           manual = true
                           origin = TweakPlacement.clamp(Point(x: start.x + t.width, y: start.y + t.height), size, bounds)
                       },
                       onDragEnd: { dragStart = nil })
                .onSizeChange { s in
                    guard s != size else { return }
                    size = s
                    // Taller or shorter: keep clear of the part.
                    if let o = origin, !pinned, !manual, let a = area { origin = place(a, keep: o) }
                }
                .accessibilityIdentifier("tweak-sheet")
                .offset(p)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // After layout, where every part is known: place the sheet if it was placed blind, and
        // keep it inside the window when the window changes size.
        .onSizeChange { s in
            let b = Self.bounds(s)
            area = b
            if !placed { origin = place(b, keep: nil); placed = hasTarget }
            else if let o = origin { origin = TweakPlacement.clamp(o, size, b) }
        }
        .onChange(of: store.engine.selection, initial: true) { _, _ in
            guard !pinned else { return }
            manual = false
            dodge = nil
            guard let a = area else { return }
            let next = place(a, keep: nil)
            placed = hasTarget
            if origin == nil { origin = next } else { withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) { origin = next } }
        }
        .onChange(of: store.engine.hoveredTarget) { _, hovered in
            if let a = area { hover(hovered, bounds: a, at: origin ?? p) }
        }
    }

    private var hasTarget: Bool { store.primary.flatMap { store.engine.frame(of: $0.rawValue) } != nil }

    private func place(_ bounds: Rect, keep: Point?, avoid: Rect? = nil) -> Point {
        let target = store.primary.flatMap { store.engine.frame(of: $0.rawValue) }
            ?? Rect(origin: Point(x: bounds.maxX, y: bounds.minY), size: .zero)
        let r = TweakPlacement.place(size: size, target: target, avoid: avoid, in: bounds, keep: keep)
        return r
    }

    /// The pointer rests on another part: if the sheet covers it, slide off it after the dwell;
    /// if it left that part before the dwell ran out (on its way to the sheet), stay.
    private func hover(_ key: String?, bounds: Rect, at p: Point) {
        guard !pinned, !manual else { return }
        let sheet = Rect(origin: p, size: size)
        let hovered = key.flatMap { k in CustomElement.from(key: k).map { $0.rawValue } }
        if let hovered, !store.selected.map(\.rawValue).contains(hovered),
           let f = store.engine.frame(of: hovered), f.intersects(sheet) {
            let next = place(bounds, keep: p, avoid: f)
            guard next != p else { return }
            dodge = (p, TweakPlacement.now())
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9).delay(TweakPlacement.dwell)) { origin = next }
        } else if let d = dodge {
            dodge = nil
            if TweakPlacement.now() - d.at < TweakPlacement.dwell {
                withAnimation(.easeOut(duration: 0.12)) { origin = d.from }
            }
        }
    }
}

/// The sheet: the part's name and actions, then everything it has.
struct TweakSheet: View, Equatable {
    /// Its own reads (the store, the settings) redraw it; the layer's hover and moves do not.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.pinned == b.pinned && a.maxHeight == b.maxHeight && a.fonts == b.fonts }

    let store: CustomizeStore
    let settings: AppSettings
    let fonts: UIFonts
    let maxHeight: Double
    let pinned: Bool
    let onPin: @MainActor () -> Void
    let onDrag: @MainActor (Size) -> Void
    let onDragEnd: @MainActor () -> Void
    @State private var contentHeight = 300.0
    @Environment(\.theme) private var theme
    @Environment(\.appUI) private var app

    static let width = 304.0

    var body: some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        VStack(alignment: .leading, spacing: 0) {
            if let e = store.primary {
                header(ui, e)
                theme.colors.textPrimary.opacity(0.1).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        TweakContent(store: store, settings: settings, ui: ui, e: e)
                        if let section = TweakOptions.settingsSection(e) {
                            HStack(spacing: 6) {
                                Text(TweakIcon.settings).font(ui.smallIcon)
                                Text("More in Settings").font(ui.text)
                            }
                            .foregroundStyle(theme.colors.textSecondary)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                            .onTapGesture { app?.openSettings(section) }
                            .accessibilityIdentifier("tweak-settings")
                            .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                        }
                    }
                    .padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
                    .onSizeChange { s in if abs(s.height - contentHeight) > 0.5 { contentHeight = s.height } }
                }
                .frame(height: min(contentHeight, max(120, maxHeight - 44)))
            }
        }
        .frame(width: Self.width)
        .background(ZStack {
            BackdropBlur(radius: theme.glass.blurRadius)
            theme.glass.tint
        })
        .overlay(Color(white: 1, opacity: 0.08).frame(height: 1).padding(horizontal: 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).allowsHitTesting(false))
        .border(Color(white: 1, opacity: 0.16), width: 1)
        .shadow(color: Color(white: 0, opacity: 0.5), radius: 16, y: 8)
        .contentShape(Rectangle())
        // The sheet is Customize's tool, not a part of the window: its controls take clicks.
        .environment(\.customizeState, nil)
    }

    private func header(_ ui: InspectorUI, _ e: CustomElement) -> some View {
        let c = theme.colors
        let n = store.selected.count
        let pane = PaneID.allCases.first { $0.element == e }
        let hidden = pane.map { store.layout.hidden.contains($0) } ?? store.customization(e).isHidden
        let changed = !store.style(e).isEmpty || !store.customization(e).isDefault
        return HStack(spacing: 2) {
            Text(TweakIcon.grip).font(ui.icon).foregroundStyle(c.textMuted)
                .frame(width: 18, height: 34)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in onDrag(v.translation) }
                    .onEnded { _ in onDragEnd() })
                .help("Drag to move")
                .accessibilityIdentifier("tweak-grip")
            Text(TweakIcon.kind(e.kind)).font(ui.smallIcon).foregroundStyle(c.accent).frame(width: 18)
            Text(n > 1 ? "\(n) parts" : e.label.capitalizedFirst).font(ui.bold).foregroundStyle(c.textPrimary).lineLimit(1)
                .help(n > 1 ? store.selected.map { $0.label.capitalizedFirst }.joined(separator: ", ") : "")
                .accessibilityIdentifier("tweak-title")
                .layoutPriority(1)
            Spacer(minLength: 4)
            action(ui, TweakIcon.copy, "Copy style", id: "copy") { store.copyStyle(e) }
            action(ui, TweakIcon.paste, "Paste style", id: "paste", enabled: store.clipboard != nil) { store.pasteStyle(to: store.selected) }
            action(ui, hidden ? TweakIcon.eyeOff : TweakIcon.eye, hidden ? "Show" : "Hide", id: "hide") {
                for x in store.selected { if hidden { store.unhide(x) } else { store.hide(x) } }
            }
            action(ui, TweakIcon.reset, "Reset everything on this part", id: "reset", enabled: changed) { store.selected.forEach(store.reset) }
            action(ui, TweakIcon.pin, pinned ? "Unpin: follow the selection" : "Pin here", id: "pin", lit: pinned) { onPin() }
            action(ui, TweakIcon.close, "Close", id: "close") { store.engine.clearSelection() }
        }
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
        .frame(height: 38)
    }

    private func action(_ ui: InspectorUI, _ glyph: String, _ name: String, id: String, enabled: Bool = true, lit: Bool = false,
                        _ run: @escaping @MainActor () -> Void) -> some View {
        let c = theme.colors
        return Text(glyph).font(ui.smallIcon)
            .foregroundStyle(lit ? c.accent : enabled ? c.textSecondary : c.textMuted.opacity(0.5))
            .frame(width: 24, height: 26)
            .contentShape(Rectangle())
            .onTapGesture { if enabled { run() } }
            .help(name)
            .accessibilityIdentifier("tweak-\(id)")
    }
}

/// Everything the part has, by kind, then its own preferences.
private struct TweakContent: View {
    let store: CustomizeStore
    let settings: AppSettings
    let ui: InspectorUI
    let e: CustomElement

    var body: some View {
        let s = store.style(e)
        VStack(alignment: .leading, spacing: 0) {
            switch e.kind {
            case .text: TextTweaks(store: store, ui: ui, s: s)
            case .panel: PanelTweaks(store: store, ui: ui, e: e, s: s)
            case .controls: ControlTweaks(store: store, ui: ui, s: s)
            }
            SizeTweak(store: store, ui: ui, e: e)
            TweakOptions(settings: settings, store: store, ui: ui, e: e)
        }
    }
}

private struct TextTweaks: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.s == b.s && a.ui == b.ui }

    let store: CustomizeStore
    let ui: InspectorUI
    let s: ElementStyle

    var body: some View {
        let base = store.tokens.typeface ?? .plexSans
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Font", id: "type", reset: ui.when(s.font != nil || s.weight != nil) { store.edit { $0.font = nil; $0.weight = nil } })
            FontTiles(ui: ui, current: s.font, base: base, weight: s.weight ?? .regular) { f in store.edit { $0.font = f } }
            IconSegments(ui: ui, TextWeight.allCases.map { ($0, $0.rawValue.capitalizedFirst, $0.rawValue.capitalizedFirst) },
                         selected: s.weight ?? .regular, isText: true, id: "weight") { w in store.edit { $0.weight = w == .regular ? nil : w } }
                .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))

            ui.sheetSection("Colour", id: "tone", help: "Text takes its colour from the theme, so it stays readable on any cover.",
                            reset: ui.when(s.tone != nil) { store.edit { $0.tone = nil } })
            ToneDots(ui: ui, selected: s.tone ?? .primary) { t in store.edit { $0.tone = t == .primary ? nil : t } }

            ui.sheetSection("Layout", id: "text-layout", reset: ui.when(s.tracking != nil || s.align != nil || s.lines != nil) {
                store.edit { $0.tracking = nil; $0.align = nil; $0.lines = nil }
            })
            ui.iconSlider(TweakIcon.tracking, "Letter spacing", s.tracking ?? 0, -1...4, text: "\(Format.decimal(s.tracking ?? 0, places: 1)) pt",
                          id: "tracking", { v in store.edit(coalesce: "tracking") { $0.tracking = abs(v) < 0.05 ? nil : (v * 10).rounded() / 10 } },
                          ended: { store.engine.endGesture() })
            ui.line(TweakIcon.alignLeft, "Alignment") {
                IconSegments(ui: ui, [(TextAlign.leading, TweakIcon.alignLeft, "Left"), (.center, TweakIcon.alignCenter, "Centre"),
                                      (.trailing, TweakIcon.alignRight, "Right")],
                             selected: s.align ?? .leading, id: "align") { a in store.edit { $0.align = a == .leading ? nil : a } }
            }
            ui.line(TweakIcon.lines, "Lines") {
                IconSegments(ui: ui, [1, 2, 3, 4].map { ($0, "\($0)", "\($0) line\($0 == 1 ? "" : "s")") }, selected: s.lines ?? 1, isText: true,
                             id: "lines") { n in store.edit { $0.lines = n == 1 ? nil : n } }
            }
            ui.switchLine(TweakIcon.shadow, "Legibility shadow", s.shadow == true, id: "shadow",
                          help: "A soft shadow that keeps text readable over a busy cover.") { on in store.edit { $0.shadow = on ? true : nil } }
        }
    }
}

private struct PanelTweaks: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.e == b.e && a.s == b.s && a.ui == b.ui }

    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement
    let s: ElementStyle

    var body: some View {
        let sides = s.borderSides ?? .all
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Fill", id: "fill", help: "A tint under the glass. It never hides what's behind it.",
                            reset: ui.when(s.has(.fill)) { store.edit { $0.clear(.fill) } })
            ColorDots(ui: ui, value: s.fill, none: "glass only") { c in store.edit { $0.fill = c } }
            if s.fill != nil {
                ui.iconSlider(TweakIcon.opacity, "Strength", s.fillOpacity ?? 0.3, 0.05...0.5, text: ui.percent(s.fillOpacity ?? 0.3), id: "fill-opacity",
                              { v in store.edit(coalesce: "fill-opacity") { $0.fillOpacity = (v * 100).rounded() / 100 } },
                              ended: { store.engine.endGesture() })
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            }

            ui.sheetSection("Outline", id: "border", reset: ui.when(s.has(.border)) { store.edit { $0.clear(.border) } })
            IconSegments(ui: ui, [(StyleTone?.none, "Theme", "Theme lines"), (Optional(StyleTone.primary), "Bright", "Bright line"),
                                  (Optional(StyleTone.accent), "Accent", "Accent line")],
                         selected: s.border, isText: true, id: "border") { t in store.edit { $0.border = t; if t == nil { $0.borderSides = nil } } }
            if s.border != nil {
                ui.line(TweakIcon.borderAll, "Sides") {
                    IconSegments(ui: ui, [(BorderSides.top, TweakIcon.borderTop, "Top"), (.trailing, TweakIcon.borderRight, "Right"),
                                          (.bottom, TweakIcon.borderBottom, "Bottom"), (.leading, TweakIcon.borderLeft, "Left")],
                                 many: Set([BorderSides.top, .trailing, .bottom, .leading].filter { sides.contains($0) }), id: "side") { side in
                        store.edit { st in
                            var v = st.borderSides ?? .all
                            if v.contains(side) { v.remove(side) } else { v.insert(side) }
                            st.borderSides = v == .all ? nil : v
                        }
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            }

            ui.sheetSection("Spacing", id: "spacing", reset: ui.when(s.has(.spacing)) { store.edit { $0.clear(.spacing) } })
            ui.iconSlider(TweakIcon.padding, "Padding", s.padding ?? 0, 0...24, step: 2, text: "\(Int(s.padding ?? 0)) pt", id: "padding",
                          { v in store.edit(coalesce: "padding") { $0.padding = v < 1 ? nil : v.rounded() } },
                          ended: { store.engine.endGesture() })
            if let base = TweakContent.baseHeight(e) {
                ui.iconSlider(TweakIcon.height, "Height", s.height ?? base, base * 0.8...base * 1.6, step: 1, text: "\(Int(s.height ?? base)) pt",
                              id: "height", { v in store.edit(coalesce: "height") { $0.height = v.rounded() == base ? nil : v.rounded() } },
                              ended: { store.engine.endGesture() })
            }
        }
    }
}

extension TweakContent {
    /// The bars whose height can change, and their design height.
    static func baseHeight(_ e: CustomElement) -> Double? {
        switch e {
        case .playerBar: 58
        case .statusBar, .tableHeader: 26
        default: nil
        }
    }
}

private struct ControlTweaks: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.s == b.s && a.ui == b.ui }

    let store: CustomizeStore
    let ui: InspectorUI
    let s: ElementStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Colour", id: "look", reset: ui.when(s.opacity != nil || s.tone != nil) { store.edit { $0.opacity = nil; $0.tone = nil } })
            IconSegments(ui: ui, [(false, "Theme", "Theme colour"), (true, "Accent", "Accent colour")], selected: s.tone == .accent, isText: true,
                         id: "control-colour") { on in store.edit { $0.tone = on ? .accent : nil } }
            ui.iconSlider(TweakIcon.opacity, "Strength", s.opacity ?? 1, 0.4...1, text: ui.percent(s.opacity ?? 1), id: "control-opacity",
                          { v in store.edit(coalesce: "opacity") { $0.opacity = v > 0.995 ? nil : (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        }
    }
}

/// The part's size (scrolling over it does the same).
private struct SizeTweak: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.e == b.e && a.ui == b.ui }

    let store: CustomizeStore
    let ui: InspectorUI
    let e: CustomElement

    var body: some View {
        let c = store.customization(e)
        VStack(alignment: .leading, spacing: 0) {
            ui.sheetSection("Size", id: "size", help: "Scroll over a part to size it too.",
                            reset: ui.when(c.scale != 1) { store.place(coalesce: "scale") { $0.scale = 1 } })
            ui.iconSlider(TweakIcon.size, "Size", c.scale, ElementCustomization.minScale...ElementCustomization.maxScale, text: ui.percent(c.scale),
                          id: "scale", { v in store.place(coalesce: "scale") { $0.scale = (v * 100).rounded() / 100 } },
                          ended: { store.engine.endGesture() })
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
        case .windowButtons?: .appearance
        case nil: nil
        }
    }

    var body: some View {
        let d = settings.data
        VStack(alignment: .leading, spacing: 0) {
            switch Self.group(e) {
            case .player?:
                ui.sheetSection("Player bar", id: "options-player")
                IconSegments(ui: ui, PlayerBarPosition.allCases.map { ($0, $0.label, "\($0.label) of the window") }, selected: d.playerBarPosition,
                             isText: true, id: "player-position") { settings.data.playerBarPosition = $0 }
                IconSegments(ui: ui, PlayerBarStyle.allCases.map { ($0, $0.label, $0.label) }, selected: d.playerBarStyle, isText: true,
                             id: "player-style") { settings.data.playerBarStyle = $0 }
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                ui.line(Glyph.play, "Buttons") {
                    IconSegments(ui: ui, [(\AppSettingsData.showShuffleRepeat, Glyph.shuffle, "Shuffle and repeat"),
                                          (\AppSettingsData.showLyricsButton, Glyph.lyrics, "Lyrics"),
                                          (\AppSettingsData.showQueueButton, Glyph.queue, "Up next"),
                                          (\AppSettingsData.showEQToggle, Glyph.equalizer, "Equalizer"),
                                          (\AppSettingsData.showMiniPlayerButton, TweakIcon.window, "Mini player")],
                                 many: Set([\AppSettingsData.showShuffleRepeat, \.showLyricsButton, \.showQueueButton, \.showEQToggle,
                                            \.showMiniPlayerButton].filter { d[keyPath: $0] }), id: "player-button") { k in settings.data[keyPath: k].toggle() }
                }
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                ui.iconSlider(TweakIcon.size, "Control size", d.transportButtonScale, 0.85...1.3, text: Format.decimal(d.transportButtonScale, places: 2) + "×",
                              id: "control-size", { settings.data.transportButtonScale = ($0 * 100).rounded() / 100 }, ended: {})
                ui.iconSlider(Glyph.volume, "Volume width", d.volumeSliderWidth, 50...160, text: "\(Int(d.volumeSliderWidth)) pt", id: "volume-width",
                              { settings.data.volumeSliderWidth = $0.rounded() }, ended: {})
                ui.switchLine(nil, "Accent progress", d.accentProgress, id: "accent-progress") { settings.data.accentProgress = $0 }
            case .nowPlaying?:
                ui.sheetSection("Now playing", id: "options-now-playing")
                ui.switchLine(nil, "Format and quality", d.showFormatStrip, id: "format-strip") { settings.data.showFormatStrip = $0 }
                ui.switchLine(nil, "Album and year", d.showNowPlayingSubtitle, id: "now-playing-subtitle") { settings.data.showNowPlayingSubtitle = $0 }
            case .table?:
                ui.sheetSection("Rows", id: "options-rows")
                IconSegments(ui: ui, LayoutDensity.allCases.map { ($0, $0.label, $0.label) }, selected: d.density, isText: true, id: "density") {
                    settings.data.density = $0
                }
                ui.switchLine(nil, "Alternating rows", d.tableAlternatingRows, id: "stripes") { settings.data.tableAlternatingRows = $0 }
                ui.switchLine(nil, "Column lines", d.tableShowGridLines, id: "grid-lines") { settings.data.tableShowGridLines = $0 }
                ui.switchLine(nil, "Hi-Res badge", d.showHiResBadge, id: "hires-badge",
                              help: "Icons in the Format column for lossless and hi-res files.") { settings.data.showHiResBadge = $0 }
                ui.sheetSection("Columns", id: "options-columns", help: "Drag a column header to move it; drag its edge to resize.")
                ColumnChips(ui: ui, settings: settings)
                ui.sheetSection("Group by", id: "options-group")
                ColumnFlow(ui: ui, items: TableGroupMode.allCases.map { ($0, $0.label) }, lit: [d.groupBy], id: "group") { settings.data.groupBy = $0 }
            case .status?:
                ui.sheetSection("Shows", id: "options-status")
                ui.switchLine(nil, "Selection count", d.statusBarShowSelectionCount, id: "selection-count") { settings.data.statusBarShowSelectionCount = $0 }
                ui.switchLine(nil, "Scan progress", d.statusBarShowScanProgress, id: "scan-progress") { settings.data.statusBarShowScanProgress = $0 }
            case .toolbar?:
                ui.sheetSection("Filter field", id: "options-filter")
                ui.switchLine(nil, "Show", d.showSearchField, id: "filter-field") { settings.data.showSearchField = $0 }
                if d.showSearchField {
                    ui.iconSlider(TweakIcon.width, "Width", d.searchFieldWidth, 140...320, text: "\(Int(d.searchFieldWidth)) pt", id: "filter-width",
                                  { settings.data.searchFieldWidth = $0.rounded() }, ended: {})
                }
            case .windowButtons?:
                ui.sheetSection("Window buttons", id: "options-window")
                IconSegments(ui: ui, WindowControlStyle.allCases.map { ($0, $0.label, $0.label) }, selected: d.windowControlStyle, isText: true,
                             id: "window-style") { settings.data.windowControlStyle = $0 }
                IconSegments(ui: ui, WindowControlShape.allCases.map { ($0, $0.label, $0.label) }, selected: d.windowControlShape, isText: true,
                             id: "window-shape") { settings.data.windowControlShape = $0 }
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            case .lyrics?:
                ui.sheetSection("Lyrics", id: "options-lyrics", help: "Moves synced lyrics earlier or later.")
                ui.iconSlider(TweakIcon.lines, "Timing offset", d.lyricsOffset, -5...5, step: 0.1,
                              text: (d.lyricsOffset < 0 ? "−" : "+") + Format.decimal(abs(d.lyricsOffset), places: 1) + " s", id: "lyrics-offset",
                              { settings.data.lyricsOffset = ($0 * 10).rounded() / 10 }, ended: {})
            case .grid?:
                ui.sheetSection("Covers", id: "options-grid")
                ui.iconSlider(TweakIcon.size, "Cover size", d.albumGridTileSize, 110...240, text: "\(Int(d.albumGridTileSize)) pt", id: "cover-size",
                              { settings.data.albumGridTileSize = $0.rounded() }, ended: {})
            case nil:
                EmptyView()
            }
        }
    }
}

/// The table's columns as chips; Title is always shown.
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
                        let lit = self.lit.contains(value)
                        Text(title).font(ui.text).foregroundStyle(lit ? c.textPrimary : c.textMuted).lineLimit(1)
                            .frame(maxWidth: .infinity).frame(height: 26)
                            .background(lit ? c.textPrimary.opacity(0.14) : c.textPrimary.opacity(0.04))
                            .border(lit ? c.textPrimary.opacity(0.3) : c.textPrimary.opacity(0.08))
                            .contentShape(Rectangle())
                            .onTapGesture { pick(value) }
                            .accessibilityIdentifier("\(id)-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
                    }
                    if rows[r].count < 3 { ForEach(0..<(3 - rows[r].count)) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                }
            }
        }
    }
}
