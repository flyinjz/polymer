// The quick bar: one line on the selected part with the few edits made most often (smaller,
// larger, bold, colour, align for text; size, fill and hide for panes and controls). Everything
// else is in the Look panel beside the window. Small parts get it above them (below when there
// is no room); panes get it inside their top-right corner, so it never covers a neighbour.
import Polymer

struct QuickBar: View {
    let store: CustomizeStore
    let fonts: UIFonts
    @Environment(\.theme) private var theme
    @State private var size = Size(width: 220, height: QuickBar.height)
    @State private var settled = 0
    @Environment(\.appSettings) private var settings

    static let height = 32.0
    /// The title strip: the bar stays below it.
    static let top = 48.0
    /// A pane's grip and the space around it, left of the bar.
    static let gripRoom = 8.0 + 46 + 16 + 8

    var body: some View {
        // Part frames are only known after layout: `settled` is bumped by the probe below once
        // the window has been laid out after any change, so the bar is placed from fresh frames.
        let _ = settled
        // Read here, not inside the GeometryReader (its closure runs in layout, untracked), so a
        // new selection or edit redraws the bar.
        let part: CustomElement? = store.selected.count == 1 ? store.primary : nil
        let content = part.map { bar($0) }
        let key = probeKey()
        let barSize = size
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                if let part, let content, let f = visibleFrame(part) {
                    content
                        .onSizeChange { s in if s != size { size = s } }
                        .offset(Self.place(size: barSize, part: f, area: proxy.size))
                }
                Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
                    .id("\(key)|\(proxy.size.width)x\(proxy.size.height)")
                    .onSizeChange { _ in settled &+= 1 }
            }
        }
        .environment(\.customizeState, nil)
    }

    /// The part as it shows: content laid out wider than its pane (a table with columns past
    /// the edge) is clipped there, so the part ends where the next pane on its right begins.
    private func visibleFrame(_ e: CustomElement) -> Rect? {
        guard let f = store.engine.frame(of: e.rawValue) else { return nil }
        var maxX = f.maxX
        for p in PaneID.allCases where p.element != e {
            guard let o = store.engine.frame(of: p.element.rawValue), o.minX > f.minX + 1,
                  o.minY < f.maxY, o.maxY > f.minY else { continue }
            maxX = min(maxX, o.minX - 1)
        }
        return Rect(x: f.minX, y: f.minY, width: max(0, maxX - f.minX), height: f.height)
    }

    /// Everything that can move the selected part: a new key makes a new probe, which reports
    /// once it is laid out.
    private func probeKey() -> String {
        let d = settings?.data
        return "\(store.engine.selection)|\(store.engine.revision)|"
            + "\(d?.density.rawValue ?? "")|\(d?.playerBarPosition.rawValue ?? "")|\(d?.showStatusBar ?? true)"
    }

    /// Where the bar goes for a part: inside a pane's top-right corner, else above the part
    /// (below it when the title strip is in the way), always inside the window.
    static func place(size: Size, part f: Rect, area: Size) -> Point {
        let pane = f.height > 120 && f.width > size.width + 16
        var x: Double, y: Double
        if pane {
            // Top-right, clear of the pane's grip (top-left); a pane too narrow for both gets it at the bottom.
            x = f.maxX - size.width - 8
            y = f.width >= size.width + gripRoom ? f.minY + 8 : f.maxY - size.height - 8
        } else {
            x = f.minX
            y = f.minY - size.height - 6
            if y < top { y = f.maxY + 6 }
        }
        x = min(max(6, x), max(6, area.width - size.width - 6))
        y = min(max(top, y), max(top, area.height - size.height - 6))
        return Point(x: x, y: y)
    }

    private func bar(_ e: CustomElement) -> some View {
        let ui = InspectorUI(fonts: fonts, theme: theme)
        let s = store.style(e)
        let c = theme.colors
        return HStack(spacing: 1) {
            sizeButtons(ui, e)
            rule
            switch e.kind {
            case .text:
                let bold = store.weight(e) == .bold
                let design = store.designWeight(e)
                button(ui, "B", help: "Bold", id: "bold", lit: bold, isText: true) {
                    // Off goes back to the design's weight, or to regular when the design is bold.
                    store.edit { $0.weight = bold ? (design == .bold ? .regular : nil) : (design == .bold ? nil : .bold) }
                }
                rule
                ForEach([StyleTone.primary, .secondary, .accent], id: \.self) { t in
                    dot(t.color(c), on: (s.tone ?? .primary) == t, help: t.label.capitalizedFirst, id: "tone-\(t.rawValue)") {
                        store.edit { $0.tone = t == .primary ? nil : t }
                    }
                }
                rule
                ForEach([(TextAlign.leading, TweakIcon.alignLeft, "Left"), (.center, TweakIcon.alignCenter, "Centre"),
                         (.trailing, TweakIcon.alignRight, "Right")], id: \.0) { a in
                    button(ui, a.1, help: "Align \(a.2.lowercased())", id: "align-\(a.2.lowercased())", lit: (s.align ?? .leading) == a.0) {
                        store.edit { $0.align = a.0 == .leading ? nil : a.0 }
                    }
                }
            case .panel:
                let now = PanelFillChoice.of(s)
                ForEach(PanelFillChoice.allCases, id: \.self) { f in
                    square(f, on: now == f, id: "fill-\(f)") { store.edit { f.apply(&$0) } }
                }
                rule
                hide(ui, e)
            case .controls:
                dot(c.textSecondary, on: s.tone != .accent, help: "Theme", id: "tone-theme") { store.edit { $0.tone = nil } }
                dot(c.accent, on: s.tone == .accent, help: "Accent", id: "tone-accent") { store.edit { $0.tone = .accent } }
                rule
                hide(ui, e)
            }
        }
        .padding(3)
        .frame(height: Self.height)
        .background(FloatingGlass(radius: theme.radii.small))
        .ring(Color(white: 1, opacity: 0.16), width: 1)
        .shadow(color: Color(white: 0, opacity: 0.45), radius: 12, y: 5)
        .contentShape(Rectangle())
        .accessibilityIdentifier("quick-bar")
    }

    private var rule: some View {
        theme.colors.textPrimary.opacity(0.14).frame(width: 1, height: 16).padding(horizontal: 3)
    }

    private func sizeButtons(_ ui: InspectorUI, _ e: CustomElement) -> some View {
        let scale = store.customization(e).scale
        let lo = ElementCustomization.minScale, hi = ElementCustomization.maxScale
        return HStack(spacing: 1) {
            button(ui, "A\u{2212}", help: "Smaller", id: "smaller", enabled: scale > lo + 0.001, isText: true, small: true) {
                store.place { $0.scale = max(lo, (($0.scale - 0.05) * 100).rounded() / 100) }
            }
            button(ui, "A+", help: "Larger", id: "larger", enabled: scale < hi - 0.001, isText: true) {
                store.place { $0.scale = min(hi, (($0.scale + 0.05) * 100).rounded() / 100) }
            }
        }
    }

    private func hide(_ ui: InspectorUI, _ e: CustomElement) -> some View {
        let pane = PaneID.allCases.first { $0.element == e }
        let hidden = pane.map { store.layout.hidden.contains($0) } ?? store.customization(e).isHidden
        return button(ui, hidden ? TweakIcon.eyeOff : TweakIcon.eye, help: hidden ? "Show" : "Hide", id: "hide") {
            if hidden { store.unhide(e) } else { store.hide(e) }
        }
    }

    private func button(_ ui: InspectorUI, _ label: String, help: String, id: String, enabled: Bool = true, lit: Bool = false,
                        isText: Bool = false, small: Bool = false, _ run: @escaping @MainActor () -> Void) -> some View {
        QuickButton(label: label, font: isText ? Font(Fonts.face(lit || label == "B" ? "IBMPlexSans-Bold.otf" : "IBMPlexSans-Regular.otf"),
                                                      size: small ? 11 : 12.5, fallbacks: Fonts.fallbacks) : ui.icon,
                    enabled: enabled, lit: lit, run: run)
            .help(help)
            .accessibilityIdentifier("quick-\(id)")
    }

    private func dot(_ color: Color, on: Bool, help: String, id: String, _ run: @escaping @MainActor () -> Void) -> some View {
        Swatch(fill: color, on: on, ring: theme.colors.textPrimary, size: 12)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .onTapGesture { run() }
            .help(help)
            .accessibilityIdentifier("quick-\(id)")
    }

    private func square(_ f: PanelFillChoice, on: Bool, id: String, _ run: @escaping @MainActor () -> Void) -> some View {
        let c = theme.colors
        return ZStack {
            c.textPrimary.opacity(0.12)
            f.overlay
        }
        .frame(width: 14, height: 14)
        .ring(on ? c.accent : c.textPrimary.opacity(0.2), width: 1)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
        .onTapGesture { run() }
        .help(f.title)
        .accessibilityIdentifier("quick-\(id)")
    }
}

/// One of the bar's buttons: lit when its choice is on, brighter under the pointer.
private struct QuickButton: View {
    let label: String
    let font: Font
    let enabled: Bool
    let lit: Bool
    let run: @MainActor () -> Void
    @Environment(\.theme) private var theme
    @State private var hovered = false

    var body: some View {
        let c = theme.colors
        Text(label).font(font)
            .foregroundStyle(!enabled ? c.textMuted.opacity(0.45) : lit ? c.textPrimary : hovered ? c.textPrimary : c.textSecondary)
            .frame(minWidth: 26).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: theme.radii.small)
                .foregroundStyle(lit ? c.textPrimary.opacity(0.14) : hovered && enabled ? c.textPrimary.opacity(0.07) : Color(white: 0, opacity: 0.0001)))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture { if enabled { run() } }
    }
}
