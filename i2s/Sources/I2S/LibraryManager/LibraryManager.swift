// The app's library-management state, shared by the main window and the Library window:
// folders (LibraryFolders), the metadata saver, the duplicate review (meimei LibraryStore
// detectDuplicates / resolveDuplicates, ignored groups in `<data>/duplicates-ignored.json`
// instead of UserDefaults), Get Info's track, and requests to open a Library section
// (meimei LibraryNavigator). Online lookups (covers, album match, lyrics search) are phase 2:
// their controls show disabled with meimei's strings.
import Polymer

/// What another part of the app asked the Library window to show (meimei LibraryNavigator.Request).
struct LibraryRequest: Equatable, Sendable {
    var section: String
    var metadataMode: String? = nil
    var albumKey: String? = nil
    var trackID: UUID? = nil
}

@MainActor
@Observable
final class LibraryManager {
    static let ignoredFile = "duplicates-ignored.json"
    /// The app's one manager (the live app and screens set it), for menus and the title bar.
    static var shared: LibraryManager?

    let library: MusicLibrary
    let folders: LibraryFolders
    let saver: MetadataSaver
    /// Groups waiting for review (the duplicates sheet shows while non-empty and `showingDuplicates`).
    private(set) var pendingDuplicates: [DuplicateGroup] = []
    var showingDuplicates = false
    /// Get Info's draft (the sheet shows while set).
    var getInfo: GetInfoDraft?
    /// The duplicate review's ticked copies (the first of each group to begin with).
    var duplicateKeep: Set<UUID> = []
    /// Set to open a section of the Library window.
    var request: LibraryRequest?
    /// Write tags into the files (meimei settings.writeTagsToFiles), mirrored from Settings when present.
    var writeTagsToFiles = true

    @ObservationIgnored private let dataFolder: String?
    @ObservationIgnored private var ignored: Set<String> = []

    /// `dataFolder` nil: nothing is read or written (screens, checks).
    init(library: MusicLibrary, dataFolder: String?) {
        self.library = library
        self.dataFolder = dataFolder
        folders = LibraryFolders(library: library, folder: dataFolder)
        saver = MetadataSaver(library: library)
        if let path = ignoredPath, let bytes = try? library.files.read(path), let list = try? JSONDecoder().decode([String].self, from: bytes) {
            ignored = Set(list)
        }
    }

    private var ignoredPath: String? { dataFolder.map { Path.join($0, Self.ignoredFile) } }

    /// Opens the Library window at `section` (and a metadata mode or album).
    func show(_ section: String, metadataMode: String? = nil, albumKey: String? = nil, trackID: UUID? = nil) {
        request = LibraryRequest(section: section, metadataMode: metadataMode, albumKey: albumKey, trackID: trackID)
    }

    /// Get Info for a track (meimei MetadataEditorView).
    func showInfo(_ id: UUID?) {
        guard let id, let track = library.track(id: id) else { return }
        getInfo = GetInfoDraft(track: track, files: library.files)
    }

    // MARK: Duplicates

    /// Finds duplicates among tracks whose files exist, off the main actor. A copy whose file is gone,
    /// with a live copy of the same song, isn't a duplicate: the live one takes over its plays, likes,
    /// date added and playlists.
    func detectDuplicates() {
        let snapshot = library.tracks, files = library.files, ignored = ignored
        Task {
            let found = await Task.detached { Self.findDuplicates(snapshot, ignored: ignored, exists: { files.exists($0) }) }.value
            apply(found)
        }
    }

    /// `detectDuplicates` on the calling actor (checks).
    /// `filesExist`: fixture libraries with no files behind them (screens).
    func detectDuplicatesNow(filesExist: Bool = false) {
        let files = library.files
        apply(Self.findDuplicates(library.tracks, ignored: ignored, exists: { filesExist || files.exists($0) }))
    }

    struct Found: Sendable {
        var groups: [DuplicateGroup]
        var replacements: [(stale: MusicTrack, keep: UUID)]
    }

    nonisolated static func findDuplicates(_ snapshot: [MusicTrack], ignored: Set<String>, exists: (String) -> Bool) -> Found {
        var gone = Set<UUID>()
        var replacements: [(stale: MusicTrack, keep: UUID)] = []
        for members in Dictionary(grouping: snapshot, by: \.duplicateSongKey).values where members.count > 1 {
            let missing = members.filter { !exists($0.path) }
            let present = members.filter { exists($0.path) }
            missing.forEach { gone.insert($0.id) }
            guard let keep = present.max(by: { $0.added < $1.added }) else { continue }
            replacements += missing.map { ($0, keep.id) }
        }
        let live = snapshot.filter { !gone.contains($0.id) }
        return Found(groups: DuplicateFinder.groups(in: live).filter { !ignored.contains($0.id) }, replacements: replacements)
    }

    private func apply(_ found: Found) {
        replaceStaleCopies(found.replacements)
        pendingDuplicates = found.groups
        duplicateKeep = Set(found.groups.compactMap { $0.tracks.first?.id })
        showingDuplicates = !found.groups.isEmpty
    }

    private func replaceStaleCopies(_ replacements: [(stale: MusicTrack, keep: UUID)]) {
        var kept: [UUID: MusicTrack] = [:]
        var swap: [UUID: UUID] = [:]
        for (stale, keepID) in replacements {
            guard library.track(id: stale.id) != nil, var k = kept[keepID] ?? library.track(id: keepID) else { continue }
            k.plays += stale.plays
            k.liked = k.liked || stale.liked
            if stale.added < k.added { k.added = stale.added }
            if let played = stale.lastPlayed { k.lastPlayed = max(k.lastPlayed ?? played, played) }
            kept[keepID] = k
            swap[stale.id] = keepID
        }
        guard !swap.isEmpty else { return }
        library.swapInPlaylists(swap)
        library.replaceTracks(Array(kept.values))
        library.drop(Set(swap.keys))
    }

    func dismissDuplicatesKeepingAll() {
        ignore(pendingDuplicates.map(\.id))
        pendingDuplicates = []
        showingDuplicates = false
    }

    func deferDuplicates() {
        pendingDuplicates = []
        showingDuplicates = false
    }

    /// Keeps the ticked copies; the rest leave the library (the files stay on disk).
    func resolveDuplicates(keeping ids: Set<UUID>) {
        let extras = Set(pendingDuplicates.flatMap { $0.tracks.map(\.id) }).subtracting(ids)
        pendingDuplicates = []
        showingDuplicates = false
        library.remove(extras)
        ignore(DuplicateFinder.groups(in: library.tracks).map(\.id))
    }

    private func ignore(_ ids: [String]) {
        ignored.formUnion(ids)
        guard let path = ignoredPath, let bytes = try? JSONEncoder().encode(ignored.sorted()) else { return }
        try? library.files.createDirectory(Path.parent(path))
        try? library.files.writeAtomically(bytes, to: path)
    }
}

private enum LibraryManagerKey: EnvironmentKey { static var defaultValue: LibraryManager? { nil } }

extension EnvironmentValues {
    /// The library-management state (Library window, Get Info, duplicates); nil in views drawn without it.
    var libraryManager: LibraryManager? {
        get { self[LibraryManagerKey.self] }
        set { self[LibraryManagerKey.self] = newValue }
    }
}
