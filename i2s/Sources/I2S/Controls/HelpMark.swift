// The app's one way to explain a control: a small "?" beside its name, the explanation in its
// tooltip. Labels stay short; nothing explains itself in a line of grey text under it.
import Polymer

struct HelpMark: View {
    let text: String
    var size = 11.0
    @Environment(\.theme) private var theme

    init(_ text: String, size: Double = 11) { self.text = text; self.size = size }

    var body: some View {
        Text("\u{F0625}").font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: size))
            .foregroundStyle(theme.colors.textMuted)
            .frame(width: size + 5, height: size + 5)
            .contentShape(Rectangle())
            .help(text)
    }
}
