// Ported from meimei macOS/Soulseek/SoulseekStore.swift: Soulseek in the app: settings, the
// account, searches, transfers, and what is shared. Off until the user turns it on and finishes
// setup; nothing here touches the network before that. The engine is a `SoulseekNetwork`
// (`FakeSoulseekNetwork` until phase 2). Differences from meimei:
// - Settings are `<data>/soulseek.json` (meimei: UserDefaults), written 0.4 s after a change.
// - The password is never stored: it lives in memory for the session (phase 2: the keychain).
// - Downloads go to `<data>/Downloads` by default, never into the music library.
// - Each transfer is its own observable box, so a progress update redraws only its row (and its
//   folder's header); adding or removing transfers changes the lists.
import Polymer

struct SoulseekSettings: LenientDecodable, Equatable, Sendable {
    var enabled = false
    var setupComplete = false
    var username = ""
    var downloadFolder = ""
    var shareDownloads = true
    var shareLibrary = false
    var extraShares: [String] = []
    var listenPort = 2234
    var uploadSlots = 2
    var maxActiveDownloads = 4
    /// Downloads keep the uploader's folder name ("Artist - Album").
    var keepFolders = true
    var connectOnLaunch = true

    // Network (configured before the account, so nothing connects unprotected)
    var routeMode: SlskRoute.Mode = .direct
    var proxyHost = ""
    var proxyPort = 1080
    var proxyUser = ""
    /// Resolvers typed by the user, as dotted IPv4. Empty: the system resolver.
    var dnsPreferred = ""
    var dnsAlternate = ""
    var acceptIncoming = true
    /// Raven Tunnel: what the imported WireGuard config points at (the config itself is phase 2's keychain).
    var tunnelEndpoint = ""
    var tunnelAddress = ""
    var serverHost = "server.slsknet.org"
    var serverPort = 2242

    // Search
    var keepSearchHistory = true
    /// Recent queries, newest first.
    var searchHistory: [String] = []
    /// Users whose results are never shown.
    var hiddenUsers: [String] = []
    /// Users pinned to the top of results and listed in the rail.
    var starredUsers: [String] = []

    // Messages
    /// The notice on the Messages page was read and accepted.
    var messagesAcknowledged = false
    /// Users whose private messages are dropped on this machine.
    var ignoredUsers: [String] = []

    init() {}

    var dnsServers: [String] { [dnsPreferred, dnsAlternate].filter(SlskRoute.isIPv4) }

    var sharesNothing: Bool { !shareDownloads && !shareLibrary && extraShares.isEmpty }
}

/// One transfer, observed on its own: its row redraws when it changes, nothing else does.
@MainActor
@Observable
final class TransferBox: Identifiable {
    let id: UUID
    /// Who and what never change: reading them doesn't follow the transfer's progress.
    let user: String
    let path: String
    var value: SoulseekStore.Transfer
    init(_ t: SoulseekStore.Transfer) { id = t.id; user = t.user; path = t.path; value = t }
}

@MainActor
@Observable
final class SoulseekStore {
    enum Status: Equatable, Sendable {
        case off
        case connecting
        case online
        case offline(String)

        var label: String {
            switch self {
            case .off: return "off"
            case .connecting: return "connecting"
            case .online: return "online"
            case .offline: return "offline"
            }
        }
    }

    /// Who a search goes to: the whole network, starred users, or one user.
    enum SearchScope: Equatable, Sendable {
        case everyone, starred, users([String])
    }

    struct Search: Identifiable, Sendable {
        let id: UUID
        let token: UInt32
        /// As typed.
        let query: String
        var scope: SearchScope = .everyone
        /// What Soulseek was sent.
        var wire = ""
        /// Applied here to what comes back.
        var filters = SearchFilters()
        var started: Date
        var groups: [SearchGroup] = []
        var fileCount = 0
        var userCount: Int { Set(groups.map(\.user)).count }

        init(token: UInt32, query: String, scope: SearchScope = .everyone, started: Date = Date(timeIntervalSince1970: 0)) {
            id = UUID()
            self.token = token
            self.query = query
            self.scope = scope
            self.started = started
        }
    }

    struct Transfer: Identifiable, Sendable {
        let id: UUID
        let user: String
        let path: String
        var size: UInt64
        var bytes: UInt64 = 0
        var state: SlskTransferState = .queued
        var denial: String?
        var added: Date
        /// Bytes per second, smoothed.
        var speed: Double = 0
        var lastSample: (Date, UInt64)?

        /// Every update this transfer's bar showed, oldest first.
        var history: [Step] = []
        /// The last tenth of the file logged, so progress lands in the history every 10%.
        var loggedTenth = 0

        init(id: UUID, user: String, path: String, size: UInt64, added: Date = Date(timeIntervalSince1970: 0)) {
            self.id = id
            self.user = user
            self.path = path
            self.size = size
            self.added = added
        }

        struct Step: Identifiable, Sendable {
            let id = UUID()
            var time: Date
            let event: String
            var detail = ""
            var bad = false
        }

        mutating func record(_ event: String, _ detail: String = "", bad: Bool = false, at time: Date = SoulseekStore.now()) {
            history.append(Step(time: time, event: event, detail: detail, bad: bad))
            if history.count > 200 { history.removeFirst(history.count - 200) }
        }

        /// The history line for a new state.
        mutating func record(_ state: SlskTransferState, upload: Bool) {
            switch state {
            case .queued: record("waiting", "for a free slot here")
            case .requesting: record("requested", upload ? "\(user) asked for the file" : "asked \(user) for the file")
            case .remoteQueued(let place): record("their queue", place > 0 ? "place \(place)" : "no place given")
            case .connecting: record("connecting", "opening a file connection")
            case .downloading: record(upload ? "sending" : "receiving", bytes > 0 ? "from \(Format.bytes(bytes)) of \(Format.bytes(size))" : Format.bytes(size))
            case .done(let path): record("finished", upload ? "sent \(Format.bytes(size))" : path)
            case .failed(let why): record("failed", why, bad: true)
            }
        }

        var name: String { path.split(separator: "\\").last.map(String.init) ?? path }
        var folder: String { path.split(separator: "\\").dropLast().last.map(String.init) ?? "" }
        var progress: Double { size == 0 ? 0 : min(1, Double(bytes) / Double(size)) }
        var localPath: String? { if case .done(let path) = state { return path } else { return nil } }
    }

    enum BrowseState: Sendable {
        case loading
        case loaded(BrowseList)
        case failed
    }

    struct ListProgress: Equatable, Sendable {
        var received: Int
        var total: Int
        var fraction: Double { total > 0 ? min(1, Double(received) / Double(total)) : 0 }
    }

    struct Activity: Identifiable, Equatable, Sendable {
        let id = UUID()
        let time: Date
        let text: String
    }

    struct LogLine: Identifiable, Sendable {
        enum Kind: Sendable { case info, ok, error }
        /// What a line is about, for the log panel's filter.
        enum Topic: String, CaseIterable, Sendable {
            case server, peer, search, transfer, share, message
            var title: String {
                switch self {
                case .server: return "Server"
                case .peer: return "Peers"
                case .search: return "Search"
                case .transfer: return "Transfers"
                case .share: return "Sharing"
                case .message: return "Messages"
                }
            }
        }
        let id = UUID()
        var time: Date
        let kind: Kind
        var topic: Topic = .server
        /// "event  detail": the first part is the event, double spaces separate the rest.
        let text: String
    }

    struct Message: Identifiable, Equatable, Sendable {
        let id = UUID()
        var time: Date
        let incoming: Bool
        let text: String
    }

    struct Conversation: Identifiable, Equatable, Sendable {
        var id: String { user }
        let user: String
        var messages: [Message] = []
        var unread = 0
        var last: Date { messages.last?.time ?? Date(timeIntervalSinceReferenceDate: -1e12) }
    }

    /// A search's results as shown: filtered, ordered, counted.
    struct SearchResults: Sendable {
        var groups: [SearchGroup] = []
        var users = 0
        var files = 0
    }

    static let fileName = "soulseek.json"
    /// The app's one store (the live app sets it), for the title bar and the palette.
    static var shared: SoulseekStore?
    static let logLimit = 2000

    /// The wall clock (screens and checks fix it).
    nonisolated static func now() -> Date { Date(timeIntervalSince1970: Platform.clock.wallTime) }

    var settings: SoulseekSettings {
        didSet {
            guard settings != oldValue else { return }
            scheduleSave()
            if settings.shareDownloads != oldValue.shareDownloads || settings.shareLibrary != oldValue.shareLibrary
                || settings.extraShares != oldValue.extraShares || settings.downloadFolder != oldValue.downloadFolder {
                rebuildShares()
            }
            if settings.uploadSlots != oldValue.uploadSlots { network.setUploadSlots(settings.uploadSlots) }
        }
    }
    private(set) var status: Status = .off
    private(set) var greeting = ""
    private(set) var listeningPort: UInt16?
    /// Our address as the Soulseek server reports it at sign-in: what the network sees.
    private(set) var seenAs: String?
    /// Raven Tunnel: nil while stopped, else its loopback SOCKS5 port.
    private(set) var tunnelPort: UInt16?
    private(set) var tunnelError: String?
    private(set) var searches: [Search] = []
    var selectedSearch: UUID?
    /// Newest first. The arrays change only when transfers come and go; each box changes on its own.
    private(set) var downloads: [TransferBox] = []
    private(set) var uploads: [TransferBox] = []
    private(set) var sharedFolders = 0
    private(set) var sharedFiles = 0
    private(set) var indexingShares = false
    private(set) var browsing: [String: BrowseState] = [:]
    /// When each open file-list request was sent, and how much of the list has arrived.
    private(set) var browseStarted: [String: Date] = [:]
    private(set) var browseProgress: [String: ListProgress] = [:]
    /// What the connection did, newest last: shown in setup and on the account page.
    private(set) var sessionLog: [LogLine] = []
    /// What other users and transfers did, newest first: the title bar shows the latest.
    private(set) var activity: [Activity] = []
    /// Open peer connections, as the engine last reported.
    private(set) var connections = 0
    /// Newest activity first. Kept in memory only: gone when i2s quits.
    private(set) var conversations: [Conversation] = []
    var openConversation: String?
    /// The Messages page is on screen: messages to the open conversation arrive read.
    @ObservationIgnored var messagesVisible = false

    @ObservationIgnored let network: any SoulseekNetwork
    @ObservationIgnored let files: any FileSystem
    /// Where `soulseek.json` is kept; nil: nothing is written (screens, checks).
    @ObservationIgnored let dataFolder: String?
    /// The library's folders, for "share my library".
    @ObservationIgnored var libraryRoots: () -> [String] = { [] }
    /// The clock events are stamped with.
    @ObservationIgnored var clock: () -> Date = SoulseekStore.now
    /// The session's password (never written anywhere; phase 2 keeps it in the keychain).
    @ObservationIgnored private var password: String?
    @ObservationIgnored private var pendingReplies: [SlskSearchReply] = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var signInDone: ((String?) -> Void)?
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var shareTask: Task<Void, Never>?
    @ObservationIgnored private var nextToken: UInt32 = 1
    /// No timers (screens and checks): replies are folded in at `flushPending`, shares are not walked
    /// unless asked, nothing reconnects by itself.
    @ObservationIgnored var manual = false
    @ObservationIgnored private var resultsCache: [UUID: (key: ResultsKey, kept: [SearchGroup], through: Int, results: SearchResults)] = [:]
    @ObservationIgnored private var browseFilterCache: (user: String, needle: String, count: Int, groups: [SearchGroup])?

    /// `dataFolder` nil: settings stay in memory; downloads go to `downloadFolder` (set it).
    init(network: (any SoulseekNetwork)? = nil, files: any FileSystem = Platform.files, dataFolder: String? = nil) {
        self.files = files
        self.dataFolder = dataFolder
        self.network = network ?? FakeSoulseekNetwork(files: files, live: dataFolder != nil)
        var s = SoulseekSettings()
        if let dataFolder, let bytes = try? files.read(Path.join(dataFolder, Self.fileName)) {
            s = SoulseekSettings.decodeLeniently(from: bytes)
        }
        if s.downloadFolder.isEmpty { s.downloadFolder = Self.defaultDownloadFolder(dataFolder) }
        settings = s
        manual = dataFolder == nil
        self.network.onEvent = { [weak self] in self?.handle($0) }
        self.network.setUploadSlots(s.uploadSlots)
    }

    /// `<data>/Downloads`: app data, never the music library.
    static func defaultDownloadFolder(_ dataFolder: String?) -> String {
        Path.join(dataFolder ?? "/scratch/i2s", "Downloads")
    }

    /// Called once the app is up: reconnect a finished setup, if wanted.
    func start() {
        guard settings.enabled, settings.setupComplete, settings.connectOnLaunch, !manual else { return }
        rebuildShares()
        connect()
    }

    private func scheduleSave() {
        guard let dataFolder else { return }
        saving?.cancel()
        saving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, let json = try? JSONEncoder().encodeJSON(self.settings) else { return }
            try? self.files.createDirectory(dataFolder)
            try? self.files.writeAtomically(Array(json.pretty.utf8), to: Path.join(dataFolder, Self.fileName))
        }
    }

    // MARK: Activity and log

    func note(_ text: String) {
        activity.insert(Activity(time: clock(), text: text), at: 0)
        if activity.count > 60 { activity.removeLast(activity.count - 60) }
    }

    var downloadSpeed: Double { downloads.reduce(0) { $0 + ($1.value.state == .downloading ? $1.value.speed : 0) } }
    var uploadSpeed: Double { uploads.reduce(0) { $0 + ($1.value.state == .downloading ? $1.value.speed : 0) } }
    /// The transfers' values, newest first.
    var downloadList: [Transfer] { downloads.map(\.value) }
    var uploadList: [Transfer] { uploads.map(\.value) }

    func isStarred(_ user: String) -> Bool { settings.starredUsers.contains(user) }

    func toggleStar(_ user: String) {
        if let i = settings.starredUsers.firstIndex(of: user) { settings.starredUsers.remove(at: i) }
        else { settings.starredUsers.append(user); settings.hiddenUsers.removeAll { $0 == user } }
    }

    func log(_ kind: LogLine.Kind, _ text: String, _ topic: LogLine.Topic = .server) {
        sessionLog.append(LogLine(time: clock(), kind: kind, topic: topic, text: text))
        if sessionLog.count > Self.logLimit { sessionLog.removeFirst(sessionLog.count - Self.logLimit) }
    }

    func clearLog() { sessionLog = [] }

    // MARK: Messages

    var unreadMessages: Int { conversations.reduce(0) { $0 + $1.unread } }

    func isIgnored(_ user: String) -> Bool { settings.ignoredUsers.contains(user) }

    func toggleIgnore(_ user: String) {
        if let i = settings.ignoredUsers.firstIndex(of: user) {
            settings.ignoredUsers.remove(at: i)
            log(.info, "unignored  \(user)", .message)
        } else {
            settings.ignoredUsers.append(user)
            log(.info, "ignored  \(user)  messages from them are dropped", .message)
        }
    }

    /// Opens (or creates) a conversation with a user.
    func startConversation(with user: String) {
        let name = user.trimmingWhitespace
        guard !name.isEmpty else { return }
        if !conversations.contains(where: { $0.user == name }) { conversations.insert(Conversation(user: name), at: 0) }
        openConversation = name
        markRead(name)
    }

    func markRead(_ user: String) {
        guard let i = conversations.firstIndex(where: { $0.user == user }), conversations[i].unread > 0 else { return }
        conversations[i].unread = 0
    }

    func closeConversation(_ user: String) {
        conversations.removeAll { $0.user == user }
        if openConversation == user { openConversation = conversations.first?.user }
    }

    /// Sends a private message. Returns nil, or why it wasn't sent.
    @discardableResult
    func sendMessage(_ text: String, to user: String) -> String? {
        let body = text.trimmingSpaces
        guard !body.isEmpty else { return "" }
        guard status == .online else { return "Not connected. The message was not sent." }
        guard !isIgnored(user) else { return "You are ignoring \(user). Unignore them to send." }
        network.message(user, body)
        append(Message(time: clock(), incoming: false, text: body), with: user)
        log(.info, "sent  to \(user)  \(body.count) characters", .message)
        return nil
    }

    private func append(_ m: Message, with user: String) {
        var c = conversations.first { $0.user == user } ?? Conversation(user: user)
        c.messages.append(m)
        if c.messages.count > 500 { c.messages.removeFirst(c.messages.count - 500) }
        if m.incoming && (openConversation != user || !messagesVisible) { c.unread += 1 }
        conversations.removeAll { $0.user == user }
        conversations.insert(c, at: 0)
    }

    // MARK: Route and tunnel

    var serverAddress: String { "\(settings.serverHost):\(settings.serverPort)" }

    var route: SlskRoute {
        if settings.routeMode == .tunnel {
            return SlskRoute(mode: .tunnel, proxyHost: "127.0.0.1", proxyPort: tunnelPort ?? 9, acceptIncoming: false)
        }
        return SlskRoute(mode: settings.routeMode, proxyHost: settings.proxyHost, proxyPort: UInt16(clamping: settings.proxyPort),
                         proxyUser: settings.proxyUser, proxyPassword: "", dnsServers: settings.dnsServers,
                         acceptIncoming: settings.acceptIncoming)
    }

    var routeLabel: String {
        switch settings.routeMode {
        case .direct: return "default"
        case .socks5: return "socks5 \(settings.proxyHost):\(settings.proxyPort)"
        case .tunnel: return "raven tunnel \(settings.tunnelEndpoint)"
        }
    }

    /// The imported WireGuard configuration, in memory for the session (phase 2: the keychain).
    @ObservationIgnored private(set) var tunnelConfig: String?

    /// Takes a WireGuard config. Returns nil, or why it can't be used.
    func importTunnel(_ text: String) -> String? {
        switch TunnelConfig.describe(text) {
        case .failure(let e): return e.message
        case .success(let summary):
            stopTunnel()
            tunnelConfig = text
            settings.tunnelEndpoint = summary.endpoint
            settings.tunnelAddress = summary.address
            log(.info, "tunnel  imported  \(summary.endpoint)")
            return nil
        }
    }

    func removeTunnel() {
        stopTunnel()
        tunnelConfig = nil
        settings.tunnelEndpoint = ""
        settings.tunnelAddress = ""
    }

    /// Brings Raven Tunnel up if the route needs it. Returns a reason on failure.
    @discardableResult
    func ensureTunnel() -> String? {
        guard settings.routeMode == .tunnel else { return nil }
        if tunnelPort != nil { return nil }
        guard let config = tunnelConfig else { return "No WireGuard configuration imported." }
        switch network.startTunnel(config) {
        case .success(let port):
            tunnelPort = port
            tunnelError = nil
            log(.info, "tunnel  up  \(settings.tunnelEndpoint)")
            return nil
        case .failure(let e):
            tunnelError = e.message
            log(.error, "tunnel  " + e.message)
            return "Raven Tunnel did not start: \(e.message)"
        }
    }

    func stopTunnel() {
        guard tunnelPort != nil else { return }
        network.stopTunnel()
        tunnelPort = nil
        log(.info, "tunnel  down")
    }

    /// Why i2s won't connect along the chosen route right now, or nil.
    func routeProblem() -> String? {
        switch settings.routeMode {
        case .direct: return nil
        case .socks5: return settings.proxyHost.trimmingWhitespace.isEmpty ? "No proxy address set." : nil
        case .tunnel: return ensureTunnel()
        }
    }

    // MARK: Account

    var hasSavedPassword: Bool { password != nil }

    /// Signs in, creating the account if the name is free. `done` gets nil on success or a
    /// plain-words reason.
    func signIn(username: String, password: String, creating: Bool, done: @escaping (String?) -> Void) {
        let name = username.trimmingWhitespace
        guard !name.isEmpty else { return done("Username is required.") }
        guard !password.isEmpty else { return done("Password is required.") }
        if let problem = routeProblem() {
            log(.error, "blocked  " + problem)
            return done(problem)
        }
        status = .connecting
        log(.info, "connect  \(serverAddress)  via \(routeLabel)")
        log(.info, (creating ? "register  " : "login  ") + name)
        signInDone = { [weak self] reason in
            guard let self else { return }
            if let reason {
                self.status = .offline(reason)
                done(Self.loginReason(reason, creating: creating))
            } else {
                self.settings.username = name
                self.password = password
                done(nil)
            }
        }
        network.connect(credentials(username: name, password: password))
    }

    func connect() {
        reconnectTask?.cancel()
        if let problem = routeProblem() {
            status = .offline(problem)
            log(.error, "blocked  " + problem)
            return
        }
        status = .connecting
        log(.info, "connect  \(serverAddress)  via \(routeLabel)")
        rebuildShares()
        network.connect(credentials(username: settings.username, password: password ?? ""))
    }

    func disconnect() {
        reconnectTask?.cancel()
        network.disconnect()
        stopTunnel()
        status = .off
    }

    func signOut() {
        disconnect()
        password = nil
        settings.username = ""
    }

    /// Turns the whole feature off; the account and files are kept.
    func turnOff() {
        disconnect()
        settings.enabled = false
    }

    private func credentials(username: String, password: String) -> SlskCredentials {
        SlskCredentials(host: settings.serverHost, port: UInt16(clamping: settings.serverPort), username: username, password: password,
                        listenPort: UInt16(clamping: settings.listenPort), route: route)
    }

    static func loginReason(_ code: String, creating: Bool) -> String {
        switch code {
        case "INVALIDPASS":
            return creating ? "Username is already registered. Choose another, or sign in if the account is yours." : "Incorrect password."
        case "INVALIDUSERNAME": return "Username is not valid."
        case "EMPTYPASSWORD": return "Password is required."
        case "INVALIDVERSION": return "The server rejected this client version."
        case "SVRFULL": return "The server is full. Try again later."
        case "SVRPRIVATE": return "The server is not accepting new registrations."
        default: return code.hasPrefix("Server unreachable") || code.hasPrefix("Server closed") ? code : "Sign-in failed (\(code))."
        }
    }

    // MARK: Events

    /// One engine event (the network calls it; checks may too).
    func handle(_ event: SlskEvent) {
        switch event {
        case .loggedIn(let greeting, let seenAs):
            self.greeting = greeting
            self.seenAs = seenAs
            status = .online
            log(.ok, "online  " + (settings.username.isEmpty ? "signed in" : settings.username) + (seenAs.map { "  seen as \($0)" } ?? ""))
            reconnectAttempt = 0
            let done = signInDone
            signInDone = nil
            done?(nil)
        case .loginFailed(let reason):
            log(.error, "refused  " + reason)
            if let done = signInDone {
                signInDone = nil
                done(reason)
            } else {
                status = .offline(Self.loginReason(reason, creating: false))
                scheduleReconnect()
            }
        case .disconnected(let reason):
            connections = 0
            status = .offline(reason ?? "Disconnected.")
            log(.error, "disconnected" + (reason.map { "  " + $0 } ?? ""))
            if reason?.contains("another client") != true { scheduleReconnect() }
        case .listening(let port):
            listeningPort = port
            if let port { log(.info, "listen  tcp \(port)") }
            else { log(.info, route.listens ? "listen  failed" : "listen  off") }
        case .searchReply(let reply):
            pendingReplies.append(reply)
            if !manual && flushTask == nil {
                // Replies arrive in bursts of hundreds; fold them in a few times a second.
                flushTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    self?.flushPending()
                }
            }
        case .download(let update):
            guard let box = downloads.first(where: { $0.id == update.id }) else { return }
            let before = box.value
            apply(update, to: box, upload: false)
            if before.state != update.state {
                switch update.state {
                case .done: note("Downloaded \(before.name) from \(before.user)")
                case .failed: note("Download failed: \(before.name) from \(before.user)")
                default: break
                }
                logTransfer("download", before, update.state)
            }
            if case .done = update.state { rebuildShares(after: 5) }
            if update.state.isFinished { startQueuedDownloads() }
        case .upload(let update):
            if !uploads.contains(where: { $0.id == update.id }), let user = update.user, let path = update.path {
                var t = Transfer(id: update.id, user: user, path: path, size: update.size, added: clock())
                t.record("added", "\(user) wants it  \(Format.bytes(update.size))", at: clock())
                uploads.insert(TransferBox(t), at: 0)
                note("\(user) queued \(t.name)")
            }
            guard let box = uploads.first(where: { $0.id == update.id }) else { return }
            let before = box.value
            apply(update, to: box, upload: true)
            if before.state != update.state {
                switch update.state {
                case .downloading: note("Uploading \(before.name) to \(before.user)")
                case .done: note("Uploaded \(before.name) to \(before.user)")
                case .failed: note("Upload of \(before.name) to \(before.user) stopped")
                default: break
                }
                logTransfer("upload", before, update.state)
            }
        case .browse(let user, let folders):
            guard let folders else {
                browsing[user] = .failed
                browseProgress[user] = nil
                log(.error, "file list  \(user)  not received", .peer)
                return
            }
            log(.info, "\(user)  reading  \(folders.count) folders", .peer)
            if manual {
                loaded(user, BrowseList(user: user, folders: folders))
            } else {
                Task { @MainActor [weak self] in
                    let list = await Task.detached(priority: .userInitiated) { BrowseList(user: user, folders: folders) }.value
                    self?.loaded(user, list)
                }
            }
        case .browseProgress(let user, let received, let total):
            guard case .loading? = browsing[user] else { return }
            browseProgress[user] = ListProgress(received: received, total: total)
        case .sharesRequested(let user):
            note("\(user) is browsing your shared files")
            log(.info, "browsed  \(user) asked for your file list", .share)
        case .infoRequested(let user):
            note("\(user) viewed your user info")
            log(.info, "info  \(user) asked for your user info", .peer)
        case .message(let user, let text, let sent):
            if isIgnored(user) {
                log(.info, "dropped  message from ignored user \(user)", .message)
                return
            }
            append(Message(time: min(sent, clock()), incoming: true, text: text), with: user)
            note("Message from \(user): \(text)")
            log(.info, "received  from \(user)  \(text.count) characters", .message)
        case .connections(let n):
            connections = n
        case .trace(let topic, let text):
            let t: LogLine.Topic = topic == "peer" ? .peer : topic == "upload" || topic == "transfer" ? .transfer : .server
            log(.info, text, t)
        }
    }

    private func loaded(_ user: String, _ list: BrowseList) {
        guard case .loading? = browsing[user] else { return }
        browsing[user] = .loaded(list)
        browseProgress[user] = nil
        log(.ok, "file list  \(user)  \(list.groups.count) folders, \(list.fileCount) files", .peer)
    }

    private func logTransfer(_ kind: String, _ t: Transfer, _ state: SlskTransferState) {
        let who = (kind == "download" ? "from " : "to ") + t.user
        switch state {
        case .queued: break
        case .requesting: log(.info, "\(kind)  requested  \(t.name)  \(who)", .transfer)
        case .remoteQueued(let place): log(.info, "\(kind)  queued remotely" + (place > 0 ? " #\(place)" : "") + "  \(t.name)  \(who)", .transfer)
        case .connecting: log(.info, "\(kind)  connecting  \(t.name)  \(who)", .transfer)
        case .downloading: log(.info, "\(kind)  started  \(t.name)  \(who)", .transfer)
        case .done: log(.ok, "\(kind)  finished  \(t.name)  \(who)", .transfer)
        case .failed(let why): log(.error, "\(kind)  failed  \(t.name)  \(who)  \(why)", .transfer)
        }
    }

    private func scheduleReconnect() {
        guard settings.enabled, settings.setupComplete, !manual else { return }
        reconnectTask?.cancel()
        let delays: [Double] = [5, 15, 30, 60, 120]
        let delay = delays[min(reconnectAttempt, delays.count - 1)]
        reconnectAttempt += 1
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    private func apply(_ update: SlskTransferUpdate, to box: TransferBox, upload: Bool) {
        var t = box.value
        let now = clock()
        if let (at, bytes) = t.lastSample, update.bytes >= bytes {
            let dt = now.timeIntervalSince(at)
            if dt > 0.05 {
                let instant = Double(update.bytes - bytes) / dt
                t.speed = t.speed == 0 ? instant : t.speed * 0.7 + instant * 0.3
                t.lastSample = (now, update.bytes)
            }
        } else {
            t.lastSample = (now, update.bytes)
        }
        t.bytes = update.bytes
        t.size = update.size
        let changed = t.state != update.state
        t.state = update.state
        t.denial = update.denial
        if changed { t.record(update.state, upload: upload) }
        if update.state == .downloading, t.size > 0 {
            let tenth = Int(t.progress * 10)
            if tenth > t.loggedTenth && tenth < 10 {
                t.loggedTenth = tenth
                t.record("\(tenth * 10)%", "\(Format.bytes(t.bytes)) of \(Format.bytes(t.size))" + (t.speed > 0 ? "  ·  " + Format.speed(t.speed) : ""))
            }
        }
        if update.state.isFinished { t.speed = 0 }
        box.value = t
    }

    // MARK: Search

    /// Runs a typed search (see `SearchCommand`). Returns nil, or why it can't run.
    @discardableResult
    func search(_ text: String) -> String? {
        let q = text.trimmingSpaces
        let cmd = SearchCommand(q)
        if let problem = cmd.problem { return problem }
        guard status == .online else { return "Not connected." }
        let users: [String]
        switch cmd.scope {
        case .everyone: users = []
        case .starred:
            users = settings.starredUsers
            guard !users.isEmpty else { return "No starred users yet. Star a user from a result's menu." }
        case .users(let names): users = names
        }
        let token = nextToken
        nextToken &+= 1
        var search = Search(token: token, query: q, scope: cmd.scope, started: clock())
        search.wire = cmd.wire
        search.filters = cmd.filters
        searches.insert(search, at: 0)
        remember(q)
        if searches.count > 12 { searches.removeLast() }
        selectedSearch = search.id
        if users.isEmpty { network.search(cmd.wire, token: search.token) }
        for user in users { network.search(cmd.wire, user: user, token: search.token) }
        log(.info, "search  \(cmd.wire)  " + (users.isEmpty ? "everyone" : users.joined(separator: ", "))
            + "  token \(search.token)", .search)
        return nil
    }

    func setSort(_ id: UUID, _ sort: SearchFilters.Sort) {
        guard let i = searches.firstIndex(where: { $0.id == id }) else { return }
        searches[i].filters.sort = sort
        searches[i].filters.reversed = false
    }

    private func remember(_ query: String) {
        guard settings.keepSearchHistory else { return }
        var h = settings.searchHistory.filter { $0.lowercased() != query.lowercased() }
        h.insert(query, at: 0)
        settings.searchHistory = Array(h.prefix(20))
    }

    func clearSearchHistory() { settings.searchHistory = [] }

    func hideUser(_ user: String) {
        guard !settings.hiddenUsers.contains(user) else { return }
        settings.hiddenUsers.append(user)
    }

    private struct ResultsKey: Equatable {
        let filters: SearchFilters
        let hidden: [String]
        let starred: [String]
    }

    /// The results for a search, recomputed only when its replies, filters,
    /// hidden or starred users change. New replies are filtered on their own
    /// and merged; only the ordering covers everything again.
    func results(for search: Search) -> SearchResults {
        let key = ResultsKey(filters: search.filters, hidden: settings.hiddenUsers, starred: settings.starredUsers)
        let entry = resultsCache[search.id]
        if let entry, entry.key == key, entry.through == search.groups.count { return entry.results }
        let kept: [SearchGroup]
        if let entry, entry.key == key, entry.through < search.groups.count {
            kept = entry.kept + search.filters.filtered(search.groups[entry.through...], hidden: Set(key.hidden))
        } else {
            kept = search.filters.filtered(search.groups, hidden: Set(key.hidden))
        }
        let ordered = search.filters.ordered(kept, starred: Set(key.starred))
        let results = SearchResults(groups: ordered, users: Set(ordered.map(\.user)).count,
                                    files: ordered.reduce(0) { $0 + $1.audioCount })
        resultsCache[search.id] = (key, kept, search.groups.count, results)
        return results
    }

    func browseMatches(_ user: String, _ list: BrowseList, _ needle: String) -> [SearchGroup] {
        if needle.isEmpty { return list.groups }
        if let c = browseFilterCache, c.user == user, c.needle == needle, c.count == list.groups.count { return c.groups }
        let groups = list.matching(needle)
        browseFilterCache = (user, needle, list.groups.count, groups)
        return groups
    }

    func closeSearch(_ id: UUID) {
        resultsCache[id] = nil
        searches.removeAll { $0.id == id }
        if selectedSearch == id { selectedSearch = searches.first?.id }
    }

    /// Folds the replies that arrived since the last call into their searches.
    func flushPending() {
        flushTask = nil
        guard !pendingReplies.isEmpty else { return }
        let replies = pendingReplies
        pendingReplies = []
        // One change to `searches` per flush, not one per reply: each change redraws the page.
        var all = searches
        for reply in replies {
            guard let i = all.firstIndex(where: { $0.token == reply.token }) else { continue }
            var byFolder: [String: [SlskFile]] = [:], order: [String] = []
            for f in reply.files {
                let folder = f.folder
                if byFolder[folder] == nil { order.append(folder) }
                byFolder[folder, default: []].append(f)
            }
            for folder in order {
                all[i].groups.append(SearchGroup(user: reply.username, folder: folder, files: byFolder[folder]!.sorted { $0.path < $1.path },
                                                 freeSlot: reply.freeSlot, speed: reply.speed, queue: reply.queue))
            }
            all[i].fileCount += reply.files.count
        }
        searches = all
    }

    // MARK: Transfers

    func download(_ files: [SlskFile], from user: String) {
        for file in files where !downloads.contains(where: { $0.user == user && $0.path == file.path && !$0.value.state.isFinished }) {
            var t = Transfer(id: UUID(), user: user, path: file.path, size: file.size, added: clock())
            t.record("added", "from \(user)  \(Format.bytes(file.size))", at: clock())
            downloads.insert(TransferBox(t), at: 0)
        }
        startQueuedDownloads()
    }

    private func startQueuedDownloads() {
        let active = downloads.filter { !$0.value.state.isFinished && $0.value.state != .queued }.count
        var slots = max(0, settings.maxActiveDownloads * 4 - active)
        // Many users queue requests on their side; asking for several at once is normal.
        for box in downloads.reversed() where box.value.state == .queued && slots > 0 {
            slots -= 1
            begin(box)
        }
    }

    private func begin(_ box: TransferBox) {
        box.value.state = .requesting
        box.value.record(.requesting, upload: false)
        let t = box.value
        network.download(id: t.id, user: t.user, path: t.path, size: t.size, to: destination(for: t))
    }

    /// Where a download is written: the download folder, in the uploader's folder name when kept.
    func destination(for t: Transfer) -> String {
        var path = settings.downloadFolder
        if settings.keepFolders, !t.folder.isEmpty { path = Path.join(path, Self.safe(t.folder)) }
        return Path.join(path, Self.safe(t.name))
    }

    private static func safe(_ name: String) -> String {
        let cleaned = name.replacing("/", with: "-").replacing(":", with: "-").replacing("\\", with: "-")
        return cleaned.hasPrefix(".") ? "_" + cleaned.dropFirst() : cleaned
    }

    func retry(_ id: UUID) {
        guard let box = downloads.first(where: { $0.id == id }), case .failed = box.value.state else { return }
        network.cancelDownload(id)
        var t = box.value
        t.state = .queued
        t.denial = nil
        t.loggedTenth = 0
        t.record("retry", "back in line", at: clock())
        box.value = t
        startQueuedDownloads()
    }

    func cancel(_ id: UUID) {
        network.cancelDownload(id)
        downloads.removeAll { $0.id == id }
        startQueuedDownloads()
    }

    /// Cancels (or, once finished, removes) several downloads at once.
    func cancel(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for id in ids { network.cancelDownload(id) }
        downloads.removeAll { ids.contains($0.id) }
        startQueuedDownloads()
    }

    func retry(_ ids: Set<UUID>) {
        for box in downloads where ids.contains(box.id) { if case .failed = box.value.state { retry(box.id) } }
    }

    /// Shows the finished files of a list in the file manager.
    func reveal(_ list: [Transfer]) {
        if let path = list.compactMap(\.localPath).first { Platform.workspace.reveal(path) }
    }

    func reveal(_ t: Transfer) {
        if let path = t.localPath { Platform.workspace.reveal(path) }
    }

    func clearFinished() {
        downloads.removeAll { if case .done = $0.value.state { return true } else { return false } }
        uploads.removeAll { $0.value.state.isFinished }
    }

    func retryAllFailed() {
        for box in downloads { if case .failed = box.value.state { retry(box.id) } }
    }

    func browse(_ user: String) {
        browsing[user] = .loading
        browseStarted[user] = clock()
        browseProgress[user] = nil
        network.browse(user)
        log(.info, "browse  \(user)", .peer)
    }

    // MARK: Shares

    var shareRoots: [String] {
        var roots: [String] = []
        if settings.shareDownloads { roots.append(settings.downloadFolder) }
        if settings.shareLibrary { roots += libraryRoots() }
        roots += settings.extraShares
        var seen = Set<String>()
        return roots.filter { seen.insert($0).inserted }
    }

    func rebuildShares(after delay: Double = 0.3) {
        if manual { return }
        shareTask?.cancel()
        let roots = shareRoots, files = files
        shareTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled else { return }
            self?.indexingShares = true
            let index = await Task.detached(priority: .utility) { SlskShareIndex.build(roots, files: files) }.value
            guard let self, !Task.isCancelled else { return }
            self.applyShares(index)
        }
    }

    /// Walks the shares now (checks).
    func rebuildSharesNow() { applyShares(SlskShareIndex.build(shareRoots, files: files)) }

    private func applyShares(_ index: SlskShareIndex) {
        sharedFolders = index.folders.count
        sharedFiles = index.fileCount
        indexingShares = false
        log(.info, "shares  \(index.fileCount) files in \(index.folders.count) folders", .share)
        network.setShares(index)
    }
}

extension SoulseekStore {
    struct SearchGroup: Identifiable, Sendable {
        let id: String
        let user: String
        let folder: String
        /// Setting the files works out the summary again.
        var files: [SlskFile] { didSet { summary = Summary(files) } }
        var freeSlot: Bool
        var speed: Int
        var queue: Int
        let folderName: String
        let parentPath: String
        /// The folder path, lowercased, for filters.
        let lowerFolder: String
        /// The last year (1900–2099) written in the folder's path.
        let year: Int?
        /// Everything the result list and its filters ask about the files,
        /// worked out once instead of on every draw and every sort comparison.
        private(set) var summary: Summary

        init(user: String, folder: String, files: [SlskFile], freeSlot: Bool, speed: Int, queue: Int) {
            self.id = user + "|" + folder
            self.user = user
            self.folder = folder
            self.files = files
            self.freeSlot = freeSlot
            self.speed = speed
            self.queue = queue
            let parts = folder.split(separator: "\\")
            folderName = parts.last.map(String.init) ?? folder
            parentPath = parts.dropLast().last.map(String.init) ?? ""
            lowerFolder = folder.lowercased()
            year = Self.year(in: folder)
            summary = Summary(files)
        }

        struct Summary: Sendable {
            /// Music formats, most common first.
            var kinds: [String] = []
            var audioCount = 0
            var hasAudio: Bool { audioCount > 0 }
            var hasCover = false
            var hasLyrics = false
            var qualityScore = 0
            var qualityLabel = ""
            var duration = 0
            var size: UInt64 = 0

            init(_ files: [SlskFile]) {
                var counts: [String: Int] = [:], order: [String] = []
                for f in files {
                    size += f.size
                    duration += f.duration ?? 0
                    if f.isAudio {
                        audioCount += 1
                        let k = f.kind
                        if counts[k] == nil { order.append(k) }
                        counts[k, default: 0] += 1
                        let q = f.qualityScore
                        if q > qualityScore || qualityLabel.isEmpty && q == qualityScore { qualityScore = q; qualityLabel = f.qualityLabel }
                    } else if f.isImage {
                        hasCover = true
                    } else if f.isLyrics {
                        hasLyrics = true
                    }
                }
                kinds = order.enumerated().sorted { (counts[$0.element]!, -$0.offset) > (counts[$1.element]!, -$1.offset) }.map(\.element)
            }
        }

        var size: UInt64 { summary.size }

        static func year(in folder: String) -> Int? {
            let chars = Array(folder.utf8)
            var found: Int?
            var i = 0
            func digit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
            while i + 4 <= chars.count {
                let before = i > 0 ? chars[i - 1] : 32, after = i + 4 < chars.count ? chars[i + 4] : 32
                if chars[i..<i + 4].allSatisfy(digit), !digit(before), !digit(after) {
                    let v = chars[i..<i + 4].reduce(0) { $0 * 10 + Int($1 - 48) }
                    if (1900...2099).contains(v) { found = v; i += 4; continue }
                }
                i += 1
            }
            return found
        }
    }

    /// A user's file list, ready to show: one result group per folder, and
    /// each folder's text (path and file names, lowercased) for the filter.
    /// Built off the main actor when the list arrives.
    struct BrowseList: Sendable {
        let groups: [SearchGroup]
        let haystacks: [String]
        let fileCount: Int

        init(user: String, folders: [SlskFolder]) {
            var groups: [SearchGroup] = [], haystacks: [String] = []
            groups.reserveCapacity(folders.count)
            haystacks.reserveCapacity(folders.count)
            var files = 0
            for folder in folders {
                let g = SearchGroup(user: user, folder: folder.path, files: folder.files, freeSlot: true, speed: 0, queue: 0)
                groups.append(g)
                var text = g.lowerFolder
                for f in folder.files { text += "\n" + f.lowerName }
                haystacks.append(text)
                files += folder.files.count
            }
            self.groups = groups
            self.haystacks = haystacks
            fileCount = files
        }

        /// The folders whose path or file names contain `needle` (case-insensitive).
        func matching(_ needle: String) -> [SearchGroup] {
            let n = needle.trimmingWhitespace.lowercased()
            guard !n.isEmpty else { return groups }
            return groups.indices.filter { haystacks[$0].has(n) }.map { groups[$0] }
        }
    }
}
