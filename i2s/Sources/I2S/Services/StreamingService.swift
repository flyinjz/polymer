// Streaming services behind i2s: the user's own subscription, with i2s as the window onto it.
//
// One service at a time, never beside the user's files or each other: Spotify's terms do not allow
// its songs next to another service's, mixed with other sound, or with lyrics from elsewhere. So a
// service has a `MusicLibrary` of its own (its folder is `<data>/Services/<name>`; the user's
// library.json is never open while it shows), and the `Player` hands the playing to the service's
// own player through a `RemoteTransport`. i2s never touches the sound: no equalizer, crossfade or
// leveling there, and nothing is recorded or kept.
import Polymer

enum StreamingKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleMusic, spotify
    var id: String { rawValue }

    var name: String {
        switch self {
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        }
    }

    /// Lyrics from a file or LRCLIB may show beside the song (Spotify's terms rule out both).
    var allowsLyrics: Bool { self != .spotify }
    /// Plays may count in the history, the profile and "Play similar songs" (Spotify's terms rule
    /// out working anything out from what is played there).
    var allowsHistory: Bool { self != .spotify }
}

/// Why a service did not do what it was asked, in words for the user.
struct ServiceProblem: Error, Equatable, Sendable {
    enum Kind: Sendable { case signedOut, needsPremium, noPlayer, notAllowed, offline, other }
    var kind = Kind.other
    var message: String
}

/// What the service's player is doing.
struct RemoteState: Equatable, Sendable {
    var uri: String?
    /// The song's name: a service may play the same song under another address.
    var title = ""
    var position = 0.0
    var isPlaying = false
    var volume: Double?
}

/// A service's player, spoken to off the main actor.
protocol RemotePlayer: Sendable {
    /// How many songs it takes at once: more than one plays them without a gap.
    var lookahead: Int { get }
    /// Seconds between looks at it while it plays (it may be paused or skipped from elsewhere).
    var pollSeconds: Double { get }
    func play(_ uris: [String], at seconds: Double) async throws(ServiceProblem)
    func pause() async throws(ServiceProblem)
    func resume() async throws(ServiceProblem)
    func seek(to seconds: Double) async throws(ServiceProblem)
    func setVolume(_ volume: Double) async throws(ServiceProblem)
    /// Nil: nothing can be said (no player is open).
    func state() async throws(ServiceProblem) -> RemoteState?
}

/// Carries the `Player`'s wishes to a `RemotePlayer` in order, one at a time, and reports back
/// what it does. A newer wish takes the place of an older one still waiting: dragging the volume
/// sends the last level, not every one.
@MainActor
final class RemoteTransport {
    enum Command: Equatable, Sendable {
        case play([String], at: Double), pause, resume, seek(Double), volume(Double)
    }

    let service: any RemotePlayer
    /// Told what the player does, never while a wish is still under way.
    var onState: ((RemoteState) -> Void)?
    /// A song could not be played, or the player could not be reached.
    var onProblem: ((ServiceProblem, _ stopped: Bool) -> Void)?
    private(set) var waiting: [Command] = []
    private var worker: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var plays = false

    init(_ service: any RemotePlayer) { self.service = service }

    func send(_ command: Command) {
        switch command {
        case .play:
            plays = true
            waiting.removeAll { if case .volume = $0 { false } else { true } }
        case .pause, .resume:
            plays = command == .resume
            waiting.removeAll { $0 == .pause || $0 == .resume }
        case .seek: waiting.removeAll { if case .seek = $0 { true } else { false } }
        case .volume: waiting.removeAll { if case .volume = $0 { true } else { false } }
        }
        waiting.append(command)
        poll?.cancel()
        guard worker == nil else { return }
        // Holds on to itself until the last wish is out: leaving a service still pauses it.
        worker = Task { await self.work() }
    }

    /// Looks at the player soon, then every `pollSeconds` while it plays.
    func look(after seconds: Double = 0) {
        poll?.cancel()
        poll = Task { [weak self] in
            var wait = seconds
            while !Task.isCancelled {
                if wait > 0 { try? await Task.sleep(for: .milliseconds(Int(wait * 1000))) }
                guard !Task.isCancelled, let self else { return }
                let state = try? await self.service.state()
                guard !Task.isCancelled, self.worker == nil else { return }
                if let state { self.onState?(state) }
                guard self.plays else { return }
                wait = self.service.pollSeconds
            }
        }
    }

    func close() {
        poll?.cancel()
        onState = nil
        onProblem = nil
        plays = false
    }

    private func work() async {
        while !waiting.isEmpty {
            let command = waiting.removeFirst()
            do throws(ServiceProblem) {
                switch command {
                case .play(let uris, let at): try await service.play(uris, at: at)
                case .pause: try await service.pause()
                case .resume: try await service.resume()
                case .seek(let s): try await service.seek(to: s)
                case .volume(let v): try await service.setVolume(v)
                }
            } catch {
                // A pause that finds nothing playing has what it wanted.
                if command == .pause { continue }
                let stopped = switch command { case .play, .resume: true; default: false }
                // Another song was asked for meanwhile: that one matters now.
                if stopped, waiting.contains(where: { if case .play = $0 { true } else { false } }) { continue }
                if stopped { plays = false; waiting.removeAll() }
                onProblem?(error, stopped)
            }
        }
        worker = nil
        if onState != nil { look(after: 1) }                // not once closed
    }
}

/// A service's library as read: its songs, which are liked, its playlists, and where covers are.
struct StreamingLibrary: Sendable {
    var tracks: [MusicTrack] = []
    var playlists: [MusicPlaylist] = []
    /// Where each cover key's picture comes from (an address, or a song's id).
    var covers: [String: String] = [:]
}

extension MusicTrack {
    /// A service's song. Its id is made from its address, so it is the same after every sync.
    static func streamed(_ uri: String, kind: StreamingKind, folder: String, title: String, artist: String, album: String,
                         albumArtist: String = "", duration: Double, coverKey: String? = nil) -> MusicTrack {
        let name = uri.split(separator: ":").last.map(String.init) ?? uri
        // The path names no file: it is where found lyrics are kept (`<path>.lrc`).
        var t = MusicTrack(id: StreamingID.uuid(uri), path: Path.join(folder, "Songs", name), title: title, artist: artist, album: album,
                           albumArtist: albumArtist, trackNumber: nil, discNumber: nil, year: nil, genre: "", duration: duration,
                           format: kind.name, bitDepth: 0, sampleRate: 44_100, channels: 2, frames: Int(duration * 44_100), size: 0,
                           modified: 0, added: Date(timeIntervalSince1970: 0), plays: 0, lastPlayed: nil, liked: false, coverKey: coverKey)
        t.uri = uri
        return t
    }
}

enum StreamingID {
    /// A lasting id for an address: the first 16 bytes of its SHA-256, marked as a version 8 UUID.
    static func uuid(_ text: String) -> UUID {
        var b = Array(SHA256.hash(Array(text.utf8)).prefix(16))
        b[6] = b[6] & 0x0F | 0x80
        b[8] = b[8] & 0x3F | 0x80
        let h = Array(Hex.string(b))
        let parts = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(h[$0]) }
        return UUID(uuidString: parts.joined(separator: "-"))!
    }

    static func cover(_ source: String) -> String { "cover_" + Hex.string(Array(SHA256.hash(Array(source.utf8)).prefix(12))) }
}
