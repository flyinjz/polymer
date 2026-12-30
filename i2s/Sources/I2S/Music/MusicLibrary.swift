// The user's music: every playable file under the music folder, kept in a JSON
// file in the app's own data folder, updated by rescans and a folder watch.
//
// API (everything else in Music/ is internal to it):
//
//   let library = MusicLibrary()              data: <app data>/i2s-polymer (`--data <dir>`: <dir>/i2s-polymer)
//                                             music: `--music <dir>`, else the user's Music folder
//   library.load()                            reads library.json (fast; call once at launch); a folder chosen
//                                             with chooseMusicFolder(_:) is used unless `--music` names one
//   await library.rescan()                    walks the music folder off the main actor; reads only new
//                                             and changed files (size + mtime); drops missing ones; saves
//   try library.startWatching()               new, changed and removed files update the library by themselves
//   library.tracks / albums / artists         library order (artist, album, disc, track); albums and artists
//                                             by name; text order is Collation.compare everywhere
//   library.trackCount, totalDuration, likedCount, skipped (unplayable audio by kind), lastScan, isScanning,
//   scanned (files looked at so far in the running scan), revision (changes with tracks, likes and plays)
//   library.chooseMusicFolder(path)           remembers the folder (library.json) and rescans it
//   library.sorted(by: .title, ascending: true)   a table column sort
//   library.track(id:), tracks(inAlbum:)
//   library.setLiked(ids, true), recordPlay(id)   saved in the background
//   library.cover(track.coverKey, pixels: 128)    decoded, downsized cover; nil until decoded off the main
//                                             actor, then `coverVersion` changes (observe it to redraw)
//   library.source(for: track)                an AudioTrackSource for GaplessPlaybackEngine: no I/O here;
//                                             decodes in blocks on the engine's pump task; seeks work
//
// rescanNow(), apply(changes:), saveNow() and coverNow() are the same work done synchronously,
// for checks and headless runs. Never point a check at the real Music or data folders.
//
// LIVE-APP WIRING (done 2026-12-07): the app makes one MusicLibrary, a Player on it
// (play(track, in: browser.rows), library.source(for:), recordPlay on each start, seek-unit
// compensation) and a Browser; makeBody calls open(headless:). Panels read library/browser;
// fixtures (ScratchLibrary.musicLibrary, in memory) are only for --screen captures and perf.
// End-to-end self-tests: App/AppSelfTests.swift.
import Polymer

@MainActor
@Observable
final class MusicLibrary {
    static let folderName = "i2s-polymer"
    static let coverSizes = [64, 128, 256, 512, 1024]
    static let coverCacheLimit = 600

    /// `<app data>/i2s-polymer`: the platform's app-support folder, or `--data <dir>` (Polymer points app data there).
    static func defaultDataFolder() -> String { Path.join(Platform.paths.appData, folderName) }

    /// `--music <dir>` if given, else the user's Music folder.
    static func musicFolder(arguments: [String] = Platform.process.arguments) -> String {
        musicArgument(arguments) ?? Platform.paths.music
    }

    static func musicArgument(_ arguments: [String] = Platform.process.arguments) -> String? {
        guard let i = arguments.firstIndex(of: "--music"), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    let dataFolder: String
    private(set) var musicFolder: String

    /// Every track, in library order.
    private(set) var tracks: [MusicTrack] = []
    private(set) var albums: [MusicAlbum] = []
    private(set) var artists: [MusicArtist] = []
    /// Genres with how many tracks each, by name (worked out with the tracks, not on likes or plays).
    private(set) var genres: [GenreNode] = []
    private(set) var totalDuration = 0.0
    private(set) var likedCount = 0
    /// The playlists, in the order made: manual ones and smart ones (rules evaluated live), the
    /// starters (Hi-Res, Recently Added, Unplayed) added once to a new library, as meimei did.
    private(set) var playlists: [MusicPlaylist] = MusicPlaylist.starters() {
        didSet { playlistsRevision &+= 1 }
    }
    /// Changes with any playlist edit (name, rules, contents, order).
    @ObservationIgnored private(set) var playlistsRevision = 0
    /// Smart playlist contents by id, kept until the tracks, the listening or the playlist changes.
    @ObservationIgnored private var smartCache: [UUID: (key: SmartKey, tracks: [MusicTrack])] = [:]
    private struct SmartKey: Equatable { let tracks: Int, playlists: Int, minute: Int }
    private(set) var isScanning = false
    /// Files looked at so far by the running scan (for "Scanning… N files").
    private(set) var scanned = 0
    /// Changes whenever tracks, likes or plays change (views cache what they derive from the tracks on it).
    private(set) var revision = 0
    /// Changes when the tracks themselves change (scan, removal), not on likes or plays: what the table shows.
    private(set) var tracksRevision = 0
    /// Kept apart from `tracks` so views showing it are not re-evaluated by plays and likes.
    private(set) var trackCount = 0
    /// What the last scan or watch update did (its `tracks` left empty).
    private(set) var lastScan: MusicScanResult?
    /// Set when library.json could not be read; the file is kept beside it as library.json.broken.
    private(set) var loadError: String?
    /// Changes whenever a cover finishes decoding.
    private(set) var coverVersion = 0
    /// A cover to theme the window with when nothing is playing (the first cover in the library),
    /// so the "From Cover" skin is present at launch instead of pure black.
    private(set) var ambientCoverKey: String?

    /// Audio files under the music folder that Polymer can't play, by kind ("aac", "ogg", ...).
    var skipped: [String: Int] { lastScan?.skipped ?? [:] }
    var libraryFile: String { Path.join(dataFolder, "library.json") }

    /// The streaming service these songs are from; nil for the user's own files. A service's
    /// library is what the service says it is: i2s changes nothing in it but what is liked.
    let service: StreamingKind?
    /// Gets a cover that is not in the artwork store yet (a service's, by cover key).
    @ObservationIgnored var coverSource: (@Sendable (String) async -> [UInt8]?)?
    /// Told when `coverSource` brought a cover.
    @ObservationIgnored var onCover: ((String) -> Void)?
    /// Told when the user likes or unlikes songs of a service.
    @ObservationIgnored var onLike: (([MusicTrack], Bool) -> Void)?

    @ObservationIgnored let artwork: ArtworkStore
    @ObservationIgnored let files: any FileSystem
    @ObservationIgnored private let watcher: any FileWatcher
    @ObservationIgnored private var index: [UUID: Int] = [:]
    @ObservationIgnored private var watches: [ClockTimer] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let saves = SaveQueue()
    @ObservationIgnored private var covers: [String: RenderImage] = [:]
    @ObservationIgnored private var coverOrder: [String] = []
    @ObservationIgnored private var coverPending: Set<String> = []
    /// Given to init or by `--music`: a saved choice does not replace it.
    @ObservationIgnored private let folderPinned: Bool
    /// The folder the user chose (saved in library.json), nil for the default.
    @ObservationIgnored private var chosenFolder: String?
    /// Files removed from the library: later scans leave them out (saved in library.json).
    @ObservationIgnored private var excluded: Set<String> = []

    // Library window (LibraryManager/LibraryFolders.swift sets these before `open`).
    /// The folders scans walk; nil: the music folder alone.
    @ObservationIgnored var scanRoots: [String]?
    /// The folders the watch follows; nil: every scanned one.
    @ObservationIgnored var watchRoots: [String]?
    /// Paths a scan passes over (skipped folder names, unticked file types).
    @ObservationIgnored var skipPath: (@Sendable (String) -> Bool)?
    /// Full scans keep tracks under a scanned folder whose files are gone, listed in `missingIDs`
    /// (meimei "Keep and list them"); false drops them.
    @ObservationIgnored var keepMissing = false
    /// A file gone from one place and new elsewhere with the same name and size keeps its track (plays, likes).
    @ObservationIgnored var detectMoves = false
    /// `open` rescans and watches (the Library window's "Scan when i2s opens", "Watch folders for changes").
    @ObservationIgnored var scanOnOpen = true
    @ObservationIgnored var watchOnOpen = true
    /// Tracks whose files the last scans did not find (only while `keepMissing`).
    private(set) var missingIDs: Set<UUID> = []
    var roots: [String] { scanRoots ?? [musicFolder] }

    /// `musicFolder` nil: `--music`, else the folder chosen before (read by `load`), else the user's Music folder.
    init(dataFolder: String = MusicLibrary.defaultDataFolder(), musicFolder: String? = nil, service: StreamingKind? = nil,
         files: any FileSystem = Platform.files, watcher: any FileWatcher = Platform.fileWatcher) {
        self.service = service
        let argument = musicFolder ?? Self.musicArgument()
        self.dataFolder = dataFolder
        self.musicFolder = argument ?? Platform.paths.music
        folderPinned = argument != nil
        self.files = files
        self.watcher = watcher
        artwork = ArtworkStore(folder: Path.join(dataFolder, "Artwork"), files: files)
    }

    // MARK: Reading

    func track(id: UUID) -> MusicTrack? { index[id].map { tracks[$0] } }

    func tracks(inAlbum key: String) -> [MusicTrack] {
        albums.first { $0.key == key }?.trackIDs.compactMap { track(id: $0) } ?? []
    }

    func sorted(by column: MusicSort, ascending: Bool = true) -> [MusicTrack] { column.sorted(tracks, ascending: ascending) }

    func source(for track: MusicTrack) -> AudioTrackSource { MusicPlayback.source(for: track, files: files) }

    // MARK: Loading, scanning, watching

    func load() {
        guard files.exists(libraryFile) else { return }
        do {
            let saved = try JSONDecoder().decode(LibraryFile.self, from: try files.read(libraryFile))
            chosenFolder = saved.musicFolder
            // Files written before the starters keep them added once; after that a deleted one stays gone.
            playlists = saved.startersAdded == true ? saved.playlists ?? [] : Self.withStarters(saved.playlists ?? [])
            excluded = Set(saved.excluded ?? [])
            if !folderPinned, let folder = saved.musicFolder { musicFolder = folder }
            install(MusicLibraryContents.make(saved.tracks))
        } catch {
            loadError = "\(libraryFile) could not be read (\(error)); it was moved to library.json.broken and the library starts empty."
            try? files.move(libraryFile, to: libraryFile + ".broken")
        }
    }

    /// Walks the music folder and reads new and changed files off the main actor, after any update already running.
    func rescan() async { await schedule(nil).value }

    func startWatching() throws(FileError) {
        guard watches.isEmpty else { return }
        for root in watchRoots ?? roots where scanRoots == nil || files.exists(root) {
            watches.append(try watcher.watch(root, latency: .seconds(1)) { [weak self] changes in
                self?.schedule(changes)
            })
        }
    }

    func stopWatching() { for w in watches { w.cancel() }; watches = [] }

    /// Follows changed folders or watch settings: stops, and starts again when `watch` says so.
    func restartWatching(_ watch: Bool) {
        let was = !watches.isEmpty
        stopWatching()
        if watch, was || opened { try? startWatching() }
    }

    /// Launch, once: the saved library at once, then a rescan and the folder watch in the
    /// background. Headless runs rescan on the spot and do not watch.
    func open(headless: Bool) {
        guard !opened else { return }
        opened = true
        load()
        if headless { if scanOnOpen { rescanNow() }; return }
        Task { [weak self] in
            if self?.scanOnOpen == true { await self?.rescan() }
            if self?.watchOnOpen == true { try? self?.startWatching() }
        }
    }

    @ObservationIgnored private var opened = false

    /// Shows `tracks` as the library without reading or saving anything (headless fixture screens).
    func preview(tracks: [MusicTrack]) { install(MusicLibraryContents.make(tracks)) }

    /// Shows and saves what a service's library holds now, in place of what it held before.
    func show(_ found: [MusicTrack], playlists lists: [MusicPlaylist]) {
        index = [:]                                         // the service's likes and plays, not the last sync's
        install(MusicLibraryContents.make(found))
        playlists = lists
        save()
    }

    /// Makes `folder` the music folder from now on (saved), watches it if the old one was watched, and rescans.
    @discardableResult
    func chooseMusicFolder(_ folder: String) -> Task<Void, Never> {
        chosenFolder = folder
        musicFolder = folder
        if !watches.isEmpty { stopWatching(); try? startWatching() }
        return schedule(nil)
    }

    /// `rescan()` done on the calling (main) actor, reading one file at a time.
    func rescanNow() { apply(changes: nil) }

    /// A full scan of `folders` alone (the Library window's per-folder Scan); other tracks stay as they are.
    func rescan(only folders: [String]) async { await schedule(nil, only: folders).value }

    /// Applies watch changes (nil: a full rescan) on the main actor at once.
    func apply(changes: [FileChange]?, only: [String]? = nil) {
        let keep = keeping(only)
        let plan = Self.plan(changes, roots: keep.roots, files: files, skip: skipPath)
        var result = MusicScanner.scan(plan.entries, roots: keep.roots, known: Self.byPath(tracks), files: files,
                                       artwork: artwork, now: Self.now())
        let merged = Self.merge(tracks, &result, plan, keep: keep)
        finish(MusicLibraryContents.make(merged.tracks), result, full: plan.full, missing: merged.missing)
        saveNow()
    }

    @discardableResult
    private func schedule(_ changes: [FileChange]?, only: [String]? = nil) -> Task<Void, Never> {
        let previous = work
        let task = Task { [weak self] in
            await previous?.value
            await self?.update(changes, only: only)
        }
        work = task
        return task
    }

    private func update(_ changes: [FileChange]?, only: [String]? = nil) async {
        isScanning = true
        scanned = 0
        let known = tracks, keep = keeping(only), skip = skipPath, files = files, artwork = artwork, now = Self.now()
        let progress: @Sendable (Int) -> Void = { n in
            Task { @MainActor [weak self] in if let self, self.isScanning { self.scanned = n } }
        }
        let (contents, result, full, missing) = await Task.detached {
            let plan = Self.plan(changes, roots: keep.roots, files: files, skip: skip)
            var result = await MusicScanner.scanConcurrently(plan.entries, roots: keep.roots, known: Self.byPath(known),
                                                             files: files, artwork: artwork, now: now, progress: progress)
            let merged = Self.merge(known, &result, plan, keep: keep)
            return (MusicLibraryContents.make(merged.tracks), result, plan.full, merged.missing)
        }.value
        finish(contents, result, full: full, missing: missing)
        isScanning = false
        save()
    }

    private func finish(_ contents: MusicLibraryContents, _ result: MusicScanResult, full: Bool, missing: Set<UUID>) {
        install(contents)
        let live = missing.filter { index[$0] != nil }
        if live != missingIDs { missingIDs = live }
        var report = result
        report.tracks = []
        lastScan = report
        if full {
            let used = Set(tracks.compactMap(\.coverKey)), artwork = artwork
            Task.detached { artwork.prune(keeping: used) }
        }
    }

    /// Takes new contents; likes and plays changed on the main actor meanwhile win.
    private func install(_ contents: MusicLibraryContents) {
        var c = contents
        if !excluded.isEmpty, c.tracks.contains(where: { excluded.contains($0.path) }) {
            c = MusicLibraryContents.make(c.tracks.filter { !excluded.contains($0.path) })
        }
        var list = c.tracks
        var liked = 0
        for i in list.indices {
            if let j = index[list[i].id] {
                list[i].plays = tracks[j].plays; list[i].lastPlayed = tracks[j].lastPlayed; list[i].liked = tracks[j].liked
            }
            if list[i].liked { liked += 1 }
        }
        var newIndex: [UUID: Int] = [:]
        newIndex.reserveCapacity(list.count)
        for (i, t) in list.enumerated() { newIndex[t.id] = i }
        index = newIndex
        tracks = list
        albums = c.albums
        artists = c.artists
        genres = c.genres
        totalDuration = c.totalDuration
        likedCount = liked
        if let first = list.first(where: { $0.coverKey != nil })?.coverKey {
            if ambientCoverKey == nil || !list.contains(where: { $0.coverKey == ambientCoverKey }) { ambientCoverKey = first }
        } else if ambientCoverKey != nil {
            ambientCoverKey = nil
        }
        if trackCount != list.count { trackCount = list.count }
        revision += 1
        tracksRevision += 1
    }

    struct Plan: Sendable {
        var entries: [FileEntry]
        /// Paths reported removed (files or folders).
        var gone: [String]
        var full: Bool
        /// Folders of a full scan that are not there (disconnected drives).
        var offline: [String] = []
        /// Files passed over by the scan options.
        var skipped: Set<String> = []
    }

    /// How a scan treats known tracks it did not see (the Library window's options).
    struct Keep: Sendable {
        var roots: [String]
        /// Folders mode: tracks outside the scanned folders, or in offline ones, stay as they are.
        var outside = false
        var missing = false
        var moves = false
        var wasMissing: Set<UUID> = []
    }

    private func keeping(_ only: [String]?) -> Keep {
        Keep(roots: only ?? roots, outside: scanRoots != nil || only != nil, missing: keepMissing, moves: detectMoves, wasMissing: missingIDs)
    }

    /// What to read for `changes`: every root for nil or a `.rescan`, else the changed files and folders.
    nonisolated static func plan(_ changes: [FileChange]?, roots: [String], files: any FileSystem,
                                 skip: (@Sendable (String) -> Bool)? = nil) -> Plan {
        var plan = Plan(entries: [], gone: [], full: true)
        if let changes, !changes.contains(where: { $0.kind == .rescan }) {
            plan.full = false
            for c in changes {
                guard c.kind != .removed, let info = try? files.info(c.path) else { plan.gone.append(c.path); continue }
                if info.isDirectory { plan.entries += (try? files.walk(c.path)) ?? [] } else { plan.entries.append(FileEntry(path: c.path, info: info)) }
            }
        } else {
            for root in roots {
                if files.exists(root) { plan.entries += (try? files.walk(root)) ?? [] } else { plan.offline.append(root) }
            }
        }
        if let skip {
            plan.skipped = Set(plan.entries.lazy.filter { !$0.info.isDirectory && skip($0.path) }.map(\.path))
            if !plan.skipped.isEmpty { plan.entries.removeAll { plan.skipped.contains($0.path) } }
        }
        return plan
    }

    /// The known tracks with the scanned ones in place of what was looked at; gone paths dropped, or kept
    /// and listed missing (`keep.missing`); a gone file found again under its name and size keeps its track.
    nonisolated static func merge(_ known: [MusicTrack], _ result: inout MusicScanResult, _ plan: Plan,
                                  keep: Keep? = nil) -> (tracks: [MusicTrack], missing: Set<UUID>) {
        var merged = result.tracks
        var missing: Set<UUID> = []
        let looked = Set(plan.entries.map(\.path))
        func under(_ path: String, _ folders: [String]) -> Bool { folders.contains { path == $0 || path.hasPrefix($0 + "/") } }
        // New tracks by file name and size, for following moved files.
        var fresh: [String: Int] = [:]
        if keep?.moves == true {
            let knownIDs = Set(known.map(\.id))
            for (j, t) in merged.enumerated() where !knownIDs.contains(t.id) { fresh[Path.fileName(t.path) + "|\(t.size)"] = j }
        }
        for t in known where !looked.contains(t.path) {
            if plan.full {
                guard let keep else { continue }
                if keep.outside, under(t.path, plan.offline) || !under(t.path, keep.roots) {
                    merged.append(t)
                    if keep.wasMissing.contains(t.id) { missing.insert(t.id) }
                    continue
                }
            } else if !plan.gone.contains(where: { t.path == $0 || t.path.hasPrefix($0 + "/") }) {
                merged.append(t)
                if keep?.wasMissing.contains(t.id) == true { missing.insert(t.id) }
                continue
            }
            if plan.skipped.contains(t.path) { continue }
            if let j = fresh.removeValue(forKey: Path.fileName(t.path) + "|\(t.size)") {
                merged[j].id = t.id; merged[j].added = t.added; merged[j].plays = t.plays
                merged[j].lastPlayed = t.lastPlayed; merged[j].liked = t.liked
                result.added -= 1
                result.relinked += 1
                continue
            }
            if keep?.missing == true { merged.append(t); missing.insert(t.id) }
        }
        result.removed = known.count + result.added - merged.count
        return (merged, missing)
    }

    nonisolated static func byPath(_ tracks: [MusicTrack]) -> [String: MusicTrack] {
        var out: [String: MusicTrack] = [:]
        out.reserveCapacity(tracks.count)
        for t in tracks { out[t.path] = t }
        return out
    }

    nonisolated static func now() -> Date { Date(timeIntervalSince1970: Platform.clock.wallTime) }

    // MARK: Editing and saving

    func setLiked(_ ids: Set<UUID>, _ liked: Bool) {
        var changed: [MusicTrack] = []
        for id in ids {
            guard let i = index[id], tracks[i].liked != liked else { continue }
            tracks[i].liked = liked
            likedCount += liked ? 1 : -1
            if service != nil { changed.append(tracks[i]) }
        }
        if !changed.isEmpty { onLike?(changed, liked) }
        revision += 1
        save()
    }

    func recordPlay(_ id: UUID, at date: Date? = nil) {
        guard let i = index[id], service?.allowsHistory != false else { return }
        tracks[i].plays += 1
        tracks[i].lastPlayed = date ?? Self.now()
        revision += 1
        save()
    }

    /// The tracks with these ids: out of the library and its playlists, and left out of later scans.
    /// The files stay where they are.
    func remove(_ ids: Set<UUID>) {
        let gone = tracks.filter { ids.contains($0.id) }
        guard !gone.isEmpty, service == nil else { return }
        excluded.formUnion(gone.map(\.path))
        for i in playlists.indices { playlists[i].trackIDs.removeAll { ids.contains($0) } }
        install(MusicLibraryContents.make(tracks))
        save()
    }

    // MARK: Library window edits (LibraryManager/)

    /// Puts edited copies of tracks (tags, cover) in place by id; albums and artists follow. Saved.
    func replaceTracks(_ edited: [MusicTrack]) {
        guard !edited.isEmpty else { return }
        var list = tracks
        for t in edited { if let i = index[t.id] { list[i] = t } }
        install(MusicLibraryContents.make(list))
        // install keeps the library's plays and likes; edits (a duplicate taking over) carry their own.
        for t in edited {
            guard let i = index[t.id], tracks[i].plays != t.plays || tracks[i].liked != t.liked || tracks[i].lastPlayed != t.lastPlayed else { continue }
            tracks[i].plays = t.plays; tracks[i].lastPlayed = t.lastPlayed; tracks[i].liked = t.liked
        }
        likedCount = tracks.reduce(0) { $0 + ($1.liked ? 1 : 0) }
        save()
    }

    /// Sorts the library again (Settings changed how names sort).
    func resort() { if !tracks.isEmpty { install(MusicLibraryContents.make(tracks)) } }

    /// Every song's plays and last play forgotten; likes and playlists stay.
    func clearPlays() {
        var list = tracks
        for i in list.indices { list[i].plays = 0; list[i].lastPlayed = nil }
        replaceTracks(list)
    }

    /// Points tracks at files found elsewhere (Locate…); they stop being missing.
    func relink(_ moves: [UUID: String]) {
        var list = tracks
        for (id, path) in moves {
            guard let i = index[id] else { continue }
            list[i].path = path
            if let info = try? files.info(path) { list[i].size = info.size; list[i].modified = info.modified }
        }
        missingIDs.subtract(moves.keys)
        install(MusicLibraryContents.make(list))
        save()
    }

    /// Takes tracks out of the library and its playlists without excluding their paths from later
    /// scans (missing files, a removed folder's tracks). The files are never touched.
    func drop(_ ids: Set<UUID>) {
        guard tracks.contains(where: { ids.contains($0.id) }) else { return }
        for i in playlists.indices where !playlists[i].isSmart { playlists[i].trackIDs.removeAll { ids.contains($0) } }
        missingIDs.subtract(ids)
        install(MusicLibraryContents.make(tracks.filter { !ids.contains($0.id) }))
        save()
    }

    /// Manual playlists follow tracks that took others' place (a duplicate's stale copy → the live one).
    func swapInPlaylists(_ swap: [UUID: UUID]) {
        guard !swap.isEmpty else { return }
        for i in playlists.indices where !playlists[i].isSmart {
            var seen = Set<UUID>()
            playlists[i].trackIDs = playlists[i].trackIDs.map { swap[$0] ?? $0 }.filter { seen.insert($0).inserted }
        }
        revision += 1
        save()
    }

    // MARK: Playlists

    func playlist(_ id: UUID) -> MusicPlaylist? { playlists.first { $0.id == id } }

    func tracks(inPlaylist id: UUID) -> [MusicTrack] {
        guard let p = playlist(id) else { return [] }
        return p.isSmart ? smartTracks(p) : p.trackIDs.compactMap { track(id: $0) }
    }

    /// How many tracks a playlist holds (smart: what its rules match now).
    func count(ofPlaylist id: UUID) -> Int {
        guard let p = playlist(id) else { return 0 }
        return p.isSmart ? smartTracks(p).count : p.trackIDs.count
    }

    /// A smart playlist's matches, worked out again only when the tracks change (or, for one that
    /// follows likes and plays, the listening), the playlist changes, or a minute passes (day rules).
    private func smartTracks(_ p: MusicPlaylist) -> [MusicTrack] {
        let now = Self.now()
        let key = SmartKey(tracks: p.followsListening ? revision : tracksRevision, playlists: playlistsRevision,
                           minute: Int(now.timeIntervalSinceReferenceDate / 60))
        if let hit = smartCache[p.id], hit.key == key { return hit.tracks }
        let list = p.resolveSmart(from: tracks, now: now)
        smartCache[p.id] = (key, list)
        return list
    }

    /// Adds a smart playlist, or replaces the one with the same id (the rules editor).
    func saveSmartPlaylist(_ p: MusicPlaylist) {
        var p = p
        p.isSmart = true
        if let i = playlists.firstIndex(where: { $0.id == p.id }) { playlists[i] = p } else { playlists.append(p) }
        revision += 1
        save()
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        let name = name.trimmingSpaces
        guard service == nil, !name.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }), playlists[i].name != name else { return }
        playlists[i].name = name
        revision += 1
        save()
    }

    /// Moves `ids` (in playlist order) to sit before position `to` of a manual playlist (meimei movePlaylistTracks).
    func move(_ ids: [UUID], inPlaylist id: UUID, to: Int) {
        guard service == nil, let i = playlists.firstIndex(where: { $0.id == id }), !playlists[i].isSmart else { return }
        let moving = Set(ids)
        let list = playlists[i].trackIDs
        let to = min(max(0, to), list.count)
        let before = list[..<to].filter { !moving.contains($0) }
        let after = list[to...].filter { !moving.contains($0) }
        let ordered = list.filter { moving.contains($0) }
        playlists[i].trackIDs = before + ordered + after
        revision += 1
        save()
    }

    /// A new playlist ("Playlist N" unless named) holding `ids`; returns its id.
    @discardableResult
    func newPlaylist(named name: String? = nil, with ids: [UUID] = []) -> UUID {
        var n = playlists.filter { !$0.isSmart }.count + 1
        while playlists.contains(where: { $0.name == "Playlist \(n)" }) { n += 1 }
        let p = MusicPlaylist(id: UUID(), name: name ?? "Playlist \(n)", trackIDs: [])
        playlists.append(p)
        add(ids, toPlaylist: p.id)
        return p.id
    }

    /// Adds the tracks not already in the playlist, in the order given.
    func add(_ ids: [UUID], toPlaylist id: UUID) {
        guard service == nil, let i = playlists.firstIndex(where: { $0.id == id }), !playlists[i].isSmart else { return }
        var have = Set(playlists[i].trackIDs)
        for t in ids where index[t] != nil && have.insert(t).inserted { playlists[i].trackIDs.append(t) }
        revision += 1
        save()
    }

    func remove(_ ids: [UUID], fromPlaylist id: UUID) {
        guard service == nil, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let gone = Set(ids)
        playlists[i].trackIDs.removeAll { gone.contains($0) }
        revision += 1
        save()
    }

    /// `saved` with any starter it lacks (by name, among smart playlists) at the end.
    static func withStarters(_ saved: [MusicPlaylist]) -> [MusicPlaylist] {
        saved + MusicPlaylist.starters().filter { s in !saved.contains { $0.isSmart && $0.name == s.name } }
    }

    /// Moves a playlist from `from` to before `to` (the playlists list drag).
    func movePlaylist(from: Int, to: Int) {
        guard service == nil, playlists.indices.contains(from) else { return }
        var list = playlists
        let p = list.remove(at: from)
        list.insert(p, at: min(max(0, to > from ? to - 1 : to), list.count))
        guard list != playlists else { return }
        playlists = list
        revision += 1
        save()
    }

    func deletePlaylist(_ id: UUID) {
        guard service == nil else { return }
        playlists.removeAll { $0.id == id }
        revision += 1
        save()
    }

    private var file: LibraryFile {
        LibraryFile(musicFolder: chosenFolder, tracks: tracks, playlists: playlists.isEmpty ? nil : playlists,
                    excluded: excluded.isEmpty ? nil : excluded.sorted(), startersAdded: true)
    }

    /// Writes library.json off the main actor.
    func save() {
        let file = file, folder = dataFolder, path = libraryFile, files = files
        saves.later { Self.write(file, folder: folder, path: path, files: files) }
    }

    func saveNow() { saves.now { Self.write(file, folder: dataFolder, path: libraryFile, files: files) } }

    /// Before quitting: what was asked to be saved is on disk when this returns.
    func finishSaving() { if saves.isPending { saveNow() } }

    nonisolated private static func write(_ file: LibraryFile, folder: String, path: String, files: any FileSystem) {
        guard let bytes = try? JSONEncoder().encode(file) else { return }
        try? files.createDirectory(folder)
        try? files.writeAtomically(bytes, to: path)
    }

    // MARK: Covers

    static func coverSize(_ pixels: Int) -> Int { coverSizes.first { pixels <= $0 } ?? coverSizes[coverSizes.count - 1] }

    /// The cover for `key` at least `pixels` on its long side (bucketed), if decoded; otherwise
    /// starts decoding it off the main actor and returns nil (`coverVersion` changes when it's ready).
    func cover(_ key: String?, pixels: Int) -> RenderImage? {
        guard let key else { return nil }
        let size = Self.coverSize(pixels), id = "\(size)|\(key)"
        if let image = covers[id] { return image }
        guard coverPending.insert(id).inserted else { return nil }     // decoding, or failed before
        let artwork = artwork
        guard let source = coverSource else {
            Task { [weak self] in
                let image = await Task.detached { Self.decodeCover(artwork.load(key), size: size) }.value
                self?.cache(id, image)
            }
            return nil
        }
        Task { [weak self] in
            let (image, isNew) = await Task.detached {
                if let bytes = artwork.load(key) { return (Self.decodeCover(bytes, size: size), false) }
                guard let bytes = await source(key), let image = Self.decodeCover(bytes, size: size) else { return (nil, false) }
                artwork.keep(bytes, as: key)
                return (image, true)
            }.value
            guard let self else { return }
            if image == nil { self.coverPending.remove(id) }        // the service could not be reached: asked again next time
            self.cache(id, image)
            if isNew { self.onCover?(key) }
        }
        return nil
    }

    /// `cover` decoded on the calling actor at once.
    func coverNow(_ key: String?, pixels: Int) -> RenderImage? {
        guard let key else { return nil }
        let size = Self.coverSize(pixels), id = "\(size)|\(key)"
        if let image = covers[id] { return image }
        let image = Self.decodeCover(artwork.load(key), size: size)
        cache(id, image)
        return image
    }

    private func cache(_ id: String, _ image: RenderImage?) {
        guard let image else { return }                                 // stays pending: a broken image is not retried
        coverPending.remove(id)
        covers[id] = image
        coverOrder.append(id)
        if coverOrder.count > Self.coverCacheLimit { covers[coverOrder.removeFirst()] = nil }
        coverVersion += 1
    }

    nonisolated static func decodeCover(_ bytes: [UInt8]?, size: Int) -> RenderImage? {
        guard let bytes, let bitmap = try? RenderImage.decodeImage(bytes) else { return nil }
        return RenderImage(bitmap.thumbnail(maxPixel: size))
    }

    /// The cover for `key` printed in two colours (Ink covers): an ordered dither of its brightness,
    /// `light` where the picture is bright and `dark` where it is dark. Made off the main actor from
    /// the decoded cover once that is ready, then cached beside it; nil until then.
    func inkCover(_ key: String?, pixels: Int, light: UInt32, dark: UInt32) -> RenderImage? {
        guard let key else { return nil }
        let size = Self.coverSize(pixels), id = "ink \(light) \(dark)|\(size)|\(key)"
        if let image = covers[id] { return image }
        guard let source = cover(key, pixels: pixels), coverPending.insert(id).inserted else { return nil }
        // One dither cell per device pixel on small covers, two on large ones, so the dots stay visible.
        let bitmap = source.bitmap, cell = size >= 256 ? 2 : 1, sourceID = "\(size)|\(key)"
        Task { [weak self] in
            let image = await Task.detached(priority: .utility) { RenderImage(Self.inked(bitmap, light: light, dark: dark, cell: cell)) }.value
            guard let self else { return }
            self.cache(id, image)
            // Under Ink covers the full-colour picture is not shown: let it go, so the cache holds one picture per
            // cover, not two. It is decoded again only if the inks change.
            self.uncache(sourceID)
        }
        return nil
    }

    private func uncache(_ id: String) {
        guard covers.removeValue(forKey: id) != nil else { return }
        coverOrder.removeAll { $0 == id }
    }

    /// `b` as two colours by an 8×8 Bayer dither of its brightness. Alpha is kept.
    nonisolated static func inked(_ b: Bitmap, light: UInt32, dark: UInt32, cell: Int) -> Bitmap {
        let bayer: [Int] = [0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26,
                            12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22,
                            3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25,
                            15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55, 23, 61, 29, 53, 21]
        var level = [Int](repeating: 0, count: 256)
        // Near-black stays clean paper; the rest is lifted slightly so mid tones keep detail.
        for v in 16..<256 { level[v] = Int(pow(base: Double(v - 16) / 239, 0.8) * 64) }
        let on = (UInt8(truncatingIfNeeded: light >> 16), UInt8(truncatingIfNeeded: light >> 8), UInt8(truncatingIfNeeded: light))
        let off = (UInt8(truncatingIfNeeded: dark >> 16), UInt8(truncatingIfNeeded: dark >> 8), UInt8(truncatingIfNeeded: dark))
        let step = max(1, cell)
        var out = b
        for y in 0..<b.height {
            let row = ((y / step) & 7) * 8
            for x in 0..<b.width {
                let o = (y * b.width + x) * 4
                let l = (54 * Int(b.pixels[o]) + 183 * Int(b.pixels[o + 1]) + 19 * Int(b.pixels[o + 2])) >> 8
                let c = level[min(255, l)] > bayer[row + ((x / step) & 7)] ? on : off
                out.pixels[o] = c.0; out.pixels[o + 1] = c.1; out.pixels[o + 2] = c.2
            }
        }
        return out
    }
}

/// library.json.
struct LibraryFile: Codable, Sendable {
    var version = 1
    /// The music folder the user chose; nil for the default.
    var musicFolder: String?
    var tracks: [MusicTrack]
    /// Absent in files written before playlists.
    var playlists: [MusicPlaylist]? = nil
    /// Paths removed from the library.
    var excluded: [String]? = nil
    /// The starter smart playlists were added (absent in older files: they are added once).
    var startersAdded: Bool? = nil
}

/// Tracks in library order with the albums, artists and totals derived from them.
struct MusicLibraryContents: Sendable {
    var tracks: [MusicTrack] = []
    var albums: [MusicAlbum] = []
    var artists: [MusicArtist] = []
    var genres: [GenreNode] = []
    var totalDuration = 0.0

    static func make(_ unsorted: [MusicTrack]) -> MusicLibraryContents {
        var c = MusicLibraryContents()
        c.tracks = unsorted.sorted(by: MusicTrack.libraryOrder)
        var byAlbum: [String: [Int]] = [:], albumOrder: [String] = []
        var byArtist: [String: (names: [String], albums: Set<String>, tracks: Int, cover: String?)] = [:]
        var genreCounts: [String: Int] = [:]
        for (i, t) in c.tracks.enumerated() {
            let key = t.albumKey
            if byAlbum[key] == nil { albumOrder.append(key) }
            byAlbum[key, default: []].append(i)
            let artistKey = Collation.fold(t.displayArtist)
            var a = byArtist[artistKey] ?? ([], [], 0, nil)
            a.names.append(t.displayArtist); a.albums.insert(key); a.tracks += 1
            if a.cover == nil { a.cover = t.coverKey }
            byArtist[artistKey] = a
            c.totalDuration += t.duration
            genreCounts[t.genre, default: 0] += 1
        }
        c.genres = genreCounts.map { GenreNode(name: $0.key, count: $0.value) }
            .sorted { Collation.compare($0.name, $1.name) == .less }
        c.albums = albumOrder.map { key in
            let members = byAlbum[key]!.map { c.tracks[$0] }.sorted(by: MusicTrack.albumOrder)
            return MusicAlbum(key: key, title: mostCommon(members.map(\.displayAlbum)), artist: mostCommon(members.map(\.displayArtist)),
                              year: members.lazy.compactMap(\.year).first,
                              coverKey: members.lazy.compactMap(\.coverKey).first,
                              trackIDs: members.map(\.id), duration: members.reduce(0) { $0 + $1.duration })
        }.sorted {
            let t = Collation.compare($0.title, $1.title)
            return t == .equal ? Collation.compare($0.artist, $1.artist) == .less : t == .less
        }
        c.artists = byArtist.map { MusicArtist(name: mostCommon($0.value.names), albumCount: $0.value.albums.count, trackCount: $0.value.tracks, coverKey: $0.value.cover) }
            .sorted { SortNames.compare($0.name, $1.name) == .less }
        return c
    }

    /// The spelling most tracks use ("Alpha" over one "alpha"); the first on a tie.
    static func mostCommon(_ names: [String]) -> String {
        var counts: [String: Int] = [:], best = names[0]
        for n in names {
            counts[n, default: 0] += 1
            if counts[n]! > counts[best]! { best = n }
        }
        return best
    }
}
