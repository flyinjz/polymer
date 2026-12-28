import Polymer

/// A Nerd Symbols glyph as a borderless button, in the secondary text colour unless `color` says
/// otherwise. Under the pointer a soft fill shows how far it can be clicked and a tooltip names
/// what it does (`Glyph.help`). Compared without its action
/// (each button's action is fixed), so a bar re-evaluated around it leaves it alone.
struct IconButton: View, Equatable {
    let glyph: String
    let font: Font
    var width = 30.0
    var color: Color? = nil
    let action: @MainActor () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.controlTint) private var tint
    @State private var hovering = false

    nonisolated static func == (a: IconButton, b: IconButton) -> Bool {
        a.glyph == b.glyph && a.font == b.font && a.width == b.width && a.color == b.color
    }

    var body: some View {
        Button(action: action) {
            Text(glyph).font(font).foregroundStyle(color ?? tint ?? theme.colors.textSecondary)
                .frame(width: width, height: 28)
                .box(theme.colors.textPrimary.opacity(hovering ? 0.08 : 0))
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
        .onHover { hovering = $0 }
        .help(Glyph.help(glyph))
    }
}

/// meimei `PillButtonStyle`'s motion for a pill: `label(hovering)` draws the look, and the change
/// under the pointer eases over 0.12 s. With an `action` it is a button that sinks 1 pt while
/// pressed (0.08 s); without, only the hover (a pill that opens a menu).
struct PillHover<Label: View>: View {
    var enabled = true
    var action: (@MainActor () -> Void)? = nil
    let label: (Bool) -> Label
    @State private var hovering = false

    init(enabled: Bool = true, action: (@MainActor () -> Void)? = nil, @ViewBuilder label: @escaping (Bool) -> Label) {
        self.enabled = enabled; self.action = action; self.label = label
    }

    var body: some View {
        let look = label(hovering && enabled).animation(.easeOut(duration: 0.12), value: hovering && enabled)
        Group {
            if let action {
                Button(action: action) { look }.buttonStyle(PillPress()).disabled(!enabled)
            } else {
                look
            }
        }
        .onHover { hovering = $0 }
    }
}

/// Sinks the label 1 pt while pressed, easing over 0.08 s (meimei `PillButtonStyle`).
struct PillPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.offset(y: configuration.isPressed ? 1 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// A quiet pill's colours (meimei `ButtonLook`, solid fill): at rest as given; under the pointer
/// the label in `primary`, a faint fill of it and a brighter frame.
func pillLook(_ hovering: Bool, primary: Color, rest: Color, restFill: Color, restBorder: Color) -> (fg: Color, fill: Color, border: Color) {
    hovering ? (primary, primary.opacity(0.08), primary.opacity(0.55)) : (rest, restFill, restBorder)
}

// The app's one way to explain a control: a small "?" beside its name, the explanation in its
// tooltip. Labels stay short; nothing explains itself in a line of grey text under it.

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

/// A control's box: a fill and an optional line, its corners following the theme (square in a square
/// look, the panes' small radius in a round one). `radius` overrides it for a box that is not a control.
struct ControlBox<Content: View>: View {
    let content: Content
    let fill: Color?, line: Color?, width: Double, radius: Double?
    @Environment(\.theme) private var theme

    var body: some View {
        let r = radius ?? theme.radii.small
        content
            .background(Group {
                if let fill {
                    if r > 0 { RoundedRectangle(cornerRadius: r).foregroundStyle(fill) } else { fill }
                }
            })
            .border(line ?? .clear, width: line == nil ? 0 : width, cornerRadius: r)
    }
}

extension View {
    func box(_ fill: Color, line: Color? = nil, width: Double = 1, radius: Double? = nil) -> some View {
        ControlBox(content: self, fill: fill, line: line, width: width, radius: radius)
    }

    /// Only the line, its corners following the theme.
    func ring(_ line: Color, width: Double = 1, radius: Double? = nil) -> some View {
        ControlBox(content: self, fill: nil, line: line, width: width, radius: radius)
    }
}

private struct CoverRing<Content: View>: View {
    let content: Content, line: Color, size: Double
    @Environment(\.theme) private var theme
    var body: some View { content.border(line, cornerRadius: theme.coverCorner(size)) }
}

extension View {
    /// The line around a cover drawn at `size`, following the cover's corners.
    func coverRing(_ line: Color, size: Double) -> some View { CoverRing(content: self, line: line, size: size) }
}
