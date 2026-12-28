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

private struct LyricsContent: View {
    let player: Player
    let store: LyricsStore
    @Environment(\.theme) private var theme
    @MainActor static let type = PanelType(fonts: UIFonts())

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
        if store.lines.isEmpty {
            LyricsEmptyState(hasTrack: store.hasTrack, onSearch: {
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
        .padding(horizontal: 14)
        .frame(height: 30)
    }
}

/// "Nothing playing", or "No lyrics for this track" with the search button (online lookup is not
/// in this version: disabled) and the hint about `.lrc` files.
private struct LyricsEmptyState: View, Equatable {
    let hasTrack: Bool
    let onSearch: @MainActor () -> Void
    @Environment(\.theme) private var theme

    nonisolated static func == (a: LyricsEmptyState, b: LyricsEmptyState) -> Bool { a.hasTrack == b.hasTrack }

    var body: some View {
        let type = LyricsContent.type
        VStack(spacing: 10) {
            Text(Glyph.lyrics).font(type.icon(24)).foregroundStyle(theme.colors.accent.opacity(0.8))
            Text(hasTrack ? "No lyrics for this track" : "Nothing playing").styledFont(type.mono(12))
                .foregroundStyle(theme.colors.textSecondary)
            if hasTrack {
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
            .padding(horizontal: 16, vertical: 24)
        }
        .polymerContextMenu {
            [.action("Copy All Lyrics") { LyricsMenu.copy(store.lines.map(\.text).joined(separator: "\n")) },
             .action("Find Synced Lyrics…") {
                 if let track = player.current { OnlineLookup.searchLyrics(for: track, into: store) }
             }]
                + (customize.map { [.divider, $0.menuEntry(.lyricsText)] } ?? [])
        }
    }
}

/// Synced lyrics in a scroll view that follows the current line: a slow critically damped glide
/// as playback advances, a quick spring after a click. The line in play sits 38 % down the pane
/// (the first lines read from the top). Lines away from it fade with distance; past lines more.
private struct SyncedLyrics: View {
    let player: Player
    let store: LyricsStore
    @State private var jumped = false
    @State private var viewport = 0.0
    @Environment(\.appSettings) private var settings

    static let glide = Animation.spring(response: 0.75, dampingFraction: 1)
    static let jump = Animation.spring(response: 0.42, dampingFraction: 0.86)
    static let anchor = 0.38
    static let topInset = 12.0

    var body: some View {
        let current = store.current, lines = store.lines, store = store, player = player
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(lines) { line in
                        let distance = min(current.map { abs(line.id - $0) } ?? 0, 6)
                        SyncedLine(player: player, store: store, line: line, count: lines.count, isCurrent: line.id == current,
                                   isPast: current.map { line.id < $0 } ?? false, distance: distance,
                                   offset: store.offset) {
                            jumped = true
                            player.seek(max(0, line.time - store.offset))
                        }
                        .id(line.id)
                    }
                }
                .padding(EdgeInsets(top: Self.topInset, leading: 16, bottom: max(0, viewport * (1 - Self.anchor)), trailing: 16))
            }
            .onSizeChange { viewport = $0.height }
            // Customize's offset; the song's own menu nudges from there.
            .onChange(of: settings?.data.lyricsOffset ?? 0) { _, v in store.offset = v }
            .onChange(of: 0, initial: true) { _, _ in if store.offset == 0, let v = settings?.data.lyricsOffset { store.offset = v } }
            .onChange(of: current, initial: true) { _, line in
                withAnimation(jumped ? Self.jump : Self.glide) {
                    if let line { proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: Self.anchor)) } else { proxy.scrollTo(0, anchor: .top) }
                }
                jumped = false
            }
        }
        .accessibilityIdentifier("lyrics-lines")
    }
}

/// One synced line. Font size and weight never change (that would reflow the text): emphasis is
/// colour and opacity only. Hover brightens it; click plays from it; right-click has the line's
/// and the song's actions (copy, timing).
private struct SyncedLine: View, Equatable {
    let player: Player
    let store: LyricsStore
    let line: LyricLine
    let count: Int
    let isCurrent: Bool
    let isPast: Bool
    let distance: Int
    let offset: Double
    let play: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var customize

    nonisolated static func == (a: SyncedLine, b: SyncedLine) -> Bool {
        a.store === b.store && a.line == b.line && a.count == b.count && a.isCurrent == b.isCurrent && a.isPast == b.isPast && a.distance == b.distance && a.offset == b.offset
    }

    var body: some View {
        let hovered = hovering && !isCurrent
        let opacity = isCurrent ? 1 : hovered ? 0.96 : max(0.28, (isPast ? 0.62 : 0.78) - Double(distance) * 0.07)
        let tone = isCurrent ? theme.colors.textPrimary : hovered ? theme.colors.textPrimary : (isPast ? theme.colors.textMuted : theme.colors.textSecondary)
        HStack(alignment: .top, spacing: 9) {
            // A quiet accent bar marks the line in play; it fades in on hover too.
            Rectangle()
                .foregroundStyle(isCurrent ? theme.colors.accent : (hovered ? theme.colors.textSecondary.opacity(0.65) : Color(white: 1, opacity: 0.0001)))
                .frame(width: 2, height: 16)
                .animation(.easeOut(duration: 0.16), value: isCurrent)
                .animation(.easeOut(duration: 0.12), value: hovered)
            Text(line.text.isEmpty ? "♪" : line.text).styledFont(LyricsContent.type.mono(15))
                .foregroundStyle(tone)
                .opacity(opacity)
        }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: hovered)
            .animation(.easeOut(duration: 0.28), value: isCurrent)
            .onHover { hovering = $0 }
            .onTapGesture(perform: play)
            .polymerContextMenu { LyricsMenu.entries(player: player, store: store, line: line, count: count, offset: offset, play: play, customize: customize) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .element(.lyricsText)
            .accessibilityIdentifier("lyric-\(line.id)")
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
            .action("Find Other Lyrics…") {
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
