import Polymer

/// The boxed bar under the top strip: transport on the left; cover, title, "Artist — Album" and
/// the seek bar in the middle; lyrics, queue, equalizer and volume on the right.
struct PlayerBar: View {
    let player: Player
    let fonts: UIFonts
    /// The level the volume icon restores after muting.
    @State private var unmuted = 1.0
    @Environment(\.theme) private var theme

    var body: some View {
        PanelBox {
            ZStack {
                HStack(spacing: 0) {
                    transport
                    Spacer()
                    side
                }
                nowPlaying.offset(x: -4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 58)
    }

    private var transport: some View {
        let on = theme.colors.textPrimary
        return HStack(spacing: 0) {
            IconButton(glyph: Glyph.shuffle, font: fonts.icon, color: player.shuffle ? on : nil) { player.toggleShuffle() }.accessibilityIdentifier("shuffle")
            IconButton(glyph: Glyph.previous, font: fonts.step, width: 32) { player.previous() }
            IconButton(glyph: player.isPlaying ? Glyph.pause : Glyph.play, font: fonts.iconLarge, width: 36,
                       color: theme.colors.textPrimary) { player.toggle() }
            IconButton(glyph: Glyph.next, font: fonts.step, width: 31) { player.next() }
            IconButton(glyph: player.repeatMode == .one ? Glyph.repeatOne : Glyph.repeatAll, font: fonts.iconSmall,
                       color: player.repeatMode == .off ? nil : on) { player.cycleRepeat() }.accessibilityIdentifier("repeat")
        }
        .padding(EdgeInsets(top: 0, leading: 13, bottom: 0, trailing: 0))
    }

    private var nowPlaying: some View {
        HStack(spacing: 14.5) {
            if let c = player.current {
                CoverArt(index: player.tracks[c].cover, size: 44, type: PanelType(fonts: fonts))
            } else {
                theme.colors.surfaceElevated.frame(width: 44, height: 44)
            }
            VStack(spacing: 0) {
                Text(title).font(fonts.title).foregroundStyle(theme.colors.textPrimary).lineLimit(1).frame(height: 17)
                Text(subtitle).font(fonts.status).foregroundStyle(theme.colors.textSecondary).lineLimit(1).frame(height: 17)
                HStack(spacing: 8) {
                    Text(Format.clock(Int(player.position))).frame(width: 30, alignment: .trailing)
                    BarSlider(value: player.position, range: 0...player.duration, width: 335) { player.seek($0) }
                    Text("-" + Format.clock(Int(player.duration - player.position))).frame(width: 30, alignment: .leading)
                }
                .font(fonts.time)
                .foregroundStyle(theme.colors.textMuted)
                .frame(height: 18)
            }
            .frame(width: 412)
            .padding(EdgeInsets(top: 3, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private var side: some View {
        HStack(spacing: 0) {
            Text(Glyph.lyrics).frame(width: 30)
            Text(Glyph.queue).frame(width: 30)
            Text(Glyph.equalizer).frame(width: 30)
            IconButton(glyph: player.volume > 0 ? Glyph.volume : Glyph.volumeOff, font: fonts.icon) {
                if player.volume > 0 { unmuted = player.volume; player.setVolume(0) } else { player.setVolume(unmuted) }
            }
            .accessibilityIdentifier("mute")
            .padding(EdgeInsets(top: 0, leading: 3.5, bottom: 0, trailing: 0))
            BarSlider(value: player.volume, range: 0...1, width: 84) { player.setVolume($0) }
        }
        .font(fonts.icon)
        .foregroundStyle(theme.colors.textSecondary)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 16))
    }

    private var title: String { player.current.map { player.tracks[$0].title } ?? "Nothing playing" }
    private var subtitle: String { player.current.map { "\(player.tracks[$0].artist) — \(player.tracks[$0].album)" } ?? " " }
}
