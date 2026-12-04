import Polymer

extension Theme {
    /// The i2s look: pgr geometry on a purple-tinted dark window, dim grays and one violet accent.
    /// `textDisabled` doubles as the panels' corner-tick colour.
    static let i2s: Theme = {
        var t = Theme.pgr
        t.name = "i2s"
        t.colors.background = Color(hex: 0x1C1024)
        t.colors.surface = Color(hex: 0x150E19)
        t.colors.surfaceElevated = Color(hex: 0x221E26)
        t.colors.surfaceGlass = Color(hex: 0x150E19, opacity: 0.72)
        t.colors.textPrimary = Color(hex: 0x6A6A6A)
        t.colors.textSecondary = Color(hex: 0x4A484B)
        t.colors.textMuted = Color(hex: 0x383839)
        t.colors.textDisabled = Color(hex: 0x48464A)
        t.colors.accent = Color(hex: 0x42376E)
        t.colors.accentText = Color(hex: 0x6E6D72)
        t.colors.border = Color(hex: 0x241E28)
        t.colors.hairline = Color(hex: 0x241E28)
        t.colors.separator = Color(hex: 0x221C25)
        t.colors.selection = Color(hex: 0x3D3466)
        t.colors.focusRing = Color(hex: 0x42376E)
        return t
    }()
}
