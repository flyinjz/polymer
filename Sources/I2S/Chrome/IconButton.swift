import Polymer

/// A Nerd Symbols glyph as a borderless button, in the secondary text colour unless `color` says otherwise.
struct IconButton: View {
    let glyph: String
    let font: Font
    var width = 30.0
    var color: Color? = nil
    let action: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(glyph).font(font).foregroundStyle(color ?? theme.colors.textSecondary)
                .frame(width: width, height: 28)
        }
    }
}
