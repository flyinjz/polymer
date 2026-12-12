import Polymer

/// A Nerd Symbols glyph as a borderless button, in the secondary text colour unless `color` says
/// otherwise, with a tooltip naming what it does (`Glyph.help`). Compared without its action
/// (each button's action is fixed), so a bar re-evaluated around it leaves it alone.
struct IconButton: View, Equatable {
    let glyph: String
    let font: Font
    var width = 30.0
    var color: Color? = nil
    let action: @MainActor () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.controlTint) private var tint

    nonisolated static func == (a: IconButton, b: IconButton) -> Bool {
        a.glyph == b.glyph && a.font == b.font && a.width == b.width && a.color == b.color
    }

    var body: some View {
        Button(action: action) {
            Text(glyph).font(font).foregroundStyle(color ?? tint ?? theme.colors.textSecondary)
                .frame(width: width, height: 28)
        }
        .help(Glyph.help(glyph))
    }
}
