// Ported from meimei macOS/Models/LibraryScanner.swift: the library's folders (add, remove,
// pause, watch), scan options, the last scan's report, missing files (relink, remove) and
// "Refresh all metadata". Saved as `<data>/library-folders.json` (meimei's file name). The
// scanning itself is MusicLibrary's (roots, skip, keep-missing and move detection are set
// from here before `open`); with no folders the library scans its music folder alone, as before.
import Polymer

struct LibraryFolder: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var path: String
    var added = Date(timeIntervalSince1970: 0)
    /// Rescanned automatically when something inside it changes.
    var watched = true
    /// Part of "Scan All"; off pauses a folder without forgetting it.
    var included = true
    var lastScanned: Date?

    var name: String { Path.fileName(path) }

    /// Whether `filePath` lies inside this folder.
    func contains(_ filePath: String) -> Bool { filePath.hasPrefix(path.hasSuffix("/") ? path : path + "/") }
}

enum MissingFilePolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case keep, remove
    var id: String { rawValue }
    var label: String { self == .keep ? "Keep and list them" : "Remove from library" }
}

struct ScanOptions: Codable, Equatable, Sendable {
    /// meimei LibraryStore.audioExtensions.
    static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "flac", "wav", "aiff", "aif", "aifc", "caf", "alac"]

    var scanOnLaunch = true
    var watchFolders = true
    /// A missing file and a new one with the same name and size are the same file, moved.
    var detectMoves = true
    /// Files whose size or date changed get their tags read again.
    var refreshChangedFiles = true
    var missingPolicy: MissingFilePolicy = .keep
    /// File extensions scans pick up.
    var formats: Set<String> = ScanOptions.audioExtensions
    /// Folders with these names (anywhere in a path) are skipped.
    var ignoredFolderNames: [String] = []

    init() {}

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScanOptions()
        scanOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .scanOnLaunch) ?? d.scanOnLaunch
        watchFolders = try c.decodeIfPresent(Bool.self, forKey: .watchFolders) ?? d.watchFolders
        detectMoves = try c.decodeIfPresent(Bool.self, forKey: .detectMoves) ?? d.detectMoves
        refreshChangedFiles = try c.decodeIfPresent(Bool.self, forKey: .refreshChangedFiles) ?? d.refreshChangedFiles
        missingPolicy = (try? c.decodeIfPresent(MissingFilePolicy.self, forKey: .missingPolicy)) ?? d.missingPolicy
        formats = try c.decodeIfPresent(Set<String>.self, forKey: .formats) ?? d.formats
        ignoredFolderNames = try c.decodeIfPresent([String].self, forKey: .ignoredFolderNames) ?? d.ignoredFolderNames
    }

    /// Whether a scan passes over `path` (an unticked file type, or a folder named in the skip list).
    func skips(_ path: String) -> Bool {
        let ext = MusicScanner.fileExtension(path)
        if ScanOptions.audioExtensions.contains(ext) || ext == "wave", !formats.contains(ext == "wave" ? "wav" : ext) { return true }
        guard !ignoredFolderNames.isEmpty else { return false }
        let parts = path.split(separator: "/").dropLast().map { Collation.fold(String($0)) }
        return ignoredFolderNames.contains { name in parts.contains(Collation.fold(name)) }
    }
}

/// What the last scan did.
struct ScanReport: Codable, Equatable, Sendable {
    var finished: Date
    var seconds: Double
    var foldersScanned: Int
    var filesSeen: Int
    var added: Int
    var refreshed: Int
    var relinked: Int
    var missing: Int
    var removed: Int
    var offline: Int
}

@MainActor
@Observable
final class LibraryFolders {
    static let fileName = "library-folders.json"

    private(set) var folders: [LibraryFolder] = []
    var options = ScanOptions() { didSet { if options != oldValue { applyOptions(); save() } } }
    private(set) var lastReport: ScanReport?
    private(set) var offlineFolderIDs: Set<UUID> = []
    /// "Refresh all metadata" running: done of total.
    private(set) var refreshing: (done: Int, total: Int)?

    @ObservationIgnored let library: MusicLibrary
    @ObservationIgnored let file: String?
    @ObservationIgnored private let files: any FileSystem

    private struct Saved: Codable {
        var folders: [LibraryFolder]
        var options: ScanOptions
        var lastReport: ScanReport?
        var missingIDs: [UUID]?
    }

    /// `folder` nil: nothing is read or written (screens, checks).
    init(library: MusicLibrary, folder: String?) {
        self.library = library
        files = library.files
        file = folder.map { Path.join($0, Self.fileName) }
        if let file, files.exists(file), let bytes = try? files.read(file), let saved = try? JSONDecoder().decode(Saved.self, from: bytes) {
            folders = saved.folders
            options = saved.options
            lastReport = saved.lastReport
        }
        applyOptions()
    }

    var isScanning: Bool { library.isScanning }
    var missingIDs: Set<UUID> { library.missingIDs }

    /// The missing tracks, by path.
    var missingTracks: [MusicTrack] {
        library.missingIDs.compactMap { library.track(id: $0) }.sorted { Collation.compare($0.path, $1.path) == .less }
    }

    /// The status line under the section rail (meimei StatusBlock).
    var phaseLabel: String {
        library.scanned == 0 ? "Looking for files…" : "Looking for files… \(library.scanned)"
    }

    // MARK: Folders

    /// Adds folders (ignoring ones already covered) and scans them; the scan, if one started.
    @discardableResult
    func addFolders(_ paths: [String]) -> Task<Void, Never>? {
        var added: [String] = []
        for raw in paths {
            let path = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            guard !folders.contains(where: { $0.path == path || $0.contains(path) }) else { continue }
            // A new parent replaces folders inside it.
            folders.removeAll { LibraryFolder(path: path).contains($0.path) }
            folders.append(LibraryFolder(path: path, added: MusicLibrary.now()))
            added.append(path)
        }
        folders.sort { Collation.compare($0.path, $1.path) == .less }
        save()
        applyOptions()
        return added.isEmpty ? nil : scan(only: added)
    }

    /// Forgets a folder; with `removingTracks`, its tracks leave the library too (files untouched).
    func removeFolder(_ id: UUID, removingTracks: Bool) {
        guard let folder = folders.first(where: { $0.id == id }) else { return }
        folders.removeAll { $0.id == id }
        offlineFolderIDs.remove(id)
        if removingTracks { library.drop(Set(library.tracks.filter { folder.contains($0.path) }.map(\.id))) }
        save()
        applyOptions()
    }

    func setWatched(_ id: UUID, _ watched: Bool) { modify(id) { $0.watched = watched } }
    func setIncluded(_ id: UUID, _ included: Bool) { modify(id) { $0.included = included } }

    private func modify(_ id: UUID, _ body: (inout LibraryFolder) -> Void) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        body(&folders[i])
        save()
        applyOptions()
    }

    /// Folders the library already uses but that aren't library folders: each track's folder,
    /// merged upward while siblings share a parent (never past a top-level folder or the home folder).
    func suggestedFolders() -> [String] {
        let uncovered = library.tracks.map(\.path).filter { path in !folders.contains { $0.contains(path) } }
        var dirs = Set(uncovered.map(Path.parent))
        func depth(_ p: String) -> Int { p.split(separator: "/").count }
        let home = Path.parent(Platform.paths.music)
        var changed = true
        while changed {
            changed = false
            let sorted = dirs.sorted { $0.count < $1.count }
            var kept: [String] = []
            for d in sorted where !kept.contains(where: { d.hasPrefix($0 + "/") }) { kept.append(d) }
            dirs = Set(kept)
            let byParent = Dictionary(grouping: dirs, by: Path.parent)
            for (parent, children) in byParent where children.count >= 2 && depth(parent) >= 3 && parent != home {
                dirs.subtract(children)
                dirs.insert(parent)
                changed = true
            }
        }
        return dirs.sorted()
    }

    func trackCount(in folder: LibraryFolder) -> Int { library.tracks.reduce(0) { $0 + (folder.contains($1.path) ? 1 : 0) } }
    func bytes(in folder: LibraryFolder) -> Int { library.tracks.reduce(0) { $0 + (folder.contains($1.path) ? $1.size : 0) } }
    var libraryBytes: Int { library.tracks.reduce(0) { $0 + $1.size } }

    /// Tracks per folder, in one pass over the library.
    func folderCounts() -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for t in library.tracks {
            if let f = folders.first(where: { $0.contains(t.path) }) { counts[f.id, default: 0] += 1 }
        }
        return counts
    }

    // MARK: Scanning

    /// Scans every included folder (or, with no folders, the music folder), or `only` these paths.
    @discardableResult
    func scan(only: [String]? = nil) -> Task<Void, Never> {
        Task { await scanNow(only: only) }
    }

    func scanNow(only: [String]? = nil) async {
        let start = begin(only)
        if let only { await library.rescan(only: only) } else { await library.rescan() }
        finish(start)
    }

    /// `scanNow` on the calling actor (checks, headless runs).
    func scanImmediately(only: [String]? = nil) {
        let start = begin(only)
        library.apply(changes: nil, only: only)
        finish(start)
    }

    private struct ScanStart { var time: Double; var missing: Set<UUID>; var roots: [String] }

    private func begin(_ only: [String]?) -> ScanStart {
        let roots = only ?? library.roots
        offlineFolderIDs = Set(folders.filter { roots.contains($0.path) && !files.exists($0.path) }.map(\.id))
        return ScanStart(time: Platform.clock.wallTime, missing: library.missingIDs, roots: roots)
    }

    private func finish(_ start: ScanStart) {
        let r = library.lastScan ?? MusicScanResult()
        let now = MusicLibrary.now()
        for i in folders.indices where start.roots.contains(folders[i].path) && !offlineFolderIDs.contains(folders[i].id) {
            folders[i].lastScanned = now
        }
        lastReport = ScanReport(finished: now, seconds: max(0, Platform.clock.wallTime - start.time),
                                foldersScanned: start.roots.count - offlineFolderIDs.count,
                                filesSeen: r.added + r.updated + r.unchanged + r.relinked + r.unreadable.count + r.skipped.values.reduce(0, +),
                                added: r.added, refreshed: r.updated, relinked: r.relinked,
                                missing: library.missingIDs.subtracting(start.missing).count, removed: r.removed,
                                offline: offlineFolderIDs.count)
        save()
    }

    /// Locate…: points the track at `path`; missing files from the same folder found beside it are
    /// relinked too. How many were relinked.
    @discardableResult
    func locate(_ id: UUID, at path: String) -> Int {
        guard let track = library.track(id: id) else { return 0 }
        let oldDir = Path.parent(track.path), newDir = Path.parent(path)
        var moves: [UUID: String] = [id: path]
        for other in missingTracks where other.id != id && Path.parent(other.path) == oldDir {
            let candidate = Path.join(newDir, Path.fileName(other.path))
            if files.exists(candidate) { moves[other.id] = candidate }
        }
        library.relink(moves)
        save()
        return moves.count
    }

    func removeMissing(_ ids: Set<UUID>) {
        library.drop(ids.intersection(library.missingIDs))
        save()
    }

    // MARK: Refresh

    /// Reads every listed track's tags, cover and stream details from its file again, off the main
    /// actor; plays, likes and dates added stay. How many were read.
    func refreshFromFiles(_ ids: Set<UUID>) async -> Int {
        let list = library.tracks.filter { ids.contains($0.id) }
        guard !list.isEmpty else { return 0 }
        refreshing = (0, list.count)
        let files = files, artwork = library.artwork
        var fresh: [MusicTrack] = []
        var done = 0
        for chunk in stride(from: 0, to: list.count, by: 64).map({ Array(list[$0..<min($0 + 64, list.count)]) }) {
            let read = await Task.detached { () -> [MusicTrack] in
                chunk.compactMap { old in
                    guard let info = try? files.info(old.path),
                          case .track(var t) = MusicScanner.read(path: old.path, info: info, files: files, artwork: artwork) else { return nil }
                    t.id = old.id; t.added = old.added; t.plays = old.plays; t.lastPlayed = old.lastPlayed; t.liked = old.liked
                    return t
                }
            }.value
            fresh += read
            done += chunk.count
            refreshing = (done, list.count)
        }
        library.replaceTracks(fresh)
        refreshing = nil
        return fresh.count
    }

    // MARK: Settings

    /// Hands the folders and options to the library's scans and watch.
    private func applyOptions() {
        let included = folders.filter(\.included).map(\.path)
        library.scanRoots = folders.isEmpty ? nil : included
        library.watchRoots = folders.isEmpty ? nil : folders.filter { $0.included && $0.watched }.map(\.path)
        let options = options
        let skip: @Sendable (String) -> Bool = { options.skips($0) }
        library.skipPath = options.formats == ScanOptions.audioExtensions && options.ignoredFolderNames.isEmpty ? nil : skip
        library.keepMissing = options.missingPolicy == .keep
        library.detectMoves = options.detectMoves
        library.scanOnOpen = options.scanOnLaunch
        library.watchOnOpen = options.watchFolders
        library.restartWatching(options.watchFolders)
    }

    private func save() {
        guard let file else { return }
        let saved = Saved(folders: folders, options: options, lastReport: lastReport, missingIDs: library.missingIDs.map(\.uuidString).sorted().compactMap { UUID(uuidString: $0) })
        guard let bytes = try? JSONEncoder().encode(saved) else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(bytes, to: file)
    }
}
