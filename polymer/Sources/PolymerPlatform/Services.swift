// OS services a desktop app needs beyond files, windows and audio: standard
// folders, file dialogs, media keys and now-playing, the system menu, local
// notifications and sleep prevention. Standard library only. Each service
// has a deterministic headless fake, installed by default, so checks and
// headless tools never touch the real OS; backends install real ones with
// `Platform.installServices(...)`.
import PolymerBase
import Synchronization

// MARK: - App paths

/// The per-user folders an app stores things in. Paths use '/' on every OS.
/// These are the OS roots, not app folders: put app files under
/// `Path.join(Platform.paths.appData, "<app name>")`.
public struct AppPaths: Equatable, Hashable, Sendable {
    /// Settings, libraries, databases (macOS `~/Library/Application Support`,
    /// Windows `%APPDATA%`, Linux `$XDG_DATA_HOME`).
    public var appData: String
    /// Disposable data: artwork thumbnails, waveforms (`~/Library/Caches`,
    /// `%LOCALAPPDATA%`, `$XDG_CACHE_HOME`).
    public var cache: String
    /// The user's music folder.
    public var music: String
    /// The user's documents folder.
    public var documents: String
    /// Scratch space that may vanish between runs.
    public var temp: String
    /// OS system fallback font paths (CJK, Cyrillic, symbols) for glyphs absent from bundled faces.
    /// Empty in headless mode so headless checks remain deterministic across OSes.
    public var fallbackFontPaths: [String]

    public init(
        appData: String,
        cache: String,
        music: String,
        documents: String,
        temp: String,
        fallbackFontPaths: [String] = []
    ) {
        self.appData = appData
        self.cache = cache
        self.music = music
        self.documents = documents
        self.temp = temp
        self.fallbackFontPaths = fallbackFontPaths
    }

    /// Fixed folders under `/headless`, used until a backend installs real ones.
    public static let headless = AppPaths(
        appData: "/headless/AppData",
        cache: "/headless/Cache",
        music: "/headless/Music",
        documents: "/headless/Documents",
        temp: "/headless/Temp"
    )
}

// MARK: - File dialogs

/// A named group of file extensions a dialog offers ("Audio": flac, mp3, ...).
public struct FileTypeFilter: Equatable, Hashable, Sendable {
    public var name: String
    /// Extensions without the dot, lowercase. Empty means any file.
    public var extensions: [String]
    public init(_ name: String, extensions: [String]) {
        self.name = name
        self.extensions = extensions
    }
}

/// What an open, folder or save dialog shows. Unused fields are ignored by
/// the dialogs they do not apply to.
public struct FileDialogOptions: Equatable, Hashable, Sendable {
    public var title: String
    /// Folder the dialog starts in; nil lets the OS choose (usually the last one used).
    public var directory: String?
    public var filters: [FileTypeFilter]
    /// Open dialogs only: allow picking several files.
    public var allowsMultipleSelection: Bool
    /// Save dialogs only: the file name filled in.
    public var suggestedName: String

    public init(
        title: String = "",
        directory: String? = nil,
        filters: [FileTypeFilter] = [],
        allowsMultipleSelection: Bool = false,
        suggestedName: String = ""
    ) {
        self.title = title
        self.directory = directory
        self.filters = filters
        self.allowsMultipleSelection = allowsMultipleSelection
        self.suggestedName = suggestedName
    }
}

/// Native open, open-folder and save dialogs. Each calls `completion` once on
/// the main actor with the chosen paths ('/' separators): an empty array or
/// nil when the user cancelled.
public protocol FileDialogs: Sendable {
    @MainActor func openFiles(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable ([String]) -> Void)
    @MainActor func openFolder(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void)
    @MainActor func saveFile(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void)
}

/// Which dialog a request asked for.
public enum FileDialogKind: String, Equatable, Hashable, Sendable {
    case openFiles, openFolder, saveFile
}

/// Headless dialogs: nothing is shown. Each request is recorded and answered
/// at once with the next queued answer (`respond(with:)`), or as cancelled.
public final class HeadlessFileDialogs: FileDialogs {
    private struct State {
        var answers: [[String]] = []
        var requests: [(FileDialogKind, FileDialogOptions)] = []
    }
    private let state = Mutex(State())

    public init() {}

    /// Queues the paths the next dialog returns (empty = cancel).
    public func respond(with paths: [String]) {
        state.withLock { $0.answers.append(paths) }
    }

    /// Every request so far, oldest first.
    public var requests: [(kind: FileDialogKind, options: FileDialogOptions)] {
        state.withLock { $0.requests.map { (kind: $0.0, options: $0.1) } }
    }

    private func next(_ kind: FileDialogKind, _ options: FileDialogOptions) -> [String] {
        state.withLock { s in
            s.requests.append((kind, options))
            return s.answers.isEmpty ? [] : s.answers.removeFirst()
        }
    }

    @MainActor public func openFiles(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable ([String]) -> Void) {
        let paths = next(.openFiles, options)
        completion(options.allowsMultipleSelection ? paths : Array(paths.prefix(1)))
    }

    @MainActor public func openFolder(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        completion(next(.openFolder, options).first)
    }

    @MainActor public func saveFile(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        completion(next(.saveFile, options).first)
    }
}

// MARK: - Media controls

/// A request from the media keys, headset buttons, the lock screen or the
/// OS now-playing widget.
public enum MediaCommand: Equatable, Hashable, Sendable {
    case playPause
    case play
    case pause
    case stop
    case next
    case previous
    /// Jump to a position, in seconds.
    case seek(to: Double)
}

/// Encoded cover art (PNG or JPEG bytes, as found in the file's tags).
public struct NowPlayingArtwork: Equatable, Hashable, Sendable {
    public var bytes: [UInt8]
    public init(bytes: [UInt8]) { self.bytes = bytes }
}

/// What the OS shows as playing: Control Center on macOS, the media overlay
/// on Windows.
public struct NowPlaying: Equatable, Hashable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    /// Track length in seconds; nil when unknown (streams).
    public var duration: Double?
    /// Playback position in seconds at the moment this is published.
    public var position: Double
    public var isPlaying: Bool
    public var artwork: NowPlayingArtwork?

    public init(
        title: String,
        artist: String = "",
        album: String = "",
        duration: Double? = nil,
        position: Double = 0,
        isPlaying: Bool = false,
        artwork: NowPlayingArtwork? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.position = position
        self.isPlaying = isPlaying
        self.artwork = artwork
    }
}

/// Media keys in, now-playing information out. Publish again on play, pause,
/// seek and track change (not every frame: the OS extrapolates the position
/// while `isPlaying`).
public protocol MediaControls: Sendable {
    /// Called on the main actor for each media command; nil stops listening
    /// (and releases the media keys to other apps).
    @MainActor func setHandler(_ handler: (@MainActor @Sendable (MediaCommand) -> Void)?)
    /// Shows `info` as now playing; nil clears it.
    @MainActor func publish(_ info: NowPlaying?)
}

/// Headless media controls: records what was published; `simulate(_:)`
/// stands in for a key press.
public final class HeadlessMediaControls: MediaControls {
    private struct State {
        var handler: (@MainActor @Sendable (MediaCommand) -> Void)?
        var nowPlaying: NowPlaying?
        var publishCount = 0
    }
    private let state = Mutex(State())

    public init() {}

    public var nowPlaying: NowPlaying? { state.withLock { $0.nowPlaying } }
    public var publishCount: Int { state.withLock { $0.publishCount } }
    public var hasHandler: Bool { state.withLock { $0.handler != nil } }

    @MainActor public func setHandler(_ handler: (@MainActor @Sendable (MediaCommand) -> Void)?) {
        state.withLock { $0.handler = handler }
    }

    @MainActor public func publish(_ info: NowPlaying?) {
        state.withLock { $0.nowPlaying = info; $0.publishCount += 1 }
    }

    /// Delivers `command` as the OS would. Returns false when nothing listens.
    @MainActor @discardableResult
    public func simulate(_ command: MediaCommand) -> Bool {
        guard let handler = state.withLock({ $0.handler }) else { return false }
        handler(command)
        return true
    }
}

// MARK: - System menu

/// A keyboard shortcut shown next to a system menu item. `key` is a single
/// lowercase character, or one of: up, down, left, right, delete,
/// deleteforward, home, end, pageup, pagedown, clear, escape, tab, space, return.
public struct SystemMenuShortcut: Equatable, Hashable, Sendable {
    public var key: String
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(key: String, command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }
}

/// One entry of a system menu.
public enum SystemMenuItem: Equatable, Hashable, Sendable {
    /// Runs the command with `id` through the handler given to `SystemMenu.update`.
    case command(id: String, title: String, shortcut: SystemMenuShortcut?)
    case separator
    case submenu(title: String, items: [SystemMenuItem])
}

/// One top-level menu of the menu bar ("File", "Playback").
public struct SystemMenuGroup: Equatable, Hashable, Sendable {
    public var title: String
    public var items: [SystemMenuItem]
    public init(title: String, items: [SystemMenuItem]) {
        self.title = title
        self.items = items
    }
}

/// Everything the OS shows as the app's menus, built from the app's commands
/// (`CommandRegistry.systemMenuDescription`), never from OS types.
public struct SystemMenuDescription: Equatable, Hashable, Sendable {
    /// Shown in the macOS app menu ("Quit i2s") and as the tray tooltip.
    public var appName: String
    /// macOS: the menu bar after the app menu. Windows: not shown (the app
    /// draws its own menus).
    public var menuBar: [SystemMenuGroup]
    /// macOS: the Dock icon menu. Windows: the tray icon menu.
    public var quickActions: [SystemMenuItem]

    public init(appName: String, menuBar: [SystemMenuGroup] = [], quickActions: [SystemMenuItem] = []) {
        self.appName = appName
        self.menuBar = menuBar
        self.quickActions = quickActions
    }
}

/// Live state of one command, asked for when a menu opens.
public struct SystemMenuItemState: Equatable, Hashable, Sendable {
    public var isEnabled: Bool
    /// nil: no check mark column.
    public var isChecked: Bool?
    public init(isEnabled: Bool = true, isChecked: Bool? = nil) {
        self.isEnabled = isEnabled
        self.isChecked = isChecked
    }
}

/// Answers system menu clicks and asks for item states when a menu opens,
/// so enabled and checked states are always current without rebuilding menus.
public struct SystemMenuHandler: Sendable {
    public var perform: @MainActor @Sendable (String) -> Void
    public var state: @MainActor @Sendable (String) -> SystemMenuItemState

    public init(
        perform: @escaping @MainActor @Sendable (String) -> Void,
        state: @escaping @MainActor @Sendable (String) -> SystemMenuItemState = { _ in SystemMenuItemState() }
    ) {
        self.perform = perform
        self.state = state
    }
}

/// The app's menu bar (macOS) and Dock or tray menu. Call `update` when the
/// set of commands changes; states are asked for through the handler.
public protocol SystemMenu: Sendable {
    @MainActor func update(_ description: SystemMenuDescription, handler: SystemMenuHandler)
}

/// Headless system menu: keeps the last description; `click(_:)` stands in
/// for choosing an item.
public final class HeadlessSystemMenu: SystemMenu {
    private struct State {
        var description: SystemMenuDescription?
        var handler: SystemMenuHandler?
        var updateCount = 0
    }
    private let state = Mutex(State())

    public init() {}

    /// The description last passed to `update`.
    public var current: SystemMenuDescription? { state.withLock { $0.description } }
    public var updateCount: Int { state.withLock { $0.updateCount } }

    @MainActor public func update(_ description: SystemMenuDescription, handler: SystemMenuHandler) {
        state.withLock { $0.description = description; $0.handler = handler; $0.updateCount += 1 }
    }

    /// Chooses the item with `id` if it is shown and enabled; returns whether it ran.
    @MainActor @discardableResult
    public func click(_ id: String) -> Bool {
        let (desc, handler) = state.withLock { ($0.description, $0.handler) }
        guard let desc, let handler else { return false }
        func contains(_ items: [SystemMenuItem]) -> Bool {
            items.contains { item in
                switch item {
                case .command(let i, _, _): return i == id
                case .separator: return false
                case .submenu(_, let sub): return contains(sub)
                }
            }
        }
        guard desc.menuBar.contains(where: { contains($0.items) }) || contains(desc.quickActions),
              handler.state(id).isEnabled else { return false }
        handler.perform(id)
        return true
    }
}

// MARK: - Notifications

/// A local notification. Posting another with the same `id` replaces it.
public struct LocalNotification: Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public init(id: String, title: String, body: String = "") {
        self.id = id
        self.title = title
        self.body = body
    }
}

/// Local notifications only: nothing goes over the network.
public protocol Notifications: Sendable {
    /// Asks the user once (macOS); calls back on the main actor with whether posting is allowed.
    @MainActor func requestAuthorization(_ completion: @escaping @MainActor @Sendable (Bool) -> Void)
    @MainActor func post(_ notification: LocalNotification)
    @MainActor func remove(id: String)
}

/// Headless notifications: kept in a list, never shown.
public final class HeadlessNotifications: Notifications {
    private let state = Mutex<[LocalNotification]>([])
    public init() {}

    /// Notifications currently posted, oldest first.
    public var posted: [LocalNotification] { state.withLock { $0 } }

    @MainActor public func requestAuthorization(_ completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        completion(true)
    }

    @MainActor public func post(_ notification: LocalNotification) {
        state.withLock { list in
            list.removeAll { $0.id == notification.id }
            list.append(notification)
        }
    }

    @MainActor public func remove(id: String) {
        state.withLock { $0.removeAll { $0.id == id } }
    }
}

// MARK: - Power

/// Keeps the computer awake (the display may still sleep), for example while
/// music plays. Setting the same value again does nothing.
public protocol PowerAssertion: Sendable {
    @MainActor var isPreventingSleep: Bool { get }
    /// `reason` is shown by the OS (macOS `pmset -g assertions`, Windows `powercfg /requests`).
    @MainActor func preventSleep(_ prevent: Bool, reason: String)
}

/// Headless power assertion: records changes, never touches the OS.
public final class HeadlessPowerAssertion: PowerAssertion {
    private struct State {
        var on = false
        var reason = ""
        var changes = 0
    }
    private let state = Mutex(State())
    public init() {}

    public var reason: String { state.withLock { $0.reason } }
    /// How many times the state actually flipped.
    public var changeCount: Int { state.withLock { $0.changes } }

    @MainActor public var isPreventingSleep: Bool { state.withLock { $0.on } }

    @MainActor public func preventSleep(_ prevent: Bool, reason: String) {
        state.withLock { s in
            guard s.on != prevent else { return }
            s.on = prevent
            s.reason = prevent ? reason : ""
            s.changes += 1
        }
    }
}

// MARK: - Registry

// MARK: - HTTP Client (explicit user-requested lookups only; headless fake never touches the network)

public struct HTTPError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public struct HTTPResponse: Equatable, Sendable {
    public let status: Int
    public let body: [UInt8]
    /// Header fields by lowercase name.
    public let headers: [String: String]
    public init(status: Int, body: [UInt8], headers: [String: String] = [:]) { self.status = status; self.body = body; self.headers = headers }
}

public protocol HTTPClient: Sendable {
    func get(_ url: String, headers: [String: String]) async throws(HTTPError) -> HTTPResponse
    /// Any method ("POST", "PUT", "DELETE"), with a body.
    func send(_ method: String, _ url: String, headers: [String: String], body: [UInt8]) async throws(HTTPError) -> HTTPResponse
}

extension HTTPClient {
    public func get(_ url: String) async throws(HTTPError) -> HTTPResponse {
        try await get(url, headers: [:])
    }
}

/// Headless fake HTTP client: never performs network I/O; tests may register stub responses.
public final class HeadlessHTTPClient: HTTPClient, @unchecked Sendable {
    public struct Request: Equatable, Sendable { public var method: String, url: String, headers: [String: String], body: [UInt8] }
    private let stubs = Mutex<[String: HTTPResponse]>([:])
    private let log = Mutex<[Request]>([])
    public init() {}
    /// What was sent with `send`, oldest first.
    public var sent: [Request] { log.withLock { $0 } }
    /// A stub for one method; `stub(_:response:)` answers `get`.
    public func stub(_ method: String, _ url: String, response: HTTPResponse) { stubs.withLock { $0[method + " " + url] = response } }
    public func send(_ method: String, _ url: String, headers: [String: String], body: [UInt8]) async throws(HTTPError) -> HTTPResponse {
        log.withLock { $0.append(Request(method: method, url: url, headers: headers, body: body)) }
        if let r = stubs.withLock({ $0[method + " " + url] }) { return r }
        throw HTTPError("Headless HTTP client has no stub for \(method) \(url)")
    }
    public func stub(_ url: String, response: HTTPResponse) { stubs.withLock { $0[url] = response } }
    public func get(_ url: String, headers: [String: String]) async throws(HTTPError) -> HTTPResponse {
        if let r = stubs.withLock({ $0[url] }) { return r }
        throw HTTPError("Headless HTTP client has no stub for \(url)")
    }
}

/// Holds the installed services; headless fakes until a backend installs real ones.
public enum PlatformServices {
    struct Storage: Sendable {
        var paths: AppPaths = .headless
        var fileDialogs: any FileDialogs = HeadlessFileDialogs()
        var mediaControls: any MediaControls = HeadlessMediaControls()
        var systemMenu: any SystemMenu = HeadlessSystemMenu()
        var notifications: any Notifications = HeadlessNotifications()
        var power: any PowerAssertion = HeadlessPowerAssertion()
        var workspace: any Workspace = HeadlessWorkspace()
        var fileWatcher: any FileWatcher = HeadlessFileWatcher()
        var clock: any PlatformClock = ManualClock()
        var systemPreferences: any SystemPreferencesSource = HeadlessSystemPreferences()
        var operatingSystem: OperatingSystem = .headless
        var resourcesPath = "/headless/Resources"
        var http: any HTTPClient = HeadlessHTTPClient()
        var parallel: any ParallelWork = SerialWork()
        var secrets: any SecretStore = HeadlessSecretStore()
        var webSignIn: any WebSignIn = HeadlessWebSignIn()
        var systemMusic: any SystemMusic = HeadlessSystemMusic()
    }
    static let storage = Mutex(Storage())
}

extension Platform {
    public static var paths: AppPaths { PlatformServices.storage.withLock { $0.paths } }
    public static var fileDialogs: any FileDialogs { PlatformServices.storage.withLock { $0.fileDialogs } }
    public static var mediaControls: any MediaControls { PlatformServices.storage.withLock { $0.mediaControls } }
    public static var systemMenu: any SystemMenu { PlatformServices.storage.withLock { $0.systemMenu } }
    public static var notifications: any Notifications { PlatformServices.storage.withLock { $0.notifications } }
    public static var power: any PowerAssertion { PlatformServices.storage.withLock { $0.power } }
    public static var workspace: any Workspace { PlatformServices.storage.withLock { $0.workspace } }
    public static var fileWatcher: any FileWatcher { PlatformServices.storage.withLock { $0.fileWatcher } }
    public static var clock: any PlatformClock { PlatformServices.storage.withLock { $0.clock } }
    public static var systemPreferences: any SystemPreferencesSource { PlatformServices.storage.withLock { $0.systemPreferences } }
    public static var operatingSystem: OperatingSystem { PlatformServices.storage.withLock { $0.operatingSystem } }
    /// The folder the app's resources are in (see `ResourceLocator.resolve`).
    public static var resourcesPath: String { PlatformServices.storage.withLock { $0.resourcesPath } }
    /// On-demand HTTP client (headless fake in tests; native TLS client on desktop).
    public static var http: any HTTPClient { PlatformServices.storage.withLock { $0.http } }
    /// The OS's thread pool, for work that splits into independent pieces (drawing a frame's strips).
    public static var parallel: any ParallelWork { PlatformServices.storage.withLock { $0.parallel } }

    /// Sign-in tokens, kept by the OS (the Keychain on macOS).
    public static var secrets: any SecretStore { PlatformServices.storage.withLock { $0.secrets } }
    /// A service's sign-in page in the user's browser.
    public static var webSignIn: any WebSignIn { PlatformServices.storage.withLock { $0.webSignIn } }
    /// The OS's own music app; `isAvailable` is false where there is none.
    public static var systemMusic: any SystemMusic { PlatformServices.storage.withLock { $0.systemMusic } }

    /// Path of the resource `name` ('/'-separated, relative to `resourcesPath`),
    /// or nil when it is not there.
    public static func resource(named name: String) -> String? {
        let path = Path.join(resourcesPath, name)
        return files.exists(path) ? path : nil
    }

    /// Installs OS services. Passing nil leaves the current (or headless) one in place.
    public static func installServices(
        paths: AppPaths? = nil,
        fileDialogs: (any FileDialogs)? = nil,
        mediaControls: (any MediaControls)? = nil,
        systemMenu: (any SystemMenu)? = nil,
        notifications: (any Notifications)? = nil,
        power: (any PowerAssertion)? = nil,
        workspace: (any Workspace)? = nil,
        fileWatcher: (any FileWatcher)? = nil,
        clock: (any PlatformClock)? = nil,
        systemPreferences: (any SystemPreferencesSource)? = nil,
        operatingSystem: OperatingSystem? = nil,
        resourcesPath: String? = nil,
        http: (any HTTPClient)? = nil,
        parallel: (any ParallelWork)? = nil,
        secrets: (any SecretStore)? = nil,
        webSignIn: (any WebSignIn)? = nil,
        systemMusic: (any SystemMusic)? = nil
    ) {
        PlatformServices.storage.withLock { s in
            if let paths { s.paths = paths }
            if let fileDialogs { s.fileDialogs = fileDialogs }
            if let mediaControls { s.mediaControls = mediaControls }
            if let systemMenu { s.systemMenu = systemMenu }
            if let notifications { s.notifications = notifications }
            if let power { s.power = power }
            if let workspace { s.workspace = workspace }
            if let fileWatcher { s.fileWatcher = fileWatcher }
            if let clock { s.clock = clock }
            if let systemPreferences { s.systemPreferences = systemPreferences }
            if let operatingSystem { s.operatingSystem = operatingSystem }
            if let resourcesPath { s.resourcesPath = resourcesPath }
            if let http { s.http = http }
            if let parallel { s.parallel = parallel }
            if let secrets { s.secrets = secrets }
            if let webSignIn { s.webSignIn = webSignIn }
            if let systemMusic { s.systemMusic = systemMusic }
        }
    }
}
