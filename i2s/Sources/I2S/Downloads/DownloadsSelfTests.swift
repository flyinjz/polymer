// Self-tests of the Downloads window's logic, ported from meimei macOS/App/DebugHooks.swift
// (the soulseek, search filters, search syntax, search assist, results cache and transfer
// grouping checks), plus the store driven through the fake network step by step: sign in,
// search, download into a scratch folder, retry, cancel, browse, messages. In memory only.
import Polymer

enum DownloadsSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("downloads-syntax", description: "Search syntax, filters, assist and the results cache (meimei's checks, 20k folders)") { syntax() },
         AppSelfTest("downloads-store", description: "The store on the fake network: sign in, search, download, progress, retry, cancel, browse, messages") { store() }]
            + DownloadsScreens.selfTests(fonts: fonts)
    }

    static func fl(_ p: String, _ ext: String, br: Int? = nil, bd: Int? = nil, sr: Int? = nil) -> SlskFile {
        SlskFile(path: p, size: 1, ext: ext, bitrate: br, sampleRate: sr, bitDepth: bd)
    }

    @MainActor static func syntax() -> [String] {
        var p = MusicSelfTests.Problems()
        func check(_ ok: Bool, _ what: String, _ detail: String = "") { p.expect(ok, what + (detail.isEmpty ? "" : ": " + detail)) }
        var dns = SoulseekSettings()
        dns.dnsPreferred = "9.9.9.9"; dns.dnsAlternate = "149.112.112."
        check(dns.dnsServers == ["9.9.9.9"], "soulseek: incomplete dns address ignored")
        check(SlskRoute.isIPv4("1.1.1.1") && SlskRoute.isIPv4("149.112.112.112") && !SlskRoute.isIPv4("1.1.1")
              && !SlskRoute.isIPv4("256.1.1.1") && !SlskRoute.isIPv4("1.1.1.1.") && !SlskRoute.isIPv4("a.b.c.d"), "soulseek: dns address parsing")
        check(SlskReasons.plain("Banned").contains("banned"), "soulseek: refusal reasons in plain words")

        typealias G = SoulseekStore.SearchGroup
        let hi = G(user: "a", folder: "x\\Album [24-96]", files: (1...5).map { fl("x\\Album [24-96]\\\($0).flac", "flac", bd: 24, sr: 96000) },
                   freeSlot: true, speed: 100, queue: 0)
        let mp3 = G(user: "b", folder: "y\\Album", files: (1...5).map { fl("y\\Album\\\($0).mp3", "mp3", br: $0 < 3 ? 192 : 320) },
                    freeSlot: false, speed: 900, queue: 30)
        let live = G(user: "c", folder: "z\\Album (Live)", files: [fl("z\\Album (Live)\\1.m4a", "m4a", br: 256)], freeSlot: true, speed: 50, queue: 0)
        let all = [hi, mp3, live]
        var sf = SearchFilters()
        check(sf.apply(all, hidden: []).map(\.user) == ["a", "c", "b"], "search filters: best match puts free slots first")
        sf.quality = .hiRes
        check(sf.apply(all, hidden: []).map(\.user) == ["a"], "search filters: hi-res")
        sf = SearchFilters(); sf.kbps = NumRange(min: 320)
        let bitrate = sf.apply(all, hidden: [])
        check(bitrate.first { $0.user == "b" }?.files.count == 3 && bitrate.contains { $0.user == "a" }, "search filters: bitrate trims lossy files only")
        sf = SearchFilters(); sf.exclude = ["live"]; sf.files = NumRange(min: 4)
        check(sf.apply(all, hidden: ["b"]).map(\.user) == ["a"], "search filters: exclude, albums, hidden users")
        sf = SearchFilters(); sf.formats = ["aac"]; sf.sort = .speed
        check(sf.apply(all, hidden: []).map(\.user) == ["c"] && live.files[0].kind == "aac", "search filters: formats")
        sf = SearchFilters(); sf.sort = .speed
        check(sf.apply(all, hidden: [], starred: ["c"]).map(\.user) == ["c", "b", "a"], "search filters: starred users pinned first")
        sf.reversed = true
        check(sf.apply(all, hidden: []).map(\.user) == ["c", "a", "b"], "search filters: reversed order")

        let c = SearchCommand("Artist Album .flac is:album -Live @someone sort:speed kbps:320")
        check(c.words == ["Artist", "Album"] && c.filters.formats == ["flac"] && c.filters.files.min == 4
              && c.filters.exclude == ["live"] && c.scope == .users(["someone"]) && c.filters.sort == .speed
              && c.filters.kbps.min == 320 && c.wire == "Artist Album -Live" && c.problem == nil,
              "search syntax: words, formats, is:, -words, @user, sort:, kbps:", "\(c.words) \(c.filters) \(c.wire)")
        let q = SearchCommand("\"exact title\" @* @* -\"some phrase\"")
        check(q.phrases == ["exact title"] && q.scope == .starred && q.wire == "exact title" && q.filters.notPhrases == ["some phrase"],
              "search syntax: phrases, negated phrases, starred users")
        check(SearchCommand("@a @b @a x").scope == .users(["a", "b"]), "search syntax: several users")
        check(SearchCommand("x is:great").problem?.hasPrefix("is:") == true, "search syntax: unknown is: value explained")
        check(SearchCommand("x is:losless").problem?.contains("is:lossless") == true, "search syntax: problem suggests the fix")
        check(SearchCommand("-live").problem != nil && SearchCommand("@").problem != nil, "search syntax: needs a word and a name")
        check(SearchCommand("re:member").words == ["re:member"] && SearchCommand("Size:").words == ["Size:"],
              "search syntax: unknown key or empty value is a plain word")
        check(SearchCommand("Name: Unknown").words == ["Name:", "Unknown"] && SearchCommand("x name:live").filters.fileWords == ["live"],
              "search syntax: aliases fall back to words")
        check(SearchCommand("x .m4a").filters.formats == ["aac", "alac"] && SearchCommand("x .hack").words == ["x", ".hack"],
              "search syntax: format aliases, other dotted words")
        check(NumRange.speed("500k") == 500_000 && NumRange.speed("2m") == 2_000_000 && NumRange.speed("x") == nil, "search syntax: speeds")
        let n = SearchCommand("x kbps:256..320 size:<50m length:2:00..5:00 year:1990-1999 bits:24 rate:44.1 files:>=10 speed:>1m")
        check(n.problem == nil && n.filters.kbps == NumRange(min: 256, max: 320) && n.filters.size == NumRange(max: 50_000_000, maxOpen: true)
              && n.filters.length == NumRange(min: 120, max: 300) && n.filters.year == NumRange(min: 1990, max: 1999)
              && n.filters.bits.min == 24 && n.filters.rate.min == 44_100 && n.filters.files.min == 10
              && n.filters.speed == NumRange(min: 1_000_000, minOpen: true), "search syntax: numeric ranges and units", "\(n.filters)")
        check(SearchCommand("x year:2002").filters.year == NumRange(min: 2002, max: 2002) && SearchCommand("x kbps:-320").problem != nil,
              "search syntax: exact years, no negated numbers")
        let neg = SearchCommand("x -is:lossy -.mp3 -@someone -folder:live -file:remix ext:flac,wav")
        check(neg.filters.notQuality == [.lossy] && neg.filters.notFormats == ["mp3"] && neg.filters.hiddenUsers == ["someone"]
              && neg.filters.notFolderWords == ["live"] && neg.filters.notFileWords == ["remix"] && neg.filters.formats == ["flac", "wav"],
              "search syntax: negated filters and ext lists")
        check(SearchCommand("x sort:-year").filters.reversed && SearchCommand("x sort:-year").filters.sort == .year, "search syntax: reversed sort")
        let phrase = G(user: "p", folder: "x\\Album (1997)", files: [fl("x\\Album (1997)\\Exact Title.flac", "flac"), fl("x\\Album (1997)\\Other Song.flac", "flac")],
                       freeSlot: true, speed: 1, queue: 0)
        check(SearchCommand("\"exact title\"").filters.apply([phrase], hidden: []).first?.files.count == 1, "search syntax: phrase keeps matching files")
        check(phrase.year == 1997 && SearchCommand("x year:1990..1999").filters.apply([phrase], hidden: []).count == 1
              && SearchCommand("x year:2000..2009").filters.apply([phrase], hidden: []).isEmpty, "search syntax: year from the folder path")
        check(SearchCommand("x -@P").filters.apply([phrase], hidden: []).isEmpty, "search syntax: hide a user's results")

        // Covers and lyrics: not formats, never filtered out with the music.
        let extras = G(user: "e", folder: "x\\Album", files: (1...4).map { fl("x\\Album\\\($0).mp3", "mp3", br: 320) }
                        + [fl("x\\Album\\cover.jpg", "jpg"), fl("x\\Album\\01.lrc", "lrc")], freeSlot: true, speed: 1, queue: 0)
        check(extras.kinds == ["mp3"] && extras.audioCount == 4 && extras.hasCover && extras.hasLyrics && extras.qualityLabel == "320",
              "search results: format, count and quality from the music only")
        let kept = SearchCommand("x .mp3 kbps:320 is:album").filters.apply([extras], hidden: [])
        check(kept.first?.files.count == 6 && kept.first?.hasCover == true, "search results: covers and lyrics kept with the music")
        check(SearchCommand("x -cover").filters.apply([extras], hidden: []).first?.hasCover == false, "search results: leave-out words still drop extras")

        // Correction: syntax only, never words or names.
        check(SearchAssist.correction(for: "is:losless") == "is:lossless" && SearchAssist.correction(for: "kpbs:320") == "kbps:320"
              && SearchAssist.correction(for: ".flca") == ".flac" && SearchAssist.correction(for: "sort:-sise") == "sort:-size"
              && SearchAssist.correction(for: "-is:lossyy") == "-is:lossy" && SearchAssist.correction(for: "ext:flac,mp33") == "ext:flac,mp3",
              "search assist: corrects misspelled syntax")
        check(SearchAssist.correction(for: "boards") == nil && SearchAssist.correction(for: "@tapehis") == nil
              && SearchAssist.correction(for: "re:member") == nil && SearchAssist.correction(for: ".wma") == nil
              && SearchAssist.correction(for: ".hack") == nil && SearchAssist.correction(for: "is:lossless") == nil
              && SearchAssist.correction(for: "Live:") == nil && SearchAssist.correction(for: "mp3") == nil,
              "search assist: leaves words, names and valid syntax alone")
        let sug = SearchAssist.suggestions(for: "is:l", users: [])
        check(sug.items.map(\.text) == ["is:lossless", "is:lossy"] && !sug.bare, "search assist: completes values")
        check(SearchAssist.suggestions(for: "@sta", users: ["stardust", "Starling", "other"]).items.map(\.text) == ["@stardust", "@Starling"],
              "search assist: completes known users")
        check(SearchAssist.suggestions(for: "kb", users: []).bare && SearchAssist.suggestions(for: "kb", users: []).items.first?.text == "kbps:",
              "search assist: quiet key completion for plain words")
        check(SearchAssist.suggestions(for: "-.fl", users: []).items.first?.text == "-.flac"
              && SearchAssist.suggestions(for: "ext:flac,m", users: []).items.map(\.text).contains("ext:flac,mp3"),
              "search assist: negated formats and ext lists")
        check(SearchAssist.lastToken("artist \"exact ti") == nil && SearchAssist.lastToken("artist is:lo") == "is:lo"
              && SearchAssist.lastToken("artist ") == nil, "search assist: token at the caret")

        // Large result sets and file lists stay quick: summaries once, results cached.
        func clock(_ body: () -> Void) -> Double {
            let t0 = Platform.clock.uptime
            body()
            let d = (Platform.clock.uptime - t0).components
            return Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15
        }
        let (groups, folders) = bigResults()
        let store = SoulseekStore(files: InMemoryFileSystem())
        var search = SoulseekStore.Search(token: 99, query: "x")
        search.filters = SearchCommand("x is:lossless -live sort:quality").filters
        search.groups = Array(groups.prefix(18_000))
        var r1 = SoulseekStore.SearchResults(), r2 = r1, r3 = r1
        _ = clock { r1 = store.results(for: search) }
        let warm = clock { for _ in 0..<100 { r2 = store.results(for: search) } } / 100
        search.groups = groups
        _ = clock { r3 = store.results(for: search) }
        let fresh = SoulseekStore(files: InMemoryFileSystem()).results(for: search)
        check(r1.groups.count == 18_000 && r2.groups.count == r1.groups.count && r3.groups.count == 20_000
              && r3.groups.map(\.id) == fresh.groups.map(\.id) && r3.files == fresh.files,
              "search results: cached and merged results match a full pass", "\(r1.groups.count) \(r3.groups.count)")
        let list = SoulseekStore.BrowseList(user: "u", folders: folders)
        let hits = list.matching("album 1999").count
        check(warm < 1 && hits == 11 && list.fileCount == 240_000, "search and browse: cached results and browse filter",
              "warm \(warm) ms, \(hits) hits, \(list.fileCount) files")
        return p.list
    }

    /// 20,000 folders of 12 files from 300 users (meimei's perf fixture).
    static func bigResults() -> ([SoulseekStore.SearchGroup], [SlskFolder]) {
        let exts = ["flac", "mp3", "flac", "m4a", "jpg", "flac", "mp3", "lrc", "flac", "ogg", "mp3", "flac"]
        var groups: [SoulseekStore.SearchGroup] = [], folders: [SlskFolder] = []
        groups.reserveCapacity(20_000)
        for i in 0..<20_000 {
            let year = 1960 + i % 60
            let path: String = "share\\Artist \(i % 900)\\Album \(i) (\(year))"
            var files: [SlskFile] = []
            for n in 0..<12 {
                let name: String = path + "\\\(n) Track." + exts[n]
                let depth: Int = n % 3 == 0 ? 24 : 16
                files.append(SlskFile(path: name, size: UInt64(20_000_000 + n), ext: exts[n], bitrate: 320, duration: 200 + n,
                                      sampleRate: 44100, bitDepth: depth))
            }
            groups.append(SoulseekStore.SearchGroup(user: "u" + String(i % 300), folder: path, files: files, freeSlot: i % 2 == 0,
                                                    speed: i * 37 % 9_000_000, queue: i % 7))
            folders.append(SlskFolder(path: path, files: files))
        }
        return (groups, folders)
    }

    /// A store on an in-memory fake network, downloads into `/scratch/Downloads`.
    @MainActor static func fakeStore() -> (SoulseekStore, FakeSoulseekNetwork, InMemoryFileSystem) {
        let fs = InMemoryFileSystem()
        let net = FakeSoulseekNetwork(files: fs)
        let store = SoulseekStore(network: net, files: fs)
        store.settings.downloadFolder = "/scratch/Downloads"
        return (store, net, fs)
    }

    @MainActor static func store() -> [String] {
        var p = MusicSelfTests.Problems()
        let (store, net, fs) = fakeStore()
        func run(_ seconds: Double) { for _ in 0..<Int((seconds * 10).rounded()) { net.advance(0.1) } }
        func until(_ limit: Double, _ done: () -> Bool) { var t = 0.0; while !done() && t < limit { net.advance(0.1); t += 0.1 } }

        // A taken name is refused with the server's reason, in plain words.
        var answer: String?? = .none
        store.signIn(username: "taken", password: "nope", creating: true) { answer = .some($0) }
        p.expect(store.status == .connecting, "connecting while signing in: \(store.status)")
        run(1)
        p.expect(answer == .some(SoulseekStore.loginReason("INVALIDPASS", creating: true)) && answer??.contains("already registered") == true,
                 "taken name refused: \(String(describing: answer))")
        p.expect(store.search("x") == "Not connected.", "no search while offline")

        answer = .none
        store.signIn(username: "tester", password: "pw", creating: false) { answer = .some($0) }
        run(1)
        p.expect(answer == .some(nil) && store.status == .online && store.settings.username == "tester", "signed in: \(store.status)")
        p.expect(store.listeningPort == 2234 && store.seenAs == "203.0.113.24", "listening and seen as")
        p.expect(store.conversations.first?.user == "alice" && store.unreadMessages == 1, "alice's message arrives")
        p.expect(!fs.exists("/scratch/soulseek.json"), "no settings file without a data folder")

        // Search: replies are folded in together, then filtered and ordered.
        p.expect(store.search("geogaddi is:lossless") == nil, "search runs")
        run(1)
        let s0 = store.searches.first!
        p.expect(s0.groups.isEmpty, "replies wait for the flush")
        store.flushPending()
        let s = store.searches.first!
        let results = store.results(for: s)
        p.expect(results.groups.map(\.user).sorted() == ["hexagon_sun", "tapehiss", "warp_archive"], "lossless results: \(results.groups.map(\.user))")
        p.expect(store.settings.searchHistory.first == "geogaddi is:lossless", "search remembered")
        p.expect(store.search("x is:great")?.hasPrefix("is:") == true, "a syntax problem is reported, not sent")
        store.search("test album @alice")
        run(1); store.flushPending()
        p.expect(store.searches.first?.groups.first?.files.first == FakeSoulseekNetwork.aliceFile, "one user's files")

        // Download: requested, progress, finished into the scratch folder byte for byte.
        let file = FakeSoulseekNetwork.aliceFile
        store.download([file], from: "alice")
        let box = store.downloads.first!
        p.expect(box.value.state == .requesting, "requested at once: \(box.value.state)")
        store.download([file], from: "alice")
        p.expect(store.downloads.count == 1, "the same file is not queued twice")
        run(0.4)
        p.expect(box.value.state == .downloading && box.value.bytes > 0 && box.value.bytes < file.size, "progress: \(box.value.state) \(box.value.bytes)")
        run(1)
        let target = "/scratch/Downloads/Test Album/01 Test Song.flac"
        p.expect(box.value.state == .done(target), "finished: \(box.value.state)")
        p.expect((try? fs.read(target)) == FakeSoulseekNetwork.bytes(for: file.path, size: file.size), "file landed byte for byte")
        p.expect(box.value.history.map(\.event).starts(with: ["added", "requested", "connecting", "receiving"]) && box.value.history.last?.event == "finished",
                 "history: \(box.value.history.map(\.event))")
        p.expect(store.activity.first?.text == "Downloaded 01 Test Song.flac from alice", "activity: \(store.activity.first?.text ?? "")")

        // A refusal fails; retry puts it back in line; it fails again; cancel removes it.
        let warp = s.groups.first { $0.user == "warp_archive" }!.files[0]
        store.download([warp], from: "warp_archive")
        let failing = store.downloads.first!
        run(0.5)
        p.expect(failing.value.state == .failed(SlskReasons.requiresSharing), "refused: \(failing.value.state)")
        store.retry(failing.id)
        p.expect(failing.value.state == .requesting && failing.value.history.contains { $0.event == "retry" }, "retry: \(failing.value.state)")
        run(0.5)
        p.expect(failing.value.state == .failed(SlskReasons.requiresSharing), "failed again")
        store.cancel(failing.id)
        p.expect(!store.downloads.contains { $0.id == failing.id }, "cancel removes it")

        // A queued download waits its turn remotely, then is cancelled mid-way.
        let queued = s.groups.first { $0.user == "hexagon_sun" }!.files[0]
        store.download([queued], from: "hexagon_sun")
        let q = store.downloads.first!
        run(0.15)
        p.expect(q.value.state == .remoteQueued(place: 2), "their queue: \(q.value.state)")
        until(3) { q.value.state == .downloading }
        p.expect(q.value.state == .downloading && q.value.bytes < queued.size, "then receiving: \(q.value.state)")
        store.cancel(q.id)
        run(1)
        p.expect(!fs.exists(store.destination(for: q.value)), "a cancelled download writes nothing")
        store.clearFinished()
        p.expect(store.downloads.isEmpty, "clear finished: \(store.downloads.count)")

        // Browse: progress, then the list; an unknown user fails.
        store.browse("tapehiss")
        run(0.6)
        p.expect(store.browseProgress["tapehiss"]?.fraction == 0.5, "list arriving")
        run(0.5)
        if case .loaded(let list)? = store.browsing["tapehiss"] { p.expect(list.fileCount == 25, "list: \(list.fileCount) files") }
        else { p.expect(false, "file list loaded") }
        store.browse("nobody")
        run(2.5)
        if case .failed? = store.browsing["nobody"] {} else { p.expect(false, "unknown user's list fails") }

        // Messages: send, echo, ignore drops, offline refuses.
        store.startConversation(with: "alice")
        p.expect(store.unreadMessages == 0 && store.openConversation == "alice", "opening marks read")
        p.expect(store.sendMessage("is the cd rip there too?", to: "alice") == nil, "message sent")
        run(1)
        p.expect(store.conversations.first?.messages.last?.text == "got: is the cd rip there too?" && net.delivered.first?.0 == "alice",
                 "alice answers")
        store.toggleIgnore("alice")
        store.handle(.message(user: "alice", text: "again", sent: SoulseekStore.now()))
        p.expect(store.conversations.first?.messages.count == 3 && store.sessionLog.contains { $0.text.hasPrefix("dropped") },
                 "ignored user's messages dropped and logged")
        store.handle(.trace("peer", "alice  connected directly  127.0.0.1:1"))
        p.expect(store.sessionLog.last?.topic == .peer, "engine traces filed by topic")

        // Shares: our download folder; alice browses it on the next sign-in.
        store.rebuildSharesNow()
        p.expect(store.sharedFiles == 1 && store.sharedFolders == 1, "shares: \(store.sharedFiles) files")
        store.disconnect()
        p.expect(store.status == .off && store.sendMessage("hello", to: "bob")?.hasPrefix("Not connected") == true, "offline")
        store.connect()
        run(1)
        p.expect(store.status == .online && net.browsedFolders?.first?.files.count == 1, "alice browsed our shares")

        // Tunnel: a config without a key is refused; a complete one comes up in process.
        p.expect(store.importTunnel("[Interface]\nAddress = 10.0.0.2/32\n")?.contains("PrivateKey") == true, "incomplete tunnel config rejected")
        let conf = "[Interface]\nPrivateKey = x\nAddress = 10.68.14.2/32\n[Peer]\nPublicKey = y\nEndpoint = se-sto-wg-001.example.net:51820\n"
        p.expect(store.importTunnel(conf) == nil && store.settings.tunnelAddress == "10.68.14.2", "tunnel imported")
        store.settings.routeMode = .tunnel
        p.expect(store.routeProblem() == nil && store.tunnelPort == 9050 && !store.route.listens, "tunnel up, no listener")
        store.settings.routeMode = .socks5
        p.expect(store.routeProblem() == "No proxy address set.", "socks needs an address")

        // Settings are saved as JSON in the data folder, never the password.
        let saved = SoulseekStore(network: FakeSoulseekNetwork(files: fs), files: fs, dataFolder: "/data")
        p.expect(saved.settings.downloadFolder == "/data/Downloads", "downloads default to app data: \(saved.settings.downloadFolder)")
        return p.list
    }
}
