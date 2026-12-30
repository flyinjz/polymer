// Panes a listener can add to the window (Customize, Layout, or a pane's right-click menu): what plays next, everything
// known about the playing song, and what was played lately. Hidden until asked for.
import Polymer

/// A pane's small heading, level with the other panes' text, and its content under it.
private struct PaneFrame<Content: View>: View {
    let element: CustomElement
    let title: String
    let type: PanelType
    @ViewBuilder let content: () -> Content
    @Environment(\.skin) private var skin

    var body: some View {
        PanelBox(element) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).styledFont(type.mono(11)).foregroundStyle(skin.textDisabled).lineLimit(1).element(.sectionLabels)
                    .padding(horizontal: skin.edge)
                    .frame(height: 22)
                content()
            }
            .padding(EdgeInsets(top: max(4, skin.edge - 5), leading: 0, bottom: 0, trailing: 0))
        }
    }
}

private struct PaneNote: View {
    let text: String
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        Text(text).styledFont(type.mono(11.5)).foregroundStyle(skin.textTertiary).lineLimit(2)
            .padding(EdgeInsets(top: 2, leading: skin.edge, bottom: 0, trailing: skin.edge))
    }
}

/// What plays next, always in view: jump, drag to reorder, right-click, as in the Up Next sheet.
struct UpNextPane: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.skin) private var skin

    var body: some View {
        PaneFrame(element: .upNextPanel, title: "Up next", type: PanelType(fonts: fonts)) {
            UpNextView(player: player, fonts: fonts, docked: true)
                .padding(horizontal: skin.edge - Skin.rowInset)
        }
    }
}

/// The playing song's tags, file and sound path; the selected song's while nothing plays.
struct SongPane: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let playing = player.current
        let shown = playing ?? (browser.selection.count == 1 ? browser.selection.first.flatMap { browser.library.track(id: $0) } : nil)
        PaneFrame(element: .songPanel, title: "Song", type: type) {
            if let shown {
                let t = browser.library.track(id: shown.id) ?? shown, actions = actions
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(Self.groups(t, output: playing == nil ? nil : player.output).enumerated()), id: \.offset) { _, rows in
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(rows, id: \.name) { r in row(r, t) }
                            }
                        }
                    }
                    .padding(EdgeInsets(top: 2, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .polymerContextMenu { actions?.trackMenu([t.id], within: [t]) ?? [] }
                .accessibilityIdentifier("song-details")
            } else {
                PaneNote(text: "Play or select a song to see its details.", type: type)
            }
        }
    }

    struct Fact: Equatable { var name: String, value: String }

    /// Only what is known: an empty tag has no row.
    static func groups(_ t: MusicTrack, output: OutputStatus?) -> [[Fact]] {
        func facts(_ all: [(String, String?)]) -> [Fact] { all.compactMap { n, v in v.flatMap { $0.isEmpty ? nil : Fact(name: n, value: $0) } } }
        let calendar = Calendar.local, now = MusicLibrary.now()
        let rate = t.duration > 0 && t.size > 0 ? "\(Format.grouped(Int((Double(t.size) * 8 / t.duration / 1000).rounded()))) kbps" : nil
        let track = t.trackNumber.map { n in (t.discNumber ?? 1) > 1 ? "\(n), disc \(t.discNumber!)" : "\(n)" }
        return [
            facts([("Title", t.title), ("Artist", t.artist), ("Album", t.album), ("Album artist", t.albumArtist == t.artist ? nil : t.albumArtist),
                   ("Composer", t.composer), ("Genre", t.genre), ("Year", t.year.map { "\($0)" }), ("Track", track), ("Length", Format.clock(Int(t.duration)))]),
            facts([("Format", t.format), ("Quality", t.qualitySummary), ("Bit rate", rate), ("Size", t.size > 0 ? Format.bytes(Int64(t.size)) : nil),
                   ("Song gain", t.songGain.map { Format.decimal($0, places: 1) + " dB" }), ("Album gain", t.albumGain.map { Format.decimal($0, places: 1) + " dB" }),
                   ("Output", output?.device), ("Bit-perfect", output.map { $0.isBitPerfect ? "Yes" : $0.reasons.first ?? "No" })]),
            facts([("Plays", Format.grouped(t.plays)), ("Last played", t.lastPlayed.map { Fmt.ago($0, now: now, calendar: calendar).capitalizedFirst }),
                   ("Added", ProfileStats.shortDate.string(from: t.added, in: calendar)), ("File", Path.fileName(t.path))]),
        ].filter { !$0.isEmpty }
    }

    private func row(_ f: Fact, _ t: MusicTrack) -> some View {
        let browser = browser
        var open: (@MainActor () -> Void)?
        switch f.name {
        case "Artist", "Album artist": if browser.library.artists.contains(where: { $0.name == t.displayArtist }) { open = { browser.open(.artist(t.displayArtist)) } }
        case "Album": open = { browser.open(.album(t.albumKey)) }
        case "Genre": open = { browser.open(.genre(t.genre)) }
        case "File": open = { Platform.workspace.reveal(t.path) }
        default: break
        }
        return HStack(alignment: .top, spacing: 10) {
            Text(f.name).styledFont(type.mono(11)).foregroundStyle(skin.textTertiary).lineLimit(1).frame(width: 78, alignment: .leading)
            FactValue(text: f.value, type: type, open: open).accessibilityIdentifier("song-\(f.name.idSlug)")
        }
    }
}

/// A value; one that leads somewhere lights up under the pointer.
private struct FactValue: View {
    let text: String
    let type: PanelType
    let open: (@MainActor () -> Void)?
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        let words = Text(text).styledFont(type.mono(11.5)).foregroundStyle(hovering && open != nil ? skin.accent : skin.textPrimary).lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
        if let open { words.contentShape(Rectangle()).onHover { hovering = $0 }.onTapGesture { open() } } else { words }
    }
}

/// The last songs listened to, newest first. A double-click plays one again.
struct RecentPane: View {
    let player: Player
    let browser: Browser
    let type: PanelType
    static let count = 100
    @Environment(\.skin) private var skin

    var body: some View {
        let listens = Array((browser.history?.listens ?? []).suffix(Self.count).reversed()), now = MusicLibrary.now(), calendar = Calendar.local
        PaneFrame(element: .recentPanel, title: "Recently played", type: type) {
            if listens.isEmpty {
                PaneNote(text: "Songs you listen to show up here.", type: type)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(listens.enumerated()), id: \.element.id) { i, l in
                            RecentRow(listen: l, track: browser.library.track(id: l.trackID), when: Fmt.ago(l.startedAt, now: now, calendar: calendar),
                                      player: player, library: browser.library, type: type)
                                .accessibilityIdentifier("recent-\(i)")
                        }
                    }
                    .padding(EdgeInsets(top: 0, leading: skin.edge - Skin.rowInset, bottom: 4, trailing: skin.edge - Skin.rowInset))
                }
            }
        }
    }
}

private struct RecentRow: View {
    let listen: Listen
    /// Nil when the song has left the library.
    let track: MusicTrack?
    let when: String
    let player: Player
    let library: MusicLibrary
    let type: PanelType
    @State private var hovering = false
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let track = track, player = player, actions = actions
        HStack(spacing: 10) {
            CoverView(library: library, key: track?.coverKey, size: 30, type: type)
            VStack(alignment: .leading, spacing: 1) {
                Text(listen.title).styledFont(type.mono(12)).foregroundStyle(track == nil ? skin.textTertiary : skin.textPrimary).lineLimit(1)
                Text(listen.artist).styledFont(type.mono(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Text(when).styledFont(type.mono(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
        }
        .padding(horizontal: Skin.rowInset)
        .frame(height: UpNextView.rowHeight)
        .box(skin.textPrimary.opacity(hovering && track != nil ? 0.05 : 0.0001))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onClick { c in if c.count == 2, let track { player.play(track, in: [track]) } }
        .polymerContextMenu { track.flatMap { t in actions?.trackMenu([t.id], within: [t]) } ?? [] }
    }
}
