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

/// What a theme sets besides its colours: where everything sits, its type, spacing and the style
/// of its controls. The defaults are the app's own. No optional fields: lenient decoding drops
/// keys the defaults leave out.
struct LookStyle: LenientDecodable, Equatable, Sendable {
    // Layout
    var layout = PaneLayout.standard
    var gap = 6.0
    var statusBar = true
    // Type
    var typeface: AppFontFamily = .plexSans
    var variant = FontVariant()
    var headingSize = 22.0
    var headingWeight: TextWeight = .bold
    // Lists
    var density: LayoutDensity = .comfortable
    var selection: SelectionStyle = .fill
    var gridLines = false
    var alternatingRows = true
    // Player
    var playerPosition: PlayerBarPosition = .top
    var playerBar: PlayerBarStyle = .comfy
    var sliderStyle: SliderStyleOption = .line
    var accentProgress = false
    var upNextClock = false
    var dotNumerals = false
    var flipDigits = false
    var playerFormat = false
    var idleFade = 0.0
    // Lists: true groups the table by album; false turns album grouping off and leaves the other groupings (artist,
    // genre, year) as the user set them, so undo and a change of theme come back exactly.
    var groupByAlbum = false
    // Covers
    var coverInk = false
    // Controls
    var buttonFill: ButtonFill = .solid
    var buttonSize: ButtonSize = .regular
    var iconPack: IconPack = .carbon
    var windowControlStyle: WindowControlStyle = .outline
    var windowControlShape: WindowControlShape = .square
    // Motion
    var pageMotion: PageMotion = .slide
    var lyrics: LyricsHighlight = .spotlight

    init() {}

    init(_ change: (inout LookStyle) -> Void) { change(&self) }

    init(tokens t: DesignTokens, layout: PaneLayout = .standard, settings d: AppSettingsData) {
        self.layout = layout
        typeface = t.typeface ?? .plexSans
        variant = t.variant
        gap = t.gap
        statusBar = d.showStatusBar
        headingSize = d.headingSize
        headingWeight = d.headingWeight
        density = d.density
        selection = d.selectionStyle
        buttonFill = d.buttonFill
        buttonSize = d.buttonSize
        sliderStyle = d.sliderStyle
        iconPack = d.iconPack
        gridLines = d.tableShowGridLines
        alternatingRows = d.tableAlternatingRows
        playerPosition = d.playerBarPosition
        playerBar = d.playerBarStyle
        windowControlStyle = d.windowControlStyle
        windowControlShape = d.windowControlShape
        accentProgress = d.accentProgress
        upNextClock = d.upNextClock
        dotNumerals = d.dotNumerals
        flipDigits = d.flipDigits
        playerFormat = d.playerFormat
        idleFade = d.idleFade
        groupByAlbum = d.groupBy == .album
        coverInk = d.coverInk
        pageMotion = d.pageMotion
        lyrics = d.lyricsHighlight
    }

    func apply(to t: inout DesignTokens) {
        t.typeface = typeface == .plexSans ? nil : typeface
        t.variant = variant
        t.gap = gap
    }

    func apply(to d: inout AppSettingsData) {
        d.showStatusBar = statusBar
        d.headingSize = headingSize
        d.headingWeight = headingWeight
        d.density = density
        d.selectionStyle = selection
        d.buttonFill = buttonFill
        d.buttonSize = buttonSize
        d.sliderStyle = sliderStyle
        d.iconPack = iconPack
        d.tableShowGridLines = gridLines
        d.tableAlternatingRows = alternatingRows
        d.playerBarPosition = playerPosition
        d.playerBarStyle = playerBar
        d.windowControlStyle = windowControlStyle
        d.windowControlShape = windowControlShape
        d.accentProgress = accentProgress
        d.upNextClock = upNextClock
        d.dotNumerals = dotNumerals
        d.flipDigits = flipDigits
        d.playerFormat = playerFormat
        d.idleFade = idleFade
        if groupByAlbum { d.groupBy = .album } else if d.groupBy == .album { d.groupBy = .none }
        d.coverInk = coverInk
        d.pageMotion = pageMotion
        d.lyricsHighlight = lyrics
    }
}

/// A colour variation, usable on every theme, in a dark and a light version: what the theme is made
/// of stays, only its colours change. `album` follows the playing cover; the others are fixed.
enum Flavor: String, CaseIterable, Sendable {
    case album, graphite, midnight, forest, bordeaux, champagne, ember, night, paper

    var title: String { rawValue.capitalizedFirst }

    func colors(light: Bool) -> AppTheme.Colors {
        var c = AppTheme.Colors()
        func set(_ background: UInt32, _ surface: UInt32, _ raised: UInt32, text: UInt32, _ secondary: UInt32, _ muted: UInt32,
                 accent: UInt32, on: UInt32, line: ThemeColor) {
            c.background = ThemeColor(background); c.surface = ThemeColor(surface); c.surfaceElevated = ThemeColor(raised)
            c.textPrimary = ThemeColor(text); c.textSecondary = ThemeColor(secondary); c.textMuted = ThemeColor(muted)
            c.textDisabled = ThemeColor(muted)
            c.accent = ThemeColor(accent); c.accentText = ThemeColor(on); c.line = line; c.tick = ThemeColor(secondary)
            c.selectionOpacity = 0.18
            if light {
                c.rowAlt = ThemeColor(text, alpha: 0.03)
                c.hover = ThemeColor(text, alpha: 0.05)
            }
        }
        switch (self, light) {
        case (.album, false): break
        case (.album, true):
            set(0xF3F3F5, 0xFBFBFC, 0xE8E8EC, text: 0x1A1A1D, 0x55555D, 0x75757E, accent: 0x6248CF, on: 0xFFFFFF, line: ThemeColor(0x000000, alpha: 0.1))
        case (.graphite, false):
            set(0x0E0E10, 0x151517, 0x202023, text: 0xEDEDEF, 0x9C9CA3, 0x6C6C73, accent: 0xE4E4E8, on: 0x151517, line: ThemeColor(0xFFFFFF, alpha: 0.09))
        case (.graphite, true):
            set(0xF1F1F3, 0xFBFBFC, 0xE6E6E9, text: 0x18181B, 0x55555C, 0x74747C, accent: 0x2B2B30, on: 0xFFFFFF, line: ThemeColor(0x000000, alpha: 0.1))
        case (.midnight, false):
            set(0x0A0D14, 0x10151F, 0x1A2130, text: 0xE6EAF2, 0x97A1B5, 0x667085, accent: 0x7AA2F7, on: 0x0A0F1C, line: ThemeColor(0xB8C8F0, alpha: 0.1))
        case (.midnight, true):
            set(0xECF0F7, 0xF9FBFE, 0xDFE6F1, text: 0x131A29, 0x4A5872, 0x68758D, accent: 0x2C5CC5, on: 0xFFFFFF, line: ThemeColor(0x1B335F, alpha: 0.13))
        case (.forest, false):
            set(0x0A0F0C, 0x111814, 0x1B251F, text: 0xE4EBE5, 0x95A39A, 0x66736B, accent: 0x8CC8A0, on: 0x0C160F, line: ThemeColor(0xC4E0CC, alpha: 0.09))
        case (.forest, true):
            set(0xECF2ED, 0xF9FCF9, 0xDFE9E1, text: 0x132019, 0x475A4D, 0x66776B, accent: 0x2B7148, on: 0xFFFFFF, line: ThemeColor(0x1C4A2E, alpha: 0.13))
        case (.bordeaux, false):
            set(0x12080B, 0x1C0E13, 0x2A161D, text: 0xF3E6E4, 0xB59A9C, 0x846B70, accent: 0xEBA9A0, on: 0x2B0F12, line: ThemeColor(0xF3C9C4, alpha: 0.09))
        case (.bordeaux, true):
            set(0xF6EFEF, 0xFDFAFA, 0xEDE1E2, text: 0x2A1317, 0x6A4B50, 0x87696E, accent: 0x9E2F42, on: 0xFFFFFF, line: ThemeColor(0x5F1C28, alpha: 0.13))
        case (.champagne, false):
            set(0x0A0908, 0x12100D, 0x1D1A15, text: 0xEFE8DC, 0xA39A8B, 0x736B5F, accent: 0xCDB07A, on: 0x17120A, line: ThemeColor(0xCDB07A, alpha: 0.16))
        case (.champagne, true):
            set(0xF5F0E6, 0xFDFAF4, 0xEBE3D4, text: 0x221C12, 0x635844, 0x7F735D, accent: 0x7E5E22, on: 0xFFFFFF, line: ThemeColor(0x7E5E22, alpha: 0.2))
        // One ink: every tone is the same dark orange at another strength.
        case (.ember, false):
            set(0x120B07, 0x170E09, 0x22150D, text: 0xF4B07A, 0xC9845A, 0x9A6847, accent: 0xE07A35, on: 0x120B07, line: ThemeColor(0xE07A35, alpha: 0.18))
        case (.ember, true):
            set(0xF3EEE6, 0xF3EEE6, 0xE9E1D4, text: 0x4E1C07, 0x7E3B1A, 0x9F6A4C, accent: 0xB3420F, on: 0xFBF8F3, line: ThemeColor(0x7E3B1A, alpha: 0.22))
        // True black with warm, dim type; a quiet warm white on the light side.
        case (.night, false):
            set(0x000000, 0x000000, 0x0F0E0D, text: 0xE6DFD3, 0x9A9286, 0x6E685F, accent: 0xF2603F, on: 0x000000, line: ThemeColor(0xE6DFD3, alpha: 0.08))
        case (.night, true):
            set(0xF7F5F2, 0xF7F5F2, 0xECE9E4, text: 0x1C1A17, 0x5E5850, 0x8A847B, accent: 0xB2452F, on: 0xFFFFFF, line: ThemeColor(0x1C1A17, alpha: 0.08))
        // White paper, black type, one blue; a plain near-black on the dark side.
        case (.paper, true):
            set(0xFFFFFF, 0xFFFFFF, 0xF5F5F4, text: 0x111111, 0x5B5B5B, 0x8A8A8A, accent: 0x3355FF, on: 0xFFFFFF, line: ThemeColor(0x000000, alpha: 0.08))
        case (.paper, false):
            set(0x111111, 0x111111, 0x1C1C1C, text: 0xEDEDED, 0xA3A3A3, 0x707070, accent: 0x7C9BFF, on: 0x0B0B0B, line: ThemeColor(0xFFFFFF, alpha: 0.09))
        }
        return c
    }

    /// Recolours `t`. Glass keeps the cover behind it: in its own colours for `album`, nearly grey
    /// and quieter under a fixed flavour, so the flavour leads. `light` nil keeps the theme as
    /// light or dark as it is.
    func apply(to t: inout AppTheme, light: Bool? = nil) {
        let album = self == .album, d = AppTheme.Glass(), light = light ?? t.isLight
        t.colors = colors(light: light)
        t.accentMode = album ? .cover : .fixed
        t.glass.coverTint = album ? d.coverTint : 0
        t.backdrop = t.pane == .glass ? .art : .solid
        t.glass.backdropSaturation = album ? (light ? 1.3 : d.backdropSaturation) : 0.3
        t.glass.backdropVeil = album ? (light ? 0.2 : d.backdropVeil) : 0.5
    }

    /// The flavour `t` wears, if its colours are one's.
    static func of(_ t: AppTheme) -> Flavor? {
        let light = t.isLight
        return allCases.first { $0.colors(light: light) == t.colors && ($0 == .album) == (t.accentMode == .cover) }
    }
}

extension AppTheme {
    /// This theme in `flavor`, as light or dark as it is unless told.
    func flavored(_ flavor: Flavor, light: Bool? = nil) -> AppTheme {
        var t = self
        flavor.apply(to: &t, light: light)
        return t
    }

    /// This theme light, or dark. A flavour has both; colours of one's own turn over: each keeps its
    /// hue and trades its lightness for the opposite one.
    func lit(_ light: Bool) -> AppTheme {
        guard light != isLight else { return self }
        if let flavor = Flavor.of(self) { return flavored(flavor, light: light) }
        var t = self
        func turned(_ c: ThemeColor) -> ThemeColor { ThemeColor(c.color.turnedOver().toHex(), alpha: c.alpha) }
        for k: WritableKeyPath<Colors, ThemeColor> in [\.background, \.surface, \.surfaceElevated, \.textPrimary, \.textSecondary,
                                                       \.textMuted, \.textDisabled, \.line, \.tick, \.rowAlt, \.hover] {
            t.colors[keyPath: k] = turned(colors[keyPath: k])
        }
        // A background in the middle greys turns over to one just as grey: push it to its side.
        if t.isLight != light { t.colors.background = Flavor.graphite.colors(light: light).background }
        return t
    }

    private init(_ name: String, _ flavor: Flavor, light: Bool = false, radius: Double, line: Double, pane: PaneStyle, style: LookStyle,
                 _ change: (inout AppTheme) -> Void = { _ in }) {
        self.name = name
        self.radius = radius
        lineWidth = line
        self.pane = pane
        self.style = style
        change(&self)
        flavor.apply(to: &self, light: light)
    }

    /// The themes. Each is a canvas of its own: where the panes and the player sit, type, corners,
    /// controls and density. Their colours are plain; flavours vary them. The first is the design.
    static let presets: [AppTheme] = [
        AppTheme("i2s", .album, radius: 0, line: 1, pane: .glass, style: LookStyle()),
        // The cover on stage between the browse list and the songs, soft glass all round.
        AppTheme("Gallery", .album, radius: 18, line: 0, pane: .glass, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse, .playlists], width: 224), PaneColumn(panes: [.nowPlaying], width: 380),
                                             PaneColumn(panes: [.library]), PaneColumn(panes: [.lyrics])], hidden: [.lyrics])
            $0.gap = 12; $0.typeface = .satoshi; $0.headingSize = 26; $0.density = .spacious; $0.alternatingRows = false
            $0.playerPosition = .bottom; $0.playerBar = .centred; $0.sliderStyle = .knob; $0.statusBar = false
            $0.buttonSize = .large; $0.iconPack = .phosphorFill; $0.windowControlStyle = .filled; $0.windowControlShape = .circle
            $0.pageMotion = .rise; $0.lyrics = .card
        }) {
            $0.glass.panelOpacity = 0.42
            $0.glass.contentOpacity = 0.5
            $0.glass.backdropBlur = 18
        },
        // Solid rounded cards without lines, a sidebar on the left, the song playing on the right.
        AppTheme("Tonal", .graphite, radius: 14, line: 0, pane: .solid, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse, .playlists], width: 248), PaneColumn(panes: [.library]),
                                             PaneColumn(panes: [.nowPlaying, .lyrics], width: 300)], hidden: [.lyrics])
            $0.gap = 8; $0.typeface = .snPro; $0.headingSize = 28; $0.density = .spacious; $0.alternatingRows = false
            $0.playerPosition = .bottom; $0.playerBar = .centred; $0.statusBar = false
            $0.iconPack = .materialSymbolsFilled; $0.windowControlStyle = .filled; $0.windowControlShape = .circle
            $0.pageMotion = .rise; $0.lyrics = .card
        }),
        // No boxes and no lines: a large light heading, words for buttons, and room around them.
        AppTheme("Editorial", .graphite, radius: 0, line: 0, pane: .bare, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse], width: 200), PaneColumn(panes: [.library]), PaneColumn(panes: [.lyrics]),
                                             PaneColumn(panes: [.nowPlaying, .playlists], width: 232)], hidden: [.lyrics, .nowPlaying])
            $0.gap = 16; $0.typeface = .spaceGrotesk; $0.headingSize = 40; $0.headingWeight = .light
            $0.density = .spacious; $0.selection = .text; $0.alternatingRows = false
            $0.playerPosition = .bottom; $0.playerBar = .compact; $0.statusBar = false
            $0.buttonFill = .text; $0.iconPack = .phosphorLight; $0.windowControlStyle = .bare; $0.windowControlShape = .circle
            $0.pageMotion = .fade
        }),
        // Monospaced and dense, edge to edge, every column ruled.
        AppTheme("Terminal", .graphite, radius: 0, line: 1, pane: .solid, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse, .playlists], width: 216), PaneColumn(panes: [.library]),
                                             PaneColumn(panes: [.lyrics, .nowPlaying], width: 260)], hidden: [.lyrics, .nowPlaying])
            $0.gap = 0; $0.typeface = .jetBrainsMono; $0.headingSize = 15; $0.density = .compact; $0.gridLines = true; $0.alternatingRows = false
            $0.playerBar = .compact; $0.buttonFill = .outline; $0.buttonSize = .compact
            $0.iconPack = .tabler; $0.windowControlStyle = .bare
            $0.pageMotion = .none; $0.lyrics = .accent
        }),
        // Hairlines and light type; panels meet edge to edge, the cover at the far side.
        AppTheme("Atelier", .champagne, radius: 0, line: 1, pane: .solid, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse], width: 208), PaneColumn(panes: [.library]),
                                             PaneColumn(panes: [.nowPlaying, .playlists], width: 320), PaneColumn(panes: [.lyrics])], hidden: [.lyrics])
            $0.gap = 0; $0.typeface = .geist; $0.headingSize = 30; $0.headingWeight = .light
            $0.density = .spacious; $0.selection = .bar; $0.alternatingRows = false; $0.statusBar = false
            $0.playerBar = .centred; $0.playerPosition = .top; $0.accentProgress = true
            $0.buttonFill = .outline; $0.iconPack = .remix; $0.windowControlStyle = .bare; $0.windowControlShape = .circle
            $0.pageMotion = .fade; $0.lyrics = .step
        }),
        // One ink on paper, set in a monospace: a hairline grid edge to edge, covers printed in the ink, the
        // playing cover large at the right, Up next as a timetable in dot-matrix figures.
        AppTheme("Herald", .ember, light: true, radius: 0, line: 1, pane: .bare, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse, .playlists], width: 224), PaneColumn(panes: [.library]),
                                             PaneColumn(panes: [.lyrics]), PaneColumn(panes: [.nowPlaying], width: 340)], hidden: [.lyrics])
            $0.gap = 0; $0.typeface = .geistMono; $0.headingSize = 40; $0.headingWeight = .light
            $0.selection = .text; $0.alternatingRows = false
            $0.playerPosition = .bottom; $0.playerBar = .compact; $0.statusBar = true
            $0.buttonFill = .outline; $0.iconPack = .phosphor; $0.windowControlStyle = .bare
            $0.coverInk = true; $0.upNextClock = true; $0.dotNumerals = true; $0.flipDigits = true; $0.pageMotion = .fade
        }),
        // True black and condensed type: the songs in the middle, the cover over its lyrics at the right, the
        // chrome small and dimming when left alone.
        AppTheme("Blackout", .night, radius: 0, line: 0, pane: .bare, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse, .playlists], width: 208), PaneColumn(panes: [.library]),
                                             PaneColumn(panes: [.nowPlaying, .lyrics], width: 400)], hidden: [.playlists])
            $0.gap = 18; $0.typeface = .plexSans; $0.variant = FontVariant(cut: "condensed")
            $0.headingSize = 34; $0.headingWeight = .bold
            $0.selection = .bar; $0.alternatingRows = false; $0.statusBar = false
            $0.playerBar = .compact; $0.sliderStyle = .waveform; $0.playerFormat = true; $0.idleFade = 4
            $0.buttonFill = .solid; $0.iconPack = .tabler; $0.windowControlStyle = .bare; $0.windowControlShape = .circle
            $0.pageMotion = .fade; $0.lyrics = .spotlight
        }),
        // Light and table first: roomy rows with no rules between columns, bold headings, the player below.
        AppTheme("Ledger", .paper, light: true, radius: 6, line: 1, pane: .bare, style: LookStyle {
            $0.layout = PaneLayout(columns: [PaneColumn(panes: [.browse, .playlists], width: 232), PaneColumn(panes: [.library]),
                                             PaneColumn(panes: [.lyrics]), PaneColumn(panes: [.nowPlaying], width: 280)], hidden: [.lyrics, .nowPlaying])
            $0.gap = 0; $0.typeface = .inter; $0.headingSize = 26; $0.headingWeight = .bold
            $0.density = .spacious; $0.selection = .bar; $0.alternatingRows = false; $0.statusBar = false; $0.groupByAlbum = true
            $0.playerPosition = .bottom; $0.playerBar = .centred; $0.buttonFill = .solid; $0.iconPack = .phosphor
            $0.windowControlStyle = .bare; $0.windowControlShape = .circle; $0.pageMotion = .none
        }),
    ]

    /// What a theme is, in a few words.
    static let blurbs = ["i2s": "Square glass and hairlines", "Gallery": "The cover on stage, soft glass",
                         "Tonal": "Rounded cards, quiet surfaces", "Editorial": "Large type, no boxes",
                         "Terminal": "Monospaced, dense, ruled", "Atelier": "Edge to edge, fine lines",
                         "Herald": "One ink, printed covers", "Blackout": "True black, condensed",
                         "Ledger": "Light, table first"]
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

    /// Light or dark, keeping the theme and its flavour. Following the system is not an edit: no undo step.
    func setLight(_ light: Bool, undoable: Bool = true) {
        let next = theme.lit(light)
        guard next != theme else { return }
        if undoable { edit { $0 = next } } else { theme = next }
    }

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
