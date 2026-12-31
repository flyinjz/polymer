// What Find Music costs with a large library, a flood of answers and a fast connection.
import Polymer

extension SoulseekSelfTests {
    @MainActor static func speed(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let clock = ContinuousClock()
        /// Milliseconds; past `limit` it is a problem.
        func time<T>(_ what: String, limit: Double, _ work: () -> T) -> T {
            let start = clock.now, out = work(), ms = (clock.now - start) / .milliseconds(1)
            Platform.process.writeStandardError("find-speed \(what): \(Format.decimal(ms, places: 1)) ms\n")
            p.expect(ms < limit, "\(what) took \(Int(ms)) ms, at most \(Int(limit))")
            return out
        }
        // A library of 50,000 songs, and what others search for: common words, rare ones, ones nobody has.
        let words = ["night", "river", "glass", "the", "love", "harbor", "signal", "amber", "north", "echo", "paper", "winter"]
        let tracks = (0..<50_000).map { i in
            let artist = "\(words[i / 500 % 12]) \(words[i / 90 % 12])", album = "\(words[i / 10 % 12]) \(i / 10)"
            var t = ScratchTracks.track(title: "\(words[i % 12]) \(i)", artist: artist, album: album, path: "/music/\(artist)/\(artist) - \(album)/\(i % 10) \(words[i % 12]) \(i).flac")
            t.size = 20_000_000 + i; t.format = "FLAC"; t.duration = 200
            return t
        }
        let shares = time("50,000 songs made ready to share", limit: 8000) { SlskShares(tracks, roots: ["/music"]) }
        let asked = ["music the love", "the", "flac night", "river 4711", "zebra", "love glass -night", "harbor 2000 signal", "metallica one"]
        let found = time("1,000 searches answered", limit: 2000) { (0..<1000).reduce(0) { $0 + shares.search(asked[$1 % 8], excluding: ["bad phrase"]).count } }
        p.expect(found > 10_000, "\(found) found")
        let packed = Array(shares.list[8...])
        let folders = time("a list of 50,000 files read", limit: 4000) { try? SlskIn.shares(packed) }
        p.expect(folders?.count == 5000, "\(folders?.count ?? -1) folders")
        // 1,000 people answer with 100 files each.
        let replies = (0..<1000).map { u in
            SlskReply(user: "u\(u)", token: 1, files: (0..<100).map { i in
                let album = (u * 7 + i / 10) % 3000
                return SlskFile(path: SlskPath("Music\\Artist \(album % 40)\\Artist \(album % 40) - Album \(album) (1999)\\0\(i % 10) Song \(i % 10).flac"), size: UInt64(1_000_000 + album * 10 + i % 10), seconds: 200, sampleRate: 44_100, bitDepth: 16)
            }, free: u % 3 == 0, speed: u * 1000, queue: u % 9)
        }
        var index = FoundIndex()
        time("1,000 answers sorted into albums", limit: 6000) { for r in replies { index.add(r) } }
        let list = time("the finds put in order", limit: 500) { index.list(.any, freeOnly: false, .best) }
        p.expect(list.count == 3000, "\(list.count) finds")
        // The page with all of them, and the interface's share of the work when a new list comes.
        let library = MusicLibrary(dataFolder: "/data", musicFolder: "/music", files: InMemoryFileSystem(), watcher: HeadlessFileWatcher())
        let store = SoulseekStore(library: library, folder: nil, files: InMemoryFileSystem(), sockets: HeadlessSockets(), secrets: HeadlessSecrets())
        var saved = SoulseekStore.Saved()
        saved.name = "me"; saved.ready = true
        let browser = Browser(library: library)
        browser.finder = store
        store.preview(connection: .on, saved: saved, search: ("x", Array(replies.prefix(1))))
        browser.open(.findMusic)
        let main = MainWindow(player: Player(library: library, outputEnabled: false), browser: browser, fonts: fonts, customize: CustomizeStore(), themes: ThemeManager(), settings: AppSettings())
        let tree = ViewTree(main, environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        tree.update(); tree.tick(0.05); tree.update()
        store.preview(connection: .on, saved: saved, search: ("x", replies))
        time("3,000 finds shown", limit: 1000) { tree.update() }
        store.setFilter { $0.order = .copies }
        p.expect(tree.frame(ofID: "find-row") != nil, "rows")
        time("a second look at them", limit: 500) { store.search?.held = true; store.page.toggle("none"); tree.update() }

        // One file of 300 MB over this computer's TCP, to the disk.
        let folder = Path.join(Platform.process.environment("TMPDIR") ?? "/tmp", "i2s-find-speed"), size = 300 << 20
        try? Platform.files.remove(folder)
        try? Platform.files.createDirectory(folder)
        defer { try? Platform.files.remove(folder) }
        let chunk = body(1 << 20, seed: 3), source = Path.join(folder, "a.flac")
        for _ in 0..<300 { try? Platform.files.append(chunk, to: source) }
        var t = ScratchTracks.track(title: "a", artist: "x", album: "y", path: source)
        t.size = size; t.format = "FLAC"
        let server = FakeSlskServer(), net = Platform.sockets, said = AsyncInbox<SlskEvent>(), quiet = AsyncInbox<SlskEvent>()
        let from = SlskEngine(sockets: net) { quiet.put($0) }, to = SlskEngine(sockets: net) { said.put($0) }
        let share = SlskShares([t], roots: [folder])
        _ = get {
            try? await server.run(net, port: 47_410)
            await from.share(share, slots: 1)
            await from.signIn(SlskAccount(name: "from", password: "x", host: "127.0.0.1", port: 47_410, listen: 47_420, loopbackOnly: true))
            await to.signIn(SlskAccount(name: "to", password: "x", host: "127.0.0.1", port: 47_410, listen: 47_440, loopbackOnly: true))
            return true
        }
        var heard: [SlskEvent] = []
        func signedIn(_ box: AsyncInbox<SlskEvent>) -> Bool { heard += box.drain(); return heard.contains { if case .signedIn = $0 { true } else { false } } }
        _ = wait { signedIn(said) }
        heard = []
        _ = wait { signedIn(quiet) }
        heard = []
        let target = Path.join(folder, "b.flac")
        time("300 MB fetched", limit: 20_000) {
            _ = get { await to.download(1, "from", SlskPath("Music\\a.flac"), size: UInt64(size), to: target, part: target + ".part"); return true }
            _ = wait(20) { heard += said.drain(); return heard.contains { if case .download(1, .done, _, _) = $0 { true } else { false } } }
        }
        p.expect((try? Platform.files.info(target).size) == size, "it arrived whole: \(String(describing: heard.last))")
        _ = get { await from.signOut(); await to.signOut(); return true }
        return p.list
    }
}
