// Hover text (G13): `.help(_:)` shows a small label by the view once the pointer has rested on it
// for `Tooltip.delay` seconds; it goes as soon as the pointer leaves or presses. It is drawn over
// everything in the window, on the right-click menus' surface and in their type, and kept inside
// the window. Nothing is built until the pointer is over the view.
import PolymerApp
import PolymerBase
import PolymerUI

public enum Tooltip {
    /// Seconds the pointer rests on a view before its tooltip shows (macOS uses about this).
    public static let delay = 0.6
    /// The widest a label gets before its text wraps.
    static let maxWidth = 320.0
}

extension View {
    /// Shows `text` as a tooltip by this view after the pointer rests on it (SwiftUI's `.help`).
    /// Shortcuts written with Mac symbols are named for the user's keyboard (`KeyShortcut.label`).
    public func help(_ text: String) -> some View {
        TooltipHost(content: self, text: text)
    }
}

private struct TooltipHost<Content: View>: View, HiddenFromElementTree {
    let content: Content
    let text: String
    @State private var hovering = false

    var body: some View {
        content
            .onHover { hovering = $0 }
            .floatingLabel(isPresented: hovering && !text.isEmpty, maxWidth: Tooltip.maxWidth) { TooltipBubble(text: text) }
    }
}

private struct TooltipBubble: View {
    let text: String
    @State private var shown = false
    @Environment(\.theme) private var theme
    @Environment(\.font) private var font
    @Environment(\.menuLook) private var look

    var body: some View {
        let label = Text(KeyShortcut.label(text))
        let k = look?.scale ?? 1
        (font.menu(look, 11 * k).map { label.font($0) } ?? label)
            .foregroundStyle(theme.colors.textPrimary)
            .padding(horizontal: 9 * k, vertical: 5 * k)
            .menuSurface(radius: min(look?.cornerRadius ?? theme.radii.medium * k, 9 * k))
            .opacity(shown ? 1 : 0)
            .onChange(of: true, initial: true) { _, _ in
                withAnimation(.easeOut(duration: 0.1).delay(Tooltip.delay)) { shown = true }
            }
            .accessibilityIdentifier("tooltip")
            .polymerCustomizable("polymer.tooltip")
    }
}
