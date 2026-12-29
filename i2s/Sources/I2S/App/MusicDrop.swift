import Polymer

/// Files and folders dragged onto the main window from Finder or Explorer (meimei's file drop).
/// A folder joins the library and is scanned. Songs play, in the order they were dropped: ones
/// already in the library at once, others after the folder that holds them is added and scanned.
/// Anything that is not a folder or a song is left alone, and a drop of only such things is refused.
@MainActor
enum MusicDrop {
    struct Plan: Equatable {
        /// Folders to add to the library.
        var folders: [String] = []
        /// Folders already in the library to scan again, for songs it has not seen yet.
        var rescan: [String] = []
        /// The dropped songs, to play in this order.
        var songs: [String] = []

        var isEmpty: Bool { folders.isEmpty && songs.isEmpty }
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
        for raw in paths {
            let path = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            guard let info = try? files.info(path) else { continue }
            if info.isDirectory {
                addFolder(path)
            } else if isSong(path) {
                plan.songs.append(path)
                if !known.contains(path) { addFolder(Path.parent(path)) }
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
    /// scans are done and the songs started (checks wait on it).
    @discardableResult
    static func perform(_ paths: [String], player: Player, folders: LibraryFolders?) -> (accepted: Bool, task: Task<Void, Never>?) {
        let library = player.library
        let plan = plan(paths, files: library.files, known: Set(library.tracks.map(\.path)), covered: { path in
            folders?.folders.contains { $0.path == path || $0.contains(path) } ?? false
        })
        guard !plan.isEmpty else { return (false, nil) }
        guard let folders, !plan.folders.isEmpty || !plan.rescan.isEmpty else {
            play(plan.songs, player: player)
            return (true, nil)
        }
        let added = folders.addFolders(plan.folders), rescan = plan.rescan, songs = plan.songs
        let task = Task { @MainActor in
            await added?.value
            if !rescan.isEmpty { await folders.scanNow(only: rescan) }
            play(songs, player: player)
        }
        return (true, task)
    }

    /// Plays the dropped songs the library now has, in the order dropped.
    static func play(_ paths: [String], player: Player) {
        let byPath = MusicLibrary.byPath(player.library.tracks)
        let tracks = paths.compactMap { byPath[$0] }
        if let first = tracks.first { player.play(first, in: tracks) }
    }
}
