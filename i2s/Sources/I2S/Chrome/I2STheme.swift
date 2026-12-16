import Polymer

// The resolved theme (Theme/Theme.swift: `AppTheme.resolved`) as Polymer theme tokens, under the
// names the views already read: background = bgVoid, surface = bgPanel, surfaceElevated = bgRaised,
// surfaceGlass = black at the panel opacity, textMuted = textTertiary, accentText = textOnAccent,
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
        t.colors.surfaceGlass = Color(white: 0, opacity: skin.panelOpacity)
        t.colors.textPrimary = skin.textPrimary
        t.colors.textSecondary = skin.textSecondary
        t.colors.textMuted = skin.textTertiary
        t.colors.textDisabled = skin.textDisabled
        t.colors.accent = skin.accent
        t.colors.accentText = skin.textOnAccent
        t.colors.border = skin.hairline
        t.colors.hairline = skin.hairline
        t.colors.separator = skin.hairline
        t.colors.selection = skin.selection
        t.colors.hover = skin.hover
        t.colors.stripe = skin.bgRowAlt
        t.colors.focusRing = skin.accent
        // Menus, the palette and popovers: frosted glass in the window's (cover-derived) tint over
        // a blur of what is behind them (meimei `MenuSurface`).
        t.glass = ThemeGlass(enabled: true, blurRadius: 18, tint: skin.glassTint.opacity(min(0.85, skin.panelOpacity + 0.1)), saturation: 1.1)
        return t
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
