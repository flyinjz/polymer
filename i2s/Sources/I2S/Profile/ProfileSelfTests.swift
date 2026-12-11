import Polymer

/// meimei CoreChecks groups "history" and "profile" (without the seal's tamper cases), plus the
/// listen tracker and the pages.
enum ProfileSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("history", description: "Listens are checked by ListenRules when written and read back; bad lines are left out") { history() },
            AppSelfTest("listen-tracker", description: "Only audible time counts; half the track or four minutes makes a listen") { tracker() },
            AppSelfTest("profile", description: "Profile stats from a seeded history: every range adds up and reads back the same") { profile() },
        ] + PagesSelfTests.all(fonts: fonts)
    }

    static let day = 86_400.0
    /// A fixed moment (2026-06-15 12:00 UTC) so the checks run the same on every machine and day.
    static let now = Date(timeIntervalSince1970: 1_781_524_800)
    static let calendar = Calendar(clock: FixedWallClock(now: now, utcOffset: 0))

    // MARK: History

    @MainActor static func history() -> [String] {
        var p = MusicSelfTests.Problems()
        let files = InMemoryFileSystem()
        let root = "/data/History"
        let created = now.addingTimeInterval(-day)
        // The identity is made on first open; open it as if that was a day ago.
        guard let log = try? ListenLog(dir: root, files: files, now: created) else { return ["history: opens"] }
        let device = log.identity.device
        var clock = created.addingTimeInterval(600)
        func listen(heard: Double = 200, duration: Double = 240, gap: Double = 5) -> Listen {
            let start = clock.addingTimeInterval(gap)
            clock = start.addingTimeInterval(heard + 10)
            return Listen(id: UUID(), trackID: UUID(), trackKey: "artist\u{1F}title\u{1F}album", title: "Title", artist: "Artist",
                          album: "Album", albumArtist: "Artist", trackDuration: duration, startedAt: start, endedAt: clock,
                          heardSeconds: heard, device: device)
        }
        var appended = 0
        for _ in 0..<5 { if (try? log.append(listen(), now: now)) != nil { appended += 1 } }
        p.expect(appended == 5, "history: genuine listens are written (\(appended))")

        func refused(_ l: Listen, _ label: String) {
            p.expect((try? log.append(l, now: now)) == nil, "history: refuses \(label)")
        }
        refused(listen(heard: 60, duration: 240), "a listen heard for too little of the track")
        refused(listen(heard: 25, duration: 25), "tracks under 30 seconds")
        var long = listen(); long.heardSeconds = 5_000
        refused(long, "more heard time than wall time")
        var early = listen(); early.startedAt = created.addingTimeInterval(-3_600)
        refused(early, "listens from before the account")
        var future = listen(); future.endedAt = now.addingTimeInterval(day); future.startedAt = future.endedAt.addingTimeInterval(-300)
        refused(future, "listens in the future")
        var overlap = listen()
        overlap.startedAt = (log.listens.last?.endedAt ?? created).addingTimeInterval(-60); overlap.endedAt = overlap.startedAt.addingTimeInterval(220)
        refused(overlap, "listens overlapping the previous one")
        if let last = log.listens.last {
            do { try log.append(listen(), now: last.endedAt.addingTimeInterval(-3_600)); p.expect(false, "history: refuses writing while the clock reads earlier") }
            catch { p.expect(error == .clockMovedBack, "history: refuses writing while the clock reads earlier than the latest listen") }
        }

        guard let reread = try? ListenLog(dir: root, files: files, now: now) else { return p.list + ["history: reopens"] }
        p.expect(reread.listens.count == 5 && reread.report.isClean && reread.identity == log.identity,
                 "history: reads back the five listens, clean, same identity (\(reread.report))")
        p.expect(ListenStats(reread.listens).byKey["artist\u{1F}title\u{1F}album"]?.count == 5, "history: counts come from the listens")

        let file = Path.join(root, ListenLog.fileName)
        let original = (try? files.read(file)) ?? []
        var lines: [[UInt8]] = original.split(separator: 0x0A, omittingEmptySubsequences: true).map(Array.init)
        p.expect(lines.count == 5, "history: five lines on disk (\(lines.count))")
        func with(_ bytes: [UInt8], _ body: (ListenLog.Report) -> Void) {
            try? files.write(bytes, to: file)
            if let l = try? ListenLog(dir: root, files: files, now: now) { body(l.report) } else { p.expect(false, "history: opens after editing") }
            try? files.write(original, to: file)
        }
        func join(_ ls: [[UInt8]]) -> [UInt8] { ls.flatMap { $0 + [0x0A] } }
        guard lines.count == 5 else { return p.list }
        var garbled = lines
        garbled[2] = Array(garbled[2].dropLast(3))
        with(join(garbled)) { r in p.expect(r.accepted == 4 && r.rejected == 1, "history: a garbled line voids that listen only (\(r))") }
        with(join(lines + [lines[0]])) { r in p.expect(r.accepted == 5 && r.rejected == 1, "history: a copied listen doesn't count twice (\(r))") }
        var edited = lines
        if var l = try? JSONDecoder().decode(Listen.self, from: edited[3]) {
            l.heardSeconds = 9_000
            edited[3] = (try? JSONEncoder().encode(l)) ?? []
        }
        with(join(edited)) { r in p.expect(r.accepted == 4 && r.implausible == 1, "history: an edited listen that can't be real is left out (\(r))") }
        var cut = join(lines)
        cut.removeLast(20)
        with(cut) { r in p.expect(r.accepted == 4 && r.gaps == 1, "history: a line cut off at the end is noticed (\(r))") }

        // After a cut-off line, the next listen still starts a line of its own.
        try? files.write(cut, to: file)
        if let l = try? ListenLog(dir: root, files: files, now: now) {
            clock = l.listens.last?.endedAt ?? clock
            _ = try? l.append(listen(), now: now)
            let again = try? ListenLog(dir: root, files: files, now: now)
            p.expect(again?.listens.count == 5 && again.map { $0.report.gaps + $0.report.rejected } == 1, "history: appends after a cut-off line read back (\(String(describing: again?.report)))")
        }
        try? files.write(original, to: file)

        // Without its identity the history can't be checked: it moves aside and a new one begins.
        try? files.remove(Path.join(root, ListenLog.identityName))
        if let fresh = try? ListenLog(dir: root, files: files, now: now) {
            let names = (try? files.list(root)) ?? []
            p.expect(fresh.listens.isEmpty && fresh.identity.device != device && names.contains { $0.hasPrefix("listens-unverifiable-") },
                     "history: a file without its identity is moved aside, never deleted (\(names))")
        }

        // Thousands of listens read back quickly.
        let big = InMemoryFileSystem()
        if let b = try? ListenLog(dir: root, files: big, now: now.addingTimeInterval(-400 * day)) {
            clock = b.identity.created.addingTimeInterval(60)
            var many: [UInt8] = []
            for _ in 0..<20_000 { many += ((try? JSONEncoder().encode(listen(heard: 180, duration: 200, gap: 1))) ?? []) + [0x0A] }
            try? big.write(many, to: Path.join(root, ListenLog.fileName))
            let t0 = Platform.clock.uptime
            let warm = try? ListenLog(dir: root, files: big, now: clock.addingTimeInterval(60))
            let ms = Double((Platform.clock.uptime - t0).components.attoseconds) / 1e15 + Double((Platform.clock.uptime - t0).components.seconds) * 1000
            Platform.process.writeStandardError("history: 20k listens read back in \(Int(ms)) ms\n")
            p.expect(warm?.listens.count == 20_000, "history: 20k listens read back (\(String(describing: warm?.report)))")
        }
        return p.list
    }

    // MARK: Tracker

    @MainActor static func tracker() -> [String] {
        var p = MusicSelfTests.Problems()
        let history = ListenHistory(preview: [], device: UUID())
        let tracker = ListenTracker(history: history)
        var up = 1_000.0
        var wall = now
        tracker.uptime = { up }
        tracker.now = { wall }
        func pass(_ s: Double) { up += s; wall = wall.addingTimeInterval(s) }
        let lib = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 1, albumsPerArtist: 1, tracksPerAlbum: 3))
        let song = lib.tracks[0]   // 180 s: 90 s heard counts

        tracker.begin(song, audible: true); pass(60)
        tracker.setAudible(false); pass(300)          // paused or muted: nothing counts
        tracker.setAudible(true); pass(20)
        tracker.begin(lib.tracks[1], audible: true)
        p.expect(history.listens.isEmpty, "80 s heard of a 180 s track is not a listen")
        pass(91)
        tracker.begin(lib.tracks[2], audible: true)
        p.expect(history.listens.count == 1 && history.listens.first?.trackID == lib.tracks[1].id, "91 s heard of a 180 s track is a listen")
        if let l = history.listens.first {
            p.expect(l.heardSeconds == 91 && l.endedAt.timeIntervalSince(l.startedAt) == 91 && l.trackKey == Listen.key(for: lib.tracks[1]),
                     "the listen keeps its heard time, span and key (\(l.heardSeconds))")
        }
        pass(100)
        tracker.begin(lib.tracks[2], audible: true)          // repeat one: the same track again counts again
        pass(100)
        tracker.begin(nil, audible: false)
        p.expect(history.listens.count == 3, "a repeated track counts each time it is heard through (\(history.listens.count))")

        // The player begins a listen wherever it counts a play.
        let player = Player(library: lib, outputEnabled: false)
        let h2 = ListenHistory(preview: [], device: UUID())
        let t2 = ListenTracker(history: h2)
        t2.uptime = { up }; t2.now = { wall }
        player.tracker = t2
        player.play(lib.tracks[0], in: lib.tracks)
        pass(120)
        player.next()
        p.expect(h2.listens.count == 1 && lib.track(id: lib.tracks[0].id)?.plays == 1, "the player hands finished listens on and keeps counting plays")
        player.setVolume(0); pass(200); player.setVolume(1)
        player.stop()
        p.expect(h2.listens.count == 1, "muted time does not count")
        return p.list
    }

    // MARK: Profile

    @MainActor static func profile() -> [String] {
        var p = MusicSelfTests.Problems()
        var tracks: [MusicTrack] = []
        for a in 0..<5 {
            for n in 0..<8 {
                var f = FixtureTrack(artist: "Artist \(a)", album: "Record \(a)", title: "Song \(n)", number: n + 1)
                f.seconds = 150 + n * 20; f.genre = ["Jazz", "Folk", "Rock"][a % 3]; f.year = 1970 + a * 9; f.cover = a
                tracks.append(ScratchLibrary.musicTracks([f])[0])
                tracks[tracks.count - 1].id = UUID(bytes: [UInt8](repeating: 0, count: 14) + [UInt8(a), UInt8(n)])
            }
        }
        let device = UUID(bytes: [UInt8](repeating: 7, count: 16))
        let seeded = ListenSeeder.listens(tracks: tracks, count: 1_500, now: now, calendar: calendar, device: device)
        // Written and read back through the log, as the app keeps them.
        let files = InMemoryFileSystem()
        guard let log = try? ListenLog(dir: "/d/History", files: files, now: now.addingTimeInterval(-401 * day)) else { return ["profile: history opens"] }
        var written = 0
        for l in seeded { if (try? log.append(l, now: l.endedAt.addingTimeInterval(5))) != nil { written += 1 } }
        guard let back = try? ListenLog(dir: "/d/History", files: files, now: now) else { return ["profile: history reopens"] }
        p.expect(seeded.count > 1_000 && written == seeded.count && back.report.isClean && back.listens == seeded,
                 "profile: the seeded history is written whole and reads back clean (\(written)/\(seeded.count), \(back.report))")
        let albums = MusicLibraryContents.make(tracks).albums
        var same = true
        for range in ProfileRange.allCases {
            let a = ProfileStats(listens: seeded, library: tracks, albums: albums, range: range, now: now, calendar: calendar)
            let b = ProfileStats(listens: back.listens, library: tracks, albums: albums, range: range, now: now, calendar: calendar)
            same = same && a.listens == b.listens && a.seconds == b.seconds && a.artists == b.artists && a.albums == b.albums
                && a.tracks == b.tracks && a.topArtists == b.topArtists && a.topAlbums == b.topAlbums && a.topTracks == b.topTracks
                && a.timeline == b.timeline && a.hours == b.hours && a.weekdays == b.weekdays && a.genres == b.genres
                && a.decades == b.decades && a.milestones == b.milestones && a.longestStreak == b.longestStreak
                && a.currentStreak == b.currentStreak && a.heardTracks == b.heardTracks
            if let d = range.days {
                let start = calendar.date(byAdding: .day, value: -(d - 1), to: calendar.startOfDay(for: now))
                let inRange = seeded.filter { $0.endedAt >= start }.count
                let inTimeline = a.timeline.reduce(0) { $0 + $1.count }
                if a.listens != inRange || inTimeline != a.listens {
                    p.expect(false, "profile: \(range.title) counts \(a.listens) listens, \(inRange) in range, \(inTimeline) on the timeline")
                }
            }
        }
        p.expect(same, "profile: every range's stats are the same after reading the history back")
        let all = ProfileStats(listens: back.listens, library: tracks, albums: albums, range: .all, now: now, calendar: calendar)
        p.expect(all.totalListens == back.listens.count && all.hours.reduce(0, +) == all.listens
                 && all.weekdays.reduce(0, +) == all.listens && all.topArtists.first.map { $0.count > 0 } == true,
                 "profile: totals, hours and weekdays add up")
        p.expect(all.topAlbums.first.map { r in albums.contains { $0.key == r.target && $0.coverKey == r.cover } } == true,
                 "profile: a ranked album opens the library's album and shows its cover")
        p.expect(all.milestones.map(\.number) == [1, 100, 1_000] && all.nextMilestone == 10_000, "profile: milestones (\(all.milestones.map(\.number)))")
        p.expect(Fmt.change(110, 100) == "+10% vs before" && Fmt.change(90, 100) == "\u{2212}10% vs before" && Fmt.change(0, 0) == "same as before"
                 && Fmt.ordinal(1_000) == "1,000th" && Fmt.duration(3_700) == "1 h 1 min" && Fmt.hour(0) == "12 AM" && Fmt.hour(18) == "6 PM",
                 "profile: number and time formats")
        return p.list
    }
}
