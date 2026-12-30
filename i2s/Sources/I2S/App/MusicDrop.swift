import Polymer

/// Files and folders dragged onto the main window from Finder or Explorer (meimei's file drop),
/// and playlists brought in with Import Playlist…. A folder joins the library and is scanned.
/// Songs play, in the order they were dropped. An M3U or M3U8 playlist becomes a playlist of the
/// same name. Songs and playlist entries the library does not have yet bring the folder that holds
/// them in first. Anything else is left alone, and a drop of only such things is refused.
@MainActor
enum MusicDrop {
    struct Plan: Equatable {
        /// Folders to add to the library.
        var folders: [String] = []
        /// Folders already in the library to scan again, for songs it has not seen yet.
        var rescan: [String] = []
        /// The dropped songs, to play in this order.
        var songs: [String] = []
        /// Playlists to make: name and song paths.
        var playlists: [PlaylistPlan] = []

        var isEmpty: Bool { folders.isEmpty && songs.isEmpty && playlists.isEmpty }
    }

    struct PlaylistPlan: Equatable {
        var name: String
        var songs: [String]
    }

    /// What a drop of `paths` does. `known`: song paths the library has; `covered`: whether a
    /// folder is inside one of the library's folders.
    static func plan(_ paths: [String], files: any FileSystem, known: Set<String>, covered: (String) -> Bool) -> Plan {
        var plan = Plan()
        func addFolder(_ path: String) {
            if covered(path) {
                if !plan.rescan.contains(path) { plan.rescan.append(path) }
            } else if !plan.folders.contains(path) {
                plan.folders.append(path)
            }
        }
        // Playlists from other players often name files the library has under another case.
        let folded = Set(known.map { $0.lowercased() })
        /// A song the library may not have: its folder comes in, if the file is there.
        func need(_ song: String) {
            if !folded.contains(song.lowercased()), (try? files.info(song))?.isDirectory == false { addFolder(Path.parent(song)) }
        }
        for raw in paths {
            let path = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            guard let info = try? files.info(path) else { continue }
            if info.isDirectory {
                addFolder(path)
            } else if isSong(path) {
                plan.songs.append(path)
                need(path)
            } else if PlaylistFile.isPlaylist(path), let bytes = try? files.read(path) {
                let songs = PlaylistFile.paths(in: String(decoding: bytes, as: UTF8.self), folder: Path.parent(path))
                plan.playlists.append(PlaylistPlan(name: Path.stem(path), songs: songs))
                for s in songs { need(s) }
            }
        }
        // A folder already being scanned covers a rescan inside it.
        let added = plan.folders
        plan.rescan.removeAll { r in added.contains { LibraryFolder(path: $0).contains(r) } }
        return plan
    }

    static func isSong(_ path: String) -> Bool {
        let name = Path.fileName(path)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return ScanOptions.audioExtensions.contains(ext) || ext == "wave"
    }

    /// Carries out a drop; false when nothing in it is music. The returned task ends once the
    /// scans are done, the playlists made and the songs started.
    @discardableResult
    static func perform(_ paths: [String], player: Player, browser: Browser?, folders: LibraryFolders?) -> (accepted: Bool, task: Task<Void, Never>?) {
        let library = player.library
        // Files join the user's own library, not a streaming service's.
        guard library.service == nil else { return (false, nil) }
        let plan = plan(paths, files: library.files, known: Set(library.tracks.map(\.path)), covered: { path in
            folders?.folders.contains { $0.path == path || $0.contains(path) } ?? false
        })
        guard !plan.isEmpty else { return (false, nil) }
        guard let folders, !plan.folders.isEmpty || !plan.rescan.isEmpty else {
            finish(plan, player: player, browser: browser)
            return (true, nil)
        }
        let added = folders.addFolders(plan.folders), rescan = plan.rescan
        let task = Task { @MainActor in
            await added?.value
            if !rescan.isEmpty { await folders.scanNow(only: rescan) }
            finish(plan, player: player, browser: browser)
        }
        return (true, task)
    }

    /// Once the library has what it needs: makes the playlists (opening the first, when no songs
    /// were dropped to play) and plays the dropped songs it now has, in the order dropped.
    static func finish(_ plan: Plan, player: Player, browser: Browser?) {
        let library = player.library
        var opened: UUID?
        for p in plan.playlists {
            let tracks = PlaylistFile.match(p.songs, in: library.tracks).found
            guard !tracks.isEmpty else { continue }
            let id = library.newPlaylist(named: p.name, with: tracks.map(\.id))
            if opened == nil { opened = id }
        }
        let byPath = MusicLibrary.byPath(library.tracks)
        let songs = plan.songs.compactMap { byPath[$0] }
        if let first = songs.first {
            player.play(first, in: songs)
        } else if let opened {
            browser?.open(.playlist(opened))
        }
    }

    /// Import Playlist…: the open dialog for M3U and M3U8 playlists.
    static func importPlaylists(player: Player, browser: Browser?) {
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import Playlist", filters: [FileTypeFilter("Playlist", extensions: PlaylistFile.extensions.sorted())],
                                                         allowsMultipleSelection: true)) { paths in
            perform(paths, player: player, browser: browser, folders: LibraryManager.shared?.folders)
        }
    }

    /// Export Playlist…: the playlist as an M3U8 file where the save dialog says.
    static func export(_ id: UUID, library: MusicLibrary) {
        guard let p = library.playlist(id) else { return }
        let tracks = library.tracks(inPlaylist: id)
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Export Playlist", filters: [FileTypeFilter("Playlist", extensions: ["m3u8"])],
                                                        suggestedName: p.name + ".m3u8")) { path in
            guard let path else { return }
            try? library.files.writeAtomically(Array(PlaylistFile.text(tracks).utf8), to: path)
        }
    }
}
