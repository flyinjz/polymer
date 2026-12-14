import Polymer

/// The app's right-click menus: tracks (the table), the player bar, the browse list and the
/// playlists. Elements put their own entries above "Customize …" (`ElementView`).
/// Not yet: Get Info (no sheet yet), Refresh from File (the scanner skips unchanged files).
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
        case .libraryTitle, .librarySummary, .libraryToolbar: sectionMenu(browser.section)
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
                .action("Show Album") { browser.open(.album(t.albumKey)) },
                Self.reveal([t]),
            ]
        }
        return out
    }

    // MARK: Tracks

    /// The table's menu for the selected tracks (`ids`), in table order (meimei TrackTableView.presentMenu).
    /// `within`: the list they are shown in when not the table (a page's tracklist), what Play plays on.
    @MainActor func trackMenu(_ ids: Set<UUID>, within: [MusicTrack]? = nil) -> [MenuEntry] {
        let player = player, browser = browser, library = library
        let shown = within ?? browser.rows
        let targets = shown.filter { ids.contains($0.id) }
        guard let first = targets.first else { return [] }
        let many = targets.count > 1
        let list = targets.map(\.id)
        let artists = Set(targets.map(\.artist))
        let likeAll = targets.contains { !(library.track(id: $0.id)?.liked ?? $0.liked) }
        let manual = library.playlists.filter { !$0.isSmart }
        var playlists: [MenuEntry] = [.action("New Playlist from Selection…") { browser.newPlaylist(with: list) }]
        if !manual.isEmpty {
            playlists += [.divider, .header("playlists")]
            playlists += manual.map { p in .action(p.name) { library.add(list, toPlaylist: p.id) } }
        }
        let subtitle = many ? (artists.count == 1 ? first.artist : "\(artists.count) artists")
            : [first.artist, first.album].filter { !$0.isEmpty }.joined(separator: " · ")
        var out: [MenuEntry] = [.header(many ? "\(targets.count) tracks" : first.title)]
        if !subtitle.isEmpty { out.append(.header(subtitle)) }
        out += [
            .action("Play", shortcut: "Return") { if many { player.play(first, in: targets) } else { player.play(first, in: shown) } },
            .action("Play Next") { player.playNext(targets) },
            .action("Add to Queue") { player.addToQueue(targets) },
            .action("Find Cover Online") {
                if let first = targets.first { OnlineLookup.searchCover(for: first, in: browser.library) }
            },
            .divider,
            .action(likeAll ? "Like" : "Unlike") { library.setLiked(Set(list), likeAll) },
            .submenu("Add to Playlist", playlists),
        ]
        if !many {
            out += [
                .action("Show Album") { browser.open(.album(first.albumKey)) },
                .action("Get Info…", enabled: LibraryManager.shared != nil) { LibraryManager.shared?.showInfo(first.id) },
            ]
        }
        out += [.divider, .header("file"), Self.reveal(targets), .divider]
        if let id = browser.manualPlaylist {
            out.append(.action("Remove from Playlist") { library.remove(list, fromPlaylist: id) })
        }
        out.append(.action(many ? "Remove \(targets.count) Tracks from Library…" : "Remove from Library…", shortcut: "⌫", destructive: true) {
            browser.removeFromLibrary(Set(list))
        })
        return out
    }

    /// Delete / ⌫ in the table: out of the open manual playlist, else out of the library (asks first).
    @MainActor func deleteTracks(_ ids: Set<UUID>) {
        if let id = browser.manualPlaylist {
            library.remove(browser.rows.filter { ids.contains($0.id) }.map(\.id), fromPlaylist: id)
        } else {
            browser.removeFromLibrary(ids)
        }
    }

    // MARK: Albums and artists (meimei PageParts menus)

    /// Playing, queueing and saving a set of tracks (an album, an artist).
    @MainActor private func playbackMenu(_ tracks: [MusicTrack]) -> [MenuEntry] {
        let player = player, browser = browser, library = library
        let ids = tracks.map(\.id)
        let likeAll = tracks.contains { !$0.liked }
        let manual = library.playlists.filter { !$0.isSmart }
        var playlists: [MenuEntry] = [.action("New Playlist…") { browser.newPlaylist(with: ids) }]
        if !manual.isEmpty {
            playlists += [.divider, .header("playlists")]
            playlists += manual.map { p in .action(p.name) { library.add(ids, toPlaylist: p.id) } }
        }
        return [
            .action("Play", enabled: !tracks.isEmpty) { if let f = tracks.first { player.play(f, in: tracks) } },
            .action("Shuffle", enabled: !tracks.isEmpty) {
                let shuffled = tracks.shuffled()
                if let f = shuffled.first { player.play(f, in: shuffled) }
            },
            .action("Play Next") { player.playNext(tracks) },
            .action("Add to Queue") { player.addToQueue(tracks) },
            .divider,
            .action(likeAll ? "Like All" : "Unlike All") { library.setLiked(Set(ids), likeAll) },
            .submenu("Add to Playlist", playlists),
        ]
    }

    /// An album anywhere on the library pages: its cover, card, row or title. Edit Album Info and
    /// Find Cover wait for the library manager.
    @MainActor func albumMenu(_ key: String) -> [MenuEntry] {
        let browser = browser
        guard let album = library.albums.first(where: { $0.key == key }) else { return [] }
        let tracks = library.tracks(inAlbum: key)
        return [.header(album.title), .header([album.artist, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))]
            + playbackMenu(tracks) + [
                .divider,
                .action("Open Album") { browser.open(.album(key)) },
                .action("Show Artist") { browser.open(.artist(album.artist)) },
                .divider,
                .header("metadata"),
                .action("Edit Album Info…", enabled: false) {},
                .action("Find Cover…", enabled: false) {},
                Self.reveal(tracks),
            ]
    }

    /// An artist anywhere on the library pages: card, name, ranking.
    @MainActor func artistMenu(_ name: String) -> [MenuEntry] {
        let browser = browser
        let all = library.tracks.filter { $0.displayArtist == name }
        let albums = Set(all.map(\.albumKey)).count
        return [.header(name), .header("\(albums) album\(albums == 1 ? "" : "s") · \(all.count) track\(all.count == 1 ? "" : "s")")]
            + playbackMenu(all) + [.divider, .action("Show Artist") { browser.open(.artist(name)) }]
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
            .action("Open") { browser.open(section) },
            .action("Play") { let r = rows(); if let f = r.first { player.play(f, in: r) } },
            .action("Shuffle") {
                let r = rows()
                guard let pick = r.randomElement() else { return }
                if !player.shuffle { player.toggleShuffle() }
                player.play(pick, in: r)
            },
        ]
        if case .playlist(let id) = section, let p = library.playlist(id) {
            out += [
                .action(p.isSmart ? "Edit Rules…" : "Rename…") { browser.editPlaylist(id) },
                .divider,
                .action("Delete Playlist…", destructive: true) { browser.sheet = .deletePlaylist(id) },
            ]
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
