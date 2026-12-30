import Polymer

/// The boxed bar under the top strip (meimei `PlayerBarView`): transport on the left; cover,
/// title, "Artist — Album" and the seek bar in the middle; lyrics, Up Next, equalizer and volume
/// on the right. Bare glyphs, no button chrome.
///
/// The bar itself reads nothing from the player: each part observes only what it shows, so a
/// track change re-evaluates the title, cover and times, a position tick only the times and the
/// seek bar, and play/pause only the transport.
///
/// Three layouts (`PlayerBarStyle`), a theme's choice: the design's, one slim line, and the song
/// on the left with the transport centred over a long seek bar.
struct PlayerBar: View {
    let player: Player
    let fonts: UIFonts
    var style: PlayerBarStyle = .comfy
    @Environment(\.skin) private var skin

    var body: some View {
        // The sleep timer's time beside its button takes room from the middle.
        let extra = player.sleep.isOn ? SleepButton.textWidth : 0
        // A button's mark is this far inside it: marks, covers and the volume end on the panes' edge.
        let edge = skin.edge, marks = max(0, edge - 8)
        PanelBox(.playerBar, height: style.height) {
            switch style {
            case .comfy:
                GeometryReader { p in ZStack {
                    HStack(spacing: 0) {
                        PlayerTransport(player: player, fonts: fonts).padding(EdgeInsets(top: 0, leading: marks, bottom: 0, trailing: 0))
                        Spacer()
                        PlayerSideButtons(player: player, fonts: fonts)
                    }
                    // Narrows with the window, so it never meets the buttons at the sides.
                    PlayerNowPlaying(player: player, fonts: fonts, width: min(412, max(200, p.size.width - 582 - 2 * extra))).offset(x: -4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity) }
            case .compact:
                // The seek bar in the middle of the bar: the controls and the song fill the left half, the side
                // buttons the right one, each as wide as the other, so the timeline sits on the window's centre line.
                GeometryReader { p in
                    HStack(spacing: 12) {
                        HStack(spacing: 12) {
                            PlayerTransport(player: player, fonts: fonts).padding(EdgeInsets(top: 0, leading: marks, bottom: 0, trailing: 0))
                            PlayerSong(player: player, fonts: fonts, cover: 28, inline: true)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        PlayerTimeline(player: player, font: fonts.time, width: min(360, max(90, p.size.width - 900 - extra))).element(.playerTimes)
                        PlayerSideButtons(player: player, fonts: fonts).frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .centred:
                GeometryReader { p in
                    HStack(spacing: 16) {
                        PlayerSong(player: player, fonts: fonts, cover: 56, inline: false).padding(EdgeInsets(top: 0, leading: edge, bottom: 0, trailing: 0))
                        VStack(spacing: 5) {
                            PlayerTransport(player: player, fonts: fonts)
                            PlayerTimeline(player: player, font: fonts.time, width: min(460, max(140, p.size.width - 690 - extra))).element(.playerTimes)
                                .frame(height: 18)
                        }
                        PlayerSideButtons(player: player, fonts: fonts).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

/// The cover with the title and artist beside it, or on one line.
private struct PlayerSong: View {
    let player: Player
    let fonts: UIFonts
    let cover: Double
    let inline: Bool
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.appSettings) private var settings

    var body: some View {
        let track = player.current, c = theme.colors
        let format = settings?.data.playerFormat == true ? track.map { PlayerFormat.label($0, player.output) } : nil
        let title = Text(track?.title ?? "Not Playing").styledFont(fonts.title).foregroundStyle(track == nil ? c.textMuted : c.textPrimary)
            .lineLimit(1).element(.playerTitle)
        let artist = Text(track?.displayArtist ?? " ").styledFont(fonts.status).foregroundStyle(c.textSecondary).lineLimit(1)
            .onTapGesture { if let track { actions?.browser.section = .artist(track.displayArtist) } }
            .element(.playerSubtitle)
        let under = HStack(spacing: 8) {
            artist
            if let format {
                Text(format.text).styledFont(fonts.status).foregroundStyle(c.textMuted).lineLimit(1).help(format.help)
            }
        }
        HStack(spacing: 12) {
            playerCover(track, player, fonts, size: cover, theme: theme, actions: actions)
            if inline {
                HStack(spacing: 8) { title.layoutPriority(1); under }
            } else {
                VStack(alignment: .leading, spacing: 3) { title; under }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

/// The playing cover, a click to its album; a quiet square with a note while nothing plays.
/// Built inside the views that already read the track, so a new song evaluates no view more.
@MainActor
private func playerCover(_ track: MusicTrack?, _ player: Player, _ fonts: UIFonts, size: Double, theme: Theme, actions: AppActions?) -> some View {
    Group {
        if let track {
            CoverView(library: player.library, key: track.coverKey, size: size, type: PanelType(fonts: fonts))
        } else {
            Color.clear.frame(width: size, height: size).box(theme.colors.surfaceElevated, radius: theme.coverCorner(size))
                .overlay(Text(Glyph.role("music.note")).font(PanelType(fonts: fonts).icon(size * 0.26)).foregroundStyle(theme.colors.textMuted))
                .opacity(0.5)
        }
    }
    .onTapGesture { if let track { actions?.browser.section = .album(track.albumKey) } }
    .help(track == nil ? "" : "Show album")
    .accessibilityIdentifier("player-cover")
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
        let k = settings?.data.transportButtonScale ?? 1
        let sized: (Font) -> Font = { f in k == 1 ? f : Font(f.face, size: f.size * k, fallbacks: f.fallbacks) }
        HStack(spacing: 0) {
            if showsShuffleRepeat {
            TransportButton(glyph: Glyph.shuffle, font: sized(fonts.icon), width: 30 * k, isActive: shuffle,
                            help: shuffle ? "Shuffle: On" : "Shuffle: Off") { player.toggleShuffle() }
                .accessibilityIdentifier("shuffle")
            }
            TransportButton(glyph: Glyph.previous, font: sized(fonts.step), width: 32 * k, help: "Previous") { player.previous() }
                .accessibilityIdentifier("previous")
            TransportButton(glyph: playing ? Glyph.pause : Glyph.play, font: sized(fonts.iconLarge), width: 36 * k,
                            rest: theme.colors.textPrimary, help: playing ? "Pause" : "Play") { player.toggle() }
                .accessibilityIdentifier("play-pause")
            TransportButton(glyph: Glyph.next, font: sized(fonts.step), width: 31 * k, help: "Next") { player.next() }
                .accessibilityIdentifier("next")
            if showsShuffleRepeat {
            TransportButton(glyph: repeatMode == .one ? Glyph.repeatOne : Glyph.repeatAll, font: sized(fonts.iconSmall), width: 30 * k,
                            isActive: repeatMode != .off, help: Self.repeatHelp(repeatMode)) { player.cycleRepeat() }
                .accessibilityIdentifier("repeat")
            }
        }
        .element(.transportButtons)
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
    let width: Double
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.appSettings) private var settings

    var body: some View {
        let track = player.current
        let format = settings?.data.playerFormat == true ? track.map { PlayerFormat.label($0, player.output) } : nil
        return HStack(spacing: 14.5) {
            playerCover(track, player, fonts, size: 44, theme: theme, actions: actions)
            VStack(spacing: 0) {
                Text(track?.title ?? "Not Playing").styledFont(fonts.title)
                    .foregroundStyle(track == nil ? theme.colors.textMuted : theme.colors.textPrimary)
                    .lineLimit(1).frame(height: track == nil ? 34 : 17).element(.playerTitle)   // alone, it takes both lines
                if track != nil {
                Text(Self.subtitle(track) + (format.map { "  ·  " + $0.text } ?? "")).styledFont(fonts.status)
                    .foregroundStyle(theme.colors.textSecondary).lineLimit(1).frame(height: 17)
                    .onTapGesture { if let track { actions?.browser.section = .artist(track.displayArtist) } }
                    .help(track == nil ? "" : format.map { "Show artist. " + $0.help } ?? "Show artist")
                    .element(.playerSubtitle)
                }
                PlayerTimeline(player: player, font: fonts.time, width: width - 77).element(.playerTimes).frame(height: 18)
            }
            .frame(width: width)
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
    var width = 335.0
    @State private var seeking: Double?
    @Environment(\.theme) private var theme
    @Environment(\.appSettings) private var settings
    @Environment(\.textLook) private var look
    @Environment(\.customizeScale) private var scale

    var body: some View {
        let duration = player.duration, position = seeking ?? player.position
        let d = settings?.data, dot = d?.dotNumerals == true, flip = d?.flipDigits == true
        let wave = d?.sliderStyle == .waveform ? Waveforms.shared.waveform(for: player.current, library: player.library) : nil
        // Dot-matrix figures are drawn larger, so they keep their dots, and take more room; so does an hour.
        let hours = duration >= 3600
        let timeWidth = dot ? (hours ? 62.0 : 44.0) : (hours ? 44.0 : 30.0)
        HStack(spacing: 8) {
            time(Format.clock(Int(position)), flip: flip).frame(width: timeWidth, alignment: .trailing)
            BarSlider(value: position, range: 0...max(duration, 0.001), width: width,
                      tint: d?.accentProgress == true ? theme.colors.accent : nil, knob: d?.sliderStyle == .knob, waveform: wave,
                      editing: { seeking = $0 ? player.position : nil }) { v in
                if seeking != nil { seeking = v } else { player.seek(v) }
            } commit: { player.seek($0) }
            .disabled(player.current == nil)
            .accessibilityIdentifier("seek")
            time("−" + Format.clock(Int(max(duration - position, 0))), flip: flip).frame(width: timeWidth, alignment: .leading)
        }
        .font(look.font(dot ? Fonts.dot(size: font.size * 1.4) : font, scale: scale))
        // Dots cover less of their cell than strokes: a step stronger, so they read as strongly as plain times.
        .foregroundStyle(look.color(dot ? theme.colors.textSecondary : theme.colors.textMuted, theme.colors))
    }

    @ViewBuilder private func time(_ text: String, flip: Bool) -> some View {
        if flip { FlipText(text: text) } else { Text(text) }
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
    @Environment(\.skin) private var skin

    var body: some View {
        let lyricsShown = store.map { !$0.layout.hidden.contains(.lyrics) } ?? false
        // Settings → Panels → Transport (meimei `PlayerBarView`): which buttons show, the spectrum.
        let d = settings?.data ?? AppSettingsData()
        HStack(spacing: 0) {
            if d.showSpectrum {
                SpectrumView(analyzer: player.analyzer, isPlaying: player.isPlaying, bandCount: d.spectrumBandCount,
                             barSpacing: d.spectrumBarSpacing, showPeaks: d.spectrumShowPeaks)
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
            if d.showSleepButton { SleepButton(player: player, fonts: fonts, minutes: Int(d.sleepMinutes)) }
            if d.showEQToggle { EqualizerButton(player: player, font: fonts.icon) }
            if d.showMiniPlayerButton {
                TransportButton(glyph: Glyph.role("pip"), font: fonts.icon, help: "Mini Player") { openWindow(id: AppWindows.mini) }
                    .accessibilityIdentifier("open-mini")
            }
            VolumeControl(player: player, font: fonts.icon, width: d.volumeSliderWidth, knob: d.sliderStyle == .knob)
        }
        .font(fonts.icon)
        .foregroundStyle(theme.colors.textSecondary)
        .element(.playerSideButtons)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: skin.edge))
    }
}

/// The sleep timer: a moon that opens its choices, with what is left beside it while it runs.
private struct SleepButton: View {
    let player: Player
    let fonts: UIFonts
    let minutes: Int
    static let textWidth = 48.0
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.controlTint) private var tint

    var body: some View {
        let sleep = player.sleep, on = sleep.isOn, c = theme.colors
        HStack(spacing: 0) {
            Text(Glyph.role("moon.zzz")).font(fonts.icon).frame(width: 30, height: 28)
            if on { Text(sleep.left).styledFont(fonts.time).lineLimit(1).frame(width: Self.textWidth, alignment: .leading) }
        }
        .foregroundStyle(on ? c.accent : hovering ? c.textPrimary : tint ?? c.textSecondary)
        .animation(Motion.hover, value: [hovering, on])
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .popupMenu { PolymerMenuPanel(sleep.menu(custom: minutes), width: 210) }
        .help(on ? "Sleep Timer: \(sleep.left)" : "Sleep Timer")
        .accessibilityIdentifier("sleep-timer")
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

/// Speaker glyph (click to mute / restore, at least 10 %) and the volume line; the wheel over them sets the volume.
private struct VolumeControl: View {
    let player: Player
    let font: Font
    var width = 84.0
    var knob = false

    var body: some View {
        let volume = player.volume
        HStack(spacing: 0) {
            TransportButton(glyph: Self.glyph(volume), font: font, help: volume > 0.001 ? "Mute" : "Unmute") {
                player.toggleMute()
            }
            .accessibilityIdentifier("mute")
            .padding(EdgeInsets(top: 0, leading: 3.5, bottom: 0, trailing: 0))
            BarSlider(value: volume, range: 0...1, width: width, knob: knob) { player.setVolume($0) }
                .accessibilityIdentifier("volume")
        }
        // The wheel over the speaker or the line: 5 % a notch (40 pt), finer on a trackpad.
        .onScrollWheel { wheel in
            let delta = abs(wheel.dy) >= abs(wheel.dx) ? -wheel.dy : wheel.dx
            guard delta != 0 else { return false }
            player.setVolume(player.volume + delta / 800)
            return true
        }
    }

    /// Off, low, medium, high (meimei's thresholds).
    static func glyph(_ v: Double) -> String {
        switch v {
        case ..<0.001: Glyph.volumeOff
        case ..<0.34: IconTheme.shared.glyph("speaker.wave.1.fill", 0xF057F)
        case ..<0.67: IconTheme.shared.glyph("speaker.wave.2.fill", 0xF0580)
        default: Glyph.volume
        }
    }
}

/// A bare glyph button (meimei `TransportButton`): no background in any state; secondary at
/// rest (or `rest`), primary under the pointer, the accent when active, easing between them as
/// every control does; dips while pressed.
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
                .animation(Motion.hover, value: [hovering, isActive])
        }
        .buttonStyle(PressDip())
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Dims the label while it is pressed, easing over 0.1 s (meimei `GlyphButtonStyle`).
struct PressDip: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? Motion.press.dim : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// The player's scrubber and volume: a thin rounded line that thickens by a point under the
/// pointer or while dragged, when a round knob shows at the value. Settings and Customize use
/// Polymer's `PolymerSlider`, which always shows its thumb.
/// Press or drag anywhere on it to set the value; Left and Right step it by a twentieth.
/// `editing` reports a drag's start and end; `commit` gets the value the drag ended on.
struct BarSlider: View, Equatable {
    let value: Double
    let range: ClosedRange<Double>
    let width: Double
    /// The played part's colour; nil draws it in white.
    var tint: Color? = nil
    /// The knob shows at rest too.
    var knob = false
    /// Drawn as the track's loudness instead of a line, when it is known.
    var waveform: Waveform? = nil
    var editing: (@MainActor (Bool) -> Void)? = nil
    let set: @MainActor (Double) -> Void
    var commit: (@MainActor (Double) -> Void)? = nil
    @State private var anchor = FrameAnchor()
    @State private var hovering = false
    @State private var dragging = false
    @State private var last = 0.0
    @Environment(\.theme) private var theme

    /// Compared without its actions (each slider's actions are fixed).
    nonisolated static func == (a: BarSlider, b: BarSlider) -> Bool { a.value == b.value && a.range == b.range && a.width == b.width && a.tint == b.tint && a.knob == b.knob && a.waveform === b.waveform }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
    }

    var body: some View {
        let active = hovering || dragging
        let thickness = active ? 4.0 : 3.0, x = width * fraction
        let done = fraction
        ZStack(alignment: .leading) {
            if let waveform {
                let played = tint ?? theme.colors.lift(active ? 0.92 : 0.66), rest = theme.colors.lift(0.22)
                Canvas { g, size in
                    // A bar every 3 pt, 2 pt wide, centred, at least 1 pt tall.
                    let bars = max(1, Int(size.width / 3))
                    for i in 0..<bars {
                        let t = (Double(i) + 0.5) / Double(bars)
                        let h = max(1, (waveform.level(at: t) * size.height).rounded())
                        let rect = Rect(x: Double(i) * 3, y: ((size.height - h) / 2).rounded(), width: 2, height: h)
                        g.fill(Path(rect: rect), with: .color(t <= done ? played : rest))
                    }
                }
                .frame(width: width, height: 14)
            } else {
                Capsule().foregroundStyle(theme.colors.lift(0.16)).frame(width: width, height: thickness)
                Capsule().foregroundStyle(tint ?? theme.colors.lift(active ? 0.92 : 0.66)).frame(width: max(thickness, x), height: thickness)
            }
            if active || knob {
                Circle().foregroundStyle(theme.colors.isLight ? theme.colors.textPrimary : Color(white: 1)).frame(width: 12, height: 12)
                    .shadow(color: Color(white: 0, opacity: 0.35), radius: 2, x: 0, y: 1)
                    .offset(x: min(max(x - 6, -2), width - 10))
                    .transition(.opacity)
            }
        }
        .animation(Motion.hover, value: active)
        .frame(width: width, height: 14, alignment: .leading)
        .background(Color(white: 0, opacity: 0.0001))
        .frameAnchor(anchor)
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard let f = anchor.frame, f.width > 0 else { return }
                if !dragging { dragging = true; editing?(true) }
                let t = min(max((drag.location.x - f.minX) / f.width, 0), 1)
                last = range.lowerBound + t * (range.upperBound - range.lowerBound)
                set(last)
            }
            .onEnded { _ in
                dragging = false
                commit?(last)
                editing?(false)
            })
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let step = (range.upperBound - range.lowerBound) / 20
            set(min(max(value + (press.key == .rightArrow ? step : -step), range.lowerBound), range.upperBound))
            return .handled
        }
    }
}

/// meimei's Playback menu as commands, with its shortcuts: ⌘→ / ⌘← next and previous, ⌘. stop,
/// ⌘↑ / ⌘↓ volume by 5 %, ⌥⌘S shuffle, ⌥⌘R repeat; the media keys run the same commands. Space
/// plays and pauses when nothing with the keyboard (a text field, a focused control) wants it.
@MainActor
enum PlayerCommands {
    static let group = "playback"

    static func register(in registry: CommandRegistry, player: Player, sleepMinutes: @escaping @MainActor () -> Int = { 30 }) {
        let commands = [
            Command(id: .mediaPlayPause, title: "Play / Pause", category: "Playback", shortcut: KeyShortcut(.space)) { player.toggle() },
            Command(id: .mediaNext, title: "Next Track", category: "Playback", shortcut: KeyShortcut(.rightArrow, modifiers: .command),
                    isEnabled: { player.current != nil }) { player.next() },
            Command(id: .mediaPrevious, title: "Previous Track", category: "Playback", shortcut: KeyShortcut(.leftArrow, modifiers: .command),
                    isEnabled: { player.current != nil }) { player.previous() },
            Command(id: .mediaStop, title: "Stop", category: "Playback", shortcut: KeyShortcut(".", modifiers: .command),
                    isEnabled: { player.current != nil }) { player.stop() },
            Command(id: "playback.volumeUp", title: "Volume Up", category: "Playback", shortcut: KeyShortcut(.upArrow, modifiers: .command)) {
                player.setVolume(player.volume + 0.05)
            },
            Command(id: "playback.volumeDown", title: "Volume Down", category: "Playback", shortcut: KeyShortcut(.downArrow, modifiers: .command)) {
                player.setVolume(player.volume - 0.05)
            },
            Command(id: "playback.mute", title: "Mute", category: "Playback", shortcut: KeyShortcut(.downArrow, modifiers: [.command, .option]),
                    isChecked: { player.volume < 0.001 }) { player.toggleMute() },
            Command(id: "playback.skipForward", title: "Skip Forward", category: "Playback",
                    shortcut: KeyShortcut(.rightArrow, modifiers: [.command, .option]), isEnabled: { player.current != nil }) { player.skip(player.options.skip) },
            Command(id: "playback.skipBack", title: "Skip Back", category: "Playback",
                    shortcut: KeyShortcut(.leftArrow, modifiers: [.command, .option]), isEnabled: { player.current != nil }) { player.skip(-player.options.skip) },
            Command(id: "playback.sleep", title: "Sleep Timer", category: "Playback", isChecked: { player.sleep.isOn }) {
                if player.sleep.isOn { player.sleep.turnOff() } else { player.sleep.set(.minutes(sleepMinutes())) }
            },
            Command(id: "playback.sleepSong", title: "Stop After This Song", category: "Playback", isEnabled: { player.current != nil },
                    isChecked: { player.sleep.mode == .song }) { player.sleep.set(player.sleep.mode == .song ? .off : .song) },
            Command(id: "playback.shuffle", title: "Shuffle", category: "Playback", shortcut: KeyShortcut("s", modifiers: [.command, .option]),
                    isChecked: { player.shuffle }) { player.toggleShuffle() },
            Command(id: "playback.repeat", title: "Cycle Repeat Mode", category: "Playback", shortcut: KeyShortcut("r", modifiers: [.command, .option])) {
                player.cycleRepeat()
            },
            Command(id: "playback.upNext", title: "Up Next", category: "Playback", isEnabled: { player.current != nil }) {
                player.showsUpNext = true
            },
            Command(id: "playback.like", title: "Like Playing Song", category: "Playback", shortcut: KeyShortcut("l", modifiers: [.command, .option]),
                    isEnabled: { player.current != nil }, isChecked: { player.current?.liked ?? false }) {
                player.toggleLike()
            },
        ]
        registry.register(commands)
        registry.registerGroup(CommandGroup(id: group, title: "Playback", items: [
            .command(.mediaPlayPause), .command(.mediaNext), .command(.mediaPrevious), .command(.mediaStop), .separator,
            .command("playback.skipForward"), .command("playback.skipBack"), .separator,
            .command("playback.volumeUp"), .command("playback.volumeDown"), .command("playback.mute"), .separator,
            .command("playback.shuffle"), .command("playback.repeat"), .separator, .command("playback.sleep"), .command("playback.sleepSong"),
            .separator, .command("playback.like"), .command("playback.upNext"),
        ]))
    }
}

/// The playing file's format and resolution (Format under the title): "FLAC 24/96", and in its
/// tooltip how it reaches the device.
@MainActor
enum PlayerFormat {
    /// The file's format and quality, and in the tooltip what happens to it on the way out
    /// (`Player.output`): bit-perfect, or the first reason it is not.
    static func label(_ t: MusicTrack, _ output: OutputStatus?) -> (text: String, help: String) {
        let quality = TrackTable.quality(t)
        let text = t.format.isEmpty ? quality : "\(t.format) \(quality)"
        guard let output else { return (text, "") }
        let help = output.isBitPerfect ? "Bit-perfect: \(output.device)"
            : (output.reasons.first ?? "Not bit-perfect") + (output.device.isEmpty ? "" : " (\(output.device))")
        return (text, help)
    }
}

