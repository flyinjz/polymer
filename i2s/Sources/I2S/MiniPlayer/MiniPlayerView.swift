// The Mini Player window (meimei's MiniPlayerView): window squares, cover, title and artist,
// seek bar with times, transport, volume and the always-on-top pin, over the blurred cover.
// Floating, no title bar; the whole window drags. Shares the app's one `Player`, so it keeps
// playing when the main window closes. Ids: `mini-*`.
import Polymer

struct MiniPlayerView: View {
    static let size = Size(width: 480, height: 88)
    let player: Player
    let fonts: UIFonts
    @State private var unmuted = 1.0
    /// The window starts floating (`Window(floating:)`); the pin turns it off and on.
    @State private var pinned = true
    @Environment(\.windowControl) private var window
    @Environment(\.theme) private var theme

    var body: some View {
        let track = player.current
        let c = theme.colors
        HStack(spacing: 12) {
            WindowSquares(prefix: "mini").frame(width: 46, alignment: .leading)
            Group {
                if let track {
                    CoverView(library: player.library, key: track.coverKey, size: 62, type: PanelType(fonts: fonts))
                } else {
                    c.surfaceElevated.frame(width: 62, height: 62)
                }
            }
            .border(c.hairline, width: 1)
            .element(.miniCover)
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.title ?? "Nothing playing").styledFont(Font(fonts.title.face, size: 13)).foregroundStyle(c.textPrimary)
                    .lineLimit(1).element(.miniTitle)
                Text(track?.artist ?? "i2s").styledFont(Font(fonts.mono.face, size: 11)).foregroundStyle(c.textSecondary)
                    .lineLimit(1).element(.miniArtist)
                MiniTimeline(player: player, font: Font(fonts.mono.face, size: 9.5)).element(.miniTimes)
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    IconButton(glyph: Glyph.previous, font: fonts.iconSmall, width: 24) { player.previous() }.accessibilityIdentifier("mini-previous")
                    IconButton(glyph: player.isPlaying ? Glyph.pause : Glyph.play, font: Font(fonts.icon.face, size: 22), width: 30,
                               color: c.textPrimary) { player.toggle() }.accessibilityIdentifier("mini-play")
                    IconButton(glyph: Glyph.next, font: fonts.iconSmall, width: 24) { player.next() }.accessibilityIdentifier("mini-next")
                }
                HStack(spacing: 4) {
                    Button {
                        pinned.toggle()
                        window.setFloating(pinned)
                    } label: {
                        Text(pinned ? EQGlyph.pin : EQGlyph.pinOff).font(fonts.iconSmall)
                            .foregroundStyle(pinned ? c.textPrimary : c.textMuted).frame(width: 18, height: 14)
                    }
                    .accessibilityIdentifier("mini-pin")
                    .help(pinned ? "Always on top: on" : "Always on top: off")
                    Button {
                        if player.volume > 0 { unmuted = player.volume; player.setVolume(0) } else { player.setVolume(unmuted) }
                    } label: {
                        Text(player.volume > 0 ? Glyph.volume : Glyph.volumeOff).font(fonts.iconSmall).foregroundStyle(c.textSecondary)
                            .frame(width: 18, height: 14)
                    }
                    .accessibilityIdentifier("mini-mute")
                    BarSlider(value: player.volume, range: 0...1, width: 44) { player.setVolume($0) }.accessibilityIdentifier("mini-volume")
                }
            }
            .element(.miniTransport)
        }
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 12))
        .frame(width: Self.size.width, height: Self.size.height)
        .font(Font(fonts.mono.face, size: 12))
        .background(WindowDragArea { MiniBackdrop(player: player, fonts: fonts) }.accessibilityIdentifier("mini-drag"))
    }
}

/// Elapsed time, the seek bar and the length: the only views a position tick re-evaluates. A drag
/// shows the dragged time and seeks on release (meimei `MiniSeekBar`).
private struct MiniTimeline: View {
    let player: Player
    let font: Font
    @State private var seeking: Double?
    @Environment(\.theme) private var theme
    @Environment(\.textLook) private var look

    var body: some View {
        let position = seeking ?? player.position, duration = player.duration
        HStack(spacing: 6) {
            Text(Format.clock(Int(position))).foregroundStyle(look.color(theme.colors.textPrimary, theme.colors))
            BarSlider(value: position, range: 0...max(duration, 0.001), width: 110, editing: { seeking = $0 ? player.position : nil }) { v in
                if seeking != nil { seeking = v } else { player.seek(v) }
            } commit: { player.seek($0) }
            .accessibilityIdentifier("mini-seek")
            Text(Format.clock(Int(duration))).foregroundStyle(look.color(theme.colors.textMuted, theme.colors))
        }
        .font(look.font(font))
    }
}

/// The playing cover, blurred behind everything (as the main window's backdrop).
private struct MiniBackdrop: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            theme.colors.background
            if let track = player.current {
                CoverView(library: player.library, key: track.coverKey, size: MiniPlayerView.size.width, type: PanelType(fonts: fonts), pixels: 128)
                    .opacity(0.55)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                BackdropBlur(radius: 40).frame(maxWidth: .infinity, maxHeight: .infinity)
                // A light window washes the cover pale, so its dark ink reads.
                if theme.colors.isLight { Color(white: 1, opacity: 0.72) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}
