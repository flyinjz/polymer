import Polymer

/// The app's right-click menus: tracks (the table), the player bar, the browse list and the
/// playlists. Elements put their own entries above "Customize …" (`ElementView`).
struct AppActions: Equatable {
    let player: Player
    let browser: Browser

    nonisolated static func == (a: AppActions, b: AppActions) -> Bool { a.player === b.player && a.browser === b.browser }

    private var library: MusicLibrary { browser.library }

    /// Entries an element adds above "Customize …".
    @MainActor func entries(for element: CustomElement) -> [MenuEntry] {
        switch element {
        case .playerBar, .playerTitle, .playerSubtitle, .playerTimes, .transportButtons, .playerSideButtons, .nowPlayingPanel,
             .nowPlayingTitle, .nowPlayingArtist, .nowPlayingDetails, .nowPlayingCover, .lyricsPanel, .upNextPanel, .songPanel: playerMenu
        case .libraryTitle, .librarySummary, .libraryToolbar: sectionMenu(browser.section)
        default: []
        }
    }

    // MARK: Player

    @MainActor var playerMenu: [MenuEntry] {
        let player = player, browser = browser, library = library
        var out: [MenuEntry] = [
            .action(player.isPlaying ? "Pause" : "Play", icon: player.isPlaying ? "pause.fill" : "play.fill", shortcut: "space") { player.toggle() },
            .action("Next Track", icon: "forward.fill") { player.next() },
            .action("Previous Track", icon: "backward.fill") { player.previous() },
            .divider,
            .action("Shuffle", icon: "shuffle", checked: player.shuffle) { player.toggleShuffle() },
            .action(player.repeatMode == .one ? "Repeat One" : "Repeat", icon: "repeat", checked: player.repeatMode != .off) { player.cycleRepeat() },
            .action("Up Next…", icon: "list.number", enabled: player.current != nil) { player.showsUpNext = true },
            .submenu("Sleep Timer", icon: "moon.zzz", player.sleep.menu(custom: player.sleep.usual)),
        ]
        if let t = player.current {
            out.insert(.title(t.title, subtitle: [t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · ")), at: 0)
            out += [
                .divider,
                .action(t.liked ? "Unlike" : "Like", icon: t.liked ? "heart.fill" : "heart") { library.setLiked([t.id], !t.liked) },
                .action("Show Album", icon: "opticaldisc") { browser.open(.album(t.albumKey)) },
                .action("Show Artist", icon: "music.note.list") { browser.open(.artist(t.displayArtist)) },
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
        var playlists: [MenuEntry] = [.action("New Playlist from Selection…", icon: "plus") { browser.newPlaylist(with: list) }]
        if !manual.isEmpty {
            playlists += [.divider, .header("Playlists")]
            playlists += manual.map { p in .action(p.name) { library.add(list, toPlaylist: p.id) } }
        }
        let subtitle = many ? (artists.count == 1 ? first.artist : "\(artists.count) artists")
            : [first.artist, first.album].filter { !$0.isEmpty }.joined(separator: " · ")
        var out: [MenuEntry] = [.title(many ? "\(targets.count) tracks" : first.title, subtitle: subtitle.isEmpty ? nil : subtitle)]
        out += [
            .action("Play", icon: "play.fill", shortcut: "↩") { if many { player.play(first, in: targets) } else { player.play(first, in: shown) } },
            .action("Play Next", icon: "arrow.uturn.forward") { player.playNext(targets) },
            .action("Add to Queue", icon: "list.number") { player.addToQueue(targets) },
            .divider,
            .action(likeAll ? "Like" : "Unlike", icon: likeAll ? "heart" : "heart.fill") { library.setLiked(Set(list), likeAll) },
            .submenu("Add to Playlist", icon: "plus.square.on.square", playlists),
        ]
        if !many {
            out += [
                .action("Show Album", icon: "opticaldisc") { browser.open(.album(first.albumKey)) },
                .action("Show Artist", icon: "music.note.list") { browser.open(.artist(first.displayArtist)) },
                .action("Get Info…", icon: "info.circle", enabled: LibraryManager.shared != nil) { LibraryManager.shared?.showInfo(first.id) },
            ]
        }
        let folders = LibraryManager.shared?.folders
        out += [.divider, .header("File"), Self.reveal(targets),
                // Tags edited in another app: read again now, without waiting for a scan of unchanged files.
                .action(many ? "Refresh \(targets.count) Tracks from Files" : "Refresh from File", icon: "arrow.counterclockwise",
                        enabled: folders != nil && folders?.refreshing == nil) {
                    Task { _ = await folders?.refreshFromFiles(Set(list)) }
                },
                .action("Find Cover Online", icon: "magnifyingglass", enabled: OnlineLookup.allowed) { OnlineLookup.searchCover(for: first, in: browser.library) },
                .divider]
        if let id = browser.manualPlaylist {
            out.append(.action("Remove from Playlist", icon: "trash") { library.remove(list, fromPlaylist: id) })
        }
        out.append(.action(many ? "Remove \(targets.count) Tracks from Library…" : "Remove from Library…", icon: "trash", shortcut: "⌫", destructive: true) {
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
        var playlists: [MenuEntry] = [.action("New Playlist…", icon: "plus") { browser.newPlaylist(with: ids) }]
        if !manual.isEmpty {
            playlists += [.divider, .header("Playlists")]
            playlists += manual.map { p in .action(p.name) { library.add(ids, toPlaylist: p.id) } }
        }
        return [
            .action("Play", icon: "play.fill", enabled: !tracks.isEmpty) { if let f = tracks.first { player.play(f, in: tracks) } },
            .action("Shuffle", icon: "shuffle", enabled: !tracks.isEmpty) {
                let shuffled = tracks.shuffled()
                if let f = shuffled.first { player.play(f, in: shuffled) }
            },
            .action("Play Next", icon: "arrow.uturn.forward") { player.playNext(tracks) },
            .action("Add to Queue", icon: "list.number") { player.addToQueue(tracks) },
            .divider,
            .action(likeAll ? "Like All" : "Unlike All", icon: likeAll ? "heart" : "heart.fill") { library.setLiked(Set(ids), likeAll) },
            .submenu("Add to Playlist", icon: "plus.square.on.square", playlists),
        ]
    }

    /// An album anywhere on the library pages: its cover, card, row or title.
    @MainActor func albumMenu(_ key: String) -> [MenuEntry] {
        let browser = browser
        guard let album = library.albums.first(where: { $0.key == key }) else { return [] }
        let tracks = library.tracks(inAlbum: key)
        return [.title(album.title, subtitle: [album.artist, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))]
            + playbackMenu(tracks) + [
                .divider,
                .action("Open Album", icon: "opticaldisc") { browser.open(.album(key)) },
                .action("Show Artist", icon: "music.note.list") { browser.open(.artist(album.artist)) },
                .divider,
                .header("File"),
                Self.reveal(tracks),
            ]
    }

    /// An artist anywhere on the library pages: card, name, ranking.
    @MainActor func artistMenu(_ name: String) -> [MenuEntry] {
        let browser = browser
        let all = library.tracks.filter { $0.displayArtist == name }
        let albums = Set(all.map(\.albumKey)).count
        return [.title(name, subtitle: "\(albums) album\(albums == 1 ? "" : "s") · \(all.count) track\(all.count == 1 ? "" : "s")")]
            + playbackMenu(all) + [.divider, .action("Show Artist", icon: "music.note.list") { browser.open(.artist(name)) }]
            + pictureMenu(name)
    }

    /// The artist's picture: chosen from a file, or their covers again.
    @MainActor private func pictureMenu(_ name: String) -> [MenuEntry] {
        let library = library
        return [.divider, .action("Choose Picture…") { Self.choosePicture(for: name, in: library) }]
            + (library.artistPicture(name) == nil ? [] : [.action("Remove Picture") { library.setArtistPicture(name, nil) }])
    }

    @MainActor static func choosePicture(for name: String, in library: MusicLibrary) {
        let filter = FileTypeFilter("Images", extensions: ["jpg", "jpeg", "png"])
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Choose a Picture for \(name)", filters: [filter])) { paths in
            guard let path = paths.first, let bytes = try? library.files.read(path) else { return }
            library.setArtistPicture(name, bytes)
        }
    }

    /// "Show in Finder" (Explorer, the file manager) for the first track.
    @MainActor static func reveal(_ tracks: [MusicTrack]) -> MenuEntry { reveal(path: tracks.first?.path) }

    @MainActor static func reveal(path: String?) -> MenuEntry {
        let title = switch Platform.operatingSystem {
        case .windows: "Show in Explorer"
        case .macOS: "Show in Finder"
        default: "Show in Folder"
        }
        return .action(title, icon: "arrow.up.forward", enabled: path != nil) { if let path { Platform.workspace.reveal(path) } }
    }

    // MARK: Browse list and playlists

    /// A browse-list or playlist row: open it, play it, shuffle it.
    @MainActor func sectionMenu(_ section: LibrarySection) -> [MenuEntry] {
        if section == .findMusic {
            let browser = browser
            return [.action("Open", icon: "arrow.up.forward") { browser.open(section) },
                    .action("Downloads") { browser.finder?.page.tab = .transfers; browser.open(section) }]
        }
        let player = player, browser = browser, library = library
        let rows = { () -> [MusicTrack] in
            let b = Browser(library: library)
            b.section = section
            return b.rows
        }
        var out: [MenuEntry] = [
            .action("Open", icon: "arrow.up.forward") { browser.open(section) },
            .action("Play", icon: "play.fill") { let r = rows(); if let f = r.first { player.play(f, in: r) } },
            .action("Shuffle", icon: "shuffle") {
                player.playShuffled(rows())
            },
        ]
        if case .playlist(let id) = section, let p = library.playlist(id) {
            out += [
                .action(p.isSmart ? "Edit Rules…" : "Rename…") { browser.editPlaylist(id) },
                .action("Export Playlist…", icon: "arrow.up.right") { MusicDrop.export(id, library: library) },
                .divider,
                .action("Delete Playlist…", icon: "trash", destructive: true) { browser.sheet = .deletePlaylist(id) },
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

/// meimei's library shortcuts as commands: ⌘N New Playlist (with the selection when rows are
/// selected), ⌘[ / ⌘] back and forward through the visited views; ⌘F finds in the view shown.
@MainActor
enum LibraryCommands {
    static let group = "library"

    static func register(in registry: CommandRegistry, browser: Browser, ui: AppUI) {
        registry.register([
            Command(id: "library.add", title: "Add Music…", category: "Library", shortcut: KeyShortcut("o", modifiers: .command)) {
                ui.run?(.addMusic)
            },
            Command(id: "library.importPlaylist", title: "Import Playlist…", category: "Library") {
                ui.run?(.importPlaylist)
            },
            Command(id: "library.window", title: "Library Window", category: "Library", shortcut: KeyShortcut("l", modifiers: [.command, .shift])) {
                ui.run?(.library)
            },
            Command(id: "library.current", title: "Go to Current Song", category: "Library", shortcut: KeyShortcut("l", modifiers: .command)) {
                ui.run?(.goToCurrent)
            },
            Command(id: "library.newPlaylist", title: "New Playlist…", category: "Library", shortcut: KeyShortcut("n", modifiers: .command)) {
                browser.newPlaylist(with: browser.selectedRows.map(\.id))
            },
            Command(id: "library.findMusic", title: "Find Music", category: "Library", shortcut: KeyShortcut("f", modifiers: [.command, .shift])) {
                browser.finder?.page.tab = .search
                browser.open(.findMusic)
                browser.finder?.page.focus += 1
            },
            Command(id: "library.find", title: "Find in View", category: "Library", shortcut: KeyShortcut("f", modifiers: .command)) {
                if !browser.find() { ui.paletteOpen = true }
            },
            Command(id: "library.back", title: "Back", category: "Library", shortcut: KeyShortcut("[", modifiers: .command),
                    isEnabled: { browser.canGoBack }) { browser.goBack() },
            Command(id: "library.forward", title: "Forward", category: "Library", shortcut: KeyShortcut("]", modifiers: .command),
                    isEnabled: { browser.canGoForward }) { browser.goForward() },
        ])
        registry.registerGroup(CommandGroup(id: group, title: "Library", items: [
            .command("library.newPlaylist"), .command("library.importPlaylist"), .command("library.add"), .command("library.window"), .separator, .command("library.findMusic"), .command("library.find"), .command("library.current"), .command("library.back"), .command("library.forward"),
        ]))
    }
}
