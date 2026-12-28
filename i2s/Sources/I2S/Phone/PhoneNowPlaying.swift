import Polymer

/// The playing song as a floating glass bar over the library: cover, title and artist, play and
/// next. A tap anywhere else on it raises Now Playing.
struct PhoneMiniPlayer: View {
    let player: Player
    let type: PhoneType
    let skin: Skin
    let width: Double
    let open: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let track = player.current
        HStack(spacing: 12) {
            CoverView(library: player.library, key: track?.coverKey, size: 44, type: PanelType(fonts: type.fonts))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.title ?? "").styledFont(type.strong(15)).lineLimit(1)
                Text(track?.displayArtist ?? "").styledFont(type.text(13)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PhoneIconButton(glyph: player.isPlaying ? Glyph.pause : Glyph.play, size: 22, id: "phone-mini-play") { player.toggle() }
            PhoneIconButton(glyph: Glyph.next, size: 20, id: "phone-mini-next") { player.next() }
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 6))
        .frame(width: width, height: 64)
        .background(PhoneGlass(skin: skin, radius: 18))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityIdentifier("phone-mini-player")
        .environment(\.phoneType, type)
    }
}

/// The bar's glass: the theme's raised surface on its solid background, so what scrolls under it
/// never shows through, a faint lift and one hairline.
struct PhoneGlass: View {
    let skin: Skin
    let radius: Double
    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: radius).foregroundStyle(Self.solid(skin.bgVoid))
            RoundedRectangle(cornerRadius: radius).foregroundStyle(skin.bgRaised)
            RoundedRectangle(cornerRadius: radius).foregroundStyle(skin.lift(max(0.04, skin.topHighlight * 0.5)))
        }
        .overlay(Color.clear.border(skin.hairline, width: 1, cornerRadius: radius))
        .allowsHitTesting(false)
    }

    static func solid(_ c: Color) -> Color { Color(red: c.red, green: c.green, blue: c.blue) }
}

private enum PhoneTypeKey: EnvironmentKey {
    static var defaultValue: PhoneType? { nil }
}

extension EnvironmentValues {
    /// The phone's type, for its small parts.
    var phoneType: PhoneType? {
        get { self[PhoneTypeKey.self] }
        set { self[PhoneTypeKey.self] = newValue }
    }
}

/// A bare glyph with a finger-sized target (44 pt).
struct PhoneIconButton: View {
    let glyph: String
    let size: Double
    var tint: Color? = nil
    let id: String
    let action: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.theme) private var theme
    var body: some View {
        Button(action: action) {
            Text(glyph).styledFont(type?.icon(size) ?? Font.icon(size))
                .foregroundStyle(tint ?? theme.colors.textPrimary)
                .frame(width: max(44, size * 1.8), height: max(44, size * 1.8))
        }
        .accessibilityIdentifier(id)
    }
}

/// Now Playing: the cover large on the glass, the song, a seek bar that follows the finger, the
/// format line, the transport, then shuffle, repeat and the queue. Swiping down puts it away.
struct PhoneNowPlaying: View {
    let player: Player
    let type: PhoneType
    let skin: Skin
    let backdrop: WindowBackdrop
    let size: Size
    /// The downward pull while the finger is on it, then (pull, speed) when lifted.
    let pulled: (Double) -> Void
    let released: (Double, Double) -> Void
    let dismiss: () -> Void
    let showAlbum: (String) -> Void
    @Environment(\.safeAreaInsets) private var safe
    @Environment(\.theme) private var theme

    var body: some View {
        let track = player.current
        let side = max(160, min(size.width - 48, size.height - safe.top - safe.bottom - 380)).rounded(.down)
        VStack(spacing: 0) {
            // The handle and the cover take the swipe down.
            VStack(spacing: 0) {
                HStack {
                    PhoneIconButton(glyph: PanelGlyph.chevronDown, size: 18, tint: theme.colors.textSecondary, id: "phone-np-close", action: dismiss)
                    Spacer(minLength: 0)
                    skin.lift(0.3).frame(width: 36, height: 5).clipShape(RoundedRectangle(cornerRadius: 2.5))
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(EdgeInsets(top: safe.top, leading: 10, bottom: 10, trailing: 10))
                CoverView(library: player.library, key: track?.coverKey, size: side, type: PanelType(fonts: type.fonts), pixels: Int(side * 3))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .frame(width: size.width, height: side)
                    .onTapGesture { if let key = track?.albumKey { showAlbum(key) } }
                    .accessibilityIdentifier("phone-np-cover")
            }
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { pulled($0.translation.height) }
                .onEnded { v in
                    released(v.translation.height, (v.predictedEndLocation.y - v.location.y) * 15)
                })
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(track?.title ?? "Nothing playing").styledFont(type.strong(22)).lineLimit(1)
                    Text(track?.displayArtist ?? "").styledFont(type.text(18)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let track {
                    PhoneIconButton(glyph: track.liked ? PanelGlyph.heartFilled : PanelGlyph.heart, size: 20,
                                    tint: track.liked ? skin.accent : theme.colors.textSecondary, id: "phone-np-like") {
                        player.library.setLiked([track.id], !track.liked)
                    }
                }
            }
            .padding(EdgeInsets(top: 28, leading: 28, bottom: 16, trailing: 18))
            PhoneSeekBar(player: player, type: type, skin: skin, width: size.width - 56)
                .padding(horizontal: 28)
            if let track {
                PhoneFormatLine(track: track, type: type, skin: skin).padding(EdgeInsets(top: 10, leading: 28, bottom: 0, trailing: 28))
            }
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PhoneIconButton(glyph: Glyph.previous, size: 30, id: "phone-np-previous") { player.previous() }
                Spacer(minLength: 0)
                PhoneIconButton(glyph: player.isPlaying ? Glyph.pause : Glyph.play, size: 44, id: "phone-np-play") { player.toggle() }
                Spacer(minLength: 0)
                PhoneIconButton(glyph: Glyph.next, size: 30, id: "phone-np-next") { player.next() }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 18, leading: 20, bottom: 10, trailing: 20))
            HStack(spacing: 0) {
                PhoneIconButton(glyph: Glyph.shuffle, size: 18, tint: player.shuffle ? skin.accent : theme.colors.textSecondary,
                                id: "phone-np-shuffle") { player.toggleShuffle() }
                Spacer(minLength: 0)
                PhoneIconButton(glyph: player.repeatMode == .one ? Glyph.repeatOne : Glyph.repeatAll, size: 18,
                                tint: player.repeatMode == .off ? theme.colors.textSecondary : skin.accent, id: "phone-np-repeat") { player.cycleRepeat() }
            }
            .padding(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 24))
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: safe.bottom, trailing: 0))
        .frame(width: size.width, height: size.height)
        .background(PhoneNowPlayingBackdrop(skin: skin, backdrop: backdrop))
        .environment(\.phoneType, type)
    }
}

/// The glass Now Playing lies on: its own copy of the blurred cover, a little darker than the library's.
private struct PhoneNowPlayingBackdrop: View {
    let skin: Skin
    let backdrop: WindowBackdrop
    var body: some View {
        ZStack {
            backdrop
            skin.glassTint.opacity(skin.panelOpacity * 0.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {}
    }
}

/// The seek bar: a thin line that thickens under the finger, the time played and the time left.
private struct PhoneSeekBar: View {
    let player: Player
    let type: PhoneType
    let skin: Skin
    let width: Double
    /// Where the finger is, as a fraction, while seeking.
    @State private var scrub: Double?
    @Environment(\.theme) private var theme

    var body: some View {
        let duration = player.duration
        let fraction = scrub ?? (duration > 0 ? min(1, max(0, player.position / duration)) : 0)
        let shown = fraction * duration
        let thick = scrub == nil ? 4.0 : 8.0
        VStack(spacing: 8) {
            ZStack(alignment: .leading) {
                skin.lift(0.18).frame(width: width, height: thick)
                theme.colors.textPrimary.frame(width: max(0, width * fraction), height: thick)
            }
            .clipShape(RoundedRectangle(cornerRadius: thick / 2))
            .frame(width: width, height: 24)
            .contentShape(Rectangle())
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: thick)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in scrub = min(1, max(0, v.location.x / max(1, width))) }
                .onEnded { v in
                    let f = min(1, max(0, v.location.x / max(1, width)))
                    scrub = nil
                    player.seek(f * duration)
                })
            .accessibilityIdentifier("phone-np-seek")
            HStack {
                Text(PhoneTime.clock(shown)).styledFont(type.mono(12)).foregroundStyle(theme.colors.textSecondary)
                Spacer(minLength: 0)
                Text("-" + PhoneTime.clock(max(0, duration - shown))).styledFont(type.mono(12)).foregroundStyle(theme.colors.textSecondary)
            }
        }
    }
}

/// "FLAC · 24-bit · 96 kHz", Hi-Res in the accent.
private struct PhoneFormatLine: View {
    let track: MusicTrack
    let type: PhoneType
    let skin: Skin
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Text(FormatStrip.details(track)).styledFont(type.mono(12)).foregroundStyle(theme.colors.textMuted).lineLimit(1)
            if FormatStrip.isHiRes(track) {
                Text("Hi-Res").styledFont(type.mono(12)).foregroundStyle(skin.accent).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
