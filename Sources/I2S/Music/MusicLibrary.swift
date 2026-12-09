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
    private(set) var totalDuration = 0.0
    private(set) var likedCount = 0
    /// The user's own playlists, in the order made.
    private(set) var playlists: [MusicPlaylist] = []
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

    /// Audio files under the music folder that Polymer can't play, by kind ("aac", "ogg", ...).
    var skipped: [String: Int] { lastScan?.skipped ?? [:] }
    var libraryFile: String { Path.join(dataFolder, "library.json") }

    @ObservationIgnored let artwork: ArtworkStore
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private let watcher: any FileWatcher
    @ObservationIgnored private var index: [UUID: Int] = [:]
    @ObservationIgnored private var watch: ClockTimer?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var covers: [String: RenderImage] = [:]
    @ObservationIgnored private var coverOrder: [String] = []
    @ObservationIgnored private var coverPending: Set<String> = []
    /// Given to init or by `--music`: a saved choice does not replace it.
    @ObservationIgnored private let folderPinned: Bool
    /// The folder the user chose (saved in library.json), nil for the default.
    @ObservationIgnored private var chosenFolder: String?
    /// Files removed from the library: later scans leave them out (saved in library.json).
    @ObservationIgnored private var excluded: Set<String> = []

    /// `musicFolder` nil: `--music`, else the folder chosen before (read by `load`), else the user's Music folder.
    init(dataFolder: String = MusicLibrary.defaultDataFolder(), musicFolder: String? = nil,
         files: any FileSystem = Platform.files, watcher: any FileWatcher = Platform.fileWatcher) {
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
            playlists = saved.playlists ?? []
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
        guard watch == nil else { return }
        watch = try watcher.watch(musicFolder, latency: .seconds(1)) { [weak self] changes in
            self?.schedule(changes)
        }
    }

    func stopWatching() { watch?.cancel(); watch = nil }

    /// Launch, once: the saved library at once, then a rescan and the folder watch in the
    /// background. Headless runs rescan on the spot and do not watch.
    func open(headless: Bool) {
        guard !opened else { return }
        opened = true
        load()
        if headless { rescanNow(); return }
        Task { [weak self] in
            await self?.rescan()
            try? self?.startWatching()
        }
    }

    @ObservationIgnored private var opened = false

    /// Shows `tracks` as the library without reading or saving anything (headless fixture screens).
    func preview(tracks: [MusicTrack]) { install(MusicLibraryContents.make(tracks)) }

    /// Makes `folder` the music folder from now on (saved), watches it if the old one was watched, and rescans.
    @discardableResult
    func chooseMusicFolder(_ folder: String) -> Task<Void, Never> {
        chosenFolder = folder
        musicFolder = folder
        if watch != nil { stopWatching(); try? startWatching() }
        return schedule(nil)
    }

    /// `rescan()` done on the calling (main) actor, reading one file at a time.
    func rescanNow() { apply(changes: nil) }

    /// Applies watch changes (nil: a full rescan) on the main actor at once.
    func apply(changes: [FileChange]?) {
        let plan = Self.plan(changes, folder: musicFolder, files: files)
        var result = MusicScanner.scan(plan.entries, root: musicFolder, known: Self.byPath(tracks), files: files,
                                       artwork: artwork, now: Self.now())
        let merged = Self.merge(tracks, &result, plan)
        finish(MusicLibraryContents.make(merged), result, full: plan.full)
        saveNow()
    }

    @discardableResult
    private func schedule(_ changes: [FileChange]?) -> Task<Void, Never> {
        let previous = work
        let task = Task { [weak self] in
            await previous?.value
            await self?.update(changes)
        }
        work = task
        return task
    }

    private func update(_ changes: [FileChange]?) async {
        isScanning = true
        scanned = 0
        let known = tracks, folder = musicFolder, files = files, artwork = artwork, now = Self.now()
        let progress: @Sendable (Int) -> Void = { n in
            Task { @MainActor [weak self] in if let self, self.isScanning { self.scanned = n } }
        }
        let (contents, result, full) = await Task.detached {
            let plan = Self.plan(changes, folder: folder, files: files)
            var result = await MusicScanner.scanConcurrently(plan.entries, root: folder, known: Self.byPath(known),
                                                             files: files, artwork: artwork, now: now, progress: progress)
            let merged = Self.merge(known, &result, plan)
            return (MusicLibraryContents.make(merged), result, plan.full)
        }.value
        finish(contents, result, full: full)
        isScanning = false
        save()
    }

    private func finish(_ contents: MusicLibraryContents, _ result: MusicScanResult, full: Bool) {
        install(contents)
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
        totalDuration = c.totalDuration
        likedCount = liked
        if trackCount != list.count { trackCount = list.count }
        revision += 1
        tracksRevision += 1
    }

    struct Plan: Sendable {
        var entries: [FileEntry]
        /// Paths reported removed (files or folders).
        var gone: [String]
        var full: Bool
    }

    /// What to read for `changes`: the whole folder for nil or a `.rescan`, else the changed files and folders.
    nonisolated static func plan(_ changes: [FileChange]?, folder: String, files: any FileSystem) -> Plan {
        guard let changes, !changes.contains(where: { $0.kind == .rescan }) else {
            return Plan(entries: (try? files.walk(folder)) ?? [], gone: [], full: true)
        }
        var plan = Plan(entries: [], gone: [], full: false)
        for c in changes {
            guard c.kind != .removed, let info = try? files.info(c.path) else { plan.gone.append(c.path); continue }
            if info.isDirectory { plan.entries += (try? files.walk(c.path)) ?? [] } else { plan.entries.append(FileEntry(path: c.path, info: info)) }
        }
        return plan
    }

    /// The known tracks with the scanned ones in place of what was looked at, and gone paths dropped.
    nonisolated static func merge(_ known: [MusicTrack], _ result: inout MusicScanResult, _ plan: Plan) -> [MusicTrack] {
        var merged = result.tracks
        if !plan.full {
            let looked = Set(plan.entries.map(\.path))
            for t in known where !looked.contains(t.path) {
                if plan.gone.contains(where: { t.path == $0 || t.path.hasPrefix($0 + "/") }) { continue }
                merged.append(t)
            }
        }
        result.removed = known.count + result.added - merged.count
        return merged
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
        for id in ids {
            guard let i = index[id], tracks[i].liked != liked else { continue }
            tracks[i].liked = liked
            likedCount += liked ? 1 : -1
        }
        revision += 1
        save()
    }

    func recordPlay(_ id: UUID, at date: Date? = nil) {
        guard let i = index[id] else { return }
        tracks[i].plays += 1
        tracks[i].lastPlayed = date ?? Self.now()
        revision += 1
        save()
    }

    /// The tracks with these ids: out of the library and its playlists, and left out of later scans.
    /// The files stay where they are.
    func remove(_ ids: Set<UUID>) {
        let gone = tracks.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        excluded.formUnion(gone.map(\.path))
        for i in playlists.indices { playlists[i].trackIDs.removeAll { ids.contains($0) } }
        install(MusicLibraryContents.make(tracks))
        save()
    }

    // MARK: Playlists

    func playlist(_ id: UUID) -> MusicPlaylist? { playlists.first { $0.id == id } }

    func tracks(inPlaylist id: UUID) -> [MusicTrack] { playlist(id)?.trackIDs.compactMap { track(id: $0) } ?? [] }

    /// A new playlist ("Playlist N" unless named) holding `ids`; returns its id.
    @discardableResult
    func newPlaylist(named name: String? = nil, with ids: [UUID] = []) -> UUID {
        var n = playlists.count + 1
        while playlists.contains(where: { $0.name == "Playlist \(n)" }) { n += 1 }
        let p = MusicPlaylist(id: UUID(), name: name ?? "Playlist \(n)", trackIDs: [])
        playlists.append(p)
        add(ids, toPlaylist: p.id)
        return p.id
    }

    /// Adds the tracks not already in the playlist, in the order given.
    func add(_ ids: [UUID], toPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        var have = Set(playlists[i].trackIDs)
        for t in ids where index[t] != nil && have.insert(t).inserted { playlists[i].trackIDs.append(t) }
        revision += 1
        save()
    }

    func remove(_ ids: [UUID], fromPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let gone = Set(ids)
        playlists[i].trackIDs.removeAll { gone.contains($0) }
        revision += 1
        save()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        revision += 1
        save()
    }

    private var file: LibraryFile {
        LibraryFile(musicFolder: chosenFolder, tracks: tracks, playlists: playlists.isEmpty ? nil : playlists,
                    excluded: excluded.isEmpty ? nil : excluded.sorted())
    }

    /// Writes library.json off the main actor, after any write still going.
    func save() {
        let file = file, folder = dataFolder, path = libraryFile, files = files, previous = saving
        saving = Task.detached {
            await previous?.value
            Self.write(file, folder: folder, path: path, files: files)
        }
    }

    func saveNow() { Self.write(file, folder: dataFolder, path: libraryFile, files: files) }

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
        Task { [weak self] in
            let image = await Task.detached { Self.decodeCover(artwork.load(key), size: size) }.value
            self?.cache(id, image)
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
}

/// A playlist the user made: tracks by id, in the user's order.
struct MusicPlaylist: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var trackIDs: [UUID]
}

/// Tracks in library order with the albums, artists and totals derived from them.
struct MusicLibraryContents: Sendable {
    var tracks: [MusicTrack] = []
    var albums: [MusicAlbum] = []
    var artists: [MusicArtist] = []
    var totalDuration = 0.0

    static func make(_ unsorted: [MusicTrack]) -> MusicLibraryContents {
        var c = MusicLibraryContents()
        c.tracks = unsorted.sorted(by: MusicTrack.libraryOrder)
        var byAlbum: [String: [Int]] = [:], albumOrder: [String] = []
        var byArtist: [String: (names: [String], albums: Set<String>, tracks: Int, cover: String?)] = [:]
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
        }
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
            .sorted { Collation.compare($0.name, $1.name) == .less }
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
