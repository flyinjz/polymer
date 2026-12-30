import Polymer

// The i2s theme (owner, 2026-12-09): ONE look, as plain data. `AppTheme` holds every value the
// window draws with (colour tokens, glass, lines, radii, accent mode, backdrop mode), serialises to
// JSON (`<data>/theme.json`), and is applied in one place: `AppTheme.resolved` turns it, the
// cover's accent and the Customize tokens into the runtime `Skin` (meimei's names, so ported views
// read the same fields), and `Theme.i2s(_:)` (below) into Polymer's tokens.
// meimei's starter skins, palettes, theme generator and skin picker are not ported. The theme
// creator (later, in Customize) edits exactly `AppTheme`. Defaults are measured from
// Tests/Reference/main-default.png.

/// A colour in the theme file: "#RRGGBB" or "#RRGGBBAA".
struct ThemeColor: Codable, Equatable, Sendable {
    var hex: UInt32
    /// Opacity in 1/255 steps, as the file stores it.
    var alpha8: UInt8

    init(_ hex: UInt32, alpha: Double = 1) {
        self.hex = hex & 0xFFFFFF
        alpha8 = UInt8((min(1, max(0, alpha)) * 255).rounded())
    }

    var alpha: Double { Double(alpha8) / 255 }

    var color: Color { Color(hex: hex, opacity: alpha) }

    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        var s = Substring(text)
        if s.first == "#" { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt32(s, radix: 16) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "expected #RRGGBB or #RRGGBBAA, got \(text)"))
        }
        if s.count == 6 { self.init(v) } else { self.init(v >> 8, alpha: Double(v & 0xFF) / 255) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        let a = UInt64(alpha8)
        try c.encode("#" + Format.hex(UInt64(hex), width: 6) + (a == 255 ? "" : Format.hex(a, width: 2)))
    }
}

/// The whole look. Every field has a default; a theme file missing keys (or holding values this
/// build can't read) keeps the defaults for those (`decodeLeniently`).
struct AppTheme: LenientDecodable, Equatable, Sendable {
    enum AccentMode: String, Codable, CaseIterable, Sendable {
        /// The playing cover's most vivid colour (meimei's From Cover rule); `colors.accent` until one is known.
        case cover
        /// Always `colors.accent`.
        case fixed
    }

    enum BackdropMode: String, Codable, CaseIterable, Sendable {
        /// The playing cover, blurred and veiled, behind the panes; `colors.background` when nothing plays.
        case art
        /// `colors.background` only.
        case solid
    }

    /// What a pane is made of: dark glass over the backdrop, the opaque surface colour, or
    /// nothing at all (text straight on the backdrop, no box).
    enum PaneStyle: String, Codable, CaseIterable, Sendable { case glass, solid, bare }

    struct Colors: Codable, Equatable, Sendable {
        /// The window behind the panes.
        var background = ThemeColor(0x0A0A0A)
        /// Solid panes (inputs, chips).
        var surface = ThemeColor(0x121212)
        /// Raised cards, empty cover squares.
        var surfaceElevated = ThemeColor(0x151515)
        var textPrimary = ThemeColor(0xEBEBEB)
        var textSecondary = ThemeColor(0x939393)
        var textMuted = ThemeColor(0x606060)
        var textDisabled = ThemeColor(0x616161)
        /// The fixed accent, and the cover accent's stand-in.
        var accent = ThemeColor(0x7961DE)
        var accentText = ThemeColor(0xF5F3FE)
        /// 1px lines: clean, even subtle hairline pane borders & dividers.
        var line = ThemeColor(0xFFFFFF, alpha: 0.08)
        /// The corner ticks on the panes (meimei: primary text at half strength; measured brighter).
        var tick = ThemeColor(0x919191)
        /// Alternate table rows.
        var rowAlt = ThemeColor(0xFFFFFF, alpha: 0.025)
        var hover = ThemeColor(0xFFFFFF, alpha: 0.05)
        /// Selected rows: strength of the accent in the dark accent tint.
        var selectionOpacity = 0.30
    }

    struct Glass: Codable, Equatable, Sendable {
        /// Control panes (sidebar, rails, bars): cover-tinted dark glass over the backdrop.
        var panelOpacity = 0.52
        /// The content pane (the library): denser, so it reads as its own layer.
        var contentOpacity = 0.64
        /// Kept for saved theme compatibility; uniform hairlines are drawn without uneven top bars.
        var topHighlight = 0.0
        /// The cover backdrop: blur (standard deviation, in pixels of its 72 px copy), saturation,
        /// and the black veil over it.
        var backdropBlur = 6.0
        var backdropSaturation = 1.05
        var backdropVeil = 0.32
        /// How strongly the cover's palette tints the glass, surfaces and text (0: theme colours, 1: full cover palette).
        var coverTint = 0.65

        init() {}

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Glass()
            panelOpacity = try c.decodeIfPresent(Double.self, forKey: .panelOpacity) ?? d.panelOpacity
            contentOpacity = try c.decodeIfPresent(Double.self, forKey: .contentOpacity) ?? d.contentOpacity
            topHighlight = try c.decodeIfPresent(Double.self, forKey: .topHighlight) ?? d.topHighlight
            backdropBlur = try c.decodeIfPresent(Double.self, forKey: .backdropBlur) ?? d.backdropBlur
            backdropSaturation = try c.decodeIfPresent(Double.self, forKey: .backdropSaturation) ?? d.backdropSaturation
            backdropVeil = try c.decodeIfPresent(Double.self, forKey: .backdropVeil) ?? d.backdropVeil
            coverTint = try c.decodeIfPresent(Double.self, forKey: .coverTint) ?? d.coverTint
        }
    }

    var name = "i2s"
    var colors = Colors()
    var glass = Glass()
    var lineWidth = 1.0
    /// Corner radius of panes and controls (the pgr look is square).
    var radius = 0.0
    var accentMode: AccentMode = .cover
    var backdrop: BackdropMode = .art
    var pane: PaneStyle = .glass
    /// The type, spacing and control styles that belong to the look; applying the theme sets
    /// them. Nil: applying it leaves them as they are.
    var style: LookStyle?

    init() {}

    /// A light theme: its background is brighter than middle grey. Everything that depends on it
    /// (glass, veil, the cover's palette, shadows) follows, so a theme cannot half-switch.
    var isLight: Bool { Self.luma(colors.background.color) > 0.5 }

    static func luma(_ x: Color) -> Double { 0.2126 * x.red + 0.7152 * x.green + 0.0722 * x.blue }

    /// The same theme, whatever controls and type it comes with.
    func sameTheme(as other: AppTheme) -> Bool {
        var a = self, b = other
        a.style = nil
        b.style = nil
        return a == b
    }

    /// A meimei settings blob's backdrop as this theme's (Album Art → art; anything else → solid).
    static func importMeimei(settings bytes: [UInt8]) -> AppTheme {
        var theme = AppTheme()
        if let json = try? JSON.parse(bytes), let backdrop = json["backdropStyle"]?.string {
            theme.backdrop = backdrop == "artwork" ? .art : .solid
        }
        return theme
    }

    /// The one place the theme is applied: the runtime skin for this theme, the cover's accent
    /// (nil: none yet, or the accent mode is fixed) and the Customize tokens (accent override,
    /// border width, panel opacity when moved off its default).
    func resolved(coverAccent: Color?, tokens: DesignTokens) -> Skin {
        resolved(palette: nil, coverAccent: coverAccent, tokens: tokens)
    }

    /// The skin with the cover's full palette: accent *and* surfaces, lines and text tones
    /// derive from the cover (mixed by `glass.coverTint`) when `accentMode == .cover`.
    func resolved(coverPalette: CoverPalette?, tokens: DesignTokens) -> Skin {
        resolved(palette: coverPalette, coverAccent: coverPalette?.accent, tokens: tokens)
    }

    private func resolved(palette: CoverPalette?, coverAccent: Color?, tokens: DesignTokens) -> Skin {
        let c = colors, light = isLight
        let usesCover = accentMode == .cover && coverAccent != nil
        var accent = c.accent.color, onAccent = c.accentText.color
        if usesCover, let coverAccent {
            accent = coverAccent
            onAccent = AlbumColorExtractor.textOnAccent(coverAccent)
        }
        // The theme holds the one accent and the one panel strength (the tokens' old copies move
        // here on load: `CustomizeStore.link(themes:)`).
        let panel = glass.panelOpacity
        let k = min(1, max(0, glass.coverTint))
        // Base: the theme's own colours. With a cover palette, every surface/tone is mixed toward
        // the cover-derived palette (hue of the cover's dominant colour, never pure black).
        var bgVoid = c.background.color, bgPanel = c.surface.color, bgRaised = c.surfaceElevated.color
        var hairline = c.line.color, tick = c.tick.color, rowAlt = c.rowAlt.color, hover = c.hover.color
        var textPrimary = c.textPrimary.color, textSecondary = c.textSecondary.color
        var textMuted = c.textMuted.color, textDisabled = c.textDisabled.color
        var glassTint: Color = light ? .white : .black
        if accentMode == .fixed {
            // Untinted glass is the theme's own background, so a flavour colours the glass too.
            glassTint = k <= 0 ? c.background.color : light ? Self.colorMix(c.surface.color, accent, k * 0.25)
                : Color(red: accent.red * k, green: accent.green * k, blue: accent.blue * k)
        }
        if usesCover, let p = palette {
            bgVoid = Self.colorMix(bgVoid, p.background, k)
            bgPanel = Self.colorMix(bgPanel, p.surface, k)
            bgRaised = Self.colorMix(bgRaised, p.surfaceElevated, k)
            hairline = Self.colorMix(hairline, p.line, k)
            tick = Self.colorMix(tick, p.tick, k)
            rowAlt = Self.colorMix(rowAlt, p.rowAlt, k)
            hover = Self.colorMix(hover, p.hover, k)
            textPrimary = Self.colorMix(textPrimary, p.textPrimary, k)
            textSecondary = Self.colorMix(textSecondary, p.textSecondary, k)
            textMuted = Self.colorMix(textMuted, p.textMuted, k)
            textDisabled = Self.colorMix(textDisabled, p.textDisabled, k)
            glassTint = Self.colorMix(c.background.color, p.glass, k)
        }
        if pane != .glass { glassTint = bgPanel }
        // Text stays readable whatever was picked: the primary ink keeps a clear distance from
        // the background (over the cover, which is dimmed to at most 55 %, or washed pale in a
        // light theme, it stays light, or dark).
        textPrimary = Self.legible(textPrimary, over: backdrop == .art ? (light ? .white : .black) : bgVoid, distance: backdrop == .art ? 0.75 : 0.5)
        textSecondary = Self.legible(textSecondary, over: bgVoid, distance: 0.32)
        textMuted = Self.legible(textMuted, over: bgVoid, distance: 0.2)
        if light, Self.luma(bgPanel) - Self.luma(accent) < 0.3 {
            accent = Self.legible(accent, over: bgPanel, distance: 0.3)
            onAccent = AlbumColorExtractor.textOnAccent(accent)
        }
        if backdrop == .art {
            // Over the cover the glass can be any brightness: opaque greys tuned for black vanish
            // on a bright cover, so the quieter tones become the primary ink at partial strength
            // (meimei's glass skin: 68 %, 46 %), which keeps the same contrast on any backdrop.
            textSecondary = Self.translucent(textSecondary, ink: textPrimary, over: bgVoid, floor: light ? 0.74 : 0.68)
            textMuted = Self.translucent(textMuted, ink: textPrimary, over: bgVoid, floor: light ? 0.6 : 0.46)
            textDisabled = Self.translucent(textDisabled, ink: textPrimary, over: bgVoid, floor: light ? 0.44 : 0.34)
        }
        return Skin(
            id: name, name: name,
            bgVoid: bgVoid, bgPanel: bgPanel, bgRow: .clear, bgRowAlt: rowAlt,
            bgRaised: bgRaised, hairline: hairline, tick: tick,
            textPrimary: textPrimary, textSecondary: textSecondary, textTertiary: textMuted,
            textDisabled: textDisabled, textOnAccent: onAccent,
            accent: accent, accentDim: accent.opacity(0.45), accentGlow: accent,
            lcdOn: textPrimary, lcdOff: Color(white: light ? 0 : 1, opacity: 0.12), lcdBackground: Color(white: 0, opacity: light ? 0.05 : 0.3),
            selection: Self.selectionTint(accent: accent, base: bgPanel, strength: c.selectionOpacity), hover: hover,
            backdrop: backdrop, panelOpacity: pane == .glass ? panel : 1, contentOpacity: pane == .glass ? glass.contentOpacity : 1,
            topHighlight: 0, borderWidth: lineWidth > 0 ? 1 : 0, radius: radius,
            showTicks: false, tickLength: 0, glassTint: glassTint, pane: pane, isLight: light
        )
    }

    /// `c`, moved toward white or black (away from `base`) until its brightness is at least
    /// `distance` from the base's.
    static func legible(_ c: Color, over base: Color, distance: Double) -> Color {
        let b = luma(base), l = luma(c)
        guard abs(l - b) < distance else { return c }
        let up = b <= 0.5 && b + distance <= 1
        let target = up ? b + distance : max(0, b - distance)
        let end: Double = up ? 1 : 0
        let t = abs(end - l) < 0.001 ? 1 : min(1, max(0, (target - l) / (end - l)))
        return Color(red: c.red + (end - c.red) * t, green: c.green + (end - c.green) * t, blue: c.blue + (end - c.blue) * t, opacity: c.opacity)
    }

    /// `tone` as `ink` at the strength that gives the same brightness over `base`, at least `floor`.
    static func translucent(_ tone: Color, ink: Color, over base: Color, floor: Double) -> Color {
        let span = luma(ink) - luma(base)
        let strength = abs(span) > 0.05 ? (luma(tone) - luma(base)) / span : 1
        return Color(red: ink.red, green: ink.green, blue: ink.blue, opacity: min(1, max(floor, strength)) * tone.opacity)
    }

    /// Linear mix of two colours (RGBA), `t` clamped to 0...1.
    static func colorMix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let k = min(1, max(0, t))
        return Color(red: a.red + (b.red - a.red) * k, green: a.green + (b.green - a.green) * k,
                     blue: a.blue + (b.blue - a.blue) * k, opacity: a.opacity + (b.opacity - a.opacity) * k)
    }

    /// Selected-row fill: the accent mixed into the panel surface, capped to a dark tint (a pale one
    /// on a light panel) so the text stays readable, and the accent stays legible on top, even for a near-white accent from
    /// a bright or monochrome cover. The bright accent itself is still used for bars, icons and fills.
    static func selectionTint(accent: Color, base: Color, strength: Double) -> Color {
        let b = Color(red: base.red, green: base.green, blue: base.blue, opacity: 1)
        let k = min(0.5, max(0.14, strength * 1.35))
        var c = colorMix(b, accent, k)
        let baseL = luma(b), l = luma(c)
        if baseL > 0.5 {
            // On a light panel the tint stays pale, so dark text keeps its contrast.
            let floor = min(baseL, 0.84)
            if l < floor { c = colorMix(b, c, (baseL - floor) / (baseL - l)) }
        } else if l > 0.22 && l > baseL {
            c = colorMix(b, c, (0.22 - baseL) / (l - baseL))
        }
        return Color(red: c.red, green: c.green, blue: c.blue, opacity: 1)
    }

    /// WCAG relative luminance of a 24-bit colour.
    static func luminance(_ hex: UInt32) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow(base: (v + 0.055) / 1.055, 2.4) }
        let r = Double((hex >> 16) & 0xFF) / 255, g = Double((hex >> 8) & 0xFF) / 255, b = Double(hex & 0xFF) / 255
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
}

/// The resolved colors every view draws with (meimei's `Skin` names). Made only by `AppTheme.resolved`.
struct Skin: Equatable, Sendable {
    var id: String
    var name: String

    // Surfaces, darkest to lightest
    var bgVoid: Color        // window background
    var bgPanel: Color       // side panels
    var bgRow: Color         // table rows
    var bgRowAlt: Color      // alternating rows
    var bgRaised: Color      // bars, headers, cards
    var hairline: Color      // 1px dividers
    var tick: Color          // corner ticks

    var textPrimary: Color
    var textSecondary: Color
    var textTertiary: Color
    var textDisabled: Color
    var textOnAccent: Color

    var accent: Color
    var accentDim: Color
    var accentGlow: Color

    var lcdOn: Color
    var lcdOff: Color
    var lcdBackground: Color

    var selection: Color
    var hover: Color

    var backdrop: AppTheme.BackdropMode
    var panelOpacity: Double
    /// The content layer's veil.
    var contentOpacity: Double
    var topHighlight: Double
    var borderWidth: Double
    var radius: Double
    var showTicks: Bool
    var tickLength: Double
    /// The glass panes' colour under their opacity (black unless the theme tints it).
    var glassTint: Color = .black
    var pane: AppTheme.PaneStyle = .glass
    /// Dark ink on pale surfaces (`AppTheme.isLight`).
    var isLight = false
    /// How a list's chosen row shows (a setting the theme carries).
    var selectionStyle: SelectionStyle = .fill
    /// How far text and covers stand from the sides of every pane and bar (`Skin.edge(...)`).
    var edge = 14.0
    /// Room around the words inside a list row's highlight; the highlight stands this much outside `edge`.
    static let rowInset = 8.0

    /// One inset for the whole window, from what it has to suit: closer rows sit closer to the side; round
    /// corners push text clear of the curve; panes without a box already have the space between them.
    static func edge(density: LayoutDensity, radius: Double, pane: AppTheme.PaneStyle, gap: Double) -> Double {
        let base: Double = switch density { case .compact: 10; case .comfortable: 14; case .spacious: 18 }
        if pane == .bare, gap > 0 { return max(rowInset, base - (gap / 2).rounded()) }
        return max(base, min(radius, 20))
    }

    /// `ThemeColors.lift`, `sink` and `shade` for views that read the skin.
    func lift(_ opacity: Double) -> Color { Color(white: isLight ? 0 : 1, opacity: opacity) }
    func sink(_ opacity: Double) -> Color { Color(white: 0, opacity: isLight ? opacity * 0.16 : opacity) }
    func shade(_ opacity: Double) -> Color { Color(white: 0, opacity: isLight ? opacity * 0.4 : opacity) }
    /// The veil over the cover behind the panes: black, or white in a light theme.
    func veil(_ opacity: Double) -> Color { Color(white: isLight ? 1 : 0, opacity: opacity) }

    /// The theme with the default tokens and no cover.
    static let stock = AppTheme().resolved(coverAccent: nil, tokens: DesignTokens())
}

/// The theme, and what the playing cover adds to it: the cover accent and the blurred backdrop,
/// derived once per cover change on a background task (meimei's `ThemeManager.ingestArtwork`).
@MainActor
@Observable
final class ThemeManager {
    static let fileName = "theme.json"

    var theme: AppTheme {
        didSet {
            guard theme != oldValue else { return }
            scheduleSave()
            let basis = Self.skinBasis(theme)
            if basis != skinTheme { skinTheme = basis }
            if needsArtwork(oldValue) != needsArtwork(theme) || oldValue.glass.backdropBlur != theme.glass.backdropBlur
                || oldValue.glass.backdropSaturation != theme.glass.backdropSaturation || oldValue.isLight != theme.isLight {
                ingestArtwork(key: artworkKey, force: true)
            }
        }
    }

    /// `theme` as the skin sees it (`skinBasis`), set only when that changes.
    private(set) var skinTheme = AppTheme()

    /// The user's named themes (the studio's theme library), saved in theme.json beside the active one.
    var saved: [AppTheme] = [] {
        didSet { if saved != oldValue { scheduleSave() } }
    }

    /// The theme creator's undo history (theme edits only; styles have the Customize engine's).
    @ObservationIgnored var undoStack: [Step] = []
    @ObservationIgnored var redoStack: [Step] = []
    @ObservationIgnored var lastCoalesce: String?
    /// Called each time an edit becomes a new undo step (the studio orders theme and style undo).
    @ObservationIgnored var onUndoStep: (@MainActor () -> Void)?
    /// Reads and sets what a look carries besides colours (Customize tokens and settings).
    @ObservationIgnored var captureStyle: (@MainActor () -> LookStyle)?
    @ObservationIgnored var applyStyle: (@MainActor (LookStyle) -> Void)?

    /// One undo step: the theme before it, and the style too when a look changed that.
    struct Step {
        var theme: AppTheme
        var style: LookStyle?
    }
    /// Bumped on every undoable change, so undo buttons refresh.
    var historyRevision = 0
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// The playing cover's accent (nil: none, or not wanted).
    private(set) var coverAccent: Color?
    /// The playing cover's full palette (surfaces, lines, text tones and accent); nil when no cover.
    private(set) var coverPalette: CoverPalette?
    /// The blurred cover for the art backdrop, rendered once per track; nil when not wanted.
    private(set) var artworkImage: RenderImage?

    @ObservationIgnored private var artworkKey: String?
    @ObservationIgnored private var ingestGeneration = 0
    @ObservationIgnored private let file: String?
    @ObservationIgnored private let files: any FileSystem
    /// Reads a cover's pixels off the main actor (nil: none); the app points it at the music library.
    @ObservationIgnored var coverSource: @Sendable (String) -> Bitmap? = { BackdropArtwork.fixtureCover($0) }

    /// `folder` nil: nothing is read or written (screens and tests).
    init(folder: String? = nil, files: any FileSystem = Platform.files, theme: AppTheme? = nil) {
        file = folder.map { Path.join($0, Self.fileName) }
        self.files = files
        if let theme {
            self.theme = theme
        } else if let file, let bytes = try? files.read(file) {
            let read = ThemeFile.read(bytes)
            self.theme = read.theme
            self.saved = read.saved
        } else {
            self.theme = AppTheme()
        }
        skinTheme = Self.skinBasis(self.theme)
    }

    /// The skin for the Customize tokens: the one place views get their colours from. Reads
    /// `skinTheme`, so the backdrop's blur, brightness and saturation and the theme's name (which
    /// only the backdrop and the studio show) do not re-evaluate the window.
    func skin(tokens: DesignTokens) -> Skin { skinTheme.resolved(coverPalette: coverPalette, tokens: tokens) }

    /// The theme without what the skin does not hold.
    static func skinBasis(_ t: AppTheme) -> AppTheme {
        var b = t
        let d = AppTheme()
        b.name = d.name
        b.glass.backdropBlur = d.glass.backdropBlur
        b.glass.backdropVeil = d.glass.backdropVeil
        b.glass.backdropSaturation = d.glass.backdropSaturation
        b.style = nil
        return b
    }

    /// Writes 0.4 s after the last change: a slider drag writes once.
    private func scheduleSave() {
        guard file != nil else { return }
        saving?.cancel()
        saving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Before quitting: writes a change still waiting its 0.4 s.
    func finishSaving() { if let saving, !saving.isCancelled { saveNow() } }

    func saveNow() {
        saving?.cancel()
        guard let file else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(Array(ThemeFile.json(theme: theme, saved: saved).pretty.utf8), to: file)
    }

    private func needsArtwork(_ t: AppTheme) -> Bool { t.accentMode == .cover || t.backdrop == .art }

    /// Feeds the playing track's cover to the theme. Sampling and blurring run off the main
    /// actor; a newer cover always wins over an older one.
    func ingestArtwork(key: String?, force: Bool = false) {
        guard force || key != artworkKey else { return }
        artworkKey = key
        ingestGeneration += 1
        let generation = ingestGeneration
        guard needsArtwork(theme), let key else {
            set(image: nil, palette: nil)
            return
        }
        let source = coverSource, glass = theme.glass, light = theme.isLight
        Task.detached(priority: .userInitiated) { [weak self] in
            let (image, palette) = Self.ingest(key, source, glass, light: light)
            await self?.applyIngested(image: image, palette: palette, generation: generation)
        }
    }

    /// The same work at once, on the caller (headless screens render a single frame).
    func ingestNow(key: String?) {
        artworkKey = key
        ingestGeneration += 1
        guard needsArtwork(theme), let key else { set(image: nil, palette: nil); return }
        let (image, palette) = Self.ingest(key, coverSource, theme.glass, light: theme.isLight)
        set(image: image, palette: palette)
    }

    /// Only what changed is set: views that read the accent stay put when the next cover has the same one.
    private func set(image: RenderImage?, palette: CoverPalette?) {
        if image != artworkImage { artworkImage = image }
        if palette != coverPalette { coverPalette = palette }
        let accent = palette?.accent
        if accent != coverAccent { coverAccent = accent }
    }

    nonisolated private static func ingest(_ key: String, _ source: (String) -> Bitmap?, _ glass: AppTheme.Glass, light: Bool) -> (RenderImage?, CoverPalette?) {
        guard let cover = source(key) else { return (nil, nil) }
        let palette = AlbumColorExtractor.palette(from: cover, light: light)
        let backdrop = BackdropArtwork.render(cover).map {
            let blurred = BackdropArtwork.blurredForWindow($0, sigma: glass.backdropBlur, saturation: glass.backdropSaturation)
            return RenderImage(light ? BackdropArtwork.lifted(blurred) : BackdropArtwork.dimmed(blurred))
        }
        return (backdrop, palette)
    }

    private func applyIngested(image: RenderImage?, palette: CoverPalette?, generation: Int) {
        guard generation == ingestGeneration, needsArtwork(theme) else { return }
        set(image: image, palette: palette)
    }
}

extension Color {
    /// The color as 24-bit sRGB.
    func toHex() -> UInt32 {
        func ch(_ v: Double) -> UInt32 { UInt32(min(255, max(0, (v * 255).rounded()))) }
        return (ch(red) << 16) | (ch(green) << 8) | ch(blue)
    }
}

/// A 1px divider — panels are separated by hairlines, not shadows.
/// Horizontal ones stop short of the pane edge so they never run into a corner.
struct Hairline: View {
    var color: Color
    var vertical = false
    var inset: Double? = nil

    var body: some View {
        let pad = inset ?? (vertical ? 0 : 12)
        return color
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .padding(vertical ? EdgeInsets(top: pad, leading: 0, bottom: pad, trailing: 0)
                              : EdgeInsets(top: 0, leading: pad, bottom: 0, trailing: pad))
    }
}

// The resolved theme (Theme/Theme.swift: `AppTheme.resolved`) as Polymer theme tokens, under the
// names the views already read: background = bgVoid, surface = bgPanel, surfaceElevated = bgRaised,
// surfaceGlass = black (white in a light theme) at the panel opacity, textMuted = textTertiary, accentText = textOnAccent,
// border / hairline / separator = hairline.

extension Theme {
    /// The stock look: the default `AppTheme` with the default tokens and no cover.
    static let i2s: Theme = .i2s(Skin.stock)

    /// Polymer tokens for a styled skin.
    static func i2s(_ skin: Skin) -> Theme {
        var t = Theme.pgr
        t.name = "i2s"
        t.colors.background = skin.bgVoid
        t.colors.surface = skin.bgPanel
        t.colors.surfaceElevated = skin.bgRaised
        if skin.pane == .glass {
            // Buttons, fields and menus' buttons lie on glass: a wash of the ink over it, never a slab.
            t.colors.surface = skin.textPrimary.opacity(0.05)
            t.colors.surfaceElevated = skin.textPrimary.opacity(0.08)
        }
        t.colors.surfaceGlass = (skin.pane == .glass ? (skin.isLight ? .white : .black) : skin.bgPanel).opacity(skin.panelOpacity)
        t.colors.textPrimary = skin.textPrimary
        t.colors.textSecondary = skin.textSecondary
        t.colors.textMuted = skin.textTertiary
        t.colors.textDisabled = skin.textDisabled
        t.colors.accent = skin.accent
        t.colors.accentText = skin.textOnAccent
        t.colors.border = skin.hairline
        t.colors.hairline = skin.hairline
        t.colors.separator = skin.hairline
        t.colors.selection = skin.selectionStyle == .fill ? skin.selection : skin.textPrimary.opacity(0.07)
        t.colors.hover = skin.hover
        t.colors.stripe = skin.bgRowAlt
        t.colors.focusRing = skin.accent
        // Menus, the palette and popovers: frosted glass in the window's (cover-derived) tint over
        // a blur of what is behind them (meimei `MenuSurface`).
        t.glass = ThemeGlass(enabled: true, blurRadius: 18, tint: skin.glassTint.opacity(skin.pane == .glass ? min(0.85, skin.panelOpacity + 0.1) : 1), saturation: 1.1)
        guard skin.radius > 0 else { return t }
        return t.withRadii(ThemeRadii(small: min(10, skin.radius * 0.5), medium: skin.radius, large: min(28, skin.radius * 1.4), pill: 999))
    }
}

extension EnvironmentValues {
    /// The styled skin of the window (glass, ticks, backdrop values the Polymer theme doesn't carry).
    var skin: Skin {
        get { self[SkinKey.self] }
        set { self[SkinKey.self] = newValue }
    }
}

private struct SkinKey: EnvironmentKey {
    static let defaultValue: Skin = .stock
}
