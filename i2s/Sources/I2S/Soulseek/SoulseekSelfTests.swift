// Self-tests of Find Music on a network inside this process: a small server, people who share, and the store.
// No real account, server, file or Keychain is touched.
import Polymer

/// The server's side of what i2s says to it.
actor FakeSlskServer {
    private struct Client { let socket: any Socket; var port: UInt16 = 0 }
    private var clients: [String: Client] = [:]
    private var passwords: [String: String] = [:]
    /// People whose address the server gives out as unreachable (behind a router).
    private var hidden: Set<String> = []
    private(set) var counts: [String: Int] = [:]
    private(set) var pings = 0

    func run(_ net: any Sockets, port: UInt16) async throws {
        let listener = try await net.listen(port: port, loopbackOnly: true)
        Task { while let s = try? await listener.accept() { Task { await self.serve(s) } } }
    }

    func hide(_ user: String) { hidden.insert(user) }
    /// Everybody is told this person is at another address than the one they dial from.
    private var elsewhere: Set<String> = []
    func move(_ user: String) { elsewhere.insert(user) }
    func drop(_ user: String) { clients.removeValue(forKey: user)?.socket.close() }
    func say(_ user: String, _ bytes: [UInt8]) async { try? await clients[user]?.socket.send(bytes) }

    private func address(_ w: inout SlskWriter, _ user: String) {
        let port = clients[user].map { hidden.contains(user) ? 1 : $0.port } ?? 0
        w.u32(port == 0 ? 0 : elsewhere.contains(user) ? 0x0808_0808 : 0x7F00_0001); w.u32(Int(port))
    }

    private func serve(_ socket: any Socket) async {
        var stream = SlskStream(socket), me = ""
        while let message = try? await stream.message() {
            var r = SlskReader(message)
            guard let code = try? r.u32() else { continue }
            do {
                switch code {
                case SlskServer.login:
                    let user = try r.string(), password = try r.string()
                    guard passwords[user, default: password] == password else {
                        try await socket.send(SlskWriter.message(SlskServer.login) { $0.bool(false); $0.string("INVALIDPASS") }); continue
                    }
                    passwords[user] = password
                    me = user
                    clients[user] = Client(socket: socket)
                    try await socket.send(SlskWriter.message(SlskServer.login) { $0.bool(true); $0.string("Hello"); $0.u32(0x7F00_0001); $0.string("") })
                case SlskServer.setWaitPort: clients[me]?.port = UInt16(try r.u32())
                case SlskServer.sharedCounts: _ = try r.u32(); counts[me] = try r.int()
                case SlskServer.ping: pings += 1
                case SlskServer.getPeerAddress:
                    let user = try r.string()
                    try await socket.send(SlskWriter.message(code) { $0.string(user); address(&$0, user) })
                case SlskServer.watchUser:
                    let user = try r.string(), here = clients[user] != nil
                    try await socket.send(SlskWriter.message(code) { $0.string(user); $0.bool(true); $0.u32(here ? 2 : 0) })
                case SlskServer.connectToPeer:
                    let token = try r.u32(), user = try r.string(), type = try r.string()
                    guard clients[user] != nil else { try await socket.send(SlskWriter.message(SlskServer.cantConnect) { $0.u32(token); $0.string(user) }); continue }
                    await say(user, SlskWriter.message(code) { $0.string(me); $0.string(type); address(&$0, me); $0.u32(token); $0.bool(false) })
                case SlskServer.fileSearch:
                    let token = try r.u32(), query = try r.string()
                    for user in clients.keys where user != me { await say(user, SlskWriter.message(code) { $0.string(me); $0.u32(token); $0.string(query) }) }
                default: break
                }
            } catch {}
        }
        if clients[me]?.socket === socket { clients[me] = nil }
        socket.close()
    }
}

enum SoulseekSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("find-wire", description: "Find Music: messages, names in Latin-1, MD5 and cut-off input") { wire() },
            AppSelfTest("find-names", description: "Find Music: artist, album and year read from made-up folder names; harmless file names") { names() },
            AppSelfTest("find-results", description: "Find Music: copies merge, discs join, filters and order hold") { results() },
            AppSelfTest("find-session", description: "Find Music: setup, a taken name, a lost server, a second launch") { session() },
            AppSelfTest("find-download", description: "Find Music: search, an album fetched to the byte, sharing off refuses") { download(HeadlessSockets()) },
            AppSelfTest("find-sockets", description: "Find Music: the same over this computer's own TCP") { download(Platform.sockets, base: 47_310) },
            AppSelfTest("find-page", description: "Find Music: the setup from the first click to the page, then a search and Get") { page(fonts) },
            AppSelfTest("find-hostile", description: "Find Music: impostors, floods, disguised programs and home addresses get nowhere") { hostile() },
            AppSelfTest("find-private", description: "Find Music: online only when needed, blocked people, forgotten searches, what sharing shows") { privacy() },
            AppSelfTest("find-speed", description: "Find Music: what 50,000 songs, 1,000 answers and 300 MB cost") { speed(fonts) },
            AppSelfTest("find-trouble", description: "Find Music: behind a router, resuming a part, the next person, everybody gone") { trouble() },
        ]
    }

    // MARK: Fixtures

    static func body(_ n: Int, seed: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ seed &* 17 ^ $0 >> 8) } }

    /// Waits for something other tasks bring about.
    static func wait(_ seconds: Double = 8, _ done: () -> Bool) -> Bool {
        let clock = ContinuousClock(), start = clock.now
        while clock.now - start < .seconds(seconds) { if done() { return true } }
        return false
    }

    /// The result of `work`, off the main actor.
    static func get<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T? {
        let out = AsyncInbox<T>()
        Task.detached { out.put(await work()) }
        let clock = ContinuousClock(), start = clock.now
        while clock.now - start < .seconds(10) { if let v = out.drain().first { return v } }
        return nil
    }

    /// Somebody who shares: an engine with an album of their own.
    @MainActor final class Person {
        nonisolated let engine: SlskEngine, files: InMemoryFileSystem, name: String
        /// What the engine told so far.
        var said: [SlskEvent] { heard += inbox.drain(); return heard }
        private var heard: [SlskEvent] = []
        private let inbox: AsyncInbox<SlskEvent>
        let tracks: [MusicTrack]

        init(_ name: String, _ net: any Sockets, album: String = "Quiet Rooms", sizes: [Int] = [400_000, 900_000, 1]) {
            self.name = name
            let files = InMemoryFileSystem()
            self.files = files
            let folder = "/share/The Lamps/The Lamps - \(album) (1999) [FLAC]"
            try? files.createDirectory(folder)
            tracks = sizes.enumerated().map { i, n in
                let path = "\(folder)/0\(i + 1). Lantern \(i + 1).flac"
                try? files.write(SoulseekSelfTests.body(n, seed: i), to: path)
                var t = ScratchTracks.track(title: "Lantern \(i + 1)", artist: "The Lamps", album: album, path: path)
                t.size = n; t.format = "FLAC"; t.bitDepth = 24; t.sampleRate = 96_000; t.duration = 60
                return t
            }
            let inbox = AsyncInbox<SlskEvent>()
            self.inbox = inbox
            engine = SlskEngine(sockets: net, files: files) { inbox.put($0) }
        }
        func come(port: UInt16, server: UInt16, sharing: Bool = true) {
            let a = SlskAccount(name: name, password: "x", host: "127.0.0.1", port: server, listen: port, loopbackOnly: true)
            let engine = engine, shares = sharing ? SlskShares(tracks, roots: ["/share"]) : .none
            _ = said
            heard = []
            _ = SoulseekSelfTests.get { await engine.share(shares, slots: 2); await engine.signIn(a); return true }
            _ = SoulseekSelfTests.wait { said.contains { if case .signedIn = $0 { true } else { false } } }
        }
    }

    @MainActor final class World {
        let server = FakeSlskServer(), files = InMemoryFileSystem(), secrets = HeadlessSecrets(), net: any Sockets, base: UInt16
        let library: MusicLibrary
        var store: SoulseekStore

        init(_ net: any Sockets, base: UInt16 = 3000) {
            self.net = net; self.base = base
            try? files.createDirectory("/music")
            library = MusicLibrary(dataFolder: "/data", musicFolder: "/music", files: files, watcher: HeadlessFileWatcher())
            store = SoulseekStore(library: library, folder: "/data", files: files, sockets: net, secrets: secrets)
            let server = server
            _ = SoulseekSelfTests.get { try? await server.run(net, port: base); return true }
            open()
        }
        func open() {
            let base = base
            store.makeAccount = { SlskAccount(name: $0, password: $1, host: "127.0.0.1", port: base, listen: base + 10, loopbackOnly: true) }
        }
        func relaunch() {
            store.finishSaving()
            store = SoulseekStore(library: library, folder: "/data", files: files, sockets: net, secrets: secrets)
            open()
        }
        func until(_ seconds: Double = 8, tick: Bool = false, _ done: () -> Bool) -> Bool {
            SoulseekSelfTests.wait(seconds) { store.drain(); if tick { store.tick() }; return done() }
        }
        func signIn() -> Bool { store.signIn(name: "me", password: "pw"); return until { store.isOn } }
    }

    // MARK: Tests

    @MainActor static func wire() -> [String] {
        var p = MusicSelfTests.Problems()
        p.expect(MD5.hex([]) == "d41d8cd98f00b204e9800998ecf8427e" && MD5.hex(Array("abc".utf8)) == "900150983cd24fb0d6963f7d28e17f72"
                 && MD5.hex(Array("12345678901234567890123456789012345678901234567890123456789012345678901234567890".utf8)) == "57edf4a22be3c955ac49da2e2107b67a", "MD5")
        var w = SlskWriter()
        w.u32(3); w.raw([0x43, 0xE9, 0x5C]); w.u64(1 << 40); w.string("é")
        var r = SlskReader(w.bytes)
        let old = try? r.path()
        p.expect(old?.text == "Cé\\" && old?.latin1 == true && old?.wire == [0x43, 0xE9, 0x5C], "Latin-1 goes back as it came: \(String(describing: old))")
        p.expect((try? r.u64()) == 1 << 40 && (try? r.string()) == "é" && r.left == 0, "numbers and text")
        let file = SlskFile(path: SlskPath("Music\\a\\b.flac"), size: 5_000_000_000, seconds: 61, sampleRate: 96_000, bitDepth: 24)
        let mp3 = SlskFile(path: SlskPath("Music\\a\\b.mp3"), size: 9, bitrate: 320, seconds: 61, variable: true)
        let reply = SlskReply(user: "u", token: 7, files: [file, mp3], free: true, speed: 9, queue: 2)
        let sent = SlskPeer.reply(reply)
        p.expect((try? SlskIn.reply(Array(sent[8...]))) == reply, "a reply comes back the same")
        let folders = [SlskFolder(path: SlskPath("Music\\a"), files: [file, mp3])]
        p.expect((try? SlskIn.shares(Array(SlskPeer.shares(folders)[8...]))) == folders, "a list comes back the same")
        // Nothing cut off or scrambled does more than throw.
        for n in 0..<sent.count - 8 { _ = try? SlskIn.reply(Array(sent[8..<8 + n])) }
        for i in 8..<sent.count { var b = sent; b[i] ^= 0x55; _ = try? SlskIn.reply(Array(b[8...])) }
        var huge = SlskReader([255, 255, 255, 255, 1])
        p.expect((try? huge.path()) == nil, "a length past the end throws")
        return p.list
    }

    @MainActor static func names() -> [String] {
        var p = MusicSelfTests.Problems()
        func folder(_ s: String, _ artist: String, _ title: String, _ year: Int?) {
            let n = FoundName(folder: s)
            p.expect(n.artist == artist && n.title == title && n.year == year, "\(s) gives \(n)")
        }
        folder("@@abc\\Music\\The Lamps - Quiet Rooms (1999) [FLAC 24-96]", "The Lamps", "Quiet Rooms", 1999)
        folder("Music\\The Lamps\\1999 - Quiet Rooms\\CD1", "The Lamps", "Quiet Rooms", 1999)
        folder("The Lamps - 1999 - Quiet Rooms (Deluxe Edition) (FLAC)", "The Lamps", "Quiet Rooms (Deluxe Edition)", 1999)
        folder("downloads\\Quiet Rooms", "", "Quiet Rooms", nil)
        folder("music\\The_Lamps_-_Quiet_Rooms", "The Lamps", "Quiet Rooms", nil)
        folder("[FLAC]", "", "[FLAC]", nil)
        folder("Lamps\\CDs of Rain", "Lamps", "CDs of Rain", nil)
        folder("", "", "Files", nil)
        func song(_ s: String, _ artist: String, _ title: String) {
            let n = FoundName(file: SlskFile(path: SlskPath(s), size: 1))
            p.expect(n.artist == artist && n.title == title, "\(s) gives \(n)")
        }
        song("m\\The Lamps - Quiet Rooms\\03. Lantern.flac", "The Lamps", "Lantern")
        song("x\\The Lamps - 03 - Lantern.mp3", "The Lamps", "Lantern")
        song("x\\1-03 - The Lamps - Lantern.mp3", "The Lamps", "Lantern")
        song("x\\99 Lanterns.mp3", "", "Lanterns")
        song("7.mp3", "", "7")
        for (bad, good) in [("../../etc", "_.._etc"), ("..", "Unnamed"), (".hidden", "hidden"), ("a/b\\c:d", "a_b_c_d"), ("con.txt", "_con.txt"), ("a\u{202E}b\n", "ab"), ("", "Unnamed"), ("fine.flac", "fine.flac")] {
            p.expect(SoulseekStore.safe(bad) == good, "\(bad) becomes \(SoulseekStore.safe(bad))")
        }
        let long = SoulseekStore.safe(String(repeating: "é", count: 400) + ".flac")
        p.expect(long.utf8.count <= 200 && long.hasSuffix(".flac"), "a long name is \(long.utf8.count) bytes")
        p.expect(SoulseekStore.problem(name: "me 2") == nil && SoulseekStore.problem(name: "") != nil && SoulseekStore.problem(name: "é") != nil && SoulseekStore.problem(name: " a") != nil, "names")
        return p.list
    }

    @MainActor static func results() -> [String] {
        var p = MusicSelfTests.Problems()
        func f(_ path: String, _ size: UInt64, rate: Int? = 44_100, bits: Int? = 16, kbps: Int? = nil) -> SlskFile {
            SlskFile(path: SlskPath(path), size: size, bitrate: kbps, seconds: 200, sampleRate: rate, bitDepth: bits)
        }
        var index = FoundIndex()
        let a = [f("A\\X - Y\\CD1\\01.flac", 10), f("A\\X - Y\\CD2\\01.flac", 20), f("A\\X - Y\\cover.jpg", 3), f("A\\X - Y\\run.exe", 3)]
        index.add(SlskReply(user: "slow", token: 1, files: a, free: false, speed: 10, queue: 50))
        index.add(SlskReply(user: "fast", token: 1, files: [f("B\\Y\\1.flac", 20), f("B\\Y\\2.flac", 10)], free: true, speed: 5_000_000, queue: 0))
        index.add(SlskReply(user: "fast", token: 1, files: [f("B\\Y\\1.flac", 20), f("B\\Y\\2.flac", 10)], free: true, speed: 5_000_000, queue: 0))
        index.add(SlskReply(user: "m", token: 1, files: [f("C\\Z\\s.mp3", 5, rate: nil, bits: nil, kbps: 320)], free: true, speed: 1, queue: 0))
        index.add(SlskReply(user: "h", token: 1, files: [f("C\\Z\\s.flac", 6, rate: 96_000, bits: 24)], free: false, speed: 1, queue: 0))
        let all = index.list(.any, freeOnly: false, .best)
        p.expect(all.count == 3 && index.people.count == 4, "\(all.count) finds of \(index.people.count) people")
        guard let album = all.first(where: \.isAlbum) else { return p.list + ["no album"] }
        p.expect(album.copies.map(\.user) == ["fast", "slow"], "copies: \(album.copies.map(\.user))")
        p.expect(album.copies[1].files.map(\.name) == ["01.flac", "01.flac", "cover.jpg"], "files: \(album.copies[1].files.map(\.name))")
        p.expect(index.list(.lossless, freeOnly: false, .best).count == 2 && index.list(.hiRes, freeOnly: false, .best).count == 1
                 && index.list(.mp3, freeOnly: false, .best).count == 1 && index.list(.any, freeOnly: true, .best).count == 2, "filters")
        p.expect(index.list(.any, freeOnly: false, .quality).first?.best.quality == "FLAC 24/96", "quality order")
        p.expect(all.first { !$0.isAlbum && $0.best.kind == "mp3" }?.best.quality == "MP3 320", "a rate in words")
        return p.list
    }

    @MainActor static func session() -> [String] {
        var p = MusicSelfTests.Problems()
        let w = World(HeadlessSockets()), store = w.store
        let other = Person("taken", w.net)
        other.come(port: 3100, server: 3000)
        store.signIn(name: "", password: nil)
        p.expect(store.connection == .refused("Choose a name."), "an empty name: \(store.connection)")
        store.signIn(name: "taken", password: nil)
        p.expect(w.until { if case .refused = store.connection { true } else { false } } && !store.isSetUp, "a taken name: \(store.connection)")
        store.signIn(name: "me", password: nil)
        p.expect(w.until { store.isOn } && !store.isSetUp && store.saved.name == "me" && store.isReachable == true, "a new name signs in: \(store.connection)")
        p.expect(wait { w.secrets.secret("soulseek:me")?.count == 20 }, "a made password is kept")
        let server = w.server
        _ = get { await server.drop("me"); return true }
        p.expect(w.until { if case .waiting = store.connection { true } else { false } }, "a lost server waits: \(store.connection)")
        store.connectNow()
        p.expect(w.until { store.isOn }, "and comes back: \(store.connection)")
        store.finishSetup()
        w.relaunch()
        p.expect(w.store.isSetUp && !w.store.isOn, "the account outlives the app")
        store.disconnect()
        w.store.start()
        p.expect(w.until { w.store.isOn }, "the next launch signs in by itself: \(w.store.connection)")
        let state = (try? w.files.read("/data/Soulseek/state.json")).map { String(decoding: $0, as: UTF8.self) } ?? ""
        p.expect(!state.contains(w.secrets.secret("soulseek:me") ?? "?"), "the password is in the file")
        w.store.forget()
        p.expect(!w.store.isSetUp && wait { w.secrets.secret("soulseek:me") == nil }, "forgetting forgets")
        w.store.disconnect()
        return p.list
    }

    @MainActor static func download(_ net: any Sockets, base: UInt16 = 3000) -> [String] {
        var p = MusicSelfTests.Problems()
        let w = World(net, base: base), store = w.store
        let anna = Person("anna", net), bert = Person("bert", net)
        anna.come(port: base + 30, server: base); bert.come(port: base + 50, server: base)
        guard w.signIn() else { return ["no sign-in: \(store.connection)"] }
        store.search("lamps quiet -rain")
        p.expect(w.until(tick: true) { store.search?.found.first?.copies.count == 2 }, "two people have it: \(store.search?.found.first?.copies.map(\.user) ?? [])")
        guard let found = store.search?.found.first else { return p.list + ["nothing found"] }
        p.expect(found.isAlbum && found.name == FoundName(folder: "The Lamps - Quiet Rooms (1999)") && found.best.quality == "FLAC 24/96", "\(found.name) \(found.best.quality)")
        guard let batch = store.download(found) else { return p.list + ["nothing asked for"] }
        p.expect(store.download(found) == nil && store.batch(for: found) === batch, "asking twice asks once")
        p.expect(Set(batch.items.map(\.user)) == ["anna", "bert"], "both send a part: \(batch.items.map(\.user))")
        p.expect(w.until(15, tick: true) { batch.isDone }, "it arrives: \(batch.items.map(\.state))")
        for (i, n) in [400_000, 900_000, 1].enumerated() {
            let path = "/music/Downloads/The Lamps - Quiet Rooms/0\(i + 1). Lantern \(i + 1).flac"
            p.expect((try? w.files.read(path)) == body(n, seed: i), "\(path) differs")
        }
        p.expect(((try? w.files.list("/data/Soulseek/Incoming")) ?? []).isEmpty, "parts are left behind")
        // Somebody's whole list, and one folder of it.
        store.browse("anna")
        p.expect(w.until { store.people.first?.folders.first?.files.count == 3 }, "anna's list: \(store.people.first?.folders.count ?? -1)")
        // Our own files: refused until sharing is on.
        let mine = Person("me2", net)
        for t in mine.tracks { try? w.files.createDirectory(Path.parent("/music" + t.path)); if let b = try? mine.files.read(t.path) { try? w.files.write(b, to: "/music" + t.path) } }
        w.library.preview(tracks: mine.tracks.map { var t = $0; t.path = "/music" + t.path; return t })
        store.tick()
        let engine = anna.engine
        let ours = SlskPath("Music\\share\\The Lamps\\The Lamps - Quiet Rooms (1999) [FLAC]\\01. Lantern 1.flac")
        func asked() -> SlskState? { anna.said.reversed().lazy.compactMap { if case .download(99, let s, _, _) = $0 { s } else { nil } }.first }
        func ask() { _ = get { await engine.download(99, "me", ours, size: 400_000, to: "/in/x.flac", part: "/in/x.part"); return true } }
        ask()
        p.expect(w.until { asked() == .failed(.denied("File not shared.")) }, "sharing is off: \(String(describing: asked()))")
        store.setSharing(true)
        let server = w.server
        p.expect(w.until { get { await server.counts["me"] } == 3 }, "the server hears of 3 files")
        ask()
        p.expect(w.until { asked() == .done("/in/x.flac") } && (try? anna.files.read("/in/x.flac")) == body(400_000, seed: 0), "ours arrives whole: \(String(describing: asked()))")
        p.expect(w.until { store.uploads.first?.state == .done }, "and shows as sent: \(store.uploads)")
        store.disconnect()
        for e in [anna.engine, bert.engine] { _ = get { await e.signOut(); return true } }
        return p.list
    }

    @MainActor static func trouble() -> [String] {
        var p = MusicSelfTests.Problems()
        let w = World(HeadlessSockets()), store = w.store, server = w.server
        let anna = Person("anna", w.net), bert = Person("bert", w.net, sizes: [400_000, 900_000])
        anna.come(port: 3030, server: 3000); bert.come(port: 3050, server: 3000)
        guard w.signIn() else { return ["no sign-in: \(store.connection)"] }
        // Nobody reaches anna's address; she reaches ours.
        _ = get { await server.hide("anna"); return true }
        let anna1 = SlskFile(path: SlskPath("Music\\The Lamps\\The Lamps - Quiet Rooms (1999) [FLAC]\\01. Lantern 1.flac"), size: 400_000)
        let one = store.download([anna1], from: "anna", folder: SlskPath(anna1.path.folder))
        p.expect(w.until(tick: true) { one?.isDone == true }, "through her router: \(String(describing: one?.items.first?.state))")
        // A part from before is not fetched again.
        let two = SlskFile(path: SlskPath("Music\\The Lamps\\The Lamps - Quiet Rooms (1999) [FLAC]\\02. Lantern 2.flac"), size: 900_000)
        store.disconnect()
        let batch = store.download([two], from: "bert", folder: SlskPath(two.path.folder))
        guard let item = batch?.items.first else { return p.list + ["not asked for while offline"] }
        try? w.files.createDirectory("/data/Soulseek/Incoming")
        try? w.files.write(Array(body(900_000, seed: 1)[..<500_000]) , to: "/data/Soulseek/Incoming/\(item.id).part")
        _ = w.signIn()
        p.expect(w.until(tick: true) { item.state == .done } && (try? w.files.read(item.target)) == body(900_000, seed: 1), "it goes on from the part: \(item.state)")
        // The first person refuses, the second has it.
        let gone = SlskPath("Music\\not there.flac")
        let found = FoundMusic(id: "f", name: FoundName(file: two), copies: [
            FoundCopy(user: "anna", free: true, speed: 1, queue: 0, files: [SlskFile(path: gone, size: 900_000)]),
            FoundCopy(user: "bert", free: true, speed: 1, queue: 0, files: [two])], isAlbum: false)
        let third = store.download(found)
        p.expect(w.until(tick: true) { third?.isDone == true }, "the next person sends it: \(String(describing: third?.items.first?.state))")
        p.expect(third?.items.first?.target != item.target && (try? w.files.list("/music/Downloads"))?.count == 3, "a second copy has its own name: \((try? w.files.list("/music/Downloads")) ?? [])")
        // Carl keeps a song in line for ever; anna, done with hers, takes it over.
        let carl = Rogue(w.net, port: 3000)
        carl?.say(SlskServer.login("carl", "x"))
        carl?.say(SlskServer.number(SlskServer.setWaitPort, 3090))
        let net = w.net, listener = get { try? await net.listen(port: 3090, loopbackOnly: true) } ?? nil
        let both = store.download(FoundMusic(id: "g", name: FoundName(folder: "Shared Out"), copies: ["carl", "anna"].map { FoundCopy(user: $0, free: true, speed: 9, queue: 0, files: [anna1, SlskFile(path: two.path, size: 900_000)]) }, isAlbum: true))
        p.expect(w.until(tick: true) { both?.items.last?.state == .done && both?.items.first?.state == .asking }, "one each: \(both?.items.map(\.state) ?? [])")
        let line = Rogue(w.net, port: 3010)
        line?.say(SlskPeer.hello("carl", "P")); line?.say(SlskPeer.place(anna1.path, 400))
        p.expect(w.until { both?.items.first?.state == .queued(400) }, "in line: \(String(describing: both?.items.first?.state))")
        both?.items.first?.stuck = 16
        p.expect(w.until(tick: true) { both?.isDone == true } && both?.items.map(\.user) == ["anna", "anna"], "handed on: \(both?.items.map(\.state) ?? [])")
        listener?.close()
        // Nobody left: it waits, and goes on when they are back.
        let engine = bert.engine
        _ = get { await engine.signOut(); return true }
        _ = wait { get { await server.counts["bert"] != nil } == true }
        store.clearFinished()
        let late = store.download([two], from: "bert", folder: SlskPath(two.path.folder))
        p.expect(w.until(tick: true) { if case .waiting(let t)? = late?.items.first?.state { t > 100 } else { false } }, "nobody there: \(String(describing: late?.items.first?.state))")
        bert.come(port: 3070, server: 3000)
        _ = get { await server.say("me", SlskWriter.message(SlskServer.userStatus) { $0.string("bert"); $0.u32(2); $0.bool(false) }); return true }
        p.expect(w.until(tick: true) { late?.isDone == true }, "back again: \(String(describing: late?.items.first?.state))")
        // Paused stays paused over a launch; cancelled leaves nothing.
        _ = get { await engine.signOut(); return true }
        if let b = store.download([SlskFile(path: two.path, size: 900_001)], from: "bert", folder: SlskPath("x")) {
            store.pause(b)
            store.disconnect()
            w.relaunch()
            p.expect(w.store.batches.first?.isPaused == true, "paused: \(String(describing: w.store.batches.first?.items.first?.state))")
            w.store.batches.first.map(w.store.cancel)
            p.expect(!w.store.batches.contains { $0.isPaused }, "cancelled")
        }
        w.store.disconnect()
        return p.list
    }

    /// Somebody who follows no rules: bytes on a socket.
    final class Rogue: Sendable {
        let socket: any Socket
        init?(_ net: any Sockets, port: UInt16) {
            guard let s = SoulseekSelfTests.get({ try? await net.connect(host: "127.0.0.1", port: port, timeout: 2) }), let s else { return nil }
            socket = s
        }
        func say(_ bytes: [UInt8]) { let s = socket; _ = SoulseekSelfTests.get { try? await s.send(bytes); return true } }
        /// Whether the other side hung up, reading what it says until then.
        func isCut() -> Bool {
            let s = socket
            return SoulseekSelfTests.get { () async -> Bool in
                let reading = Task { while let b = try? await s.receive(atMost: 1 << 16), !b.isEmpty {}; return true }
                let late = Task { try? await Task.sleep(for: .seconds(2)); reading.cancel(); return false }
                let ended = await reading.value, inTime = !late.isCancelled
                late.cancel()
                return ended && inTime
            } ?? false
        }
    }

    @MainActor static func hostile() -> [String] {
        var p = MusicSelfTests.Problems()
        for h in ["127.0.0.1", "10.1.2.3", "192.168.1.1", "172.20.0.1", "169.254.1.1", "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "::1", "router"] { p.expect(!SlskEngine.isPublic(h), "\(h) would be dialed") }
        for h in ["8.8.8.8", "172.32.0.1", "193.168.0.1", "100.128.0.1"] { p.expect(SlskEngine.isPublic(h), "\(h) would not be dialed") }
        p.expect(SlskFile.isDisguised([0x4D, 0x5A, 0x90, 0]) && SlskFile.isDisguised(Array("#!/bin/sh".utf8)) && !SlskFile.isDisguised(Array("fLaC".utf8)) && !SlskFile.isDisguised(Array("ID3".utf8)) && !SlskFile.isDisguised([]), "what files begin with")
        p.expect(SlskPath("a\\x\u{202E}3pm.exe\n").name == "x3pm.exe" && FoundName(folder: "m\\A\u{200B}b - D\u{2066}usk").title == "Dusk", "hidden marks are shown: \(Array(SlskPath("a\\x\u{202E}3pm.exe\n").name.unicodeScalars)) \(FoundName(folder: "m\\A\u{200B}b - D\u{2066}usk"))")

        let w = World(HeadlessSockets()), store = w.store, server = w.server
        let anna = Person("anna", w.net)
        anna.come(port: 3030, server: 3000)
        guard w.signIn() else { return ["no sign-in: \(store.connection)"] }
        let path = SlskPath("Music\\x\\a.flac")
        func offer(_ size: UInt64) -> [UInt8] { SlskPeer.offer(path, size: size, token: 77) }
        // A list nobody asked for is not read, however small it says it is.
        if let eve = Rogue(w.net, port: 3010) {
            eve.say(SlskPeer.hello("eve", "P"))
            eve.say(SlskPeer.shares([]))
            p.expect(eve.isCut(), "a list nobody asked for is taken")
        } else { p.expect(false, "nobody listens") }
        if let eve = Rogue(w.net, port: 3010) {
            eve.say(SlskPeer.hello("eve", "P"))
            eve.say([0, 0, 0, 3, 99, 0, 0, 0])   // 48 MB of something unknown
            p.expect(eve.isCut(), "a flood is waited for")
        }
        // Carl is who he says, but his files are not.
        let carlServer = Rogue(w.net, port: 3000)
        carlServer?.say(SlskServer.login("carl", "x"))
        carlServer?.say(SlskServer.number(SlskServer.setWaitPort, 3090))
        let net = w.net, listener = get { try? await net.listen(port: 3090, loopbackOnly: true) } ?? nil
        func asked(_ user: String) -> SoulseekStore.Item? {
            store.clearFinished()
            store.batches.forEach(store.cancel)
            return store.download([SlskFile(path: path, size: 1000)], from: user, folder: SlskPath("x"))?.items.first
        }
        let big = asked("carl")
        p.expect(w.until(tick: true) { big?.state == .asking }, "asked: \(String(describing: big?.state))")
        if let carl = Rogue(w.net, port: 3010) {
            carl.say(SlskPeer.hello("carl", "P"))
            carl.say(offer(1 << 50))
            p.expect(w.until { if case .failed = big?.state { true } else { false } }, "a petabyte is refused: \(String(describing: big?.state))")
            let program = asked("carl"), body = Array("MZ".utf8) + [UInt8](repeating: 0, count: 998)
            p.expect(w.until(tick: true) { program?.state == .asking }, "asked again")
            carl.say(offer(1000))
            p.expect(w.until { program?.state == .starting }, "a real offer is taken: \(String(describing: program?.state))")
            if let f = Rogue(w.net, port: 3010) {
                var t = SlskWriter()
                t.u32(77)
                f.say(SlskPeer.hello("carl", "F")); f.say(t.bytes); f.say(body)
            }
            p.expect(w.until { if case .failed = program?.state { true } else { false } }, "a program is kept: \(String(describing: program?.state))")
            p.expect(((try? w.files.list("/data/Soulseek/Incoming")) ?? []).isEmpty && !w.files.exists("/music/Downloads"), "it left something behind")
        }
        // Somebody at another address says he is anna.
        _ = get { await server.move("anna"); await server.hide("anna"); return true }
        let wanted = asked("anna")
        store.tick()
        if let mallory = Rogue(w.net, port: 3010) {
            mallory.say(SlskPeer.hello("anna", "P"))
            mallory.say(offer(1000))
            p.expect(mallory.isCut(), "an impostor is heard")
            store.drain()
            p.expect(wanted?.state != .starting && wanted?.state != .running, "an impostor sends: \(String(describing: wanted?.state))")
        }
        get { listener?.close(); return true }.map { _ in }
        store.disconnect()
        return p.list
    }

    @MainActor static func privacy() -> [String] {
        var p = MusicSelfTests.Problems()
        let shares = SlskShares(["/music/A/1.flac", "/Users/me/secret/2.flac", "/music/.hidden/3.flac", "/disk/B/4.flac", "/music2/5.flac"].map { ScratchTracks.track(title: "t", artist: "a", album: "b", path: $0) }, roots: ["/music", "/disk"])
        p.expect(shares.folders.map(\.path.text) == ["Music\\disk\\B", "Music\\music\\A"], "others see \(shares.folders.map(\.path.text))")
        p.expect(shares.search("music -disk", excluding: []).count == 1 && shares.search("music", excluding: ["disk"]).count == 1 && shares.search("music nothing", excluding: []).isEmpty, "searches of it")

        let w = World(HeadlessSockets())
        // A file from before these settings still opens.
        try? w.files.createDirectory("/data/Soulseek")
        try? w.files.write(Array(#"{"name":"me","ready":true,"sharing":false,"slots":2,"quality":"any","freeOnly":false,"order":"best","recent":["old one"],"batches":[],"nextID":5}"#.utf8), to: "/data/Soulseek/state.json")
        w.secrets.setSecret("soulseek:me", "pw")
        w.store = SoulseekStore(library: w.library, folder: "/data", files: w.files, sockets: w.net, secrets: w.secrets)
        w.open()
        let store = w.store
        p.expect(store.saved.name == "me" && store.saved.recent == ["old one"], "yesterday's file: \(store.saved)")
        store.launch()
        p.expect(store.connection == .off, "nothing to do, yet it signs in at launch")
        let anna = Person("anna", w.net), bert = Person("bert", w.net)
        anna.come(port: 3030, server: 3000); bert.come(port: 3050, server: 3000)
        store.isShown = { true }
        store.visit()
        // Words typed before the connection is up are sent once it is.
        store.search("lamps")
        p.expect(w.until(tick: true) { store.search?.found.first?.copies.count == 2 }, "a search while connecting: \(store.connection) \(store.search?.found.first?.copies.count ?? 0)")
        store.block("anna")
        p.expect(w.until { store.search?.found.first?.copies.map(\.user) == ["bert"] }, "blocked, yet shown")
        store.search("quiet")
        p.expect(w.until(tick: true) { store.search?.found.first?.copies.map(\.user) == ["bert"] }, "blocked, yet answers")
        let song = SlskFile(path: SlskPath("Music\\The Lamps\\The Lamps - Quiet Rooms (1999) [FLAC]\\01. Lantern 1.flac"), size: 400_000)
        let one = store.download([song], from: "anna", folder: SlskPath("x"))
        p.expect(w.until(tick: true) { one?.items.first?.state == .failed("You blocked them") }, "blocked, yet asked: \(String(describing: one?.items.first?.state))")
        store.unblock("anna")
        one.map(store.resume)
        p.expect(w.until(tick: true) { one?.isDone == true }, "unblocked: \(String(describing: one?.items.first?.state))")
        p.expect(store.saved.recent == ["quiet", "lamps", "old one"], "remembered: \(store.saved.recent)")
        store.remembersSearches = false
        store.search("nobody knows")
        store.finishSaving()
        let state = (try? w.files.read("/data/Soulseek/state.json")).map { String(decoding: $0, as: UTF8.self) } ?? ""
        p.expect(store.saved.recent.isEmpty && !state.contains("nobody knows") && !state.contains("lamps\""), "a search is written down")
        // Ten minutes elsewhere in the app, and the network is left alone.
        store.tick()
        store.isShown = { false }
        store.resting -= 590; store.tick()
        p.expect(store.isOn, "offline too soon")
        store.resting -= 20; store.tick()
        p.expect(store.connection == .off, "still online: \(store.connection)")
        store.visit()
        p.expect(w.until { store.isOn }, "back with the page")
        store.stayOffline()
        store.visit()
        p.expect(store.connection == .off, "offline means offline")
        w.relaunch()
        w.store.visit()
        p.expect(w.store.connection == .off, "also after a launch")
        w.store.forget()
        p.expect(w.store.saved.recent.isEmpty && w.store.batches.isEmpty && w.store.blocked.isEmpty, "forgetting leaves a trace")
        for e in [anna.engine, bert.engine] { _ = get { await e.signOut(); return true } }
        return p.list
    }

    @MainActor static func page(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let w = World(HeadlessSockets()), store = w.store
        let taken = Person("taken", w.net)
        taken.come(port: 3030, server: 3000)
        let browser = Browser(library: w.library)
        browser.finder = store
        browser.open(.findMusic)
        let main = MainWindow(player: Player(library: w.library, outputEnabled: false), browser: browser, fonts: fonts, customize: CustomizeStore(), themes: ThemeManager(), settings: AppSettings())
        let tree = ViewTree(main, environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        func settle() { for _ in 0..<40 { tree.update(); tree.tick(0.05) } }
        func click(_ id: String) {
            settle()
            p.expect(tree.click(id: id), "no \(id) on the page")
            settle()
        }
        click("find-start")
        store.page.name = "taken"
        click("find-continue")
        p.expect(w.until { if case .refused = store.connection { true } else { false } }, "taken: \(store.connection)")
        settle()
        p.expect(tree.frame(ofID: "find-problem") != nil, "a taken name says so")
        store.page.name = "me"
        click("find-continue")
        p.expect(w.until { store.isOn }, "signed in: \(store.connection)")
        click("find-folder-continue")
        click("find-share-yes")
        click("find-finish")
        p.expect(store.isSetUp && store.saved.sharing, "set up: \(store.saved)")
        store.page.query = "quiet rooms"
        store.search("quiet rooms")
        p.expect(w.until(tick: true) { store.search?.found.isEmpty == false }, "found")
        click("find-get")
        p.expect(w.until(tick: true) { store.batches.first?.isDone == true }, "got: \(String(describing: store.batches.first?.items.map(\.state)))")
        click("find-tab-transfers")
        p.expect(tree.frame(ofID: "find-batch") != nil, "it is on the list")
        store.disconnect()
        return p.list
    }
}
