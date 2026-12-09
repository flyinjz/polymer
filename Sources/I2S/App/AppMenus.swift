import Polymer

/// The app's right-click menus: tracks (the table), the player bar, the browse list and the
/// playlists. Elements put their own entries above "Customize …" (`ElementView`).
/// Not yet: Get Info (no sheet yet).
struct AppActions: Equatable {
    let player: Player
    let browser: Browser

    nonisolated static func == (a: AppActions, b: AppActions) -> Bool { a.player === b.player && a.browser === b.browser }

    private var library: MusicLibrary { browser.library }

    /// Entries an element adds above "Customize …".
    @MainActor func entries(for element: CustomElement) -> [MenuEntry] {
        switch element {
        case .playerBar, .playerTitle, .playerSubtitle, .playerTimes, .transportButtons, .playerSideButtons, .nowPlayingPanel,
             .nowPlayingTitle, .nowPlayingArtist, .nowPlayingDetails, .nowPlayingCover, .lyricsPanel: playerMenu
        default: []
        }
    }

    // MARK: Player

    @MainActor var playerMenu: [MenuEntry] {
        let player = player, browser = browser, library = library
        var out: [MenuEntry] = [
            .action(player.isPlaying ? "Pause" : "Play", shortcut: "Space") { player.toggle() },
            .action("Next") { player.next() },
            .action("Previous") { player.previous() },
            .divider,
            .action("Shuffle", checked: player.shuffle) { player.toggleShuffle() },
            .action(player.repeatMode == .one ? "Repeat One" : "Repeat", checked: player.repeatMode != .off) { player.cycleRepeat() },
            .action("Up Next…", enabled: player.current != nil) { player.showsUpNext = true },
        ]
        if let t = player.current {
            out += [
                .divider,
                .action(t.liked ? "Unlike" : "Like") { library.setLiked([t.id], !t.liked) },
                .action("Show Album") { browser.section = .album(t.albumKey) },
                Self.reveal([t]),
            ]
        }
        return out
    }

    // MARK: Tracks

    /// The table's menu for the selected tracks (`ids`), in table order.
    @MainActor func trackMenu(_ ids: Set<UUID>) -> [MenuEntry] {
        let player = player, browser = browser, library = library
        let shown = browser.rows
        let targets = shown.filter { ids.contains($0.id) }
        guard let first = targets.first else { return [] }
        let many = targets.count > 1
        let list = targets.map(\.id)
        let likeAll = targets.contains { !(library.track(id: $0.id)?.liked ?? $0.liked) }
        var playlists: [MenuEntry] = [.action("New Playlist from Selection") { library.newPlaylist(with: list) }]
        if !library.playlists.isEmpty {
            playlists.append(.divider)
            playlists += library.playlists.map { p in .action(p.name) { library.add(list, toPlaylist: p.id) } }
        }
        var out: [MenuEntry] = [
            .header(many ? "\(targets.count) tracks" : first.title),
            .action("Play", shortcut: "Return") { player.play(first, in: many ? targets : shown) },
            .action("Play Next") { player.playNext(targets) },
            .action("Add to Queue") { player.addToQueue(targets) },
            .divider,
            .action(likeAll ? "Like" : "Unlike") { library.setLiked(Set(list), likeAll) },
            .submenu("Add to Playlist", playlists),
        ]
        if !many {
            out += [
                .action("Show Album") { browser.section = .album(first.albumKey) },
                .action("Get Info…", enabled: false) {},
            ]
        }
        out += [.divider, Self.reveal(targets), .divider]
        if case .playlist(let id) = browser.section {
            out.append(.action("Remove from Playlist") { library.remove(list, fromPlaylist: id) })
        }
        out.append(.action(many ? "Remove \(targets.count) Tracks from Library" : "Remove from Library", destructive: true) {
            library.remove(Set(list))
            browser.selection.subtract(list)
        })
        return out
    }

    /// "Show in Finder" (Explorer, the file manager) for the first track.
    @MainActor static func reveal(_ tracks: [MusicTrack]) -> MenuEntry {
        let title = switch Platform.operatingSystem {
        case .windows: "Show in Explorer"
        case .macOS: "Show in Finder"
        default: "Show in Folder"
        }
        let path = tracks.first?.path
        return .action(title, enabled: path != nil) { if let path { Platform.workspace.reveal(path) } }
    }

    // MARK: Browse list and playlists

    /// A browse-list or playlist row: open it, play it, shuffle it.
    @MainActor func sectionMenu(_ section: LibrarySection) -> [MenuEntry] {
        let player = player, browser = browser, library = library
        let rows = { () -> [MusicTrack] in
            let b = Browser(library: library)
            b.section = section
            return b.rows
        }
        var out: [MenuEntry] = [
            .action("Open") { browser.section = section },
            .action("Play") { let r = rows(); if let f = r.first { player.play(f, in: r) } },
            .action("Shuffle") {
                let r = rows()
                guard let pick = r.randomElement() else { return }
                if !player.shuffle { player.toggleShuffle() }
                player.play(pick, in: r)
            },
        ]
        if case .playlist(let id) = section {
            out += [.divider, .action("Delete Playlist", destructive: true) {
                if browser.section == section { browser.section = .all }
                library.deletePlaylist(id)
            }]
        }
        return out
    }
}

private enum AppActionsKey: EnvironmentKey { static var defaultValue: AppActions? { nil } }

extension EnvironmentValues {
    var appActions: AppActions? {
        get { self[AppActionsKey.self] }
        set { self[AppActionsKey.self] = newValue }
    }
}
