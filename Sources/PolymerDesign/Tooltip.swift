// Tooltips (G13): `.help(_:)` shows a small themed label under the view once
// the pointer has rested on it for `Tooltip.delay` seconds; it goes as soon
// as the pointer leaves. Nothing is built until the pointer is over the view.
import PolymerBase
import PolymerUI

public enum Tooltip {
    /// Seconds the pointer rests on a view before its tooltip shows (macOS uses about this).
    public static let delay = 0.6
}

extension View {
    /// Shows `text` as a tooltip under this view after the pointer rests on it (SwiftUI's `.help`).
    public func help(_ text: String) -> some View {
        TooltipHost(content: self, text: text)
    }
}

private struct TooltipHost<Content: View>: View, HiddenFromElementTree {
    let content: Content
    let text: String
    @State private var hovering = false
    @State private var size = Size.zero
    @Environment(\.font) private var font

    var body: some View {
        content
            .onHover { hovering = $0 }
            .onSizeChange { size = $0 }
            .overlay(tip)
    }

    @ViewBuilder
    private var tip: some View {
        if hovering, !text.isEmpty {
            // The overlay centres the bubble on the view; move it so its top-left sits under the
            // view's bottom-left with a 4pt gap. A wide frame lets it be wider than the view.
            let fontSize = font?.size ?? 13
            let line = font.map { Double($0.face.ascender - $0.face.descender + $0.face.lineGap) * $0.size / Double($0.face.unitsPerEm) } ?? fontSize * 1.3
            let bubble = line.rounded(.up) + 8
            TooltipBubble(text: text)
                .frame(width: 480, alignment: .leading)
                .offset(x: (480 - size.width) / 2, y: size.height / 2 + 4 + bubble / 2)
        }
    }
}

private struct TooltipBubble: View {
    let text: String
    @State private var shown = false
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .foregroundStyle(theme.colors.textSecondary)
            .lineLimit(1)
            .padding(horizontal: theme.spacing.sm, vertical: 4)
            .background(ThemedSurfaceFill(color: theme.colors.surfaceElevated, cornerRadius: 0))
            .border(theme.colors.border, width: theme.borders.borderWidth)
            .opacity(shown ? 1 : 0)
            .onChange(of: true, initial: true) { _, _ in
                withAnimation(.linear(duration: 0.08).delay(Tooltip.delay)) { shown = true }
            }
            .zIndex(100)
            .accessibilityIdentifier("tooltip")
            .polymerCustomizable("polymer.tooltip")
    }
}
