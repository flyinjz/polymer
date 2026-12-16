import Polymer

/// The boxed bar under the top strip (meimei `PlayerBarView`): transport on the left; cover,
/// title, "Artist — Album" and the seek bar in the middle; lyrics, Up Next, equalizer and volume
/// on the right. Bare glyphs, no button chrome.
///
/// The bar itself reads nothing from the player: each part observes only what it shows, so a
/// track change re-evaluates the title, cover and times, a position tick only the times and the
/// seek bar, and play/pause only the transport.
struct PlayerBar: View {
    let player: Player
    let fonts: UIFonts

    var body: some View {
        PanelBox(.playerBar, height: 58) {
            ZStack {
                HStack(spacing: 0) {
                    PlayerTransport(player: player, fonts: fonts)
                    Spacer()
                    PlayerSideButtons(player: player, fonts: fonts)
                }
                PlayerNowPlaying(player: player, fonts: fonts).offset(x: -4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Shuffle, previous, play / pause, next, repeat.
private struct PlayerTransport: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme
    @Environment(\.appSettings) private var settings

    var body: some View {
        let shuffle = player.shuffle, repeatMode = player.repeatMode, playing = player.isPlaying
        let showsShuffleRepeat = settings?.data.showShuffleRepeat ?? true
        HStack(spacing: 0) {
            if showsShuffleRepeat {
            TransportButton(glyph: Glyph.shuffle, font: fonts.icon, isActive: shuffle,
                            help: shuffle ? "Shuffle: On" : "Shuffle: Off") { player.toggleShuffle() }
                .accessibilityIdentifier("shuffle")
            }
            TransportButton(glyph: Glyph.previous, font: fonts.step, width: 32, help: "Previous") { player.previous() }
                .accessibilityIdentifier("previous")
            TransportButton(glyph: playing ? Glyph.pause : Glyph.play, font: fonts.iconLarge, width: 36,
                            rest: theme.colors.textPrimary, help: playing ? "Pause" : "Play") { player.toggle() }
                .accessibilityIdentifier("play-pause")
            TransportButton(glyph: Glyph.next, font: fonts.step, width: 31, help: "Next") { player.next() }
                .accessibilityIdentifier("next")
            if showsShuffleRepeat {
            TransportButton(glyph: repeatMode == .one ? Glyph.repeatOne : Glyph.repeatAll, font: fonts.iconSmall,
                            isActive: repeatMode != .off, help: Self.repeatHelp(repeatMode)) { player.cycleRepeat() }
                .accessibilityIdentifier("repeat")
            }
        }
        .element(.transportButtons)
        .padding(EdgeInsets(top: 0, leading: 13, bottom: 0, trailing: 0))
    }

    static func repeatHelp(_ mode: Player.Repeat) -> String {
        switch mode {
        case .off: "Repeat: Off"
        case .all: "Repeat: All"
        case .one: "Repeat: One"
        }
    }
}

/// Cover, title and "Artist — Album" (meimei `NowPlayingModule`), over the timeline. Clicking
/// the cover shows the album, the subtitle the artist.
private struct PlayerNowPlaying: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions

    var body: some View {
        let track = player.current
        return HStack(spacing: 14.5) {
            Group {
                if let track {
                    CoverView(library: player.library, key: track.coverKey, size: 44, type: PanelType(fonts: fonts))
                } else {
                    theme.colors.surfaceElevated.frame(width: 44, height: 44)
                        .overlay(Text(Glyph.role("music.note")).font(PanelType(fonts: fonts).icon(11.5)).foregroundStyle(theme.colors.textMuted))
                        .opacity(0.5)
                }
            }
            .onTapGesture { if let track { actions?.browser.section = .album(track.albumKey) } }
            .help(track == nil ? "" : "Show album")
            .accessibilityIdentifier("player-cover")
            VStack(spacing: 0) {
                Text(track?.title ?? "Not Playing").styledFont(fonts.title)
                    .foregroundStyle(track == nil ? theme.colors.textMuted : theme.colors.textPrimary)
                    .lineLimit(1).frame(height: 17).element(.playerTitle)
                Text(Self.subtitle(track)).styledFont(fonts.status)
                    .foregroundStyle(theme.colors.textSecondary).lineLimit(1).frame(height: 17)
                    .onTapGesture { if let track { actions?.browser.section = .artist(track.displayArtist) } }
                    .help(track == nil ? "" : "Show artist")
                    .element(.playerSubtitle)
                PlayerTimeline(player: player, font: fonts.time).element(.playerTimes).frame(height: 18)
            }
            .frame(width: 412)
            .padding(EdgeInsets(top: 3, leading: 0, bottom: 0, trailing: 0))
        }
    }

    /// "Artist — Album", leaving out what is empty (meimei).
    static func subtitle(_ track: MusicTrack?) -> String {
        guard let track else { return " " }
        let parts = [track.artist, track.album].filter { !$0.isEmpty }
        return parts.isEmpty ? " " : parts.joined(separator: " — ")
    }
}

/// Elapsed time, the seek bar and time left: the only views a position tick re-evaluates. While
/// the bar is dragged it shows the dragged time and seeks on release (meimei).
private struct PlayerTimeline: View {
    let player: Player
    let font: Font
    @State private var seeking: Double?
    @Environment(\.theme) private var theme
    @Environment(\.appSettings) private var settings
    @Environment(\.textLook) private var look
    @Environment(\.customizeScale) private var scale

    var body: some View {
        let duration = player.duration, position = seeking ?? player.position
        HStack(spacing: 8) {
            Text(Format.clock(Int(position))).frame(width: 30, alignment: .trailing)
            BarSlider(value: position, range: 0...max(duration, 0.001), width: 335,
                      tint: settings?.data.accentProgress == true ? theme.colors.accent : nil,
                      editing: { seeking = $0 ? player.position : nil }) { v in
                if seeking != nil { seeking = v } else { player.seek(v) }
            } commit: { player.seek($0) }
            .disabled(player.current == nil)
            .accessibilityIdentifier("seek")
            Text("−" + Format.clock(Int(max(duration - position, 0)))).frame(width: 30, alignment: .leading)
        }
        .font(look.font(font, scale: scale))
        .foregroundStyle(look.color(theme.colors.textMuted, theme.colors))
    }
}

/// Spectrum (off by default), lyrics, Up Next, equalizer, mute and volume.
private struct PlayerSideButtons: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var store
    @Environment(\.appSettings) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let lyricsShown = store.map { !$0.layout.hidden.contains(.lyrics) } ?? false
        // Settings → Panels → Transport (meimei `PlayerBarView`): which buttons show, the spectrum.
        let d = settings?.data ?? AppSettingsData()
        HStack(spacing: 0) {
            if d.showSpectrum {
                SpectrumView(analyzer: player.analyzer, isPlaying: player.isPlaying)
                    .frame(width: d.spectrumWidth, height: 20)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 8))
            }
            if d.showLyricsButton {
                TransportButton(glyph: Glyph.lyrics, font: fonts.icon, isActive: lyricsShown, help: "Lyrics") {
                    store?.togglePane(.lyrics)
                }
                .accessibilityIdentifier("lyrics-toggle")
            }
            if d.showQueueButton { UpNextButton(player: player, font: fonts.icon) }
            if d.showEQToggle { EqualizerButton(player: player, font: fonts.icon) }
            if d.showMiniPlayerButton {
                TransportButton(glyph: Glyph.role("pip"), font: fonts.icon, help: "Mini Player") { openWindow(id: AppWindows.mini) }
                    .accessibilityIdentifier("open-mini")
            }
            VolumeControl(player: player, font: fonts.icon, width: d.volumeSliderWidth)
        }
        .font(fonts.icon)
        .foregroundStyle(theme.colors.textSecondary)
        .element(.playerSideButtons)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 16))
    }
}

/// Opens the Equalizer window (meimei `EqualizerTransportButton`): the accent while the equalizer
/// is on, its preset in the tooltip; right-click also offers the Mini Player.
private struct EqualizerButton: View {
    let player: Player
    let font: Font
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let eq = player.equalizer, on = eq?.enabled ?? false
        TransportButton(glyph: Glyph.equalizer, font: font, isActive: on,
                        help: on ? "Equalizer: \(eq?.activeName ?? "")" : "Equalizer (off)") { openWindow(id: AppWindows.equalizer) }
            .accessibilityIdentifier("open-equalizer")
            .polymerContextMenu {
                [.action("Equalizer") { openWindow(id: AppWindows.equalizer) },
                 .action("Mini Player") { openWindow(id: AppWindows.mini) }]
            }
    }
}

/// Speaker glyph (click to mute / restore, at least 10 %) and the volume line.
private struct VolumeControl: View {
    let player: Player
    let font: Font
    var width = 84.0
    /// The level the speaker restores after muting.
    @State private var unmuted = 0.7

    var body: some View {
        let volume = player.volume
        HStack(spacing: 0) {
            TransportButton(glyph: Self.glyph(volume), font: font, help: volume > 0.001 ? "Mute" : "Unmute") {
                if player.volume > 0.001 { unmuted = player.volume; player.setVolume(0) } else { player.setVolume(max(0.1, unmuted)) }
            }
            .accessibilityIdentifier("mute")
            .padding(EdgeInsets(top: 0, leading: 3.5, bottom: 0, trailing: 0))
            BarSlider(value: volume, range: 0...1, width: width) { player.setVolume($0) }
                .accessibilityIdentifier("volume")
        }
    }

    /// Off, low, medium, high (meimei's thresholds).
    static func glyph(_ v: Double) -> String {
        switch v {
        case ..<0.001: Glyph.volumeOff
        case ..<0.34: "\u{F057F}"
        case ..<0.67: "\u{F0580}"
        default: Glyph.volume
        }
    }
}

/// A bare glyph button (meimei `TransportButton`): no background in any state; secondary at
/// rest (or `rest`), primary under the pointer, the accent when active; dips while pressed.
/// Compared without its action, so a bar re-evaluated around it leaves it alone.
struct TransportButton: View, Equatable {
    let glyph: String
    let font: Font
    var width = 30.0
    var isActive = false
    var rest: Color? = nil
    let help: String
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.controlTint) private var tint

    nonisolated static func == (a: TransportButton, b: TransportButton) -> Bool {
        a.glyph == b.glyph && a.font == b.font && a.width == b.width && a.isActive == b.isActive && a.rest == b.rest && a.help == b.help
    }

    var body: some View {
        let color = isActive ? theme.colors.accent : hovering ? theme.colors.textPrimary : tint ?? rest ?? theme.colors.textSecondary
        Button(action: action) {
            Text(glyph).font(font).foregroundStyle(color).frame(width: width, height: 28)
        }
        .buttonStyle(PressDip())
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Dims the label while it is pressed, easing over 0.1 s (meimei `GlyphButtonStyle`).
struct PressDip: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
