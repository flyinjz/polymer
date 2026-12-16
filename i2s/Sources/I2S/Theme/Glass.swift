import Polymer

// Ported from meimei macOS/Views/Chrome/Glass.swift: the glass pane (control layer), the content
// layer, the corner ticks and the window backdrop. Values come from the theme (`Skin`), so the
// theme creator changes them in one place. Not ported: the platform behind-window blur
// (`PlatformBehindWindowBlur`, NSVisualEffectView), `InWindowGlass`, the sheet/secondary-window
// NSWindow plumbing, and `PaneResizeHandle` (Customize/PaneResize.swift resizes panes).

/// The layout grid: the gap between panes and between panes and the window edge (meimei
/// `Corners.inset`; here the Customize `gap` token, 6 by default).
enum Corners {
    static let inset = 6.0
}

private enum PanelSeamsKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// True on a zero-gap panes grid: panes draw no border of their own and the grid draws one
    /// shared seam per boundary instead (see `PaneSeams`).
    var panelSeams: Bool {
        get { self[PanelSeamsKey.self] }
        set { self[PanelSeamsKey.self] = newValue }
    }
}

extension View {
    /// A panel of the control layer (sidebar, rails, bars): dark frosted glass
    /// of our own making — a translucent fill over the blurred backdrop, a
    /// 1px border, a faint top highlight — drawn the same on every platform.
    func glassSurface(_ skin: Skin, fill extra: Color? = nil, ticks: Bool? = nil, gradient: GradientFill? = nil, border: Bool = true) -> some View {
        surface(skin, opacity: skin.panelOpacity, highlight: true, fill: extra, ticks: ticks, gradient: gradient, border: border)
    }

    /// The content layer (the library, the EQ graph): denser and darker
    /// than the control panels, so the panels read as a separate layer.
    func contentSurface(_ skin: Skin, fill extra: Color? = nil, ticks: Bool? = nil, gradient: GradientFill? = nil, border: Bool = true) -> some View {
        surface(skin, opacity: min(0.95, skin.contentOpacity), highlight: false, fill: extra, ticks: ticks, gradient: gradient, border: border)
    }

    /// A Customize fill or gradient lies over the glass tint, so it shows at its own strength.
    private func surface(_ skin: Skin, opacity: Double, highlight: Bool, fill extra: Color?, ticks: Bool?, gradient: GradientFill?, border: Bool) -> some View {
        background(ZStack {
            skin.glassTint.opacity(opacity)
            if let extra { extra }
            if let gradient { gradient }
        })
        .overlay(
            Color.clear.border(skin.hairline, width: border ? skin.borderWidth : 0)
                .allowsHitTesting(false)
        )
        .fuiCorners(skin, show: ticks ?? skin.showTicks)
    }

    /// Corner ticks removed (clean glass borders only).
    func fuiCorners(_ skin: Skin, show: Bool? = nil, length: Double? = nil) -> some View {
        self
    }
}

/// The four ticks: two 1px bars per corner.
struct FUICorners: View {
    var color: Color
    var length: Double

    var body: some View {
        ZStack {
            tick(.topLeading); tick(.topTrailing); tick(.bottomLeading); tick(.bottomTrailing)
        }
    }

    private func tick(_ corner: Alignment) -> some View {
        ZStack(alignment: corner) {
            color.frame(width: length, height: 1)
            color.frame(width: 1, height: length)
        }
        .frame(width: length, height: length)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
    }
}

/// What fills the window behind the panes: the theme's background, and in art mode the playing
/// cover, blurred once per track at 72 px (`ThemeManager`), scaled up to fill and veiled.
/// Reads the playing cover and its image itself, so a track change or a new backdrop
/// re-evaluates only this view (the cover's accent reaches the rest only when it differs).
struct WindowBackdrop: View {
    var skin: Skin
    let themes: ThemeManager
    let player: Player
    /// The cover to theme with when nothing is playing, so the window is never a plain black void.
    var ambientKey: String? = nil
    @State private var previousArtwork: RenderImage?

    var body: some View {
        let artwork = themes.artworkImage, veil = themes.theme.glass.backdropVeil
        let showPrev = previousArtwork != nil && previousArtwork != artwork
        let coverKey = player.current?.coverKey ?? ambientKey
        return ZStack {
            skin.bgVoid
            if skin.backdrop == .art, let artwork {
                // Blurred once at thumbnail size and scaled up: a live
                // full-window blur re-rendered on every frame of every
                // animation and resize.
                if showPrev, let prev = previousArtwork {
                    Image(prev)
                        .resizable()
                        .interpolation(.bilinear)
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Image(artwork)
                    .resizable()
                    .interpolation(.bilinear)
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    .id(artwork)
                    .animation(.easeInOut(duration: 0.8), value: artwork)
                Color(white: 0, opacity: veil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .onChange(of: coverKey, initial: true) { _, key in themes.ingestArtwork(key: key) }
        .onChange(of: artwork) { old, new in
            previousArtwork = (old != nil && new != nil && old != new) ? old : nil
        }
    }
}
