// Accounts on macOS: secrets in the Keychain (Security), a service's sign-in page in the user's
// browser (AuthenticationServices), and the Music app: its library read with iTunesLibrary,
// its player driven with Apple events. macOS asks the user before the last two.
#if os(macOS)
import AppKit
import AuthenticationServices
import PolymerPlatform
import Security
import Synchronization
import iTunesLibrary

// MARK: - Secrets

/// Generic passwords of the app's own service in the login keychain, readable on this Mac only.
public struct MacSecretStore: SecretStore {
    public init() {}

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Bundle.main.bundleIdentifier ?? "polymer", kSecAttrAccount: name]
    }

    public func secret(named name: String) -> String? {
        var q = query(name), out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult public func setSecret(_ value: String?, named name: String) -> Bool {
        let q = query(name)
        guard let value else {
            let status = SecItemDelete(q as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = [kSecValueData: Data(value.utf8)]
        let status = SecItemUpdate(q as CFDictionary, data as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        let new = q.merging(data) { $1 }.merging([kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Signing in on the web

public struct MacWebSignIn: WebSignIn {
    public init() {}

    @MainActor public func signIn(at url: String, callbackScheme: String) async throws(WebSignInError) -> String {
        guard let page = URL(string: url) else { throw .failed("The sign-in address is not valid") }
        let anchor = Anchor()
        let result: Result<String, WebSignInError> = await withCheckedContinuation { done in
            let session = ASWebAuthenticationSession(url: page, callback: .customScheme(callbackScheme)) { end, error in
                if let end { done.resume(returning: .success(end.absoluteString)); return }
                let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                done.resume(returning: .failure(cancelled ? .cancelled : .failed(error?.localizedDescription ?? "The sign-in page gave no answer")))
            }
            session.presentationContextProvider = anchor
            anchor.session = session
            // A session that cannot start calls its handler with the reason.
            session.start()
        }
        anchor.session = nil
        return try result.get()
    }

    /// Holds the session while its page is open and says which window it belongs to.
    @MainActor private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        var session: ASWebAuthenticationSession?
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}

// MARK: - The Music app

public final class MacSystemMusic: SystemMusic {
    private static let bundle = "com.apple.Music"
    private let reader = Reader()
    @MainActor private static var observer: (any NSObjectProtocol)?
    public init() {}

    public var isAvailable: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) != nil }
    public func library() async throws(SystemMusicError) -> SystemMusicLibrary { try await reader.read() }
    public func artwork(ofSong id: String) async -> [UInt8]? { await reader.artwork(id) }

    /// Music posts this to every app when it plays, pauses or changes song.
    @MainActor public func setChangeHandler(_ handler: (@MainActor @Sendable () -> Void)?) {
        let center = DistributedNotificationCenter.default()
        if let old = Self.observer { center.removeObserver(old); Self.observer = nil }
        guard let handler else { return }
        Self.observer = center.addObserver(forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
    }

    public func perform(_ command: SystemMusicCommand) async throws(SystemMusicError) {
        switch command {
        case .play(let id, let at):
            // The id goes in as an argument, never into the script's text.
            _ = try await run("""
                set t to first track of library playlist 1 whose persistent ID is (item 1 of argv)
                play t once true
                if (item 2 of argv) is not "0" then set player position to ((item 2 of argv) as real)
                """, [id, at < 0.05 ? "0" : Self.number(at)])
        case .pause: _ = try await run("pause")
        case .resume: _ = try await run("play")
        case .seek(let s): _ = try await run("set player position to ((item 1 of argv) as real)", [Self.number(s)])
        case .volume(let v): _ = try await run("set sound volume to ((item 1 of argv) as integer)", ["\(Int((min(max(v, 0), 1) * 100).rounded()))"])
        }
    }

    public func state() async throws(SystemMusicError) -> SystemMusicState {
        // Asking a Music that is not open would open it.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).isEmpty else {
            return SystemMusicState(id: nil, position: 0, isPlaying: false, volume: 1)
        }
        let text = try await run("""
            set v to sound volume
            if player state is stopped then return "stopped||0|" & v
            return (player state as text) & "|" & (persistent ID of current track) & "|" & (((player position) * 1000) as integer) & "|" & v
            """)
        let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { throw SystemMusicError("Music gave an answer i2s does not understand") }
        return SystemMusicState(id: parts[1].isEmpty ? nil : parts[1], position: (Double(parts[2]) ?? 0) / 1000,
                                isPlaying: parts[0] == "playing", volume: (Double(parts[3]) ?? 100) / 100)
    }

    /// Whole and thousandths as "12.345"; AppleScript reads it in the user's own number format.
    private static func number(_ v: Double) -> String {
        String(format: "%.3f", v).replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }

    /// Runs `body` inside `tell application "Music"` in a process of its own: a busy Music never holds up the app's window.
    private func run(_ body: String, _ arguments: [String] = []) async throws(SystemMusicError) -> String {
        let script = "on run argv\ntell application id \"\(Self.bundle)\"\n\(body)\nend tell\nend run"
        let result: Result<String, SystemMusicError> = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Foundation.Process(), out = Pipe(), err = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", script] + arguments
                p.standardOutput = out
                p.standardError = err
                do { try p.run() } catch { done.resume(returning: .failure(SystemMusicError(error.localizedDescription))); return }
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    done.resume(returning: .success(text.trimmingCharacters(in: .whitespacesAndNewlines)))
                } else if problem.contains("-1743") {
                    done.resume(returning: .failure(SystemMusicError("Allow i2s to control Music in System Settings, Privacy & Security, Automation", needsPermission: true)))
                } else if problem.contains("-1728") || problem.contains("-1719") {
                    done.resume(returning: .failure(SystemMusicError("Music no longer has this song")))
                } else {
                    done.resume(returning: .failure(SystemMusicError("Music did not answer")))
                }
            }
        }
        return try result.get()
    }

    /// Reads the library off the main actor and keeps it for covers.
    private actor Reader {
        private var library: ITLibrary?
        private var items: [String: ITLibMediaItem] = [:]

        func read() throws(SystemMusicError) -> SystemMusicLibrary {
            let lib: ITLibrary
            do { lib = try ITLibrary(apiVersion: "1.1") } catch {
                throw SystemMusicError("Allow i2s to read your music library in System Settings, Privacy & Security, Media & Apple Music", needsPermission: true)
            }
            library = lib
            items = [:]
            var songs: [SystemMusicSong] = []
            for m in lib.allMediaItems where m.mediaKind == .kindSong {
                let id = Self.hex(m.persistentID)
                items[id] = m
                var s = SystemMusicSong(id: id)
                s.title = m.title
                s.artist = m.artist?.name ?? ""
                s.album = m.album.title ?? ""
                s.albumArtist = m.album.albumArtist ?? ""
                s.genre = m.genre
                s.composer = m.composer
                s.kind = m.kind ?? ""
                s.trackNumber = m.trackNumber > 0 ? m.trackNumber : nil
                s.discNumber = m.album.discNumber > 0 ? m.album.discNumber : nil
                s.year = m.year > 0 ? m.year : nil
                s.duration = Double(m.totalTime) / 1000
                s.sampleRate = m.sampleRate
                s.plays = m.playCount
                s.added = m.addedDate?.timeIntervalSince1970 ?? 0
                s.lastPlayed = m.lastPlayedDate?.timeIntervalSince1970
                s.hasArtwork = m.hasArtworkAvailable
                s.albumID = Self.hex(m.album.persistentID)
                songs.append(s)
            }
            let playlists = lib.allPlaylists.filter { !$0.isPrimary && $0.isVisible && $0.distinguishedKind == .kindNone && $0.kind != .folder }
                .map { p in SystemMusicPlaylist(id: Self.hex(p.persistentID), name: p.name, songs: p.items.map { Self.hex($0.persistentID) }.filter { items[$0] != nil }) }
            return SystemMusicLibrary(songs: songs, playlists: playlists)
        }

        func artwork(_ id: String) -> [UInt8]? {
            if library == nil { _ = try? read() }
            return items[id]?.artwork?.imageData.map(Array.init)
        }

        /// As Music's scripting writes a persistent ID.
        private static func hex(_ n: NSNumber) -> String {
            let h = String(n.uint64Value, radix: 16, uppercase: true)
            return String(repeating: "0", count: 16 - h.count) + h
        }
    }
}
#endif
