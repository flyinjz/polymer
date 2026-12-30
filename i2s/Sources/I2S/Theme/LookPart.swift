import Polymer

/// A theme's parts, each taken from any theme by itself. Every field of `AppTheme` and `LookStyle` besides the name
/// belongs to exactly one (self-test `look-mix`).
enum LookPart: String, CaseIterable, Sendable {
    case color, surface, type, layout, lists, player, effects, controls, motion

    var title: String {
        switch self {
        case .color: "Colors"
        case .surface: "Surface"
        case .type: "Type"
        case .layout: "Layout"
        case .lists: "Lists"
        case .player: "Player"
        case .effects: "Effects"
        case .controls: "Controls"
        case .motion: "Motion"
        }
    }

    /// What comes along, in a few words.
    var help: String {
        switch self {
        case .color: "Every color, the accent, and how much the cover tints them"
        case .surface: "Glass, solid or no panes, the backdrop, corners and lines"
        case .type: "Typeface, variant and headings"
        case .layout: "Where the panes sit, the gap and the status bar"
        case .lists: "Density, selection, stripes, column lines and album groups"
        case .player: "Where the player sits, its style and seek bar"
        case .effects: "Ink covers, start times, dot-matrix and flip digits, idle fade"
        case .controls: "Buttons, icons and window buttons"
        case .motion: "Page changes and the sung line"
        }
    }

    /// Puts `source`'s part on `t`.
    func copy(from source: AppTheme, to t: inout AppTheme) {
        guard let from = source.style else { return copyTheme(from: source, to: &t) }
        copyTheme(from: source, to: &t)
        var s = t.style ?? LookStyle()
        switch self {
        case .color, .surface: break
        case .type:
            s.typeface = from.typeface; s.variant = from.variant; s.headingSize = from.headingSize; s.headingWeight = from.headingWeight
        case .layout:
            s.layout = from.layout; s.gap = from.gap; s.statusBar = from.statusBar
        case .lists:
            s.density = from.density; s.selection = from.selection; s.gridLines = from.gridLines
            s.alternatingRows = from.alternatingRows; s.groupByAlbum = from.groupByAlbum
        case .player:
            s.playerPosition = from.playerPosition; s.playerBar = from.playerBar; s.sliderStyle = from.sliderStyle
        case .effects:
            s.coverInk = from.coverInk; s.accentProgress = from.accentProgress; s.upNextClock = from.upNextClock
            s.dotNumerals = from.dotNumerals; s.flipDigits = from.flipDigits; s.playerFormat = from.playerFormat; s.idleFade = from.idleFade
        case .controls:
            s.buttonFill = from.buttonFill; s.buttonSize = from.buttonSize; s.iconPack = from.iconPack
            s.windowControlStyle = from.windowControlStyle; s.windowControlShape = from.windowControlShape
        case .motion:
            s.pageMotion = from.pageMotion; s.lyrics = from.lyrics
        }
        t.style = s
    }

    private func copyTheme(from source: AppTheme, to t: inout AppTheme) {
        switch self {
        case .color:
            t.colors = source.colors; t.accentMode = source.accentMode; t.glass.coverTint = source.glass.coverTint
            t.glass.backdropSaturation = source.glass.backdropSaturation; t.glass.backdropVeil = source.glass.backdropVeil
        case .surface:
            t.pane = source.pane; t.backdrop = source.backdrop; t.radius = source.radius; t.lineWidth = source.lineWidth
            t.glass.panelOpacity = source.glass.panelOpacity; t.glass.contentOpacity = source.glass.contentOpacity
            t.glass.topHighlight = source.glass.topHighlight; t.glass.backdropBlur = source.glass.backdropBlur
        default: break
        }
    }

    /// `t` has this part as `source` has it.
    func matches(_ source: AppTheme, _ t: AppTheme) -> Bool {
        var copy = t
        self.copy(from: source, to: &copy)
        return copy == t
    }

    /// The part needs a style the theme may not carry (one from before styles).
    var inStyle: Bool { self != .color && self != .surface }
}

extension ThemeManager {
    /// The theme with the type, spacing and controls in use.
    var whole: AppTheme { withCurrentStyle(theme) }

    /// Takes one part of `source`, leaving the rest: one undo step.
    func take(_ part: LookPart, from source: AppTheme) {
        var t = whole
        part.copy(from: source, to: &t)
        apply(t)
    }
}
