// Streaming self-tests (`I2S --self-test services-*`) and what they stand on: a player that only
// records, a clock moved by hand, and a stubbed Spotify. No network, no Music app, no Keychain.
import Polymer

enum ServicesSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("services-player", description: "Streaming: play, pause, seek, gapless advance, queue edits, repeat, the end, and changes made in the service's app") { player() },
            AppSelfTest("services-spotify", description: "Spotify: PKCE sign-in, token renewal, paging, the library as songs, albums and playlists, playing on a device") { spotify() },
            AppSelfTest("services-apple", description: "Apple Music: the Music app's library and playlists, one cover an album, commands to its player") { apple() },
            AppSelfTest("services-switch", description: "Showing a service leaves the user's library, files and queue alone; it cannot be edited there; disconnecting forgets it") { switching(fonts) },
        ]
    }

    /// Never reached: the tasks that would speak to it are on the main actor, which a test holds.
    final class Silent: RemotePlayer {
        let lookahead: Int
        let pollSeconds = 1000.0
        init(lookahead: Int) { self.lookahead = lookahead }
        func play(_ uris: [String], at seconds: Double) async throws(ServiceProblem) {}
        func pause() async throws(ServiceProblem) {}
        func resume() async throws(ServiceProblem) {}
        func seek(to seconds: Double) async throws(ServiceProblem) {}
        func setVolume(_ volume: Double) async throws(ServiceProblem) {}
        func state() async throws(ServiceProblem) -> RemoteState? { nil }
    }

    static func attempt<T: Sendable>(_ work: @escaping @Sendable () async throws(ServiceProblem) -> T) -> Result<T, ServiceProblem> {
        PlayerFeatureSelfTests.wait { () -> Result<T, ServiceProblem> in
            do throws(ServiceProblem) { return .success(try await work()) } catch { return .failure(error) }
        } ?? .failure(ServiceProblem(message: "no answer in 10 s"))
    }

    @MainActor static func songs(_ kind: StreamingKind, _ count: Int) -> [MusicTrack] {
        (0..<count).map { i in
            var t = MusicTrack.streamed((kind == .spotify ? "spotify:track:" : AppleMusicLibrary.prefix) + "s\(i)", kind: kind, folder: "/s", title: "Song \(i)",
                                        artist: "Artist", album: "Album", duration: 100)
            t.trackNumber = i + 1
            return t
        }
    }

    // MARK: The player

    @MainActor static func player() -> [String] {
        var p = MusicSelfTests.Problems()
        var clock = 1000.0
        func pass(_ s: Double, _ q: Player) { clock += s; q.refresh() }
        /// A player on a service's library of `count` songs, and the wishes it sends (nothing takes them away while a test runs).
        func make(_ kind: StreamingKind, lookahead: Int, count: Int = 4) -> (Player, RemoteTransport, [MusicTrack]) {
            let fs = InMemoryFileSystem()
            let own = MusicLibrary(dataFolder: "/d", musicFolder: "/m", files: fs)
            let lib = MusicLibrary(dataFolder: "/s", musicFolder: "", service: kind, files: fs)
            lib.show(songs(kind, count), playlists: [])
            let q = Player(library: own, outputEnabled: false)
            q.uptime = { clock }
            let t = RemoteTransport(Silent(lookahead: lookahead))
            q.use(lib, through: t)
            return (q, t, lib.tracks)
        }
        func uri(_ i: Int) -> String { "spotify:track:s\(i)" }

        let (q, t, s) = make(.spotify, lookahead: 3)
        q.play(s[0], in: s)
        p.expect(t.waiting == [.play([uri(0), uri(1), uri(2)], at: 0)] && q.isPlaying, "play gives the window: \(t.waiting)")
        pass(40, q)
        p.expect(abs(q.position - 40) < 0.01, "the clock moves the position: \(q.position)")
        q.toggle()
        p.expect(!q.isPlaying && t.waiting.last == .pause, "pause: \(t.waiting)")
        pass(30, q)
        p.expect(abs(q.position - 40) < 0.01, "a paused song stands still: \(q.position)")
        q.toggle()
        p.expect(q.isPlaying && t.waiting.last == .resume, "resume: \(t.waiting)")
        q.seek(90)
        p.expect(t.waiting.last == .seek(90) && q.position == 90, "seek: \(t.waiting)")
        let before = t.waiting.count
        pass(11, q)
        p.expect(q.current?.id == s[1].id && abs(q.position - 1) < 0.01 && t.waiting.count == before, "the service goes on by itself: \(q.position), \(t.waiting)")
        // Up Next changed: the window the service has is old, so i2s starts the next song.
        q.moveUpNext(from: 1, to: 0)
        p.expect(q.current?.id == s[1].id && t.waiting.count == before && q.upNext.map(\.title) == ["Song 3", "Song 2"], "an edit does not disturb the song")
        pass(100, q)
        p.expect(q.current?.id == s[3].id && t.waiting.last == .play([uri(3), uri(2)], at: 0), "the next song after an edit: \(t.waiting)")
        // What the service says.
        q.heard(RemoteState(uri: uri(3), position: 50, isPlaying: true, volume: 0.4))
        p.expect(q.position == 50 && abs(q.volume - 0.4) < 0.001, "its place and volume are taken: \(q.position), \(q.volume)")
        q.heard(RemoteState(uri: uri(3), position: 51, isPlaying: false))
        p.expect(!q.isPlaying, "paused in its app")
        q.heard(RemoteState(uri: uri(3), position: 51, isPlaying: true))
        q.heard(RemoteState(uri: uri(2), position: 5, isPlaying: true))
        p.expect(q.isPlaying && q.current?.id == s[2].id && q.position == 5, "skipped in its app: \(q.current?.title ?? "-")")
        q.heard(RemoteState(uri: "spotify:track:other", title: "Song 2", position: 6, isPlaying: true))
        p.expect(q.isPlaying, "the same song under another address is the same song")
        q.heard(RemoteState(uri: "spotify:track:other", title: "Else", position: 6, isPlaying: true))
        p.expect(!q.isPlaying && q.current?.id == s[2].id, "something else put on there stops this")
        q.toggle()
        p.expect(q.isPlaying && t.waiting.last == .play([uri(2)], at: 5), "and Play takes it back: \(t.waiting)")
        pass(200, q)
        p.expect(!q.isPlaying && q.queueEnded && q.position == 100, "the end of the queue")
        q.toggle()
        p.expect(q.isPlaying && q.current?.id == s[0].id && q.position == 0, "Play after the end starts over")
        // Spotify's songs count nowhere, and have no lyrics.
        p.expect(q.library.tracks.allSatisfy { $0.plays == 0 } && !q.lyrics.hasTrack, "plays or lyrics with Spotify")

        let (r, u, a) = make(.appleMusic, lookahead: 1, count: 2)
        r.cycleRepeat(); r.cycleRepeat()
        r.play(a[0], in: a)
        pass(101, r)
        p.expect(r.current?.id == a[0].id && u.waiting == [.play([a[0].uri!], at: 0)] && r.position == 0, "repeat one plays it again: \(u.waiting)")
        r.cycleRepeat()
        r.pausesAtTrackEnd = true
        pass(101, r)
        p.expect(!r.isPlaying && r.current?.id == a[1].id && u.waiting.contains(.pause), "stop at the end of the song: \(u.waiting)")
        r.pausesAtTrackEnd = false
        r.toggle()
        p.expect(u.waiting.last == .play([a[1].uri!], at: 0), "the song standing ready plays")
        p.expect(r.library.track(id: a[0].id)!.plays == 2 && r.library.track(id: a[1].id)!.plays == 1 && r.lyrics.hasTrack, "Apple Music plays count here")

        // The transport itself: in order, the last volume only, a play in place of what waited.
        let taken = RemoteTransport(Silent(lookahead: 1))
        for c in [RemoteTransport.Command.volume(0.1), .volume(0.2), .pause, .resume, .play(["x"], at: 0), .seek(3), .seek(9)] { taken.send(c) }
        p.expect(taken.waiting == [.volume(0.2), .play(["x"], at: 0), .seek(9)], "waiting: \(taken.waiting)")
        return p.list
    }

    // MARK: Spotify

    @MainActor static func spotify() -> [String] {
        var p = MusicSelfTests.Problems()
        // RFC 7636, appendix B.
        p.expect(SpotifyAccount.Attempt.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "the PKCE challenge")
        let a = SpotifyAccount.Attempt(client: "me")
        p.expect(a.verifier.count == 64 && a.page.contains("code_challenge_method=S256") && a.page.contains("redirect_uri=i2s%3A%2F%2Fspotify") && !a.page.contains(a.verifier),
                 "the sign-in page: \(a.page)")
        for bad in ["i2s://spotify?code=x&state=no", "i2s://spotify", "i2s://spotify?error=access_denied&state=\(a.state)", "i2s://spotify?code=&state=\(a.state)"] {
            p.expect((try? a.code(in: bad)) == nil, "\(bad) was taken")
        }
        p.expect((try? a.code(in: "i2s://spotify?code=abc&state=\(a.state)")) == "abc", "the code")
        p.expect(SpotifyLibrary.date("1970-01-02T00:00:01Z")?.timeIntervalSince1970 == 86_401
                 && SpotifyLibrary.date("2024-02-29T12:00:00Z")?.timeIntervalSince1970 == 1_709_208_000 && SpotifyLibrary.date("soon") == nil, "dates")

        let http = HeadlessHTTPClient(), secrets = HeadlessSecretStore(), api = SpotifyAccount.api
        func get(_ path: String, _ json: String, status: Int = 200) {
            http.stub(path.hasPrefix("http") ? path : api + path, response: HTTPResponse(status: status, body: Array(json.utf8)))
        }
        func answer(_ method: String, _ url: String, _ json: String = "", status: Int = 204) {
            http.stub(method, url, response: HTTPResponse(status: status, body: Array(json.utf8)))
        }
        answer("POST", SpotifyAccount.tokenURL, #"{"access_token":"one","refresh_token":"r1","expires_in":3600}"#, status: 200)
        let account = SpotifyAccount(client: "me", http: http, secrets: secrets)
        if case .failure(let e) = attempt({ () async throws(ServiceProblem) in try await account.finish(a, address: "i2s://spotify?code=abc&state=\(a.state)") }) { p.expect(false, "sign-in: \(e)") }
        let sent = String(decoding: http.sent.last?.body ?? [], as: UTF8.self)
        p.expect(sent.contains("code_verifier=" + a.verifier) && sent.contains("code=abc") && !sent.contains("secret"), "the token request: \(sent)")
        p.expect(SpotifyAccount.saved(in: secrets, client: "me")?.refresh == "r1" && SpotifyAccount.saved(in: secrets, client: "you") == nil, "the kept sign-in")

        func song(_ id: String, album: Bool = true) -> String {
            #"{"uri":"spotify:track:\#(id)","name":"Song \#(id)","duration_ms":200000,"track_number":2,"disc_number":1,"artists":[{"name":"A"},{"name":"B"}]"#
                + (album ? #","album":{"name":"Al","release_date":"1999-05-01","artists":[{"name":"A"}],"images":[{"url":"https://i.scdn.co/s","width":64},{"url":"https://i.scdn.co/l","width":640}]}}"# : "}")
        }
        get("/me/tracks?limit=50", #"{"items":[{"added_at":"2024-02-29T12:00:00Z","track":\#(song("1"))},{"track":{"uri":"spotify:episode:9","name":"Talk"}},{"track":null}],"next":"\#(api)/me/tracks?offset=50"}"#)
        get("/me/tracks?offset=50", #"{"items":[{"track":\#(song("2"))}],"next":null}"#)
        get("/me/albums?limit=50", #"{"items":[{"album":{"name":"Whole","artists":[{"name":"C"}],"images":[],"tracks":{"items":[\#(song("3", album: false))],"next":null}}}]}"#)
        get("/me/playlists?limit=50", #"{"items":[{"id":"p1","name":"Mine"},{"id":"p2","name":"Theirs"}]}"#)
        get("/playlists/p1/items?limit=50", #"{"items":[{"item":\#(song("4"))},{"item":\#(song("1"))}]}"#)
        get("/playlists/p2/items?limit=50", #"{"error":{"status":403,"message":"Forbidden"}}"#, status: 403)
        switch attempt({ () async throws(ServiceProblem) in try await SpotifyLibrary.read(account, folder: "/s") }) {
        case .failure(let e): p.expect(false, "reading: \(e)")
        case .success(let lib):
            p.expect(lib.tracks.map(\.title) == ["Song 1", "Song 2", "Song 3", "Song 4"], "songs: \(lib.tracks.map(\.title))")
            guard lib.tracks.count == 4 else { return p.list }
            let one = lib.tracks[0]
            p.expect(one.artist == "A, B" && one.albumArtist == "A" && one.year == 1999 && one.duration == 200 && one.liked && one.trackNumber == 2, "the first song: \(one)")
            p.expect(!lib.tracks[3].liked && lib.tracks[2].album == "Whole" && lib.tracks[2].coverKey == nil, "saved albums and playlists")
            p.expect(one.coverKey.flatMap { lib.covers[$0] } == "https://i.scdn.co/l", "the largest cover")
            p.expect(lib.playlists.map(\.name) == ["Mine"] && lib.playlists[0].trackIDs == [lib.tracks[3].id, one.id], "playlists: \(lib.playlists.map(\.name))")
            p.expect(MusicTrack.streamed("spotify:track:1", kind: .spotify, folder: "", title: "", artist: "", album: "", duration: 0).id == one.id, "ids last")
        }
        // An answer that points elsewhere gets no token.
        if case .success = attempt({ () async throws(ServiceProblem) in try await account.ask("GET", "https://evil.example/v1/me") }) { p.expect(false, "asked another host") }
        if case .success = attempt({ () async throws(ServiceProblem) in try await account.ask("GET", api + ".evil.example/") }) { p.expect(false, "asked a look-alike host") }

        // Playing: the active device, our order, then play there.
        get("/me/player/devices", #"{"devices":[{"id":"phone","type":"Smartphone","is_active":false},{"id":"mac","type":"Computer","is_active":false}]}"#)
        answer("PUT", api + "/me/player/shuffle?state=false&device_id=mac")
        answer("PUT", api + "/me/player/repeat?state=off&device_id=mac")
        answer("PUT", api + "/me/player/play?device_id=mac")
        let device = SpotifyPlayer(account: account)
        if case .failure(let e) = attempt({ () async throws(ServiceProblem) in try await device.play(["spotify:track:1"], at: 12.5) }) { p.expect(false, "play: \(e)") }
        let body = (http.sent.last?.body).flatMap { try? JSON.parse($0) }
        p.expect(http.sent.last?.url.hasSuffix("play?device_id=mac") == true && body?["position_ms"]?.double == 12_500 && body?["uris"]?.array == ["spotify:track:1"], "the play request")
        get("/me/player", #"{"is_playing":true,"progress_ms":4500,"device":{"volume_percent":30},"item":{"uri":"spotify:track:1","name":"Song 1"}}"#)
        p.expect((try? attempt { () async throws(ServiceProblem) in try await device.state() }.get()) == RemoteState(uri: "spotify:track:1", title: "Song 1", position: 4.5, isPlaying: true, volume: 0.3), "its state")
        answer("PUT", api + "/me/player/seek?position_ms=1000", #"{"error":{"status":403,"reason":"PREMIUM_REQUIRED","message":"no"}}"#, status: 403)
        if case .failure(let e) = attempt({ () async throws(ServiceProblem) in try await device.seek(to: 1) }) { p.expect(e.kind == .needsPremium, "without Premium: \(e)") } else { p.expect(false, "seek without Premium") }

        // A refused token is renewed once; many at a time renew it once; a dead sign-in is forgotten.
        get("/me", #"{"error":{"status":401}}"#, status: 401)
        answer("POST", SpotifyAccount.tokenURL, #"{"access_token":"two","expires_in":3600}"#, status: 200)
        _ = attempt { () async throws(ServiceProblem) in try await account.ask("GET", "/me") }
        p.expect(SpotifyAccount.saved(in: secrets, client: "me") .map { $0.access == "two" && $0.refresh == "r1" } == true, "renewal keeps the refresh token")
        secrets.setSecret(#"{"client":"me","access":"old","refresh":"r1","expires":0}"#, named: SpotifyAccount.secretName)
        let stale = SpotifyAccount(client: "me", http: http, secrets: secrets), count = http.sent.count
        get("/ok", "{}")
        _ = PlayerFeatureSelfTests.wait { await withTaskGroup(of: Void.self) { g in for _ in 0..<8 { g.addTask { _ = try? await stale.ask("GET", "/ok") } } } }
        p.expect(http.sent.count == count + 1, "eight requests renewed the token \(http.sent.count - count) times")
        secrets.setSecret(#"{"client":"me","access":"old","refresh":"r1","expires":0}"#, named: SpotifyAccount.secretName)
        answer("POST", SpotifyAccount.tokenURL, #"{"error":"invalid_grant"}"#, status: 400)
        let dead = SpotifyAccount(client: "me", http: http, secrets: secrets)
        if case .failure(let e) = attempt({ () async throws(ServiceProblem) in try await dead.ask("GET", "/ok") }) { p.expect(e.kind == .signedOut, "a dead sign-in: \(e)") }
        p.expect(secrets.secret(named: SpotifyAccount.secretName) == nil, "a dead sign-in is kept")
        // Disconnected while signing in: what still arrives is not kept.
        answer("POST", SpotifyAccount.tokenURL, #"{"access_token":"late","refresh_token":"r2","expires_in":3600}"#, status: 200)
        let left = SpotifyAccount(client: "me", http: http, secrets: secrets)
        _ = attempt { () async throws(ServiceProblem) in
            await left.forget()
            try await left.finish(a, address: "i2s://spotify?code=abc&state=\(a.state)")
        }
        p.expect(secrets.secret(named: SpotifyAccount.secretName) == nil, "a disconnected account kept a late sign-in")
        return p.list
    }

    // MARK: Apple Music

    @MainActor static func music() -> SystemMusicLibrary {
        func song(_ id: String, _ title: String, _ album: String) -> SystemMusicSong {
            var s = SystemMusicSong(id: id)
            s.title = title; s.artist = "Artist"; s.album = album; s.albumID = "AL" + album; s.duration = 180; s.plays = 3; s.hasArtwork = true
            return s
        }
        return SystemMusicLibrary(songs: [song("00A1", "One", "X"), song("00A2", "Two", "X"), song("00B1", "Three", "Y")],
                                  playlists: [SystemMusicPlaylist(id: "P1", name: "Morning", songs: ["00B1", "00A1", "gone"])])
    }

    @MainActor static func apple() -> [String] {
        var p = MusicSelfTests.Problems()
        let app = HeadlessSystemMusic(library: music())
        guard case .success(let lib) = attempt({ () async throws(ServiceProblem) in try await AppleMusicLibrary.read(app, folder: "/a") }) else { return ["the library was not read"] }
        p.expect(lib.tracks.map(\.title) == ["One", "Two", "Three"] && lib.tracks[0].plays == 3 && lib.tracks[0].uri == "applemusic:00A1", "songs: \(lib.tracks.map(\.title))")
        p.expect(lib.tracks[0].coverKey == lib.tracks[1].coverKey && lib.covers.count == 2 && lib.covers[lib.tracks[0].coverKey!] == "00A1", "one cover an album: \(lib.covers)")
        p.expect(lib.playlists.first?.trackIDs == [lib.tracks[2].id, lib.tracks[0].id], "playlist order")
        let player = AppleMusicPlayer(music: app)
        _ = attempt { () async throws(ServiceProblem) in
            try await player.play(["applemusic:00A2"], at: 7)
            try await player.setVolume(0.5)
            try await player.pause()
        }
        p.expect(app.commands == [.play(id: "00A2", at: 7), .volume(0.5), .pause], "commands: \(app.commands)")
        app.report(SystemMusicState(id: "00A2", position: 8, isPlaying: true, volume: 0.5))
        p.expect((try? attempt { () async throws(ServiceProblem) in try await player.state() }.get()) == RemoteState(uri: "applemusic:00A2", position: 8, isPlaying: true, volume: 0.5), "state")
        return p.list
    }

    // MARK: Switching

    @MainActor static func switching(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (own, fs) = AppSelfTests.generated()
        own.saveNow()
        let saved = try? fs.read(own.libraryFile), ownSongs = own.tracks
        let player = Player(library: own, outputEnabled: false), browser = Browser(library: own)
        let settings = AppSettings()
        settings.data.resumeLastSession = true
        let keeper = SessionKeeper(player: player, browser: browser, settings: settings, folder: own.dataFolder, files: fs)
        keeper.synchronous = true
        player.play(ownSongs[1], in: ownSongs)
        try? fs.createDirectory(own.dataFolder)
        try? fs.write(#"{"connected":["appleMusic"],"showing":"appleMusic","spotifyClient":"abc"}"#, to: Path.join(own.dataFolder, ServiceHub.fileName))

        let was = Platform.systemMusic
        Platform.installServices(systemMusic: HeadlessSystemMusic(library: music()))
        defer { Platform.installServices(systemMusic: was) }
        let hub = ServiceHub(library: own, player: player, browser: browser)
        hub.onLeaveFiles = { keeper.save() }
        hub.onReturnToFiles = { keeper.restore() }
        p.expect(hub.connected == [.appleMusic] && hub.spotifyClient == "abc" && hub.showing == nil, "the kept services")
        // What a sync found last time shows at once.
        let found = AppleMusicLibrary.make(music(), folder: Path.join(own.dataFolder, "Services", "appleMusic"))
        hub.library(for: .appleMusic).show(found.tracks, playlists: found.playlists)
        let window = MainWindow(player: player, browser: browser, fonts: fonts)
        let tree = SettingsSelfTests.tree(window, Size(width: 1240, height: 780))
        p.expect(tree.click(id: "source-appleMusic"), "no Apple Music in the browse list")
        tree.update()
        let lib = browser.library
        p.expect(hub.showing == .appleMusic && lib.service == .appleMusic && player.library === lib && player.current == nil && player.queue.isEmpty, "showing Apple Music")
        p.expect(AppSelfTests.shows(tree, "Three") && AppSelfTests.shows(tree, "Morning") && !AppSelfTests.shows(tree, ownSongs[0].title), "its songs and playlists show")
        // Nothing there can be edited, removed or dropped on.
        let one = lib.tracks[0].id, list = lib.playlists[0]
        lib.remove([one]); lib.add([lib.tracks[1].id], toPlaylist: list.id); lib.deletePlaylist(list.id); lib.renamePlaylist(list.id, to: "No")
        browser.newPlaylist(); browser.removeFromLibrary([one])
        p.expect(lib.trackCount == 3 && lib.playlists == [list] && browser.sheet == nil, "a service's library was edited")
        p.expect(!MusicDrop.perform([ownSongs[0].path], player: player, browser: browser, folders: nil).accepted, "a file dropped on a service")
        let menu = AppActions(player: player, browser: browser).trackMenu([one]).map { "\($0)" }.joined()
        p.expect(menu.contains("Open Music") && !menu.contains("Remove from Library") && !menu.contains("Refresh from File"), "its menu")
        player.play(lib.tracks[0], in: lib.tracks)
        keeper.save()
        p.expect(player.isPlaying && player.current?.uri?.hasPrefix("applemusic:") == true, "it plays")

        p.expect(tree.click(id: "source-files"), "no way back")
        tree.update()
        p.expect(hub.showing == nil && player.library === own && browser.library === own && player.remote == nil && !player.isPlaying, "back to the files")
        p.expect(player.current?.id == ownSongs[1].id && player.queue.count == ownSongs.count, "their queue comes back: \(player.current?.title ?? "-")")
        p.expect(own.tracks.map(\.id) == ownSongs.map(\.id), "the user's library changed")
        let folder = Path.join(own.dataFolder, "Services", "appleMusic")
        hub.library(for: .appleMusic).saveNow()
        p.expect(fs.exists(folder), "the service's library is not kept")
        hub.disconnect(.appleMusic)
        tree.update()
        p.expect(!fs.exists(folder) && hub.connected.isEmpty && !tree.click(id: "source-appleMusic"), "disconnecting leaves it behind")
        own.saveNow()
        if let saved, let now = try? fs.read(own.libraryFile) {
            let a = try? JSONDecoder().decode(LibraryFile.self, from: saved), b = try? JSONDecoder().decode(LibraryFile.self, from: now)
            p.expect(a?.tracks.map(\.path) == b?.tracks.map(\.path) && a?.playlists == b?.playlists, "library.json changed")
        } else { p.expect(false, "no library.json") }
        return p.list
    }
}
