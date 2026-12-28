import Polymer

// The theme creator's model (Customize studio, Theme tab): theme.json holds the active theme and
// the user's named themes; built-in presets to start from; undo and redo of theme edits; JSON
// import and export of one theme. A theme.json from before the library (a bare `AppTheme`) reads
// as the active theme with no saved ones, and is rewritten in the new shape on the next change.

/// theme.json: `{"version": 3, "theme": {…}, "saved": [{…}, …]}`.
enum ThemeFile {
    static func json(theme: AppTheme, saved: [AppTheme]) -> JSON {
        let encode = { (t: AppTheme) in (try? JSONEncoder().encodeJSON(t)) ?? .object([:]) }
        return ["version": 3, "theme": encode(theme), "saved": .array(saved.map(encode))]
    }

    /// Lenient: an unreadable file is the default theme; each theme keeps what it can.
    static func read(_ bytes: [UInt8]) -> (theme: AppTheme, saved: [AppTheme]) {
        guard let json = try? JSON.parse(bytes) else { return (AppTheme(), []) }
        return read(json)
    }

    static func read(_ json: JSON) -> (theme: AppTheme, saved: [AppTheme]) {
        guard let top = json.object, let theme = top["theme"], theme.object != nil else {
            return (one(json), [])
        }
        // Version 2's `coverTint` was a 0…0.4 accent tint; version 3 uses it as the 0…1 strength
        // of the full From Cover palette, so old values are scaled to keep the same strength.
        let version = Int(top["version"]?.double ?? 2)
        func migrated(_ t: AppTheme) -> AppTheme {
            guard version < 3 else { return t }
            var m = t
            m.glass.coverTint = min(1, max(0, m.glass.coverTint * 2.5))
            return m
        }
        let saved = (top["saved"]?.array ?? []).filter { $0.object != nil }.map { migrated(one($0)) }
        return (migrated(one(theme)), saved)
    }

    /// One theme. Its style is read by itself: lenient decoding only knows keys the defaults hold.
    private static func one(_ json: JSON) -> AppTheme {
        var t = AppTheme.decodeLeniently(from: json)
        if let style = json["style"], style.object != nil { t.style = LookStyle.decodeLeniently(from: style) }
        return t
    }
}

/// What a look sets besides its colours: type, spacing and the style of controls. The defaults
/// are the app's own. No optional fields: lenient decoding drops keys the defaults leave out.
struct LookStyle: LenientDecodable, Equatable, Sendable {
    var typeface: AppFontFamily = .plexSans
    var gap = 6.0
    var density: LayoutDensity = .comfortable
    var buttonFill: ButtonFill = .solid
    var buttonSize: ButtonSize = .regular
    var sliderStyle: SliderStyleOption = .line
    var iconPack: IconPack = .material
    var gridLines = false
    var alternatingRows = true
    var playerBar: PlayerBarStyle = .comfy
    var windowControlStyle: WindowControlStyle = .outline
    var windowControlShape: WindowControlShape = .square
    var accentProgress = false

    init() {}

    init(_ change: (inout LookStyle) -> Void) { change(&self) }

    init(tokens t: DesignTokens, settings d: AppSettingsData) {
        typeface = t.typeface ?? .plexSans
        gap = t.gap
        density = d.density
        buttonFill = d.buttonFill
        buttonSize = d.buttonSize
        sliderStyle = d.sliderStyle
        iconPack = d.iconPack
        gridLines = d.tableShowGridLines
        alternatingRows = d.tableAlternatingRows
        playerBar = d.playerBarStyle
        windowControlStyle = d.windowControlStyle
        windowControlShape = d.windowControlShape
        accentProgress = d.accentProgress
    }

    func apply(to t: inout DesignTokens) {
        t.typeface = typeface == .plexSans ? nil : typeface
        t.gap = gap
    }

    func apply(to d: inout AppSettingsData) {
        d.density = density
        d.buttonFill = buttonFill
        d.buttonSize = buttonSize
        d.sliderStyle = sliderStyle
        d.iconPack = iconPack
        d.tableShowGridLines = gridLines
        d.tableAlternatingRows = alternatingRows
        d.playerBarStyle = playerBar
        d.windowControlStyle = windowControlStyle
        d.windowControlShape = windowControlShape
        d.accentProgress = accentProgress
    }
}

extension AppTheme {
    /// Starting points for the theme creator. The first is the design.
    static let presets: [AppTheme] = {
        var graphite = AppTheme()
        graphite.name = "Graphite"
        graphite.accentMode = .fixed
        graphite.backdrop = .solid
        graphite.colors.background = ThemeColor(0x111111)
        graphite.colors.accent = ThemeColor(0xD8D8D8)
        graphite.colors.accentText = ThemeColor(0x111111)
        graphite.colors.line = ThemeColor(0x303030)

        var midnight = AppTheme()
        midnight.name = "Midnight"
        midnight.accentMode = .fixed
        midnight.colors.background = ThemeColor(0x070B14)
        midnight.colors.surface = ThemeColor(0x0E1422)
        midnight.colors.surfaceElevated = ThemeColor(0x131A2B)
        midnight.colors.accent = ThemeColor(0x4F7CFF)
        midnight.colors.line = ThemeColor(0x1F2840)
        midnight.colors.tick = ThemeColor(0x6F7FA8)
        midnight.colors.textSecondary = ThemeColor(0x8C96AD)
        midnight.glass.coverTint = 0.12

        var ember = AppTheme()
        ember.name = "Ember"
        ember.accentMode = .fixed
        ember.colors.background = ThemeColor(0x0E0A08)
        ember.colors.accent = ThemeColor(0xE5793A)
        ember.colors.line = ThemeColor(0x2E241E)
        ember.colors.tick = ThemeColor(0x9A8676)
        ember.colors.textPrimary = ThemeColor(0xEFE6DE)
        ember.glass.coverTint = 0.08

        var glass = AppTheme()
        glass.name = "Clear Glass"
        glass.glass.panelOpacity = 0.32
        glass.glass.contentOpacity = 0.42
        glass.glass.backdropBlur = 10
        glass.glass.backdropVeil = 0.3
        glass.glass.coverTint = 0.18

        var mono = AppTheme()
        mono.name = "Monochrome"
        mono.accentMode = .fixed
        mono.backdrop = .solid
        mono.colors.background = ThemeColor(0x000000)
        mono.colors.accent = ThemeColor(0xFFFFFF)
        mono.colors.accentText = ThemeColor(0x000000)
        mono.colors.tick = ThemeColor(0xFFFFFF)
        mono.glass.topHighlight = 0

        // The looks below also change shape, type and controls (`LookStyle`), each its own way.

        // Tonal: borderless rounded surfaces in the cover's own hue, filled controls.
        var tonal = AppTheme()
        tonal.name = "Tonal"
        tonal.backdrop = .solid
        tonal.pane = .solid
        tonal.radius = 16
        tonal.lineWidth = 0
        tonal.glass.coverTint = 1
        tonal.colors.background = ThemeColor(0x100E15)
        tonal.colors.surface = ThemeColor(0x1C1924)
        tonal.colors.surfaceElevated = ThemeColor(0x2A2635)
        tonal.colors.accent = ThemeColor(0xCDBDFF)
        tonal.colors.accentText = ThemeColor(0x24163F)
        tonal.colors.textPrimary = ThemeColor(0xE9E1F0)
        tonal.colors.textSecondary = ThemeColor(0xB3AABF)
        tonal.colors.textMuted = ThemeColor(0x837A90)
        tonal.colors.line = ThemeColor(0x3A3547)
        tonal.colors.rowAlt = ThemeColor(0xFFFFFF, alpha: 0)
        tonal.style = LookStyle {
            $0.typeface = .inter; $0.gap = 10; $0.density = .spacious; $0.sliderStyle = .knob
            $0.iconPack = .materialFilled; $0.alternatingRows = false
            $0.windowControlStyle = .filled; $0.windowControlShape = .circle; $0.accentProgress = true
        }

        // Plain Text: no panels, no boxes, no lines; type and space do the work.
        var text = AppTheme()
        text.name = "Plain Text"
        text.accentMode = .fixed
        text.backdrop = .solid
        text.pane = .bare
        text.lineWidth = 0
        text.colors.background = ThemeColor(0x0D0E0D)
        text.colors.surface = ThemeColor(0x0D0E0D)
        text.colors.surfaceElevated = ThemeColor(0x171917)
        text.colors.accent = ThemeColor(0x9AD8A4)
        text.colors.accentText = ThemeColor(0x0B150D)
        text.colors.textPrimary = ThemeColor(0xDDE3DB)
        text.colors.textSecondary = ThemeColor(0x8F988D)
        text.colors.textMuted = ThemeColor(0x646C62)
        text.colors.line = ThemeColor(0xFFFFFF, alpha: 0.05)
        text.colors.selectionOpacity = 0.16
        text.style = LookStyle {
            $0.typeface = .commitMono; $0.gap = 10; $0.density = .compact; $0.buttonFill = .text
            $0.iconPack = .codicons; $0.alternatingRows = false
            $0.windowControlStyle = .bare; $0.playerBar = .compact
        }

        // Pebble: soft floating glass with very round corners over the cover.
        var pebble = AppTheme()
        pebble.name = "Pebble"
        pebble.radius = 20
        pebble.lineWidth = 0
        pebble.glass.panelOpacity = 0.4
        pebble.glass.contentOpacity = 0.46
        pebble.glass.backdropBlur = 18
        pebble.glass.backdropSaturation = 1.25
        pebble.glass.backdropVeil = 0.22
        pebble.glass.coverTint = 0.8
        pebble.colors.rowAlt = ThemeColor(0xFFFFFF, alpha: 0)
        pebble.style = LookStyle {
            $0.typeface = .geist; $0.gap = 14; $0.density = .spacious; $0.buttonSize = .large; $0.sliderStyle = .knob
            $0.iconPack = .materialFilled; $0.alternatingRows = false
            $0.windowControlStyle = .bare; $0.windowControlShape = .circle; $0.accentProgress = true
        }

        // Noir: warm black, champagne and hairlines; panels meet edge to edge.
        var noir = AppTheme()
        noir.name = "Noir"
        noir.accentMode = .fixed
        noir.backdrop = .solid
        noir.pane = .solid
        noir.colors.background = ThemeColor(0x080706)
        noir.colors.surface = ThemeColor(0x0D0C0A)
        noir.colors.surfaceElevated = ThemeColor(0x171512)
        noir.colors.accent = ThemeColor(0xCDB07A)
        noir.colors.accentText = ThemeColor(0x17120A)
        noir.colors.textPrimary = ThemeColor(0xEFE8DC)
        noir.colors.textSecondary = ThemeColor(0xA39A8B)
        noir.colors.textMuted = ThemeColor(0x736B5F)
        noir.colors.line = ThemeColor(0xCDB07A, alpha: 0.18)
        noir.colors.tick = ThemeColor(0xA39A8B)
        noir.colors.selectionOpacity = 0.16
        noir.style = LookStyle {
            $0.typeface = .spaceGrotesk; $0.gap = 0; $0.density = .spacious; $0.buttonFill = .outline
            $0.iconPack = .materialOutline; $0.alternatingRows = false; $0.accentProgress = true
            $0.windowControlStyle = .bare
        }

        // Bordeaux: deep wine surfaces and rose, gently rounded.
        var wine = AppTheme()
        wine.name = "Bordeaux"
        wine.accentMode = .fixed
        wine.backdrop = .solid
        wine.pane = .solid
        wine.radius = 8
        wine.colors.background = ThemeColor(0x12080B)
        wine.colors.surface = ThemeColor(0x1C0E13)
        wine.colors.surfaceElevated = ThemeColor(0x2A161D)
        wine.colors.accent = ThemeColor(0xEBA9A0)
        wine.colors.accentText = ThemeColor(0x2B0F12)
        wine.colors.textPrimary = ThemeColor(0xF3E6E4)
        wine.colors.textSecondary = ThemeColor(0xB59A9C)
        wine.colors.textMuted = ThemeColor(0x846B70)
        wine.colors.line = ThemeColor(0xF3C9C4, alpha: 0.09)
        wine.colors.tick = ThemeColor(0xB59A9C)
        wine.colors.rowAlt = ThemeColor(0xF3C9C4, alpha: 0.02)
        wine.style = LookStyle {
            $0.typeface = .geist; $0.gap = 8; $0.sliderStyle = .knob; $0.accentProgress = true
            $0.windowControlStyle = .filled; $0.windowControlShape = .rounded
        }
        return [AppTheme(), graphite, midnight, ember, glass, mono, tonal, text, pebble, noir, wine].map { look in
            var look = look
            if look.style == nil { look.style = LookStyle() }
            return look
        }
    }()
}

extension ThemeManager {
    // MARK: Editing (each call one undo step; the same `coalesce` tag merges a drag)

    func edit(coalesce: String? = nil, _ change: (inout AppTheme) -> Void) {
        var next = theme
        change(&next)
        guard next != theme else { return }
        if coalesce == nil || coalesce != lastCoalesce {
            push(Step(theme: theme))
        }
        lastCoalesce = coalesce
        redoStack.removeAll()
        theme = next
        bumpHistory()
    }

    private func push(_ step: Step) {
        undoStack.append(step)
        if undoStack.count > 200 { undoStack.removeFirst() }
        onUndoStep?()
    }

    /// Goes to a step and returns the way back.
    private func swap(to step: Step) -> Step {
        let back = Step(theme: theme, style: step.style == nil ? nil : captureStyle?())
        lastCoalesce = nil
        theme = step.theme
        if let style = step.style { applyStyle?(style) }
        bumpHistory()
        return back
    }

    func endGesture() { lastCoalesce = nil }

    var canUndo: Bool { _ = historyRevision; return !undoStack.isEmpty }
    var canRedo: Bool { _ = historyRevision; return !redoStack.isEmpty }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(swap(to: prev))
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(swap(to: next))
    }

    // MARK: The library

    /// Saves the active theme under its name (replacing a saved one of that name).
    func saveCurrent() {
        let name = theme.name.trimmingSpaces.isEmpty ? "Untitled" : theme.name.trimmingSpaces
        if theme.name != name { edit { $0.name = name } }
        let look = withCurrentStyle(theme)
        if let i = saved.firstIndex(where: { $0.name == name }) { saved[i] = look } else { saved.append(look) }
    }

    /// A copy of the active theme under a free name ("Night copy", "Night copy 2"), made active and saved.
    func duplicateCurrent() {
        edit { $0.name = uniqueName(theme.name + " copy") }
        saved.append(withCurrentStyle(theme))
    }

    /// `t` with the type, spacing and control styles in use now, so a saved look brings them back.
    private func withCurrentStyle(_ t: AppTheme) -> AppTheme {
        var t = t
        if let style = captureStyle?() { t.style = style }
        return t
    }

    /// Renames the active theme and its saved copy.
    func renameCurrent(_ name: String) {
        let n = name.trimmingSpaces
        guard !n.isEmpty, n != theme.name else { return }
        let old = theme.name
        let free = uniqueName(n)
        edit { $0.name = free }
        if let i = saved.firstIndex(where: { $0.name == old }) { saved[i].name = free }
    }

    func deleteSaved(_ name: String) { saved.removeAll { $0.name == name } }

    /// Makes `t` (a saved theme or a preset) the active theme, with the style it carries: one undo step.
    func apply(_ t: AppTheme) {
        guard let style = t.style, let now = captureStyle?() else { return edit { $0 = t } }
        guard t != theme || style != now else { return }
        push(Step(theme: theme, style: now))
        lastCoalesce = nil
        redoStack.removeAll()
        theme = t
        applyStyle?(style)
        bumpHistory()
    }

    func uniqueName(_ base: String) -> String {
        let taken = Set(saved.map(\.name) + AppTheme.presets.map(\.name))
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: Files

    func exportJSON() -> JSON { (try? JSONEncoder().encodeJSON(withCurrentStyle(theme))) ?? .object([:]) }

    /// Reads one theme (or a whole theme.json, taking its active theme and adding its saved ones)
    /// and makes it active. Returns nil, or what went wrong.
    func importJSON(_ json: JSON) -> String? {
        guard json.object != nil else { return "Not a theme: the file holds no JSON object." }
        let read = ThemeFile.read(json)
        for t in read.saved where !saved.contains(where: { $0.name == t.name }) { saved.append(t) }
        apply(read.theme)
        return nil
    }

    private func bumpHistory() { historyRevision += 1 }
}
