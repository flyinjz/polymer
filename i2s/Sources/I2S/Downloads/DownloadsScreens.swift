// Headless screens of the Downloads window (references in Tests/Reference: downloads-*,
// window-downloads-1), named like meimei's DebugHooks snapshots, and the self-tests that drive
// it: the setup flow on the fake network, every page drawing with ids, and the performance of
// 20,000 results and of transfer progress. Sample data is meimei's `debugFill`, on a fixed clock.
import Polymer

extension SoulseekStore {
    /// 2026-11-03 14:00 UTC: the screens' "now".
    static let screenNow = Date(timeIntervalSince1970: 1_793_714_400)

    /// meimei `debugFill`: sample searches, transfers, log and messages. Never connects.
    func screenFill() {
        clock = { SoulseekStore.screenNow }
        let now = clock()
        settings.enabled = true
        settings.setupComplete = true
        settings.username = "quiet_listener"
        handle(.loggedIn(greeting: "", seenAs: nil))
        sessionLog = []
        handle(.listening(port: 2234))
        sessionLog = []
        sharedFiles = 1240
        sharedFolders = 96
        func f(_ p: String, _ size: UInt64, _ ext: String, br: Int? = nil, sr: Int? = nil, bd: Int? = nil, d: Int) -> SlskFile {
            SlskFile(path: p, size: size, ext: ext, bitrate: br, duration: d, sampleRate: sr, bitDepth: bd)
        }
        var s = Search(token: 1, query: "boards of canada geogaddi", started: now.addingTimeInterval(-60))
        let geo = "Music\\Boards of Canada\\2002 - Geogaddi [FLAC 24-96]"
        s.groups = [
            SearchGroup(user: "tapehiss", folder: geo,
                        files: (1...23).map { f(geo + "\\\(Format.pad($0, 2)) Track.flac", 48_000_000, "flac", sr: 96_000, bd: 24, d: 180) }
                            + [f(geo + "\\cover.jpg", 900_000, "jpg", d: 0), f(geo + "\\01 Track.lrc", 2_000, "lrc", d: 0)],
                        freeSlot: true, speed: 4_800_000, queue: 0),
            SearchGroup(user: "northern_lights", folder: "share\\BoC\\Geogaddi (2002)",
                        files: (1...23).map { f("share\\BoC\\Geogaddi (2002)\\\($0) - Track.mp3", 9_200_000, "mp3", br: 320, d: 180) },
                        freeSlot: false, speed: 1_200_000, queue: 6),
            SearchGroup(user: "warp_archive", folder: "Electronic\\Boards Of Canada - Geogaddi",
                        files: (1...23).map { f("Electronic\\Boards Of Canada - Geogaddi\\\($0).flac", 31_000_000, "flac", sr: 44_100, bd: 16, d: 180) },
                        freeSlot: true, speed: 900_000, queue: 0),
            SearchGroup(user: "lowfreq", folder: "Rips\\Boards of Canada\\Geogaddi (Warp, WARPCD101)",
                        files: (1...23).map { f("Rips\\Boards of Canada\\Geogaddi (Warp, WARPCD101)\\\($0).m4a", 7_000_000, "m4a", br: 256, d: 180) },
                        freeSlot: false, speed: 300_000, queue: 41),
            SearchGroup(user: "cassette_ghost", folder: "incoming\\singles",
                        files: [f("incoming\\singles\\Boards of Canada - Dawn Chorus.mp3", 8_100_000, "mp3", br: 320, d: 236)],
                        freeSlot: true, speed: 2_100_000, queue: 0),
            SearchGroup(user: "hexagon_sun", folder: "lossless\\BoC\\2002 Geogaddi",
                        files: (1...23).map { f("lossless\\BoC\\2002 Geogaddi\\\($0).flac", 30_000_000, "flac", sr: 44_100, bd: 16, d: 180) }
                            + [f("lossless\\BoC\\2002 Geogaddi\\folder.png", 400_000, "png", d: 0)],
                        freeSlot: false, speed: 2_600_000, queue: 2),
        ]
        s.fileCount = 116
        s.wire = "boards of canada geogaddi"
        var t = Search(token: 2, query: "aphex twin drukqs", started: now.addingTimeInterval(-300))
        t.wire = t.query
        t.groups = [s.groups[4]]
        searches = [s, t]
        selectedSearch = s.id
        settings.searchHistory = ["boards of canada geogaddi", "aphex twin drukqs", "autechre tri repetae", "plaid not for threes"]
        settings.starredUsers = ["tapehiss", "hexagon_sun"]
        connections = 14
        note("Downloaded 02 Music Is Math.flac from tapehiss")
        note("northern_lights is browsing your shared files, 1,240 files in 96 folders, and queued two albums from your download folder")
        var a = Transfer(id: UUID(), user: "tapehiss", path: "Music\\Boards of Canada\\Geogaddi\\03 Music Is Math.flac", size: 61_000_000, added: now)
        a.bytes = 38_000_000; a.state = .downloading; a.speed = 4_100_000
        let t0 = now.addingTimeInterval(-95)
        for (sec, e, d) in [(0.0, "added", "from tapehiss  61 MB"), (0.1, "requested", "asked tapehiss for the file"),
                            (1.4, "their queue", "place 3"), (41, "their queue", "place 1"), (63, "connecting", "opening a file connection"),
                            (64, "receiving", "61 MB"), (70, "10%", "6.1 MB of 61 MB  ·  3.8 MB/s"), (77, "20%", "12.2 MB of 61 MB  ·  4.0 MB/s"),
                            (84, "30%", "18.3 MB of 61 MB  ·  4.1 MB/s"), (90, "40%", "24.4 MB of 61 MB  ·  4.1 MB/s"),
                            (94, "50%", "30.5 MB of 61 MB  ·  4.2 MB/s"), (95, "60%", "36.6 MB of 61 MB  ·  4.1 MB/s")] {
            a.record(e, d, at: t0.addingTimeInterval(sec))
        }
        var b = Transfer(id: UUID(), user: "northern_lights", path: "share\\BoC\\Geogaddi (2002)\\04 Beware the Friendly Stranger.mp3", size: 1_900_000, added: now)
        b.state = .remoteQueued(place: 6)
        var c = Transfer(id: UUID(), user: "warp_archive", path: "Electronic\\Geogaddi\\01 Ready Lets Go.flac", size: 4_000_000, added: now)
        c.state = .failed(SlskReasons.requiresSharing)
        var d = Transfer(id: UUID(), user: "tapehiss", path: "Music\\Boards of Canada\\Geogaddi\\02 Music Is Math.flac", size: 52_000_000, added: now)
        d.bytes = 52_000_000; d.state = .done("/scratch/x.flac")
        var more: [Transfer] = []
        for (i, name) in ["01 Ready Lets Go.flac", "04 Beware the Friendly Stranger.flac", "05 Gyroscope.flac", "cover.jpg"].enumerated() {
            var x = Transfer(id: UUID(), user: "tapehiss", path: "Music\\Boards of Canada\\Geogaddi\\" + name, size: UInt64(20_000_000 + i * 7_000_000), added: now)
            x.state = i == 0 ? .done("/scratch/y.flac") : i == 1 ? .connecting : .queued
            more.append(x)
        }
        var e = Transfer(id: UUID(), user: "hexagon_sun", path: "rips\\Label Sampler\\02 Side B.mp3", size: 9_000_000, added: now)
        e.state = .done("/scratch/z.mp3")
        var g = Transfer(id: UUID(), user: "hexagon_sun", path: "rips\\Label Sampler\\01 Side A.mp3", size: 8_400_000, added: now)
        g.state = .done("/scratch/w.mp3")
        downloads = ([a] + more + [b, c, d, e, g]).map(TransferBox.init)
        for (k, text, topic) in [(LogLine.Kind.info, "connect  server.slsknet.org:2242  via default", LogLine.Topic.server),
                                 (.info, "listen  tcp 2234", .server), (.info, "login  quiet_listener", .server),
                                 (.ok, "online  quiet_listener  seen as 203.0.113.24", .server), (.info, "shares  1240 files in 96 folders", .share),
                                 (.info, "search  boards of canada geogaddi  everyone  token 1", .search), (.info, "tapehiss  connected to us", .peer),
                                 (.info, "download  requested  03 Music Is Math.flac  from tapehiss", .transfer),
                                 (.info, "download  started  03 Music Is Math.flac  from tapehiss", .transfer),
                                 (.info, "northern_lights  reached at their request  198.51.100.7:2234", .peer),
                                 (.info, "browsed  northern_lights asked for your file list", .share),
                                 (.error, "download  failed  01 Ready Lets Go.flac  from warp_archive  \(SlskReasons.requiresSharing)", .transfer),
                                 (.info, "received  from tapehiss  64 characters", .message)] {
            log(k, text, topic)
        }
        var talk = Conversation(user: "tapehiss")
        let base = now.addingTimeInterval(-1800)
        talk.messages = [
            Message(time: base, incoming: true, text: "hey, saw you grabbing geogaddi. the 24/96 rip is from the 2013 vinyl press"),
            Message(time: base.addingTimeInterval(60), incoming: false, text: "thanks, good to know. is the cd rip in the same folder?"),
            Message(time: base.addingTimeInterval(140), incoming: true, text: "separate folder, Music\\Boards of Canada\\2002 - Geogaddi [CD]"),
        ]
        talk.unread = 1
        conversations = [talk, Conversation(user: "hexagon_sun", messages: [Message(time: base.addingTimeInterval(-7200), incoming: false, text: "do you have the peel session?")])]
        openConversation = "tapehiss"
        settings.messagesAcknowledged = true
    }

    /// Screens: a file-list request in flight, arriving, or failed, with its trace.
    func screenBrowseRequest(_ user: String, received: Int?, failed: Bool = false) {
        let start = clock().addingTimeInterval(-9)
        browseStarted[user] = start
        browsing[user] = failed ? .failed : .loading
        browseProgress[user] = received.map { ListProgress(received: $0, total: 4_800_000) }
        sessionLog.removeAll { $0.text.hasPrefix(user + "  ") }
        func at(_ s: Double, _ text: String) { log(.info, text, .peer); sessionLog[sessionLog.count - 1].time = start.addingTimeInterval(s) }
        at(0, "\(user)  file list requested")
        at(0, "\(user)  connecting  directly and through the server")
        if failed {
            at(0.4, "\(user)  no address  the server knows no listening port")
            at(25, "\(user)  unreachable")
        } else {
            at(0.3, "\(user)  address  198.51.100.7:2234")
            at(1.1, "\(user)  connected directly  198.51.100.7:2234")
        }
    }
}

enum DownloadsScreens {
    /// Types text into the focused field, one key at a time.
    /// Clicks the middle of an element (fields whose id is on their wrapper).
    @MainActor static func clickIn(_ tree: ViewTree, _ id: String, dy: Double = 9) -> Bool {
        guard let pt = tree.point(ofID: id) else { return false }
        return tree.click(at: Point(x: pt.x, y: pt.y + dy))
    }

    @MainActor static func type(_ tree: ViewTree, _ text: String) {
        for c in text { _ = tree.key(KeyPress(key: KeyEquivalent(c), characters: String(c))) }
    }

    @MainActor static func store(filled: Bool = true) -> SoulseekStore {
        let (store, _, _) = DownloadsSelfTests.fakeStore()
        store.clock = { SoulseekStore.screenNow }
        if filled { store.screenFill() }
        return store
    }

    @MainActor static func root<V: View>(fonts: UIFonts, @ViewBuilder _ content: () -> V) -> some View {
        let view = content()
        return WindowRoot(customize: CustomizeStore(), fonts: fonts) { view }
    }

    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        let size = DownloadsView.size
        func dl(_ name: String, _ description: String, height: Double = 580, setup: @escaping @MainActor (SoulseekStore) -> Void = { _ in },
                _ make: @escaping @MainActor (SoulseekStore) -> DownloadsView) {
            screens.register(name: name, description: description, defaultSize: Size(width: 900, height: height)) {
                let s = store()
                setup(s)
                return root(fonts: fonts) { make(s) }
            }
        }
        screens.register(name: "window-downloads-1", description: "Downloads window on Search with sample results", defaultSize: size) {
            let s = store()
            return root(fonts: fonts) { DownloadsView(store: s) }
        }
        for step in SoulseekSetupView.Step.allCases {
            screens.register(name: "downloads-setup-\(step.label)", description: "Downloads setup, \(step.title) step",
                             defaultSize: Size(width: 900, height: step == .overview ? 2400 : step == .network ? 1500 : 580)) {
                let s = store(filled: false)
                return root(fonts: fonts) { DownloadsView(store: s, setupStep: step) }
            }
        }
        dl("downloads-dl-search", "Search with sample results") { DownloadsView(store: $0) }
        dl("downloads-dl-search-key", "Search with the syntax key", height: 1650) { DownloadsView(store: $0, searchQuery: "") }
        dl("downloads-dl-search-key-typed", "The key reading a typed search", height: 1800) {
            DownloadsView(store: $0, searchQuery: "artist album .flac is:album -live @tapehiss kbps:256..320 year:1990..1999 sort:-size", searchKey: true)
        }
        dl("downloads-dl-search-key-problem", "The key explaining a problem") { DownloadsView(store: $0, searchQuery: "artist is:great", searchKey: true) }
        dl("downloads-dl-search-assist", "Completion under the search field") { DownloadsView(store: $0, searchQuery: "artist album is:lo", searchAssist: true) }
        dl("downloads-dl-search-corrected", "A corrected filter", height: 1800) {
            DownloadsView(store: $0, searchQuery: "artist album is:lossless ", searchKey: true, searchCorrection: ("is:losless", "is:lossless"))
        }
        dl("downloads-dl-transfers", "Transfers grouped by folder") { DownloadsView(store: $0, section: .transfers) }
        dl("downloads-dl-browse-request", "A file list requested", setup: { $0.screenBrowseRequest("northern_lights", received: nil) }) {
            DownloadsView(store: $0, section: .browse("northern_lights"))
        }
        dl("downloads-dl-browse-receiving", "A file list arriving", setup: { $0.screenBrowseRequest("northern_lights", received: 1_300_000) }) {
            DownloadsView(store: $0, section: .browse("northern_lights"))
        }
        dl("downloads-dl-browse-failed", "A file list that didn't come", setup: { $0.screenBrowseRequest("warp_archive", received: nil, failed: true) }) {
            DownloadsView(store: $0, section: .browse("warp_archive"))
        }
        dl("downloads-dl-sharing", "Sharing") { DownloadsView(store: $0, section: .shares) }
        dl("downloads-dl-network", "Network", height: 1400) { DownloadsView(store: $0, section: .network) }
        dl("downloads-dl-messages", "Messages") { DownloadsView(store: $0, section: .messages) }
        dl("downloads-dl-messages-notice", "The messages notice", setup: { $0.settings.messagesAcknowledged = false }) {
            DownloadsView(store: $0, section: .messages)
        }
        dl("downloads-dl-log", "Search with the log open", height: 700) { DownloadsView(store: $0, logOpen: true) }
        screens.register(name: "downloads-dl-history", description: "A file's transfer history", defaultSize: Size(width: 400, height: 330)) {
            let s = store()
            let first = s.downloadList[0]
            return root(fonts: fonts) { TransferHistory(title: first.name, subtitle: "from tapehiss", ids: [first.id], upload: false, store: s) }
        }
        screens.register(name: "downloads-dl-history-folder", description: "A folder's transfer history", defaultSize: Size(width: 400, height: 330)) {
            let s = store()
            let ids = s.downloadList.filter { $0.path.hasPrefix("Music\\Boards of Canada\\Geogaddi") }.map(\.id)
            return root(fonts: fonts) { TransferHistory(title: "Geogaddi", subtitle: "from tapehiss", ids: ids, upload: false, store: s) }
        }
        screens.register(name: "downloads-rail-notice", description: "Rail notices: a message and a disconnection", defaultSize: Size(width: 196, height: 200)) {
            let s = store()
            return root(fonts: fonts) {
                VStack(spacing: 0) {
                    RailNotice(store: s, onMessage: {}, sample: ("Message from tapehiss: the cd rip is in the same folder", false))
                    RailNotice(store: s, onMessage: {}, sample: ("Disconnected. The server closed the connection.", true))
                }
                .padding(10)
            }
        }
        screens.register(name: "downloads-overview-full", description: "The Soulseek overview", defaultSize: Size(width: 760, height: 2300)) {
            let s = store(filled: false)
            return root(fonts: fonts) { SoulseekOverview(store: s).padding(24).frame(maxHeight: .infinity, alignment: .top) }
        }
        screens.register(name: "downloads-legal", description: "Legal and compliance window", defaultSize: Size(width: 900, height: 1500)) {
            root(fonts: fonts) { SoulseekLegalView() }
        }
        screens.register(name: "downloads-network-tunnel", description: "The network form on Raven Tunnel", defaultSize: Size(width: 760, height: 1500)) {
            let s = store(filled: false)
            s.settings.routeMode = .tunnel
            s.settings.tunnelEndpoint = "se-sto-wg-001.example.net:51820"
            s.settings.tunnelAddress = "10.68.14.2"
            return root(fonts: fonts) { NetworkForm(store: s).padding(24).frame(maxHeight: .infinity, alignment: .top) }
        }
        screens.register(name: "downloads-sources-page", description: "Settings → Sources while Soulseek is off, prompted", defaultSize: size) {
            let s = store(filled: false)
            let ui = AppUI()
            ui.soulseekPrompted = true
            return root(fonts: fonts) { SourcesSettingsPage(ui: ui, store: s).padding(24).frame(width: 760, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .top) }
        }
    }

    @MainActor static func selfTests(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("downloads-setup", description: "Setup on the fake network: overview, network, register, location, sharing, finish") { setup(fonts) },
         AppSelfTest("downloads-pages", description: "Every Downloads page draws with ids; a result downloads into the scratch folder") { pages(fonts) },
         AppSelfTest("downloads-perf", description: "20,000 results draw only what shows; a progress update redraws only its row and folder") { perf(fonts) }]
    }

    @MainActor static func setup(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (store, net, _) = DownloadsSelfTests.fakeStore()
        let tree = SettingsSelfTests.tree(root(fonts: fonts) { DownloadsView(store: store) }, DownloadsView.size)
        func step() { tree.update() }
        p.expect(tree.point(ofID: "dl-overview") != nil, "setup opens on the overview")
        p.expect(tree.click(id: "settings-dl-setup-primary"), "Continue cannot be clicked"); step()
        p.expect(store.settings.enabled && tree.point(ofID: "dl-route-direct") != nil, "network step after the overview")
        p.expect(tree.click(id: "settings-dl-setup-primary"), "Continue on network"); step()
        p.expect(clickIn(tree, "dl-setup-username"), "username field"); _ = type(tree, "tester"); step()
        p.expect(tree.click(id: "dl-setup-password"), "password field"); _ = type(tree, "pw"); step()
        p.expect(tree.click(id: "dl-setup-confirm"), "confirm field"); _ = type(tree, "pw"); step()
        p.expect(tree.click(id: "settings-dl-setup-primary"), "Register cannot be clicked"); step()
        p.expect(store.status == .connecting, "registering connects: \(store.status)")
        for _ in 0..<10 { net.advance(0.1) }
        step()
        p.expect(store.status == .online && store.settings.username == "tester", "signed in: \(store.status) \(store.settings.username)")
        p.expect(tree.point(ofID: "dl-setup-folder") != nil, "location step after the account")
        p.expect(tree.click(id: "settings-dl-setup-primary"), "Continue on location"); step()
        p.expect(store.files.exists(store.settings.downloadFolder), "download folder made")
        p.expect(tree.click(id: "dl-setup-share-none"), "sharing choice"); step()
        p.expect(tree.click(id: "settings-dl-setup-primary"), "Continue on sharing"); step()
        p.expect(store.settings.sharesNothing, "sharing nothing chosen")
        p.expect(tree.point(ofID: "dl-spec-account") != nil, "review step")
        p.expect(tree.click(id: "settings-dl-setup-primary"), "Finish"); step()
        p.expect(store.settings.setupComplete && tree.point(ofID: "dl-nav-search") != nil, "the rail shows after Finish")
        // A taken name is explained, not signed in.
        let (s2, n2, _) = DownloadsSelfTests.fakeStore()
        s2.settings.enabled = true
        let t2 = SettingsSelfTests.tree(root(fonts: fonts) { DownloadsView(store: s2, setupStep: .account) }, DownloadsView.size)
        _ = clickIn(t2, "dl-setup-username"); _ = type(t2, "taken"); t2.update()
        _ = t2.click(id: "dl-setup-password"); _ = type(t2, "x"); t2.update()
        _ = t2.click(id: "dl-setup-confirm"); _ = type(t2, "x"); t2.update()
        _ = t2.click(id: "settings-dl-setup-primary"); t2.update()
        for _ in 0..<10 { n2.advance(0.1) }
        t2.update()
        p.expect(t2.point(ofID: "dl-setup-error") != nil && s2.status != .online, "taken name shows the reason")
        return p.list
    }

    @MainActor static func pages(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let s = store()
        let tree = SettingsSelfTests.tree(root(fonts: fonts) { DownloadsView(store: s) }, DownloadsView.size)
        let marks = [("search", "dl-search-results"), ("transfers", "dl-transfer-columns"), ("messages", "dl-conversation-tapehiss"),
                     ("sharing", "settings-dl-share-add"), ("network", "dl-account")]
        for (nav, id) in marks {
            p.expect(tree.click(id: "dl-nav-\(nav)"), "rail row \(nav) cannot be clicked")
            tree.update()
            p.expect(tree.point(ofID: id) != nil, "\(nav): \(id) not drawn")
        }
        p.expect(tree.point(ofID: "downloads-close") != nil && tree.point(ofID: "dl-network-stats") != nil, "no close square or stats")
        p.expect(tree.click(id: "dl-connection"), "connection status toggles the log"); tree.update()
        p.expect(tree.point(ofID: "dl-log") != nil, "log panel opens")
        _ = tree.click(id: "dl-nav-starred-tapehiss"); tree.update()
        p.expect(tree.point(ofID: "dl-browse-request") != nil || tree.point(ofID: "dl-browse-filter") != nil, "browse page")
        // On the fake network: search, download a folder from the results, it lands in the scratch folder.
        let (live, net, fs) = DownloadsSelfTests.fakeStore()
        live.settings.enabled = true; live.settings.setupComplete = true
        live.signIn(username: "tester", password: "pw", creating: false) { _ in }
        for _ in 0..<10 { net.advance(0.1) }
        let t2 = SettingsSelfTests.tree(root(fonts: fonts) { DownloadsView(store: live) }, DownloadsView.size)
        _ = t2.click(id: "dl-search-field"); p.expect(t2.point(ofID: "dl-search-field") != nil, "search field"); _ = type(t2, "test album"); t2.update()
        _ = t2.key(KeyPress(key: .return, characters: "\r")); t2.update()
        for _ in 0..<5 { net.advance(0.1) }
        live.flushPending(); t2.update()
        p.expect(t2.click(id: "dl-result-download"), "a result's download button")
        for _ in 0..<20 { net.advance(0.1) }
        t2.update()
        p.expect(fs.exists("/scratch/Downloads/Test Album/01 Test Song.flac"), "the downloaded file landed in the scratch folder")
        return p.list
    }

    @MainActor static func perf(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let s = store()
        var search = SoulseekStore.Search(token: 9, query: "album", started: SoulseekStore.screenNow)
        search.wire = "album"
        search.groups = DownloadsSelfTests.bigResults().0
        s.searches = [search]; s.selectedSearch = search.id
        let tree = SettingsSelfTests.tree(root(fonts: fonts) { DownloadsView(store: s) }, DownloadsView.size)
        tree.update()
        let ordered = s.results(for: search).groups
        let rows = (0..<40).filter { tree.point(ofID: "dl-result-" + ordered[$0].id) != nil }.count
        p.expect(rows > 0 && rows < 40 && tree.point(ofID: "dl-result-" + ordered[19_999].id) == nil,
                 "20k results: \(rows) of the first 40 drawn, the last not drawn")
        let b0 = tree.bodyEvaluations
        _ = tree.scroll(at: Point(x: 500, y: 400), dy: 300)
        tree.update()
        let scrolled = tree.bodyEvaluations - b0
        p.expect(scrolled < 400, "scrolling 20k results re-evaluated \(scrolled) bodies")
        // Typing in the search field touches only the search page.
        _ = tree.click(id: "dl-search-field"); tree.update()
        let b1 = tree.bodyEvaluations
        _ = type(tree, "x"); tree.update()
        let typed = tree.bodyEvaluations - b1
        p.expect(typed < 150, "a keystroke re-evaluated \(typed) bodies")
        // A progress update on the transfers page redraws only its row, its folder and the counters.
        let t = SettingsSelfTests.tree(root(fonts: fonts) { DownloadsView(store: s, section: .transfers) }, DownloadsView.size)
        let box = s.downloads[0]
        let b2 = t.bodyEvaluations
        t.bodyLog = []
        s.handle(.download(SlskTransferUpdate(id: box.id, state: .downloading, bytes: 40_000_000, size: box.value.size)))
        t.update()
        let tick = t.bodyEvaluations - b2
        let names = (t.bodyLog ?? []).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        t.bodyLog = nil
        p.expect(tick <= 40, "a progress update re-evaluated \(tick) bodies: \(names.sorted { $0.value > $1.value }.prefix(6))")
        return p.list
    }
}
