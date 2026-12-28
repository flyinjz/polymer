// Sheets (G3): a modal panel over a dimmed view. The view underneath takes no
// clicks and no focus while the sheet is up (focus stays inside the sheet,
// Tab cycles there). Escape runs the cancel button (or just closes), Return
// runs the primary one. Content can close it with `@Environment(\.dismiss)`.
import PolymerBase
import PolymerUI

/// A button in a sheet's button row.
public struct SheetButton {
    public enum Role: Sendable { case cancel, primary, destructive, plain }
    public var title: String
    public var role: Role
    public var action: @MainActor () -> Void
    /// A disabled button is drawn dimmed; clicks and Return do nothing.
    public var isEnabled: Bool

    public init(_ title: String, role: Role = .plain, isEnabled: Bool = true, action: @escaping @MainActor () -> Void = {}) {
        self.title = title; self.role = role; self.action = action; self.isEnabled = isEnabled
    }
}

extension View {
    /// Shows a modal sheet over this view while `isPresented` is true: a square pgr panel with
    /// `title`, `content` and a row of `buttons` (each closes the sheet after its action).
    /// Apply it to the window's root view so the dim covers everything.
    public func polymerSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        title: String,
        subtitle: String? = nil,
        width: Double = 420,
        status: String? = nil,
        buttons: [SheetButton] = [],
        @ViewBuilder content: () -> SheetContent
    ) -> some View {
        SheetHost(base: self, isPresented: isPresented, title: title, subtitle: subtitle, width: width, status: status, buttons: buttons,
                  sheetContent: content())
    }
}

private struct SheetHost<Base: View, SheetContent: View>: View, HiddenFromElementTree {
    let base: Base
    @Binding var isPresented: Bool
    let title: String
    let subtitle: String?
    let width: Double
    let status: String?
    let buttons: [SheetButton]
    let sheetContent: SheetContent

    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            base.allowsHitTesting(!isPresented)
            if isPresented {
                // The dim takes every click outside the panel, so nothing underneath reacts.
                theme.colors.background.opacity(0.6)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                SheetPanel(title: title, subtitle: subtitle, width: width, status: status, buttons: buttons, close: { isPresented = false }, content: sheetContent)
                    .environment(\.dismiss, DismissAction(id: 1) { isPresented = false })
            }
        }
    }
}

private struct SheetPanel<Content: View>: View {
    let title: String
    let subtitle: String?
    let width: Double
    let status: String?
    let buttons: [SheetButton]
    let close: @MainActor () -> Void
    let content: Content

    @Environment(\.theme) private var theme
    @Environment(\.customizeScale) private var scale
    @FocusState private var focused: Bool

    var body: some View {
        let s = theme.spacing
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let subtitle { Text(subtitle).foregroundStyle(theme.colors.textMuted) }
            }
            .padding(horizontal: s.md, vertical: s.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            HairlineDivider()
            content
                .padding(s.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !buttons.isEmpty {
                HairlineDivider()
                HStack(spacing: s.sm) {
                    if let status { Text(status).foregroundStyle(theme.colors.textMuted).lineLimit(1) }
                    Spacer(minLength: 0)
                    ForEach(0..<buttons.count) { i in
                        Button(buttons[i].title) { run(buttons[i]) }
                            .buttonStyle(style(buttons[i].role))
                            .disabled(!buttons[i].isEnabled)
                    }
                }
                .padding(horizontal: s.md, vertical: s.sm)
            }
        }
        .frame(width: width * scale)
        .background(ThemedSurfaceFill(color: theme.colors.surfaceElevated, cornerRadius: theme.radii.medium))
        .border(theme.colors.border, width: theme.borders.borderWidth, cornerRadius: theme.radii.medium)
        .focusable()
        .focused($focused)
        .onChange(of: true, initial: true) { _, _ in focused = true }
        .onKeyPress(.escape) {
            if let cancel = buttons.first(where: { $0.role == .cancel }) { run(cancel) } else { close() }
            return .handled
        }
        .onKeyPress(.return) {
            guard let primary = buttons.first(where: { $0.role == .primary }) else { return .ignored }
            if primary.isEnabled { run(primary) }
            return .handled
        }
        .accessibilityIdentifier("sheet")
        .polymerCustomizable("polymer.sheet")
    }

    private func run(_ b: SheetButton) {
        b.action()
        close()
    }

    private func style(_ role: SheetButton.Role) -> PolymerButtonStyle {
        switch role {
        case .primary: .polymerPrimary
        case .destructive: .polymerDestructive
        case .cancel, .plain: .polymerSecondary
        }
    }
}
