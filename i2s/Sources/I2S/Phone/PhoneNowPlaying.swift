import Polymer

// The dock (the mini player over the tabs and the search button) and Now Playing.

/// The floating glass dock: the playing song above the tab bar and the round search button.
struct PhoneDock: View {
    let player: Player
    let tab: PhoneTab
    let width: Double
    let playing: Bool
    let nav: PhoneNav
    let open: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink

    var body: some View {
        VStack(spacing: 10) {
            if playing {
                PhoneMiniPlayer(player: player, width: width - 32, open: open)
            }
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    tabButton(.library, "Library", Glyph.role("music.note.house"))
                    tabButton(.playlists, "Playlists", PanelGlyph.playlist)
                }
                .padding(horizontal: 5)
                .frame(height: 62)
                .background(PhoneGlass(radius: 31))
                Spacer(minLength: 0)
                Button { nav.tab(.search) } label: {
                    Text(Glyph.search).styledFont(type!.icon(23)).foregroundStyle(tab == .search ? ink!.accent : ink!.ink)
                        .frame(width: 62, height: 62)
                        .background(PhoneGlass(radius: 31))
                }
                .accessibilityIdentifier("phone-tab-search")
            }
            .frame(width: width - 32)
        }
    }

    private func tabButton(_ t: PhoneTab, _ title: String, _ glyph: String) -> some View {
        let on = tab == t
        return Button { nav.tab(t) } label: {
            VStack(spacing: 3) {
                Text(glyph).styledFont(type!.icon(22))
                Text(title).styledFont(type!.strong(10.5))
            }
            .foregroundStyle(on ? ink!.accent : ink!.ink)
            .frame(width: 92, height: 52)
            .background(RoundedRectangle(cornerRadius: 26).foregroundStyle(on ? ink!.fill2 : Color.clear))
        }
        .accessibilityIdentifier("phone-tab-\(title.lowercased())")
    }
}

/// The playing song as a glass capsule: round cover, title and artist, play and next, and a
/// thin line of how far it has played. A tap anywhere else raises Now Playing.
struct PhoneMiniPlayer: View {
    let player: Player
    let width: Double
    let open: () -> Void
    /// The song's line follows a sideways swipe; past 60 pt it skips.
    @State private var slide = 0.0
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink

    var body: some View {
        let track = player.current
        let progress = player.duration > 0 ? min(1, max(0, player.position / player.duration)) : 0
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 10) {
                PhoneCover(library: player.library, key: track?.coverKey, size: 40, round: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track?.title ?? "").styledFont(type!.strong(14.5)).lineLimit(1)
                    Text(track?.displayArtist ?? "").styledFont(type!.text(13)).foregroundStyle(ink!.ink2).lineLimit(1)
                }
                .offset(x: slide)
                .opacity(max(0.2, 1 - abs(slide) / 140))
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                PhoneIconButton(glyph: player.isPlaying ? Glyph.pause : Glyph.play, size: 21, box: 42, id: "phone-mini-play") { player.toggle() }
                PhoneIconButton(glyph: Glyph.next, size: 19, box: 42, id: "phone-mini-next") { player.next() }
            }
            .padding(EdgeInsets(top: 0, leading: 7, bottom: 0, trailing: 6))
            .frame(width: width, height: 56)
            ink!.accent.opacity(0.9).frame(width: max(0, (width - 52) * progress), height: 2)
                .padding(EdgeInsets(top: 0, leading: 26, bottom: 0, trailing: 0))
        }
        .frame(width: width, height: 56)
        .background(PhoneGlass(radius: 28))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .gesture(DragGesture(minimumDistance: 10)
            .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { slide = v.translation.width * 0.6 } }
            .onEnded { v in
                let dx = v.translation.width
                if abs(dx) > 60 && abs(dx) > abs(v.translation.height) { if dx < 0 { player.next() } else { player.previous() } }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { slide = 0 }
            })
        .accessibilityIdentifier("phone-mini-player")
    }
}

/// Now Playing: the blurred cover behind everything, the cover large (or the lyrics, or the
/// queue in its place), the song, a seek bar that follows the finger, the format, the transport,
/// the volume, and lyrics and queue toggles. Swiping down on the top half puts it away.
struct PhoneNowPlaying: View {
    let player: Player
    let backdrop: WindowBackdrop
    let size: Size
    let mode: PhoneNowPlayingMode
    let setMode: (PhoneNowPlayingMode) -> Void
    let pulled: (Double) -> Void
    let released: (Double, Double) -> Void
    let dismiss: () -> Void
    let show: (PhoneRoute) -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    @Environment(\.safeAreaInsets) private var safe
    /// The cover follows a sideways swipe; past 80 pt it skips to the next or previous song.
    @State private var shift = 0.0
    /// The axis a drag on the top half settled on: true sideways (skip), false down (put away).
    @State private var sideways: Bool?

    var body: some View {
        let track = player.current
        let inner = size.width - 56
        // What the transport and the bars below the song take: the cover gets the rest.
        let side = max(150, min(inner, size.height - safe.top - safe.bottom - 410)).rounded(.down)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    HStack {
                        PhoneIconButton(glyph: PanelGlyph.chevronDown, size: 17, tint: ink!.ink2, id: "phone-np-close", action: dismiss)
                        Spacer(minLength: 0)
                    }
                    ink!.ink.opacity(0.35).frame(width: 38, height: 5).clipShape(RoundedRectangle(cornerRadius: 2.5))
                }
                .padding(EdgeInsets(top: safe.top - 4, leading: 14, bottom: 6, trailing: 14))
                .contentShape(Rectangle())
                .gesture(pullGesture)
                Group {
                    switch mode {
                    case .art:
                        PhoneCover(library: player.library, key: track?.coverKey, size: side, radius: 16)
                            .offset(x: shift)
                            .opacity(max(0.35, 1 - abs(shift) / 300))
                            .onTapGesture { if let k = track?.albumKey { show(.album(k)) } }
                            .gesture(pullGesture)
                            .accessibilityIdentifier("phone-np-cover")
                            .frame(width: size.width, height: side)
                    case .lyrics:
                        PhoneLyrics(player: player, width: inner).frame(width: size.width, height: side)
                    case .queue:
                        PhoneQueue(player: player, width: size.width).frame(width: size.width, height: side)
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            }
            Spacer(minLength: 22)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "Nothing playing").styledFont(type!.strong(22)).lineLimit(1)
                    Text(track.map { $0.album.isEmpty ? $0.displayArtist : "\($0.displayArtist) \u{2014} \($0.album)" } ?? "")
                        .styledFont(type!.text(18)).foregroundStyle(ink!.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let track {
                    Button { player.library.setLiked([track.id], !track.liked) } label: {
                        Text(track.liked ? PanelGlyph.heartFilled : PanelGlyph.heart).styledFont(type!.icon(18))
                            .foregroundStyle(track.liked ? ink!.accent : ink!.ink)
                            .frame(width: 38, height: 38)
                            .background(RoundedRectangle(cornerRadius: 19).foregroundStyle(ink!.fill))
                    }
                    .accessibilityIdentifier("phone-np-like")
                }
            }
            .padding(EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28))
            PhoneSeekBar(player: player, width: inner)
                .padding(EdgeInsets(top: 16, leading: 28, bottom: 0, trailing: 28))
            if let track { PhoneFormatBadge(track: track).padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0)) }
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                PhoneIconButton(glyph: Glyph.previous, size: 36, box: 78, id: "phone-np-previous") { player.previous() }
                Spacer(minLength: 0)
                PhoneIconButton(glyph: player.isPlaying ? Glyph.pause : Glyph.play, size: 46, box: 78, id: "phone-np-play") { player.toggle() }
                Spacer(minLength: 0)
                PhoneIconButton(glyph: Glyph.next, size: 36, box: 78, id: "phone-np-next") { player.next() }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 6, leading: 22, bottom: 0, trailing: 22))
            PhoneVolume(player: player, width: inner).padding(horizontal: 28)
            HStack(spacing: 0) {
                toggle(Glyph.lyrics, "lyrics", on: mode == .lyrics) { setMode(.lyrics) }
                Spacer(minLength: 0)
                toggle(Glyph.shuffle, "shuffle", on: player.shuffle) { player.toggleShuffle() }
                Spacer(minLength: 0)
                toggle(player.repeatMode == .one ? Glyph.repeatOne : Glyph.repeatAll, "repeat", on: player.repeatMode != .off) { player.cycleRepeat() }
                Spacer(minLength: 0)
                toggle(Glyph.queue, "queue", on: mode == .queue) { setMode(.queue) }
            }
            .padding(EdgeInsets(top: 14, leading: 36, bottom: 0, trailing: 36))
            Spacer(minLength: 8)
        }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: safe.bottom, trailing: 0))
        .frame(width: size.width, height: size.height)
        .background(ZStack { ink!.ground; backdrop; ink!.ground.opacity(0.18) }.contentShape(Rectangle()).onTapGesture {})
        // Cut to the sheet: the backdrop copy would otherwise stay put over the whole window
        // while a pull moves the sheet down, and hide the page it uncovers.
        .clipped()
    }

    /// Down on the grabber or the cover puts Now Playing away; sideways on the cover skips. The
    /// lyrics and the queue keep their own scrolling, so the gesture is not on them.
    private var pullGesture: DragGesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                let across = sideways ?? (abs(v.translation.width) > abs(v.translation.height))
                sideways = across
                if across { if mode == .art { shift = v.translation.width } } else { pulled(v.translation.height) }
            }
            .onEnded { v in
                let across = sideways ?? false
                sideways = nil
                if across {
                    let dx = v.translation.width
                    if mode == .art && abs(dx) > 80 { if dx < 0 { player.next() } else { player.previous() } }
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { shift = 0 }
                } else {
                    released(v.translation.height, (v.predictedEndLocation.y - v.location.y) * 15)
                }
            }
    }

    private func toggle(_ glyph: String, _ id: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(glyph).styledFont(type!.icon(20)).foregroundStyle(on ? ink!.ground : ink!.ink2)
                .frame(width: 48, height: 40)
                .background(RoundedRectangle(cornerRadius: 12).foregroundStyle(on ? ink!.ink : Color.clear))
        }
        .accessibilityIdentifier("phone-np-\(id)")
    }
}

/// The seek bar: a line that grows under the finger, the time played and the time left.
private struct PhoneSeekBar: View {
    let player: Player
    let width: Double
    /// Where the finger is, as a fraction, while seeking.
    @State private var scrub: Double?
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink

    var body: some View {
        let duration = player.duration
        let fraction = scrub ?? (duration > 0 ? min(1, max(0, player.position / duration)) : 0)
        let shown = fraction * duration
        let thick = scrub == nil ? 6.0 : 12.0
        VStack(spacing: 8) {
            ZStack(alignment: .leading) {
                ink!.fill2.frame(width: width, height: thick)
                ink!.ink.opacity(0.88).frame(width: max(0, width * fraction), height: thick)
            }
            .clipShape(RoundedRectangle(cornerRadius: thick / 2))
            .frame(width: width, height: 26)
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
                Text(PhoneTime.clock(shown)).styledFont(type!.mono(12)).foregroundStyle(ink!.ink3)
                Spacer(minLength: 0)
                Text("-" + PhoneTime.clock(max(0, duration - shown))).styledFont(type!.mono(12)).foregroundStyle(ink!.ink3)
            }
        }
    }
}

/// The format as a quiet capsule: "Hi-Res · FLAC 24/96", the Hi-Res word in the accent.
private struct PhoneFormatBadge: View {
    let track: MusicTrack
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        HStack(spacing: 6) {
            if FormatStrip.isHiRes(track) { Text("Hi-Res").styledFont(type!.mono(11)).foregroundStyle(ink!.accent) }
            Text(PhoneLibraryText.format(track)).styledFont(type!.mono(11)).foregroundStyle(ink!.ink2)
        }
        .padding(horizontal: 10)
        .frame(height: 22)
        .background(ZStack { RoundedRectangle(cornerRadius: 11).foregroundStyle(ink!.fill); Color.clear.border(ink!.line, width: 1, cornerRadius: 11) })
    }
}

/// The volume: a quiet line with the speaker on each side, set by dragging.
private struct PhoneVolume: View {
    let player: Player
    let width: Double
    @State private var dragging = false
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let line = width - 64
        let thick = dragging ? 12.0 : 6.0
        HStack(spacing: 12) {
            Text(Glyph.volumeOff).styledFont(type!.icon(13)).foregroundStyle(ink!.ink3).frame(width: 20)
            ZStack(alignment: .leading) {
                ink!.fill2.frame(width: line, height: thick)
                ink!.ink.opacity(0.85).frame(width: line * min(1, max(0, player.volume)), height: thick)
            }
            .clipShape(RoundedRectangle(cornerRadius: thick / 2))
            .frame(width: line, height: 30)
            .contentShape(Rectangle())
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: thick)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in dragging = true; player.setVolume(min(1, max(0, v.location.x / max(1, line)))) }
                .onEnded { _ in dragging = false })
            .accessibilityIdentifier("phone-np-volume")
            Text(Glyph.volume).styledFont(type!.icon(13)).foregroundStyle(ink!.ink3).frame(width: 20)
        }
    }
}

/// The lyrics in large type: the sung line bright, the rest faint; a tap on a line seeks to it.
private struct PhoneLyrics: View {
    let player: Player
    let width: Double
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let store = player.lyrics, current = store.current, player = player
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.lines.isEmpty {
                        Text(store.hasTrack ? "No lyrics for this song" : "Nothing playing").styledFont(type!.text(18)).foregroundStyle(ink!.ink3)
                            .frame(width: width).padding(EdgeInsets(top: 60, leading: 0, bottom: 0, trailing: 0))
                    }
                    ForEach(store.lines) { line in
                        let on = line.id == current
                        let past = current.map { line.id < $0 } ?? false
                        Text(line.text.isEmpty ? " " : line.text).styledFont(type!.strong(27))
                            .foregroundStyle(ink!.ink.opacity(on ? 1 : past ? 0.34 : 0.22))
                            .frame(width: width, alignment: .leading)
                            .animation(.easeInOut(duration: 0.35), value: on)
                            .onTapGesture { if store.isSynced { player.seek(max(0, line.time - store.offset)) } }
                            .id(line.id)
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 28, bottom: 220, trailing: 28))
            }
            // The sung line a third of the way down, gliding there with a spring.
            .onChange(of: current, initial: true) { _, line in
                withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) {
                    if let line { proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: 0.3)) } else if !store.lines.isEmpty { proxy.scrollTo(0, anchor: .top) }
                }
            }
        }
        .accessibilityIdentifier("phone-np-lyrics-pane")
    }
}

/// Up next: what plays after this song, in order; a tap jumps to one.
private struct PhoneQueue: View {
    let player: Player
    let width: Double
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let next = player.upNext
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Up next").styledFont(type!.strong(17))
                        Text(next.isEmpty ? "Nothing after this song" : "\(next.count) songs · \(PhoneTime.span(next.reduce(0) { $0 + $1.duration }))")
                            .styledFont(type!.text(13)).foregroundStyle(ink!.ink3)
                    }
                    Spacer(minLength: 0)
                    if !next.isEmpty {
                        Button { player.clearUpNext() } label: {
                            Text("Clear").styledFont(type!.text(15)).foregroundStyle(ink!.accent)
                        }
                        .accessibilityIdentifier("phone-queue-clear")
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 28, bottom: 10, trailing: 28))
                ForEach(Array(next.prefix(60).enumerated()), id: \.offset) { i, t in
                    PhoneQueueRow(player: player, track: t, index: i, count: min(60, next.count), width: width)
                }
            }
        }
        .accessibilityIdentifier("phone-np-queue-pane")
    }
}

/// One song in Up next. A tap plays it; swiped left past a third of the row it leaves the
/// list; its grip, dragged up or down, moves it, one row per 60 pt; held, it has a menu.
private struct PhoneQueueRow: View {
    let player: Player
    let track: MusicTrack
    let index: Int
    let count: Int
    let width: Double
    @State private var swipe = 0.0
    @State private var lift = 0.0
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    static let height = 60.0

    var body: some View {
        let i = index, removeAt = -width / 3
        ZStack(alignment: .trailing) {
            // What a swipe uncovers: the remove mark, brighter once a release would remove.
            Text(IconTheme.shared.glyph("minus.circle", 0xF0377)).styledFont(type!.icon(20))
                .foregroundStyle(swipe < removeAt ? ink!.accent : ink!.ink3)
                .frame(width: 72, height: Self.height)
                .opacity(swipe < -8 ? 1 : 0)
            HStack(spacing: 12) {
                Button { player.jumpUpNext(to: i) } label: {
                    HStack(spacing: 12) {
                        PhoneCover(library: player.library, key: track.coverKey, size: 44, radius: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).styledFont(type!.text(15)).lineLimit(1)
                            Text(track.displayArtist).styledFont(type!.text(13)).foregroundStyle(ink!.ink2).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(PhoneTime.clock(track.duration)).styledFont(type!.mono(12)).foregroundStyle(ink!.ink3)
                    }
                    .contentShape(Rectangle())
                }
                .gesture(DragGesture(minimumDistance: 10).touchAxis(.horizontal)
                    .onChanged { v in swipe = min(0, v.translation.width) }
                    .onEnded { v in
                        if v.translation.width < removeAt || v.predictedEndTranslation.width < -width * 0.8 {
                            withAnimation(.easeOut(duration: 0.18)) { swipe = -width }
                            player.removeUpNext(at: i)
                            swipe = 0
                        } else {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { swipe = 0 }
                        }
                    })
                .accessibilityIdentifier("phone-queue-row-\(i)")
                // The grip: three short lines, drawn (no icon pack has the same mark).
                VStack(spacing: 4) {
                    ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 1).foregroundStyle(ink!.ink3).frame(width: 18, height: 2) }
                }
                    .frame(width: 40, height: Self.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in lift = v.translation.height }
                        .onEnded { v in
                            let to = min(max(0, i + Int((v.translation.height / Self.height).rounded())), count - 1)
                            lift = 0
                            if to != i { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { player.moveUpNext(from: i, to: to) } }
                        })
                    .accessibilityIdentifier("phone-queue-grip-\(i)")
            }
            .padding(EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 12))
            .frame(width: width, height: Self.height)
            .background(lift != 0 ? ink!.fill2 : Color.clear)
            .offset(x: swipe, y: lift)
        }
        .frame(width: width, height: Self.height)
        .polymerContextMenu { [MenuEntry.action("Remove from Up Next", icon: "minus.circle") { player.removeUpNext(at: i) }] }
    }
}
