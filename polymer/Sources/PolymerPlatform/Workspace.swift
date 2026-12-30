// The user's desktop: show a file in Finder / Explorer / the file manager,
// open a file or folder with its default app, and the system preferences
// that change how the app should look and move. Each has a headless fake.
import PolymerBase
import Synchronization

/// `Platform.workspace`.
public protocol Workspace: Sendable {
    /// Shows the file or folder selected in Finder (macOS), Explorer
    /// (Windows) or the file manager (Linux opens the containing folder).
    @MainActor func reveal(_ path: String)
    /// Opens the file or folder with the app the user chose for it. Returns
    /// false when the OS refused (no such file, no app for it).
    @MainActor @discardableResult func open(_ path: String) -> Bool
    /// Opens a web or app address ("https://…", "spotify:track:…") with the app that handles it.
    @MainActor @discardableResult func openAddress(_ url: String) -> Bool
}

extension Workspace {
    @MainActor @discardableResult public func openAddress(_ url: String) -> Bool { false }
}

/// What a `HeadlessWorkspace` was asked to do.
public enum WorkspaceRequest: Equatable, Hashable, Sendable {
    case reveal(String)
    case open(String)
    case address(String)
}

/// Headless workspace: records requests, opens nothing; `open` succeeds.
public final class HeadlessWorkspace: Workspace {
    private let state = Mutex<[WorkspaceRequest]>([])
    public init() {}

    /// Every request so far, oldest first.
    public var requests: [WorkspaceRequest] { state.withLock { $0 } }

    @MainActor public func reveal(_ path: String) { state.withLock { $0.append(.reveal(path)) } }
    @MainActor @discardableResult public func open(_ path: String) -> Bool {
        state.withLock { $0.append(.open(path)) }
        return true
    }
    @MainActor @discardableResult public func openAddress(_ url: String) -> Bool {
        state.withLock { $0.append(.address(url)) }
        return true
    }
}

// MARK: - System preferences

/// Light or dark, as the OS appearance setting.
public enum ColorScheme: Equatable, Hashable, Sendable {
    case light, dark
}

/// The user's OS-wide display preferences the app follows.
public struct SystemPreferences: Equatable, Hashable, Sendable {
    /// Replace sliding and zooming with fades or nothing.
    public var reduceMotion: Bool
    /// Draw solid backgrounds instead of glass.
    public var reduceTransparency: Bool
    public var colorScheme: ColorScheme

    public init(reduceMotion: Bool = false, reduceTransparency: Bool = false, colorScheme: ColorScheme = .dark) {
        self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
        self.colorScheme = colorScheme
    }

    /// Motion and transparency on, dark: what headless runs see.
    public static let standard = SystemPreferences()
}

/// `Platform.systemPreferences`: the current values and a change handler.
public protocol SystemPreferencesSource: Sendable {
    @MainActor var current: SystemPreferences { get }
    /// Called on the main actor with the new values whenever one changes; nil stops.
    @MainActor func setChangeHandler(_ handler: (@MainActor @Sendable (SystemPreferences) -> Void)?)
}

/// Headless preferences: `.standard` until `set(_:)` changes them (and tells the handler).
public final class HeadlessSystemPreferences: SystemPreferencesSource {
    private struct State {
        var current = SystemPreferences.standard
        var handler: (@MainActor @Sendable (SystemPreferences) -> Void)?
    }
    private let state = Mutex(State())
    public init(_ initial: SystemPreferences = .standard) { state.withLock { $0.current = initial } }

    @MainActor public var current: SystemPreferences { state.withLock { $0.current } }
    public var hasHandler: Bool { state.withLock { $0.handler != nil } }

    @MainActor public func setChangeHandler(_ handler: (@MainActor @Sendable (SystemPreferences) -> Void)?) {
        state.withLock { $0.handler = handler }
    }

    /// Stands in for the user changing a setting.
    @MainActor public func set(_ preferences: SystemPreferences) {
        let handler = state.withLock { s -> (@MainActor @Sendable (SystemPreferences) -> Void)? in
            guard s.current != preferences else { return nil }
            s.current = preferences
            return s.handler
        }
        handler?(preferences)
    }
}
