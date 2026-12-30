// Spotify through its Web API (developer.spotify.com, read 2026-12-30): signing in with PKCE in the
// user's browser, their library, and their Spotify app as the player (Spotify Connect; Premium).
// i2s ships no client ID: Spotify allows a registered app its owner and five more people, so each
// user registers their own (free) and pastes its ID in Settings. An ID is not a secret; the
// sign-in tokens are, and stay in the Keychain.
import Polymer

actor SpotifyAccount {
    static let callback = "i2s://spotify", scheme = "i2s", secretName = "spotify"
    static let scopes = ["user-library-read", "user-library-modify", "playlist-read-private", "playlist-read-collaborative",
                         "user-read-playback-state", "user-modify-playback-state"]
    static let api = "https://api.spotify.com/v1", tokenURL = "https://accounts.spotify.com/api/token"

    /// What the Keychain holds.
    struct Token: Codable, Equatable, Sendable {
        var client: String, access: String, refresh: String
        /// Seconds since 1970.
        var expires: Double
    }

    let client: String
    private let http: any HTTPClient, secrets: any SecretStore
    private var token: Token?
    private var forgotten = false
    /// One renewal at a time: each may end the refresh token before it.
    private var renewing: Task<Result<Token, ServiceProblem>, Never>?

    init(client: String, http: any HTTPClient = Platform.http, secrets: any SecretStore = Platform.secrets) {
        self.client = client; self.http = http; self.secrets = secrets
        token = Self.saved(in: secrets, client: client)
    }

    static func saved(in secrets: any SecretStore, client: String) -> Token? {
        guard let text = secrets.secret(named: secretName), let t = try? JSONDecoder().decode(Token.self, from: Array(text.utf8)) else { return nil }
        return t.client == client ? t : nil
    }

    // MARK: Signing in

    /// The secret for one sign-in and the page that starts it.
    struct Attempt: Sendable {
        let verifier: String, state: String, page: String

        init(client: String, verifier: String = Self.random(64), state: String = Self.random(24)) {
            self.verifier = verifier; self.state = state
            page = "https://accounts.spotify.com/authorize?" + SpotifyAccount.form([
                ("client_id", client), ("response_type", "code"), ("redirect_uri", SpotifyAccount.callback), ("state", state),
                ("scope", SpotifyAccount.scopes.joined(separator: " ")), ("code_challenge_method", "S256"),
                ("code_challenge", Self.challenge(verifier)),
            ])
        }

        static func random(_ count: Int) -> String {
            let set = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            var system = SystemRandomNumberGenerator()
            return String((0..<count).map { _ in set.randomElement(using: &system)! })
        }

        static func challenge(_ verifier: String) -> String {
            String(Base64.encode(Array(SHA256.hash(Array(verifier.utf8)))).compactMap { $0 == "+" ? "-" : $0 == "/" ? "_" : $0 == "=" ? nil : $0 })
        }

        /// The code in the address the browser ended on, if it answers this attempt.
        func code(in address: String) throws(ServiceProblem) -> String {
            var fields: [String: String] = [:]
            for pair in (address.split(separator: "?", maxSplits: 1).dropFirst().first ?? "").split(separator: "#")[0...].first?.split(separator: "&") ?? [] {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { fields[kv[0]] = kv[1] }
            }
            guard fields["state"] == state else { throw ServiceProblem(message: "The answer from Spotify does not belong to this sign-in. Try again.") }
            guard let code = fields["code"], !code.isEmpty else {
                throw ServiceProblem(kind: .signedOut, message: fields["error"] == "access_denied" ? "Spotify was not connected" : "Spotify refused the sign-in")
            }
            return code
        }
    }

    /// Swaps the code for tokens and keeps them.
    func finish(_ attempt: Attempt, address: String) async throws(ServiceProblem) {
        let code = try attempt.code(in: address)
        // The code arrives percent-encoded and goes on as it came.
        let body = Self.form([("grant_type", "authorization_code"), ("redirect_uri", Self.callback), ("client_id", client),
                              ("code_verifier", attempt.verifier)]) + "&code=" + code
        keep(try await tokens(body, old: nil))
    }

    /// Signs out for good: a sign-in or renewal still under way keeps nothing (connecting again makes a new account).
    func forget() {
        forgotten = true
        signOut()
    }

    func signOut() {
        token = nil
        secrets.setSecret(nil, named: Self.secretName)
    }

    var isSignedIn: Bool { token != nil }

    private func keep(_ t: Token) {
        guard !forgotten else { return }
        token = t
        if let bytes = try? JSONEncoder().encode(t) { secrets.setSecret(String(decoding: bytes, as: UTF8.self), named: Self.secretName) }
    }

    private func tokens(_ body: String, old: Token?) async throws(ServiceProblem) -> Token {
        let r: HTTPResponse
        do { r = try await http.send("POST", Self.tokenURL, headers: ["Content-Type": "application/x-www-form-urlencoded"], body: Array(body.utf8)) } catch {
            throw ServiceProblem(kind: .offline, message: "Spotify cannot be reached")
        }
        let json = try? JSON.parse(r.body)
        guard r.status == 200, let access = json?["access_token"]?.string, let refresh = json?["refresh_token"]?.string ?? old?.refresh else {
            switch json?["error"]?.string {
            case "invalid_grant": throw ServiceProblem(kind: .signedOut, message: "Sign in to Spotify again")
            case "invalid_client": throw ServiceProblem(message: "Spotify does not know this client ID")
            default: throw ServiceProblem(kind: .offline, message: "Spotify cannot be reached")
            }
        }
        return Token(client: client, access: access, refresh: refresh, expires: Platform.clock.wallTime + (json?["expires_in"]?.double ?? 3600))
    }

    private func access(renew: Bool = false) async throws(ServiceProblem) -> String {
        guard let t = token else { throw ServiceProblem(kind: .signedOut, message: "Sign in to Spotify first") }
        if !renew, t.expires - 60 > Platform.clock.wallTime { return t.access }
        let task = renewing ?? Task { () -> Result<Token, ServiceProblem> in
            do throws(ServiceProblem) {
                return .success(try await tokens(Self.form([("grant_type", "refresh_token"), ("refresh_token", t.refresh), ("client_id", client)]), old: t))
            } catch { return .failure(error) }
        }
        renewing = task
        let result = await task.value
        // Only the first one waiting keeps the outcome; the rest read it.
        if renewing == task {
            renewing = nil
            switch result {
            case .success(let new): if token != nil { keep(new) }
            case .failure(let p): if p.kind == .signedOut { signOut() }
            }
        }
        return try result.get().access
    }

    // MARK: Asking

    /// One request; nil when the answer has no content. `path` starts at "/", or is a `next` address of the API's own.
    @discardableResult
    func ask(_ method: String = "GET", _ path: String, _ query: [(String, String)] = [], body: JSON? = nil) async throws(ServiceProblem) -> JSON? {
        // The token goes to Spotify's API and nowhere else, whatever an answer says comes next.
        guard path.hasPrefix("/") || path.hasPrefix(Self.api + "/") else { throw ServiceProblem(message: "Spotify gave an address i2s does not trust") }
        let url = (path.hasPrefix("/") ? Self.api + path : path) + (query.isEmpty ? "" : "?" + Self.form(query))
        var renewed = false, waited = 0
        while true {
            var headers = ["Authorization": "Bearer " + (try await access(renew: renewed))]
            if body != nil { headers["Content-Type"] = "application/json" }
            let r: HTTPResponse
            do {
                r = method == "GET" ? try await http.get(url, headers: headers)
                    : try await http.send(method, url, headers: headers, body: body.map { Array($0.serialized.utf8) } ?? [])
            } catch { throw ServiceProblem(kind: .offline, message: "Spotify cannot be reached") }
            let json = r.body.isEmpty ? nil : try? JSON.parse(r.body)
            let error = json?["error"], reason = error?["reason"]?.string ?? ""
            switch r.status {
            case 200..<300: return json
            case 401 where !renewed: renewed = true
            case 401: throw ServiceProblem(kind: .signedOut, message: "Sign in to Spotify again")
            case 429 where reason == "QUOTA_EXCEEDED": throw ServiceProblem(message: "Your Spotify app has used up its requests for now. Try again later.")
            case 429 where waited < 3:
                waited += 1
                try? await Platform.clock.sleep(for: .seconds(min(30, max(1, Int(r.headers["retry-after"] ?? "") ?? 2))))
                if Task.isCancelled { throw ServiceProblem(message: "Stopped") }
            case 429: throw ServiceProblem(message: "Spotify is asking i2s to slow down. Try again in a minute.")
            case 403 where reason == "PREMIUM_REQUIRED": throw ServiceProblem(kind: .needsPremium, message: "Playing from i2s needs Spotify Premium")
            case 403: throw ServiceProblem(kind: .notAllowed, message: error?["message"]?.string ?? "Spotify does not allow this")
            case 404 where reason == "NO_ACTIVE_DEVICE": throw ServiceProblem(kind: .noPlayer, message: "Open Spotify on this computer to play")
            case 500...: throw ServiceProblem(kind: .offline, message: "Spotify is having trouble. Try again in a moment.")
            default: throw ServiceProblem(message: error?["message"]?.string ?? "Spotify answered with an error (\(r.status))")
            }
        }
    }

    /// Every item of a list the API gives page by page.
    func all(_ path: String, _ query: [(String, String)] = [], progress: (@Sendable (Int) -> Void)? = nil) async throws(ServiceProblem) -> [JSON] {
        var out: [JSON] = [], page = try await ask("GET", path, query)
        while let p = page {
            out += p["items"]?.array ?? []
            progress?(out.count)
            guard let next = p["next"]?.string, !Task.isCancelled else { break }
            page = try await ask("GET", next)
        }
        return out
    }

    static func form(_ fields: [(String, String)]) -> String {
        fields.map { OnlineLookup.urlEncode($0.0) + "=" + OnlineLookup.urlEncode($0.1) }.joined(separator: "&")
    }
}

// MARK: - The library

enum SpotifyLibrary {
    /// Liked songs, saved albums and the playlists Spotify lets this account read.
    static func read(_ account: SpotifyAccount, folder: String, progress: (@Sendable (Int) -> Void)? = nil) async throws(ServiceProblem) -> StreamingLibrary {
        var b = Builder(folder: folder)
        let page = [("limit", "50")]
        for item in try await account.all("/me/tracks", page, progress: progress) {
            b.add(item["track"] ?? item["item"], added: item["added_at"]?.string, liked: true)
        }
        for item in try await account.all("/me/albums", page) {
            guard let album = item["album"] else { continue }
            var songs = album["tracks"]?["items"]?.array ?? []
            if let next = album["tracks"]?["next"]?.string { songs += try await account.all(next) }
            for s in songs { b.add(s, album: album, added: item["added_at"]?.string) }
            progress?(b.tracks.count)
        }
        for p in try await account.all("/me/playlists", page) {
            guard let id = p["id"]?.string, let name = p["name"]?.string else { continue }
            let items: [JSON]
            do throws(ServiceProblem) { items = try await account.all("/playlists/\(id)/items", page) } catch {
                // Someone else's playlist: Spotify shows its name and not its songs.
                if error.kind == .notAllowed { continue }
                throw error
            }
            let ids = items.compactMap { b.add($0["item"] ?? $0["track"], added: $0["added_at"]?.string) }
            b.playlists.append(MusicPlaylist(id: StreamingID.uuid("spotify:playlist:" + id), name: name, trackIDs: ids))
            progress?(b.tracks.count)
        }
        return b.library
    }

    struct Builder {
        let folder: String
        private(set) var tracks: [MusicTrack] = []
        private var index: [String: Int] = [:]
        private var covers: [String: String] = [:]
        var playlists: [MusicPlaylist] = []
        var library: StreamingLibrary { StreamingLibrary(tracks: tracks, playlists: playlists, covers: covers) }

        init(folder: String) { self.folder = folder }

        /// Adds a song once and returns its id; nil for podcasts, local files and songs gone from Spotify.
        @discardableResult
        mutating func add(_ song: JSON?, album given: JSON? = nil, added: String? = nil, liked: Bool = false) -> UUID? {
            guard let song, let uri = song["uri"]?.string, uri.hasPrefix("spotify:track:"), let title = song["name"]?.string, !title.isEmpty else { return nil }
            if let i = index[uri] {
                if liked { tracks[i].liked = true }
                return tracks[i].id
            }
            let album = given ?? song["album"]
            func names(_ j: JSON?) -> String { (j?["artists"]?.array ?? []).compactMap { $0["name"]?.string }.joined(separator: ", ") }
            // The picture nearest 640 pixels, the largest Spotify has.
            let picture = album?["images"]?.array?.max { ($0["width"]?.double ?? 0) < ($1["width"]?.double ?? 0) }?["url"]?.string
            let key = picture.map(StreamingID.cover)
            if let key { covers[key] = picture }
            var t = MusicTrack.streamed(uri, kind: .spotify, folder: folder, title: title, artist: names(song), album: album?["name"]?.string ?? "",
                                        albumArtist: names(album), duration: (song["duration_ms"]?.double ?? 0) / 1000, coverKey: key)
            t.trackNumber = song["track_number"]?.int
            t.discNumber = song["disc_number"]?.int
            t.year = album?["release_date"]?.string.flatMap { Int($0.prefix(4)) }
            t.liked = liked
            if let added, let when = SpotifyLibrary.date(added) { t.added = when }
            index[uri] = tracks.count
            tracks.append(t)
            return t.id
        }
    }

    /// "2026-12-30T00:52:40Z".
    static func date(_ s: String) -> Date? {
        let n = s.split { !$0.isNumber }.compactMap { Int($0) }
        guard n.count >= 6, (1...12).contains(n[1]) else { return nil }
        // Days since 1970 (Howard Hinnant's civil calendar).
        let y = n[1] <= 2 ? n[0] - 1 : n[0], era = y / 400, yoe = y - era * 400
        let doy = (153 * (n[1] + (n[1] > 2 ? -3 : 9)) + 2) / 5 + n[2] - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + n[3] * 3600 + n[4] * 60 + n[5]))
    }
}

// MARK: - The player

/// The user's Spotify app: the one already playing, else the one on a computer, opened if need be.
actor SpotifyPlayer: RemotePlayer {
    nonisolated let lookahead = 50
    nonisolated let pollSeconds = 5.0
    private let account: SpotifyAccount
    private var device: String?

    init(account: SpotifyAccount) { self.account = account }

    func play(_ uris: [String], at seconds: Double) async throws(ServiceProblem) {
        let body: JSON = .object(["uris": .array(uris.map { .string($0) }), "position_ms": .number((seconds * 1000).rounded())])
        if device == nil { try await choose() }
        do throws(ServiceProblem) { try await start(body) } catch {
            // The app was closed since: find one again, once.
            guard error.kind == .noPlayer || error.kind == .other else { throw error }
            try await choose()
            try await start(body)
        }
    }

    private func start(_ body: JSON) async throws(ServiceProblem) {
        try await account.ask("PUT", "/me/player/play", target, body: body)
    }

    private var target: [(String, String)] { device.map { [("device_id", $0)] } ?? [] }

    private func choose() async throws(ServiceProblem) {
        device = nil
        for attempt in 0..<8 {
            let list = (try await account.ask("GET", "/me/player/devices"))?["devices"]?.array ?? []
            let open = list.filter { $0["is_restricted"]?.bool != true && $0["id"]?.string != nil }
            if let d = open.first(where: { $0["is_active"]?.bool == true }) ?? open.first(where: { $0["type"]?.string == "Computer" }) {
                device = d["id"]?.string
                // i2s keeps the order: Spotify's own shuffle and repeat would play another one.
                _ = try? await account.ask("PUT", "/me/player/shuffle", [("state", "false")] + target)
                _ = try? await account.ask("PUT", "/me/player/repeat", [("state", "off")] + target)
                return
            }
            if attempt == 0, await !Platform.workspace.openAddress("spotify:") { break }
            try? await Platform.clock.sleep(for: .seconds(1.5))
        }
        throw ServiceProblem(kind: .noPlayer, message: "Open Spotify on this computer to play")
    }

    func pause() async throws(ServiceProblem) { try await account.ask("PUT", "/me/player/pause") }
    func resume() async throws(ServiceProblem) { try await account.ask("PUT", "/me/player/play", target) }
    func seek(to seconds: Double) async throws(ServiceProblem) {
        try await account.ask("PUT", "/me/player/seek", [("position_ms", "\(Int((seconds * 1000).rounded()))")])
    }
    func setVolume(_ volume: Double) async throws(ServiceProblem) {
        // Some devices keep their volume to themselves.
        do throws(ServiceProblem) { try await account.ask("PUT", "/me/player/volume", [("volume_percent", "\(Int((volume * 100).rounded()))")]) } catch {
            if error.kind != .notAllowed && error.kind != .noPlayer { throw error }
        }
    }

    func state() async throws(ServiceProblem) -> RemoteState? {
        guard let s = try await account.ask("GET", "/me/player") else { return nil }
        let item = s["item"]
        return RemoteState(uri: item?["linked_from"]?["uri"]?.string ?? item?["uri"]?.string, title: item?["name"]?.string ?? "",
                           position: (s["progress_ms"]?.double ?? 0) / 1000, isPlaying: s["is_playing"]?.bool ?? false,
                           volume: s["device"]?["volume_percent"]?.double.map { $0 / 100 })
    }
}
