import Polymer

/// The lyrics pane (meimei `LyricsPanelView`): synced `.lrc` lines highlight and glide with
/// playback (click a line to play from it); plain lyrics are shown as text. The current line
/// comes from `Player` (`LyricsStore.current`, moved by its position updates), so a position tick
/// that stays on the same line costs no view at all.
struct LyricsPanel: View {
    let player: Player

    var body: some View {
        PanelBox(.lyricsPanel) { LyricsContent(player: player, store: player.lyrics) }
    }
}

struct LyricsContent: View {
    let player: Player
    let store: LyricsStore
    @Environment(\.theme) private var theme
    @Environment(\.appSettings) private var settings
    @Environment(\.skin) private var skin
    @MainActor static let type = PanelType(fonts: UIFonts())

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
        if store.lines.isEmpty {
            LyricsEmptyState(hasTrack: store.hasTrack, search: store.search, online: settings?.data.onlineLookups ?? true, onSearch: {
                if let track = player.current { OnlineLookup.searchLyrics(for: track, into: store) }
            })
        } else if store.isSynced {
                SyncedLyrics(player: player, store: store)
            } else {
                PlainLyrics(player: player, store: store)
            }
        }
    }

    private var header: some View {
        let type = Self.type
        return HStack(spacing: 8) {
            Text("Lyrics").styledFont(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
                .element(.sectionLabels)
            Spacer()
        }
        .padding(EdgeInsets(top: max(4, skin.edge - 5), leading: skin.edge, bottom: 0, trailing: skin.edge))
        .frame(height: 22 + max(4, skin.edge - 5))
    }
}

/// "Nothing playing", or "No lyrics for this track" with the search button (online lookup is not
/// in this version: disabled) and the hint about `.lrc` files.
private struct LyricsEmptyState: View, Equatable {
    let hasTrack: Bool
    let search: LyricsStore.Search
    let online: Bool
    let onSearch: @MainActor () -> Void
    @Environment(\.theme) private var theme

    nonisolated static func == (a: LyricsEmptyState, b: LyricsEmptyState) -> Bool { a.hasTrack == b.hasTrack && a.search == b.search && a.online == b.online }

    var body: some View {
        let type = LyricsContent.type
        VStack(spacing: 10) {
            Text(Glyph.lyrics).font(type.icon(24)).foregroundStyle(theme.colors.accent.opacity(0.8))
            Text(!hasTrack ? "Nothing playing" : search == .searching ? "Searching…" : search == .nothingFound ? "No lyrics found online" : "No lyrics for this track").styledFont(type.mono(12))
                .foregroundStyle(theme.colors.textSecondary)
            if hasTrack, online, search != .searching {
                Button(action: onSearch) {
                    HStack(spacing: 6) {
                        Text(Glyph.search).font(type.icon(11))
                        Text("Search for Lyrics").font(type.mono(11))
                    }
                }
                .buttonStyle(.polymerSecondary)
                .help("Searches LRCLIB and lyrics.ovh. A matching .lrc next to the audio file also works.")
                .accessibilityIdentifier("lyrics-search")
            }
        }
        .element(.lyricsText)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Plain lyrics: the lines as text, right-click to copy them all.
private struct PlainLyrics: View {
    let player: Player
    let store: LyricsStore
    @Environment(\.theme) private var theme
    @Environment(\.skin) private var skin
    @Environment(\.customizeStore) private var customize

    var body: some View {
        let type = LyricsContent.type, store = store
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(store.lines) { line in
                    Text(line.text.isEmpty ? " " : line.text).styledFont(type.mono(12.5))
                        .foregroundStyle(theme.colors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .element(.lyricsText)
                }
            }
            .padding(EdgeInsets(top: 8, leading: skin.edge, bottom: 24, trailing: skin.edge))
        }
        .polymerContextMenu {
            [.action("Copy All Lyrics") { LyricsMenu.copy(store.lines.map(\.text).joined(separator: "\n")) },
             .action("Find Synced Lyrics…", enabled: OnlineLookup.allowed) {
                 if let track = player.current { OnlineLookup.searchLyrics(for: track, into: store) }
             }]
                + (customize.map { [.divider, $0.menuEntry(.lyricsText)] } ?? [])
        }
    }
}

/// Customize's choices for the synced lines (Animations, Lyrics).
struct LyricsMotion: Equatable {
    var highlight: LyricsHighlight = .spotlight
    var hover: LyricsHover = .brighten
    var fade = 1.0
    /// Nothing changes place: reduced motion, or none.
    var still = false

    init(_ d: AppSettingsData = AppSettingsData(), still: Bool = false) {
        highlight = d.lyricsHighlight
        hover = d.lyricsHover
        fade = d.lyricsFade
        self.still = still
    }
}

/// Synced lyrics in a scroll view that follows the current line: a slow critically damped glide
/// as playback advances, a quick spring after a click (Animations has other ways). The line in
/// play sits 38 % down the pane (the first lines read from the top). Lines away from it fade with
/// distance; past lines more.
private struct SyncedLyrics: View {
    let player: Player
    let store: LyricsStore
    @State private var jumped = false
    @State private var viewport = 0.0
    @Environment(\.appSettings) private var settings
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.skin) private var skin

    static let anchor = 0.38
    static let topInset = 8.0

    var body: some View {
        let current = store.current, lines = store.lines, store = store, player = player
        let data = settings?.data ?? AppSettingsData(), motion = LyricsMotion(data, still: still)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        let distance = min(current.map { abs(line.id - $0) } ?? 0, 6)
                        SyncedLine(player: player, store: store, line: line, count: lines.count, isCurrent: line.id == current,
                                   isPast: current.map { line.id < $0 } ?? false, distance: distance,
                                   offset: store.offset, motion: motion) {
                            jumped = true
                            player.seek(max(0, line.time - store.offset))
                        }
                        .id(line.id)
                    }
                }
                .padding(EdgeInsets(top: Self.topInset, leading: skin.edge - SyncedLine.inset, bottom: max(0, viewport * (1 - Self.anchor)), trailing: skin.edge - SyncedLine.inset))
            }
            .onSizeChange { viewport = $0.height }
            // Customize's offset; the song's own menu nudges from there.
            .onChange(of: settings?.data.lyricsOffset ?? 0) { _, v in store.offset = v }
            .onChange(of: 0, initial: true) { _, _ in if store.offset == 0, let v = settings?.data.lyricsOffset { store.offset = v } }
            .onChange(of: current, initial: true) { _, line in
                withAnimation(still ? nil : data.lyricsFollow.animation(clicked: jumped)) {
                    if let line { proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: Self.anchor)) } else { proxy.scrollTo(0, anchor: .top) }
                }
                jumped = false
            }
        }
        .accessibilityIdentifier("lyrics-lines")
    }
}

/// One synced line. Font size and weight never change (that would reflow the text): the line being
/// sung stands out by strength, place, colour or a card, as Customize asks, and nothing is drawn
/// beside it. Click plays from it; right-click has the line's and the song's actions (copy, timing).
struct SyncedLine: View, Equatable {
    let player: Player
    let store: LyricsStore
    let line: LyricLine
    let count: Int
    let isCurrent: Bool
    let isPast: Bool
    let distance: Int
    let offset: Double
    var motion = LyricsMotion()
    let play: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var customize

    /// What a line's strength and colour follow as the song moves on.
    private struct LinePlace: Equatable { let isCurrent: Bool, isPast: Bool, distance: Int }

    /// Room inside a line's card; the text itself starts at the pane's usual inset.
    static let inset = Skin.rowInset
    static let stepIn = 10.0

    nonisolated static func == (a: SyncedLine, b: SyncedLine) -> Bool {
        a.store === b.store && a.line == b.line && a.count == b.count && a.isCurrent == b.isCurrent && a.isPast == b.isPast && a.distance == b.distance
            && a.offset == b.offset && a.motion == b.motion
    }

    var body: some View {
        let c = theme.colors, hovered = hovering && !isCurrent && motion.hover != .none
        let resting = 1 - (1 - max(0.28, (isPast ? 0.62 : 0.78) - Double(distance) * 0.07)) * motion.fade
        let opacity = isCurrent ? 1 : hovered ? 0.96 : resting
        let tone = isCurrent ? (motion.highlight == .accent ? c.accent : c.textPrimary) : hovered ? c.textPrimary : isPast ? c.textMuted : c.textSecondary
        let card = isCurrent ? (motion.highlight == .card ? 0.1 : 0) : hovered && motion.hover == .card ? 0.06 : 0
        let shift = motion.still ? 0 : isCurrent ? (motion.highlight == .step ? Self.stepIn : 0) : hovered && motion.hover == .step ? Self.stepIn / 2 : 0
        text(tone)
            .opacity(opacity)
            .offset(x: shift)
            .padding(horizontal: Self.inset, vertical: 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .box(c.textPrimary.opacity(card))
            .contentShape(Rectangle())
            .animation(Motion.hover, value: hovered)
            // Every line's place, not only the sung one's: the lines around it fade as it moves on.
            .animation(.easeOut(duration: 0.28), value: LinePlace(isCurrent: isCurrent, isPast: isPast, distance: distance))
            .onHover { hovering = $0 }
            .onTapGesture(perform: play)
            .polymerContextMenu { LyricsMenu.entries(player: player, store: store, line: line, count: count, offset: offset, play: play, customize: customize) }
            .element(.lyricsText)
            .accessibilityIdentifier("lyric-\(line.id)")
    }

    @ViewBuilder private func text(_ tone: Color) -> some View {
        let words = line.text.isEmpty ? "♪" : line.text, type = LyricsContent.type.mono(15)
        if isCurrent, motion.highlight == .words, !motion.still, !line.text.isEmpty {
            SungWords(player: player, words: words, start: line.time - offset, end: nextTime, font: type)
        } else {
            Text(words).styledFont(type).foregroundStyle(tone)
        }
    }

    /// When the next line starts, in playback seconds.
    private var nextTime: Double? {
        store.lines.indices.contains(line.id + 1) ? store.lines[line.id + 1].time - offset : nil
    }
}

/// The line being sung, each word brightening as it comes. `.lrc` files time whole lines, so the
/// words share the line's time by their length.
struct SungWords: View {
    let player: Player
    let words: String
    let start: Double
    let end: Double?
    let font: Font
    @State private var clock = SungClock()
    @Environment(\.theme) private var theme

    var body: some View {
        let lit = theme.colors.textPrimary, dim = theme.colors.textMuted
        let parts = words.split(separator: " ", omittingEmptySubsequences: false).map(String.init), clock = clock
        let length = Self.duration(words, until: end.map { $0 - start })
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.isPlaying)) { timeline in
            let sung = clock.position(player.position, playing: player.isPlaying, at: timeline.time) - start
            let shown = Self.strengths(parts, at: length > 0 ? sung / length : 1)
            Self.joined(parts.indices.map { i in
                Text(i == 0 ? parts[i] : " " + parts[i]).foregroundStyle(AppTheme.colorMix(dim, lit, shown[i]))
            }).styledFont(font)
        }
    }

    private static func joined(_ t: [Text]) -> Text { t.dropFirst().reduce(t.first ?? Text("")) { $0 + $1 } }

    /// How long the line is sung for: to just before the next, but no longer than its words need.
    nonisolated static func duration(_ words: String, until next: Double?) -> Double {
        let need = max(1, Double(words.count) * 0.09)
        return next.map { max(0.2, min(need, $0 * 0.92)) } ?? need
    }

    /// Each word's brightness (0…1) at `progress` through the line.
    nonisolated static func strengths(_ parts: [String], at progress: Double) -> [Double] {
        let total = Double(parts.reduce(0) { $0 + $1.count + 1 })
        var before = 0.0
        return parts.map { w in
            let from = before / total, own = Double(w.count + 1) / total
            before += Double(w.count + 1)
            return min(1, max(0, (progress - from) / own))
        }
    }
}

/// The playback position between the player's own updates.
@MainActor
final class SungClock {
    private var known = -1.0, since = 0.0

    func position(_ reported: Double, playing: Bool, at now: Double) -> Double {
        if reported != known { known = reported; since = now }
        return playing ? known + min(1, max(0, now - since)) : known
    }
}

/// The synced lines' right-click menu (meimei): the line's actions, then the song's.
@MainActor
enum LyricsMenu {
    static func entries(player: Player, store: LyricsStore, line: LyricLine, count: Int, offset: Double, play: @escaping @MainActor () -> Void,
                        customize: CustomizeStore?) -> [MenuEntry] {
        let timing = offset == 0 ? "In sync with the file" : signed(offset)
        var out: [MenuEntry] = [
            .header(line.text.isEmpty ? "♪" : line.text),
            .header("Line \(line.id + 1) of \(count)"),
            .action("Play from Here", shortcut: Lyrics.time(line.time), play),
            .action("Copy Line") { copy(line.text) },
            .divider,
            .action("Copy All Lyrics") { copy((store.lines ?? []).map(\.text).joined(separator: "\n")) },
            .submenu("Timing", [
                .header(timing),
                .action("Earlier", shortcut: "−0.5 s") { store.offset -= 0.5 },
                .action("Later", shortcut: "+0.5 s") { store.offset += 0.5 },
                .action("Reset", enabled: offset != 0) { store.offset = 0 },
            ]),
            .action("Find Other Lyrics…", enabled: OnlineLookup.allowed) {
                if let track = player.current { OnlineLookup.searchLyrics(for: track, into: store) }
            },
        ]
        if let customize { out += [.divider, customize.menuEntry(.lyricsText)] }
        return out
    }

    static func copy(_ text: String) { Platform.clipboard.setString(text) }

    /// "+0.5 s" / "−1.0 s".
    static func signed(_ v: Double) -> String {
        let tenths = Int((abs(v) * 10).rounded())
        return "\(v < 0 ? "−" : "+")\(tenths / 10).\(tenths % 10) s"
    }
}
