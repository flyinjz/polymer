import Polymer

private enum UpNextClockKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// Up next shows the clock time each track starts and when the queue ends (`upNextClock`).
    var upNextClock: Bool {
        get { self[UpNextClockKey.self] }
        set { self[UpNextClockKey.self] = newValue }
    }
}

private enum DotNumeralsKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// Times in Doto's dot-matrix figures (`dotNumerals`).
    var dotNumerals: Bool {
        get { self[DotNumeralsKey.self] }
        set { self[DotNumeralsKey.self] = newValue }
    }
}

/// Player-bar button that opens the Up Next sheet (meimei `UpNextButton`).
struct UpNextButton: View {
    let player: Player
    let font: Font

    var body: some View {
        TransportButton(glyph: Glyph.queue, font: font, isActive: player.showsUpNext, help: "Up Next") {
            player.showsUpNext.toggle()
        }
        .accessibilityIdentifier("up-next")
    }
}

extension View {
    /// The Up Next sheet over this view while `player.showsUpNext`; apply to a window's root.
    func upNextSheet(player: Player) -> some View { UpNextSheetHost(player: player, content: self) }
}

private struct UpNextSheetHost<Content: View>: View {
    let player: Player
    let content: Content

    var body: some View {
        content.polymerSheet(isPresented: Binding(get: { player.showsUpNext }, set: { player.showsUpNext = $0 }),
                             title: "Up Next", width: 400, buttons: [SheetButton("Done", role: .primary)]) {
            UpNextView(player: player)
        }
    }
}

/// What plays after the current track, in play order (meimei `UpNextView`): click a row to jump
/// to it, drag it up or down to reorder, right-click to play it now, next or remove it.
struct UpNextView: View {
    let player: Player
    var fonts = UpNextView.fonts
    /// In a pane: the list takes the height there is, and Clear and Save stand level with its text.
    var docked = false
    static let rowHeight = 42.0
    /// When the playing song ends, kept until that moves by 10 s or more (a seek, a pause): a position tick redraws nothing here.
    @State private var songEnd: Double?
    @State private var dragging: Int?
    @State private var dragY = 0.0
    @State private var saved = false
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var store
    @Environment(\.upNextClock) private var clock
    @State private var timetableCache = TimetableCache()

    var body: some View {
        // Read once: the list is built on each read.
        let all = player.upNext
        let upcoming = Array(all.prefix(100))
        let type = PanelType(fonts: fonts)
        let times = clock && !upcoming.isEmpty ? timetable(upcoming, all: all) : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(upcoming.isEmpty ? " " : "\(all.count) \(all.count == 1 ? "track" : "tracks")"
                     + (times.map { ", until \($0.end)" } ?? ""))
                    .font(type.mono(10.5)).foregroundStyle(theme.colors.textMuted)
                Spacer()
                if player.shuffle {
                    Text("Shuffled").font(type.mono(10.5)).foregroundStyle(theme.colors.accent)
                }
                if player.current != nil {
                    Button { player.library.newPlaylist(with: player.playingOrder.map(\.id)); saved = true } label: {
                        Text(saved ? "Saved" : "Save as Playlist").font(type.mono(10.5)).foregroundStyle(theme.colors.textSecondary)
                    }
                    .disabled(saved)
                    .help("A new playlist of the whole queue, in play order")
                    .accessibilityIdentifier("up-next-save")
                }
                if !upcoming.isEmpty {
                    Button { player.clearUpNext() } label: {
                        Text("Clear").font(type.mono(10.5)).foregroundStyle(theme.colors.textSecondary)
                    }
                    .help("Remove every track from Up Next")
                    .accessibilityIdentifier("up-next-clear")
                }
            }
            .padding(horizontal: docked ? Skin.rowInset : 0)
            .frame(height: 22)
            .background(clock ? SongEndProbe(player: player, end: $songEnd) : nil)
            if upcoming.isEmpty {
                Text(player.current == nil ? "Nothing is playing." : "Nothing after this track.")
                    .font(type.mono(11.5)).foregroundStyle(theme.colors.textMuted)
                    .padding(horizontal: docked ? Skin.rowInset : 0)
                    .frame(maxWidth: .infinity, minHeight: docked ? 24 : 80, alignment: docked ? .leading : .center)
                    .accessibilityIdentifier("up-next-empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<upcoming.count) { i in
                            row(i, upcoming[i], start: times?.starts[i], type: type)
                        }
                    }
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                .frame(height: docked ? nil : min(380, Double(upcoming.count) * Self.rowHeight + 8))
            }
        }
        .element(.upNextList)
    }

    /// The clock time each upcoming track starts, and when the whole queue ends: now, plus what is
    /// left of this track, plus each length in turn. Paused, the times are as if play went on now.
    /// The times are kept until `songEnd` or the queue changes.
    private func timetable(_ upcoming: [MusicTrack], all: [MusicTrack]) -> (starts: [String], end: String) {
        let now = MusicLibrary.now(), left = max(0, (songEnd ?? SongEndProbe.end(player)) - now.timeIntervalSince1970)
        let key = Int((now.timeIntervalSince1970 + left) / 10), ids = all.map(\.id)
        if let kept = timetableCache.value, timetableCache.key == key, timetableCache.ids == ids { return kept }
        let calendar = Calendar.local
        var t = left
        var starts: [String] = []
        starts.reserveCapacity(upcoming.count)
        for track in upcoming {
            starts.append(Self.clockTime.string(from: now + t, in: calendar))
            t += track.duration
        }
        for track in all.dropFirst(upcoming.count) { t += track.duration }
        let made = (starts: starts, end: Self.clockTime.string(from: now + t, in: calendar))
        timetableCache.key = key; timetableCache.ids = ids; timetableCache.value = made
        return made
    }

    static let clockTime = DateFormat("h:mm a")

    private func row(_ i: Int, _ track: MusicTrack, start: String?, type: PanelType) -> some View {
        let lifted = dragging == i
        return UpNextRow(library: player.library, track: track, start: start, type: type)
            .offset(x: 0, y: lifted ? dragY : 0)
            .zIndex(lifted ? 1 : 0)
            .opacity(lifted ? 0.85 : 1)
            .onTapGesture { player.jumpUpNext(to: i) }
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { v in dragging = i; dragY = v.translation.height }
                .onEnded { v in
                    dragging = nil; dragY = 0
                    player.moveUpNext(from: i, to: i + Int((v.translation.height / Self.rowHeight).rounded()))
                })
            .polymerContextMenu {
                [.header(track.title),
                 .action("Play Now") { player.jumpUpNext(to: i) },
                 .action("Play Next", enabled: i > 0) { player.moveUpNext(from: i, to: 0) },
                 .action("Move to End") { player.moveUpNext(from: i, to: Int.max) },
                 .divider,
                 .action("Remove from Up Next", destructive: true) { player.removeUpNext(at: i) }]
                    + (store.map { [.divider, $0.menuEntry(.upNextList)] } ?? [])
            }
            .accessibilityIdentifier("up-next-\(i)")
    }

    @MainActor static let fonts = UIFonts()
}

/// Watches the position for the timetable, so only this empty view is worked out on each tick.
private struct SongEndProbe: View {
    let player: Player
    @Binding var end: Double?

    static func end(_ player: Player) -> Double { MusicLibrary.now().timeIntervalSince1970 + max(0, player.duration - player.position) }

    var body: some View {
        let now = Self.end(player)
        Color.clear.onChange(of: Int(now / 10), initial: true) { _, _ in end = now }
    }
}

/// The last Up next timetable and what it was made for (not observed: writing it redraws nothing).
final class TimetableCache {
    var key = 0
    var ids: [UUID] = []
    var value: (starts: [String], end: String)?
}

/// One upcoming track: cover, title over artist, length (or, with start times on, the clock time
/// it starts). Hover tints it.
private struct UpNextRow: View, Equatable {
    let library: MusicLibrary
    let track: MusicTrack
    let start: String?
    let type: PanelType
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.dotNumerals) private var dot

    nonisolated static func == (a: UpNextRow, b: UpNextRow) -> Bool { a.library === b.library && a.track == b.track && a.start == b.start }

    var body: some View {
        let timeFont = dot ? Fonts.dot(size: 14) : type.mono(10.5)
        return HStack(spacing: 10) {
            CoverView(library: library, key: track.coverKey, size: 30, type: type)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(type.mono(12)).foregroundStyle(theme.colors.textPrimary).lineLimit(1)
                Text(track.artist).font(type.mono(10.5)).foregroundStyle(theme.colors.textMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let start {
                Text(start).font(timeFont).foregroundStyle(dot ? theme.colors.textSecondary : theme.colors.textMuted)
                    .help("Starts at \(start), \(Format.clock(Int(track.duration))) long")
            } else {
                Text(Format.clock(Int(track.duration))).font(timeFont).foregroundStyle(dot ? theme.colors.textSecondary : theme.colors.textMuted)
            }
        }
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .frame(height: UpNextView.rowHeight)
        .background(hovering ? theme.colors.hover : Color(white: 0, opacity: 0.0001))
        .onHover { hovering = $0 }
    }
}
