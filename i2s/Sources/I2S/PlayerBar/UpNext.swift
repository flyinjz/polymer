import Polymer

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
    static let rowHeight = 42.0
    @State private var dragging: Int?
    @State private var dragY = 0.0
    @State private var saved = false
    @Environment(\.theme) private var theme
    @Environment(\.customizeStore) private var store

    var body: some View {
        let upcoming = Array(player.upNext.prefix(100))
        let type = PanelType(fonts: UpNextView.fonts)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(upcoming.isEmpty ? " " : "\(player.upNext.count) \(player.upNext.count == 1 ? "track" : "tracks")")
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
            .frame(height: 22)
            if upcoming.isEmpty {
                Text(player.current == nil ? "Nothing is playing." : "Nothing after this track.")
                    .font(type.mono(11.5)).foregroundStyle(theme.colors.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .accessibilityIdentifier("up-next-empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<upcoming.count) { i in
                            row(i, upcoming[i], type: type)
                        }
                    }
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                .frame(height: min(380, Double(upcoming.count) * Self.rowHeight + 8))
            }
        }
        .element(.upNextList)
    }

    private func row(_ i: Int, _ track: MusicTrack, type: PanelType) -> some View {
        let lifted = dragging == i
        return UpNextRow(library: player.library, track: track, type: type)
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

/// One upcoming track: cover, title over artist, length. Hover tints it.
private struct UpNextRow: View, Equatable {
    let library: MusicLibrary
    let track: MusicTrack
    let type: PanelType
    @State private var hovering = false
    @Environment(\.theme) private var theme

    nonisolated static func == (a: UpNextRow, b: UpNextRow) -> Bool { a.library === b.library && a.track == b.track }

    var body: some View {
        HStack(spacing: 10) {
            CoverView(library: library, key: track.coverKey, size: 30, type: type)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(type.mono(12)).foregroundStyle(theme.colors.textPrimary).lineLimit(1)
                Text(track.artist).font(type.mono(10.5)).foregroundStyle(theme.colors.textMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.clock(Int(track.duration))).font(type.mono(10.5)).foregroundStyle(theme.colors.textMuted)
        }
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .frame(height: UpNextView.rowHeight)
        .background(hovering ? theme.colors.hover : Color(white: 0, opacity: 0.0001))
        .onHover { hovering = $0 }
    }
}
