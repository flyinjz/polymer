import Polymer

extension Theme {
    /// The i2s look: pgr geometry on a neutral near-black window, grays and one violet accent.
    /// Measured from Tests/Reference/main-default.png.
    static let i2s: Theme = {
        var t = Theme.pgr
        t.name = "i2s"
        t.colors.background = Color(hex: 0x0A0A0A)
        t.colors.surface = Color(hex: 0x121212)
        t.colors.surfaceElevated = Color(hex: 0x151515)
        t.colors.surfaceGlass = Color(hex: 0x121212, opacity: 0.72)
        t.colors.textPrimary = Color(hex: 0xEBEBEB)
        t.colors.textSecondary = Color(hex: 0x939393)
        t.colors.textMuted = Color(hex: 0x606060)
        t.colors.textDisabled = Color(hex: 0x616161)
        t.colors.accent = Color(hex: 0x7961DE)
        t.colors.accentText = Color(hex: 0xF5F3FE)
        t.colors.border = Color(hex: 0x282828)
        t.colors.hairline = Color(hex: 0x282828)
        t.colors.separator = Color(hex: 0x282828)
        t.colors.selection = Color(hex: 0x7961DE, opacity: 0.1)
        t.colors.focusRing = Color(hex: 0x7961DE)
        return t
    }()
}
