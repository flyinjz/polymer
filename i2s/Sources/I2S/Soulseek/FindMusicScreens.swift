// Fixture screens of Find Music: every step of the setup, results, downloads, a person, the account. No network.
import Polymer

enum FindMusicScreens {
    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts, size: Size) {
        func screen(_ name: String, _ about: String, width: Double = size.width, theme: AppTheme = AppTheme(), empty: Bool = false, _ set: @escaping @MainActor (SoulseekStore) -> Void) {
            screens.register(name: "find-" + name, description: "Find Music: " + about, defaultSize: Size(width: width, height: size.height)) {
                let library = ScratchLibrary.musicLibrary(empty ? [] : ScratchLibrary.library())
                let player = empty ? Player(library: library, outputEnabled: false) : Player.preview(library: library, current: 0, position: 2, playing: true)
                let store = SoulseekStore(library: library, folder: nil, files: InMemoryFileSystem(), sockets: HeadlessSockets(), secrets: HeadlessSecrets())
                set(store)
                let browser = Browser(library: library), themes = ThemeManager(theme: theme), settings = AppSettings(), customize = CustomizeStore()
                if let style = theme.style { style.apply(to: &settings.data); IconTheme.shared.apply(settings.data); customize.setTokens { style.apply(to: &$0) }; customize.setLayout(style.layout) }
                themes.ingestNow(key: player.current?.coverKey)
                browser.settings = settings
                browser.finder = store
                browser.open(.findMusic)
                return MainWindow(player: player, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings)
            }
        }
        screen("welcome", "the first visit") { _ in }
        screen("welcome-empty", "the first visit with no music yet", empty: true) { _ in }
        screen("name", "choosing a name, one that is taken") { s in
            s.page.step = .name; s.page.name = "nightowl"
            s.preview(connection: .refused("Somebody already has that name. Try another one, or enter its password if it is yours."))
        }
        screen("account-sign-in", "signing in with a name from before") { s in s.page.step = .name; s.page.hasAccount = true; s.page.name = "nightowl" }
        screen("folder", "where music goes") { s in s.page.step = .folder; s.preview(connection: .on) }
        screen("sharing", "whether to share") { s in s.page.step = .sharing; s.preview(connection: .on) }
        screen("start", "before the first search") { s in s.preview(connection: .on, saved: saved(recent: ["harbor lights", "field recordings 1974"])) }
        func results(_ s: SoulseekStore) {
            s.page.query = "harbor lights"
            var saved = saved()
            saved.batches = batches().filter { $0.id == 100 }
            s.preview(connection: .on, saved: saved, search: ("harbor lights", replies()), received: moving)
        }
        screen("results", "results, one open") { s in results(s); if let f = s.search?.found.first(where: { $0.copies.count > 2 }) { s.page.open = [f.id] } }
        screen("results-light", "results in a light look", theme: AppTheme.presets[2].lit(true), results)
        screen("results-glass", "results in Gallery", theme: AppTheme.presets[1], results)
        screen("results-narrow", "results in a narrow window", width: 900, results)
        screen("transfers", "downloads and uploads") { s in
            s.page.tab = .transfers; s.page.open = ["b100"]
            var up = SlskUpload(id: 1, user: "tapeworm", path: "Music\\Echo\\04 Echo 1 1 4.flac", size: 40_000_000)
            up.sent = 26_000_000; up.state = .running
            var saved = saved()
            saved.batches = batches()
            s.preview(connection: .on, saved: saved, received: moving, uploads: [up])
        }
        screen("person", "one person's music") { s in
            s.page.tab = .person("vinyl_ghost"); s.page.open = ["Music\\Harbor Lights - Low Tide (1998) [FLAC]"]
            s.preview(connection: .on, saved: saved(), people: [("vinyl_ghost", people())])
        }
        screen("account", "the account and sharing") { s in s.page.tab = .settings; var d = saved(); d.sharing = true; d.blocked = ["static_noise"]; s.preview(connection: .on, saved: d) }
        screen("lost", "a wrong password after a change") { s in s.page.tab = .settings; s.preview(connection: .refused("That password is wrong."), saved: saved()) }
    }

    private static func saved(recent: [String] = []) -> SoulseekStore.Saved { var s = SoulseekStore.Saved(); s.name = "nightowl"; s.ready = true; s.recent = recent; return s }

    private static func album(_ folder: String, _ songs: Int, kind: String = "flac", bits: Int = 16, rate: Int = 44_100, seed: Int = 0) -> [SlskFile] {
        let titles = ["Low Tide", "Lantern Room", "Salt", "Breakwater", "Night Ferry", "Slack Water", "Buoy", "The Long Pier", "Foghorn", "Moorings", "Undertow", "Home by Morning"]
        return (0..<songs).map { i in
            let seconds = 170 + (i * 47 + seed * 13) % 160
            let bytes = kind == "mp3" ? seconds * 40_000 : seconds * rate * bits / 8 * 2 * 6 / 10
            return SlskFile(path: SlskPath("\(folder)\\\(i < 9 ? "0" : "")\(i + 1). \(titles[(i + seed) % 12]).\(kind)"), size: UInt64(bytes + seed), bitrate: kind == "mp3" ? 320 : nil,
                            seconds: seconds, sampleRate: kind == "mp3" ? nil : rate, bitDepth: kind == "mp3" ? nil : bits)
        }
    }

    private static func people() -> [SlskFolder] {
        [("Music\\Harbor Lights - Low Tide (1998) [FLAC]", 9, "flac"), ("Music\\Harbor Lights\\2003 - Night Ferry", 11, "flac"), ("Music\\Mara Vale - Paper Boats (2011)", 10, "mp3"),
         ("Music\\Orchard Street\\1974 - Field Recordings", 12, "flac"), ("Music\\The Lamps - Quiet Rooms (1999)", 8, "flac")]
            .enumerated().map { i, a in SlskFolder(path: SlskPath(a.0), files: album(a.0, a.1, kind: a.2, seed: i)) }
    }

    private static func replies() -> [SlskReply] {
        let low = album("Music\\Harbor Lights - Low Tide (1998) [FLAC]", 9), hi = album("Vinyl\\Harbor Lights - Low Tide (1998) [24-96]", 9, bits: 24, rate: 96_000, seed: 1)
        let ferry = album("Harbor Lights\\2003 - Night Ferry", 11, seed: 2), mp3 = album("mp3\\Harbor Lights - Low Tide (1998) [320]", 9, kind: "mp3", seed: 3)
        let live = album("shared\\Harbor Lights - Live at the Pier (2006)", 12, kind: "mp3", seed: 4)
        let song = album("Mixes\\Harbor Lights - Harbor Lights EP", 1, seed: 5), other = album("old\\Harbor Lights - Singles", 1, kind: "mp3", seed: 7)
        return [SlskReply(user: "vinyl_ghost", token: 0, files: low, free: true, speed: 4_200_000, queue: 0), SlskReply(user: "tapeworm", token: 0, files: low, free: true, speed: 1_100_000, queue: 0),
                SlskReply(user: "marlowe77", token: 0, files: low + ferry, free: false, speed: 9_000_000, queue: 34), SlskReply(user: "deepcrate", token: 0, files: hi, free: false, speed: 3_000_000, queue: 12),
                SlskReply(user: "lowend", token: 0, files: mp3 + live, free: true, speed: 800_000, queue: 0), SlskReply(user: "quietfm", token: 0, files: ferry, free: true, speed: 2_400_000, queue: 0),
                SlskReply(user: "norah.b", token: 0, files: song, free: true, speed: 600_000, queue: 0), SlskReply(user: "basement", token: 0, files: other, free: false, speed: 90_000, queue: 3)]
    }

    private static func batches() -> [SoulseekStore.SavedBatch] {
        func batch(_ id: Int, _ title: String, _ files: [SlskFile], _ user: String, done: Bool = false, failed: String? = nil) -> SoulseekStore.SavedBatch {
            SoulseekStore.SavedBatch(id: id, title: title, artist: "Harbor Lights", added: 0, items: files.enumerated().map { i, f in
                SoulseekStore.SavedItem(id: id + 1 + i, file: f, sources: [.init(user: user, path: f.path)], source: 0, target: "/Music/Downloads/\(f.name)", done: done, failed: failed)
            })
        }
        return [batch(100, "Night Ferry", album("Harbor Lights\\2003 - Night Ferry", 11, seed: 2), "quietfm"),
                batch(200, "Low Tide", album("Vinyl\\Harbor Lights - Low Tide (1998) [24-96]", 9, bits: 24, rate: 96_000, seed: 1), "deepcrate"),
                batch(300, "Live at the Pier", album("shared\\Harbor Lights - Live at the Pier (2006)", 12, kind: "mp3", seed: 4), "lowend", done: true),
                batch(400, "Singles", album("old\\Harbor Lights - Singles", 1, kind: "mp3", seed: 7), "basement", failed: "They only send to people who share")]
    }

    private static var moving: [Int: (SoulseekStore.ItemState, UInt64, Double)] {
        var out: [Int: (SoulseekStore.ItemState, UInt64, Double)] = [:]
        for i in 0..<11 { out[101 + i] = i < 4 ? (.done, .max, 0) : i == 4 ? (.running, 12_000_000, 3_100_000) : i == 5 ? (.running, 3_000_000, 1_200_000) : (.queued(nil), 0, 0) }
        for i in 0..<9 { out[201 + i] = (.queued(12 + i), 0, 0) }
        return out
    }
}
