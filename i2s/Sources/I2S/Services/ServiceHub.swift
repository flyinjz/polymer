import Polymer

/// The streaming services: which are connected, which one shows (nil: the user's own files), and
/// their libraries. Settings, Services connects them; the browse list switches between them.
/// Kept in `<data>/services.json`; sign-ins are in the Keychain, never in a file.
@MainActor
@Observable
final class ServiceHub {
    static let fileName = "services.json"

    enum Work: Equatable, Sendable {
        case connecting
        /// Reading the library: songs so far.
        case reading(Int)
    }

    private(set) var connected: Set<StreamingKind> = []
    private(set) var showing: StreamingKind?
    private(set) var work: [StreamingKind: Work] = [:]
    private(set) var problems: [StreamingKind: String] = [:]
    /// The ID of the user's own Spotify app.
    var spotifyClient = "" { didSet { if spotifyClient != oldValue { save() } } }

    /// Before the user's files stop showing, and after they show again (the session keeps and brings back their queue).
    @ObservationIgnored var onLeaveFiles: (() -> Void)?
    @ObservationIgnored var onReturnToFiles: (() -> Void)?
    /// A cover came from a service (its theme may be waiting for it).
    @ObservationIgnored var onCover: ((String) -> Void)?

    @ObservationIgnored private let own: MusicLibrary
    @ObservationIgnored private let player: Player
    @ObservationIgnored private let browser: Browser
    @ObservationIgnored private let folder: String
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private var libraries: [StreamingKind: MusicLibrary] = [:]
    @ObservationIgnored private var spotify: SpotifyAccount?
    @ObservationIgnored private var tasks: [StreamingKind: Task<Void, Never>] = [:]
    @ObservationIgnored private var loading = false

    init(library: MusicLibrary, player: Player, browser: Browser) {
        own = library
        self.player = player
        self.browser = browser
        folder = library.dataFolder
        files = library.files
        loading = true
        if let bytes = try? files.read(Path.join(folder, Self.fileName)), let json = try? JSON.parse(bytes) {
            connected = Set((json["connected"]?.array ?? []).compactMap { $0.string.flatMap(StreamingKind.init) })
            showing = nil
            startWith = json["showing"]?.string.flatMap(StreamingKind.init)
            spotifyClient = json["spotifyClient"]?.string ?? ""
        }
        loading = false
        browser.services = self
    }
    /// The service that showed when i2s closed.
    @ObservationIgnored private var startWith: StreamingKind?

    /// Whether this computer can play `kind`.
    func isAvailable(_ kind: StreamingKind) -> Bool {
        switch kind {
        case .appleMusic: Platform.systemMusic.isAvailable
        // The sign-in comes back through the OS, which only the Mac does so far.
        case .spotify: Platform.operatingSystem == .macOS || Platform.operatingSystem == .headless
        }
    }

    /// Shows the service that showed last, once the app is up.
    func resume() {
        if let kind = startWith, connected.contains(kind), isAvailable(kind) { show(kind) }
        startWith = nil
    }

    // MARK: Showing

    /// Shows a connected service, or the user's own files (nil). Its library is there at once as
    /// last read, and is read again behind it.
    func show(_ kind: StreamingKind?) {
        guard kind != showing else { return }
        guard let kind else {
            Platform.systemMusic.setChangeHandler(nil)
            player.use(own, through: nil)
            browser.use(own)
            showing = nil
            save()
            onReturnToFiles?()
            return
        }
        guard connected.contains(kind), let remote = transport(kind) else { return }
        if showing == nil { onLeaveFiles?() }
        let library = library(for: kind)
        player.use(library, through: remote)
        browser.use(library)
        showing = kind
        let player = player
        let changed: @MainActor @Sendable () -> Void = { player.remoteChanged() }
        Platform.systemMusic.setChangeHandler(kind == .appleMusic ? changed : nil)
        save()
        refresh(kind)
    }

    private func transport(_ kind: StreamingKind) -> RemoteTransport? {
        switch kind {
        case .appleMusic: RemoteTransport(AppleMusicPlayer(music: Platform.systemMusic))
        case .spotify: account().map { RemoteTransport(SpotifyPlayer(account: $0)) }
        }
    }

    private func account() -> SpotifyAccount? {
        let id = spotifyClient.trimmingSpaces
        guard !id.isEmpty else { return nil }
        if let spotify, spotify.client == id { return spotify }
        let a = SpotifyAccount(client: id)
        spotify = a
        return a
    }

    private func path(_ kind: StreamingKind) -> String { Path.join(folder, "Services", kind.rawValue) }

    func library(for kind: StreamingKind) -> MusicLibrary {
        if let l = libraries[kind] { return l }
        let l = MusicLibrary(dataFolder: path(kind), musicFolder: "", service: kind, files: files)
        l.scanOnOpen = false
        l.watchOnOpen = false
        l.load()
        if l.trackCount == 0 { l.show([], playlists: []) }          // no starter playlists here
        let sources = (try? files.read(coversFile(kind))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        useCovers(sources, in: l, kind)
        l.onCover = { [weak self] in self?.onCover?($0) }
        l.onLike = { [weak self] songs, liked in self?.like(songs, liked, kind) }
        libraries[kind] = l
        return l
    }

    private func coversFile(_ kind: StreamingKind) -> String { Path.join(path(kind), "covers.json") }

    private func useCovers(_ sources: [String: String], in library: MusicLibrary, _ kind: StreamingKind) {
        let http = Platform.http, music = Platform.systemMusic
        library.coverSource = { key in
            guard let source = sources[key] else { return nil }
            switch kind {
            case .appleMusic: return await music.artwork(ofSong: source)
            case .spotify:
                guard source.hasPrefix("https://"), let r = try? await http.get(source), r.status == 200 else { return nil }
                return r.body
            }
        }
    }

    // MARK: Connecting

    func connect(_ kind: StreamingKind) {
        guard work[kind] == nil else { return }
        problems[kind] = nil
        work[kind] = .connecting
        tasks[kind] = Task { [weak self] in await self?.connectNow(kind) }
    }

    func connectNow(_ kind: StreamingKind) async {
        guard !Task.isCancelled else { return }             // disconnected before it began
        do throws(ServiceProblem) {
            if kind == .spotify { try await signIn() }
            guard !Task.isCancelled else { return }         // disconnected meanwhile
            connected.insert(kind)
            save()
            show(kind)
            // The one already showing (signed in again) is not shown anew.
            if work[kind] == .connecting { await read(kind) }
        } catch { fail(kind, error) }
    }

    private func signIn() async throws(ServiceProblem) {
        guard let account = account() else { throw ServiceProblem(message: "Paste your Spotify app's client ID first") }
        let attempt = SpotifyAccount.Attempt(client: account.client)
        let end: String
        do { end = try await Platform.webSignIn.signIn(at: attempt.page, callbackScheme: SpotifyAccount.scheme) } catch {
            switch error {
            case .cancelled: throw ServiceProblem(kind: .signedOut, message: "Spotify was not connected")
            case .failed(let why): throw ServiceProblem(message: why)
            }
        }
        try await account.finish(attempt, address: end)
    }

    /// Forgets the service here: its sign-in and i2s's copy of its library. The account itself stays as it is.
    func disconnect(_ kind: StreamingKind) {
        tasks[kind]?.cancel()
        tasks[kind] = nil
        if showing == kind { show(nil) }
        connected.remove(kind)
        problems[kind] = nil
        work[kind] = nil
        libraries[kind]?.finishSaving()
        libraries[kind] = nil
        if kind == .spotify {
            // Also when it was never used this time; the account forgets it too, or a renewal under way would keep it again.
            Platform.secrets.setSecret(nil, named: SpotifyAccount.secretName)
            if let spotify { Task { await spotify.forget() } }
            spotify = nil
        }
        try? files.remove(path(kind))
        save()
    }

    // MARK: Reading

    /// Reads the service's library again, in the background.
    func refresh(_ kind: StreamingKind) {
        guard connected.contains(kind), work[kind] == nil || work[kind] == .connecting else { return }
        work[kind] = .reading(0)
        problems[kind] = nil
        tasks[kind] = Task { [weak self] in await self?.read(kind) }
    }

    func read(_ kind: StreamingKind) async {
        guard !Task.isCancelled else { return }             // disconnected before it began
        work[kind] = .reading(0)
        let folder = path(kind), music = Platform.systemMusic
        do throws(ServiceProblem) {
            let found: StreamingLibrary
            switch kind {
            case .appleMusic: found = try await AppleMusicLibrary.read(music, folder: folder)
            case .spotify:
                guard let account = account() else { throw ServiceProblem(kind: .signedOut, message: "Connect Spotify again") }
                found = try await SpotifyLibrary.read(account, folder: folder) { [weak self] n in
                    Task { @MainActor in if let self, case .reading = self.work[kind] { self.work[kind] = .reading(n) } }
                }
            }
            guard !Task.isCancelled else { return }
            let library = library(for: kind)
            useCovers(found.covers, in: library, kind)
            library.show(found.tracks, playlists: found.playlists)
            // Where found lyrics are kept.
            try? files.createDirectory(Path.join(folder, "Songs"))
            if let bytes = try? JSONEncoder().encode(found.covers) { try? files.writeAtomically(bytes, to: coversFile(kind)) }
            work[kind] = nil
        } catch { fail(kind, error) }
    }

    private func like(_ songs: [MusicTrack], _ liked: Bool, _ kind: StreamingKind) {
        // Music's favourites cannot be read back from its library file, so i2s keeps its own likes there.
        guard kind == .spotify, let account = account() else { return }
        let uris = songs.compactMap(\.uri)
        Task { [weak self] in
            do throws(ServiceProblem) {
                for i in stride(from: 0, to: uris.count, by: 40) {
                    try await account.ask(liked ? "PUT" : "DELETE", "/me/library", [("uris", uris[i..<min(i + 40, uris.count)].joined(separator: ","))])
                }
            } catch { self?.fail(kind, error) }
        }
    }

    private func fail(_ kind: StreamingKind, _ problem: ServiceProblem) {
        guard !Task.isCancelled else { return }             // disconnected meanwhile
        work[kind] = nil
        problems[kind] = problem.message
    }

    // MARK: Saving

    private func save() {
        guard !loading else { return }
        let json: JSON = .object([
            "connected": .array(StreamingKind.allCases.filter(connected.contains).map { .string($0.rawValue) }),
            "showing": showing.map { .string($0.rawValue) } ?? .null,
            "spotifyClient": .string(spotifyClient.trimmingSpaces),
        ])
        try? files.createDirectory(folder)
        try? files.writeAtomically(Array(json.pretty.utf8), to: Path.join(folder, Self.fileName))
    }

    func finishSaving() { for l in libraries.values { l.finishSaving() } }

    /// The picture for a cover key, wherever it is kept (any thread).
    nonisolated static func coverStores(_ own: ArtworkStore) -> [ArtworkStore] {
        [own] + StreamingKind.allCases.map {
            ArtworkStore(folder: Path.join(Path.parent(own.folder), "Services", $0.rawValue, "Artwork"), files: own.files)
        }
    }
}
