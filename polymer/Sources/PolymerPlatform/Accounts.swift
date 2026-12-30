// What an app needs to stand in front of someone else's music service: a place for secrets, a
// sign-in page in the user's own browser, and the computer's own music app (Music on macOS).
// Each has a headless fake; nothing here runs unless the user connects a service.
import PolymerBase
import Synchronization

// MARK: - Secrets

/// Small secrets (sign-in tokens) kept by the OS, never in the app's own files: the Keychain on macOS.
public protocol SecretStore: Sendable {
    func secret(named name: String) -> String?
    /// Stores `value`, or forgets the secret when nil. False when the OS refused.
    @discardableResult func setSecret(_ value: String?, named name: String) -> Bool
}

/// Headless secrets: in memory, gone with the process.
public final class HeadlessSecretStore: SecretStore {
    private let state = Mutex<[String: String]>([:])
    public init() {}
    public func secret(named name: String) -> String? { state.withLock { $0[name] } }
    @discardableResult public func setSecret(_ value: String?, named name: String) -> Bool {
        state.withLock { $0[name] = value }
        return true
    }
}

// MARK: - Signing in on the web

/// Why a sign-in page gave no answer.
public enum WebSignInError: Error, Equatable, Sendable {
    case cancelled
    case failed(String)
}

/// Shows a service's own sign-in page in the browser the user already trusts, and returns the
/// address it ends on. The app never sees what is typed there.
public protocol WebSignIn: Sendable {
    /// `callbackScheme`: the scheme of the address the service sends the browser to at the end
    /// ("i2s" for "i2s://spotify"); that whole address is returned.
    @MainActor func signIn(at url: String, callbackScheme: String) async throws(WebSignInError) -> String
}

/// Headless sign-in: answers with `answer`, or as if the user had closed the page.
public final class HeadlessWebSignIn: WebSignIn {
    private let state = Mutex<(answer: (@Sendable (String) -> String?)?, pages: [String])>((nil, []))
    public init() {}
    /// The pages asked for so far.
    public var pages: [String] { state.withLock { $0.pages } }
    /// Gives the end address for a page's address; nil cancels.
    public func setAnswer(_ answer: (@Sendable (String) -> String?)?) { state.withLock { $0.answer = answer } }

    @MainActor public func signIn(at url: String, callbackScheme: String) async throws(WebSignInError) -> String {
        let answer = state.withLock { s in s.pages.append(url); return s.answer }
        guard let end = answer?(url) else { throw .cancelled }
        return end
    }
}

// MARK: - The computer's music app

/// A song in the music app's library.
public struct SystemMusicSong: Equatable, Sendable {
    /// The app's own lasting id (Music: the persistent ID, 16 hexadecimal digits).
    public var id: String
    public var title = "", artist = "", album = "", albumArtist = "", genre = "", composer = "", kind = ""
    public var trackNumber: Int?, discNumber: Int?, year: Int?
    /// Seconds.
    public var duration = 0.0
    public var sampleRate = 0, plays = 0
    /// Seconds since 1970.
    public var added = 0.0
    public var lastPlayed: Double?
    public var hasArtwork = false
    /// Songs with the same key share their cover.
    public var albumID = ""
    public init(id: String) { self.id = id }
}

public struct SystemMusicPlaylist: Equatable, Sendable {
    public var id: String, name: String, songs: [String]
    public init(id: String, name: String, songs: [String]) { self.id = id; self.name = name; self.songs = songs }
}

public struct SystemMusicLibrary: Equatable, Sendable {
    public var songs: [SystemMusicSong], playlists: [SystemMusicPlaylist]
    public init(songs: [SystemMusicSong] = [], playlists: [SystemMusicPlaylist] = []) { self.songs = songs; self.playlists = playlists }
}

public enum SystemMusicCommand: Equatable, Sendable {
    /// Plays the song from `at` seconds, then stops: the app asking decides what comes next.
    case play(id: String, at: Double)
    case pause, resume
    case seek(Double)
    /// 0...1.
    case volume(Double)
}

public struct SystemMusicState: Equatable, Sendable {
    public var id: String?, position: Double, isPlaying: Bool, volume: Double
    public init(id: String?, position: Double, isPlaying: Bool, volume: Double) {
        self.id = id; self.position = position; self.isPlaying = isPlaying; self.volume = volume
    }
}

public struct SystemMusicError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    /// The user has not allowed the app to read or control the music app.
    public let needsPermission: Bool
    public init(_ message: String, needsPermission: Bool = false) { self.message = message; self.needsPermission = needsPermission }
    public var description: String { message }
}

/// The music app that comes with the OS, which plays the user's subscription. The OS asks the
/// user the first time an app reads its library or controls it.
public protocol SystemMusic: Sendable {
    var isAvailable: Bool { get }
    func library() async throws(SystemMusicError) -> SystemMusicLibrary
    func artwork(ofSong id: String) async -> [UInt8]?
    func perform(_ command: SystemMusicCommand) async throws(SystemMusicError)
    func state() async throws(SystemMusicError) -> SystemMusicState
    /// Called on the main actor when the app starts, pauses or changes song; nil stops.
    @MainActor func setChangeHandler(_ handler: (@MainActor @Sendable () -> Void)?)
}

/// No music app, until a check gives one: then it records what it is asked and answers from `reported`.
public final class HeadlessSystemMusic: SystemMusic {
    private struct State {
        var library: SystemMusicLibrary?
        var commands: [SystemMusicCommand] = []
        var reported = SystemMusicState(id: nil, position: 0, isPlaying: false, volume: 1)
    }
    private let box = Mutex(State())
    public init(library: SystemMusicLibrary? = nil) { box.withLock { $0.library = library } }

    public var commands: [SystemMusicCommand] { box.withLock { $0.commands } }
    public func report(_ state: SystemMusicState) { box.withLock { $0.reported = state } }

    public var isAvailable: Bool { box.withLock { $0.library != nil } }
    public func library() async throws(SystemMusicError) -> SystemMusicLibrary {
        guard let l = box.withLock({ $0.library }) else { throw SystemMusicError("There is no music app here") }
        return l
    }
    public func artwork(ofSong id: String) async -> [UInt8]? { nil }
    public func perform(_ command: SystemMusicCommand) async throws(SystemMusicError) { box.withLock { $0.commands.append(command) } }
    public func state() async throws(SystemMusicError) -> SystemMusicState { box.withLock { $0.reported } }
    @MainActor public func setChangeHandler(_ handler: (@MainActor @Sendable () -> Void)?) {}
}
