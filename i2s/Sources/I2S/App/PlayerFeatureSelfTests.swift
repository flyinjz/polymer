// Self-tests of what the playback settings do (`I2S --self-test play-*`): crossfade, leveling, soft
// pause, the sleep timer, the end of the queue, the last session, commands and lyrics search.
// Generated files in memory; no device, no real folder, no network.
import Polymer
import Synchronization

enum PlayerFeatureSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("play-crossfade", description: "Songs overlap by the crossfade; an album's own songs stay gapless unless asked; settings reach the player") { crossfade() },
            AppSelfTest("play-leveling", description: "Volume tags set the level, never past full scale; songs without them are unchanged") { leveling() },
            AppSelfTest("play-sleep", description: "The sleep timer fades and pauses, stops after a song or album, adds time, turns off") { sleep() },
            AppSelfTest("play-queue-end", description: "Similar songs carry on; Play after the end starts the queue again; plays are counted once") { queueEnd() },
            AppSelfTest("play-session", description: "The queue, place, level and page come back paused; removed songs drop out; damaged files are ignored") { session() },
            AppSelfTest("play-commands", description: "Space plays but types in a text field; skip, mute; the sleep button and its menu") { commands(fonts) },
            AppSelfTest("play-lyrics-finder", description: "Finds missing lyrics, keeps .lrc files, passes over plain ones when asked, never replaces a file") { finder() },
        ]
    }

    @MainActor private static func made(seconds: Double = 3) -> (MusicLibrary, Player) {
        let (lib, _) = AppSelfTests.generated(seconds: seconds)
        return (lib, Player(library: lib, outputEnabled: false))
    }

    /// Seconds of output until the current song changes.
    @MainActor private static func untilNext(_ player: Player, limit: Double = 8) -> Double {
        let from = player.currentIndex
        var t = 0.0
        while player.currentIndex == from, t < limit, player.isPlaying { _ = player.renderForTest(frames: 960); t += 0.02 }
        return t
    }

    @MainActor static func crossfade() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, player) = made()
        var d = AppSettingsData()
        d.crossfadeSeconds = 1
        player.apply(PlayerOptions(d))
        // Delta and alpha are tracks 1 and 2 of one album: gapless, at the 3 s mark.
        player.play(lib.tracks[0], in: lib.tracks)
        var t = untilNext(player)
        p.expect(abs(t - 3) < 0.15, "an album's next song came after \(t) s, want 3 (gapless)")
        // alpha to Charlie changes album: the second song is a second in when the first ends.
        t = untilNext(player)
        p.expect(abs(t - 3) < 0.15 && abs(player.position - 1) < 0.15, "crossfade: next after \(t) s at \(player.position) s, want 3 and 1")
        d.crossfadeAlbums = true
        player.apply(PlayerOptions(d))
        player.play(0)
        _ = untilNext(player)
        p.expect(abs(player.position - 1) < 0.15, "crossfade within the album: next at \(player.position) s, want 1")
        d.crossfadeSeconds = 99
        p.expect(PlayerOptions(d).crossfade == PlayerOptions.crossfadeLimit, "crossfade is not limited")
        let a = lib.tracks[0], b = lib.tracks[1], c = lib.tracks[2]
        p.expect(SongRules.runsOn(b, from: a) && !SongRules.runsOn(a, from: b) && !SongRules.runsOn(c, from: b), "which songs run on")
        return p.list
    }

    @MainActor static func leveling() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, player) = made()
        var t = lib.tracks[0]
        t.songGain = -6.0206; t.songPeak = 0.9; t.albumGain = -12.0412; t.albumPeak = 0.9
        lib.replaceTracks([t])
        var d = AppSettingsData()
        func peak(_ i: Int) -> Double { player.play(lib.tracks[i], in: lib.tracks); return AppSelfTests.run(player, 1) }
        let plain = peak(0)
        d.volumeLeveling = .song; player.apply(PlayerOptions(d))
        let song = peak(0), untagged = peak(1)
        d.volumeLeveling = .album; player.apply(PlayerOptions(d))
        let album = peak(0)
        p.expect(abs(song / plain - 0.5) < 0.02 && abs(album / plain - 0.25) < 0.02, "levels \(song / plain), \(album / plain); want 0.5, 0.25")
        d.volumeLeveling = .off; player.apply(PlayerOptions(d))
        p.expect(abs(untagged - peak(1)) < 0.01, "a song without tags changed level")
        // A gain that would clip stops at full scale.
        t.songGain = 40; t.songPeak = plain
        lib.replaceTracks([t])
        d.volumeLeveling = .song; player.apply(PlayerOptions(d))
        let loud = peak(0)
        p.expect(loud > plain && loud <= 1.02, "peak limit gives \(loud)")
        p.expect(VolumeLeveling.album.gain(of: lib.tracks[1]) == nil, "a gain without tags")
        return p.list
    }

    @MainActor static func sleep() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, player) = made(seconds: 6)
        let sleep = player.sleep
        var now = 0.0
        sleep.uptime = { now }
        sleep.fade = 2
        /// `seconds` of playback with the clock running along.
        func pass(_ seconds: Double) -> Double {
            var peak = 0.0
            for _ in 0..<Int((seconds * 50).rounded()) { now += 0.02; peak = max(peak, player.renderForTest(frames: 960)) }
            return peak
        }
        player.play(lib.tracks[0], in: lib.tracks)
        let full = pass(0.5)
        sleep.set(.minutes(1))
        p.expect(sleep.left == "1 min", "left \(sleep.left)")
        now = 57.9                                                      // set at 0.5: 2.6 s to go
        _ = pass(1.6)
        let fading = pass(0.5)
        p.expect(player.isPlaying && fading < full * 0.9 && fading > 0, "no fade: \(fading) of \(full)")
        _ = pass(1.5)
        p.expect(!player.isPlaying && !sleep.isOn && player.current != nil, "after the time: playing \(player.isPlaying), timer \(sleep.left)")
        let place = player.position
        player.toggle()
        p.expect(pass(0.3) > full * 0.8 && player.position > place - 0.1, "does not carry on at full level after sleeping")
        // Added time during the fade comes back up; so does turning it off.
        sleep.set(.minutes(1)); now += 58.5; _ = pass(0.5)
        sleep.extend(by: 15); _ = pass(1.3)
        p.expect(sleep.mode == .minutes(16) && pass(0.2) > full * 0.8 && player.isPlaying, "added time leaves it faded")
        sleep.set(.minutes(1)); now += 58.5; _ = pass(0.5)
        sleep.turnOff(); _ = pass(1.3)
        p.expect(pass(0.2) > full * 0.8 && !sleep.isOn, "turning it off leaves it faded")
        // After this song: the next one waits at its start, and counts only when it plays.
        player.play(0); player.seek(5.5)
        sleep.set(.song)
        p.expect(sleep.left == "song", "left \(sleep.left)")
        let next = lib.tracks[1].id, plays = lib.track(id: next)?.plays ?? 0
        _ = pass(1.5)
        p.expect(!player.isPlaying && !sleep.isOn && player.currentIndex == 1 && player.position < 0.1,
                 "after the song: playing \(player.isPlaying), track \(String(describing: player.currentIndex)) at \(player.position)")
        p.expect(lib.track(id: next)?.plays == plays, "the waiting song counted as played")
        player.toggle(); _ = pass(0.2)
        p.expect(lib.track(id: next)?.plays == plays + 1 && player.isPlaying, "the waiting song did not count when played")
        // After this album: through its last song, not into the next album.
        player.play(0); player.seek(5.5)
        sleep.set(.album)
        _ = pass(1.5)
        p.expect(player.isPlaying && player.currentIndex == 1 && sleep.mode == .album, "stopped inside the album")
        player.seek(5.5); _ = pass(1.5)
        p.expect(!player.isPlaying && player.currentIndex == 2 && !sleep.isOn, "did not stop after the album: track \(String(describing: player.currentIndex))")
        // The last song of the queue.
        player.play(3); player.seek(5.5); sleep.set(.song); _ = pass(1.5)
        p.expect(!player.isPlaying && !sleep.isOn, "the timer outlives the queue")
        sleep.set(.minutes(15)); player.stop()
        p.expect(!sleep.isOn, "Stop leaves the timer on")
        return p.list
    }

    @MainActor static func queueEnd() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, player) = made()
        let one = [lib.tracks[0]]
        player.play(one[0], in: one); player.seek(2.7); _ = AppSelfTests.run(player, 1)
        p.expect(!player.isPlaying, "plays on after the last song")
        player.toggle()
        p.expect(player.isPlaying && AppSelfTests.run(player, 0.5) > 0.2 && player.position < 1, "Play after the end is silent or at \(player.position)")
        var d = AppSettingsData()
        d.queueEnd = .similar
        player.apply(PlayerOptions(d))
        player.play(one[0], in: one); player.seek(2.7); _ = AppSelfTests.run(player, 1)
        p.expect(player.isPlaying && player.currentIndex == 1 && player.queue.count == 4, "similar songs: playing \(player.isPlaying), queue \(player.queue.count)")
        p.expect(Set(player.queue.map(\.id)).count == 4, "a song came twice while others were left")
        let similar = SongRules.similar(to: lib.tracks[0], in: lib.tracks, avoiding: [], count: 10)
        p.expect(similar.count == 3 && !similar.contains { $0.id == lib.tracks[0].id }, "similar gives \(similar.count)")
        p.expect(SongRules.similar(to: lib.tracks[0], in: one, avoiding: [], count: 10).isEmpty, "similar to the only song")
        player.play(0)
        player.skip(1)
        p.expect(abs(player.position - 1) < 0.1, "skip gives \(player.position)")
        player.skip(-10)
        p.expect(player.position < 0.1 && player.currentIndex == 0, "skip back gives \(player.position)")
        player.skip(10)
        p.expect(player.currentIndex == 1, "skip past the end stays")
        return p.list
    }

    @MainActor static func session() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, player) = made()
        let fs = InMemoryFileSystem(), browser = Browser(library: lib), settings = AppSettings()
        settings.data.rememberLastView = true
        func keeper(_ player: Player, _ browser: Browser) -> SessionKeeper {
            let k = SessionKeeper(player: player, browser: browser, settings: settings, folder: "/d", files: fs)
            k.synchronous = true
            return k
        }
        player.play(lib.tracks[0], in: lib.tracks)
        player.playNext([lib.tracks[3]])
        player.next(); player.seek(1.5); player.setVolume(0.4); player.cycleRepeat()
        browser.open(.artist("Band"))
        keeper(player, browser).save()
        let again = Player(library: lib, outputEnabled: false), page = Browser(library: lib)
        let plays = lib.tracks.map(\.plays)
        keeper(again, page).restore()
        p.expect(again.playingOrder.map(\.id) == player.playingOrder.map(\.id) && again.current?.id == player.current?.id, "queue \(again.playingOrder.map(\.title))")
        p.expect(!again.isPlaying && abs(again.position - 1.5) < 0.05 && again.volume == 0.4 && again.repeatMode == .all, "came back playing \(again.isPlaying) at \(again.position), level \(again.volume)")
        p.expect(page.section == .artist("Band"), "page \(page.section.key)")
        p.expect(lib.tracks.map(\.plays) == plays, "coming back counted a play")
        again.toggle()
        p.expect(AppSelfTests.run(again, 0.3) > 0 && again.position > 1.5, "Play after coming back does not carry on: \(again.position)")
        // A song that left the library leaves the queue; the place stays on its song.
        let gone = player.playingOrder[0].id, current = player.current?.id
        lib.remove([gone])
        let third = Player(library: lib, outputEnabled: false)
        keeper(third, Browser(library: lib)).restore()
        p.expect(third.current?.id == current && !third.queue.contains { $0.id == gone }, "a removed song: \(third.playingOrder.map(\.title))")
        // Switched off, or damaged.
        settings.data.resumeLastSession = false
        let fourth = Player(library: lib, outputEnabled: false)
        keeper(fourth, Browser(library: lib)).restore()
        p.expect(fourth.current == nil && fourth.volume == 0.4, "came back though switched off")
        settings.data.resumeLastSession = true
        for bad in ["", "{", "{\"tracks\":[\"x\"],\"order\":[5,5,-1]}", "[]"] {
            try? fs.write(Array(bad.utf8), to: "/d/queue.json")
            let q = Player(library: lib, outputEnabled: false)
            keeper(q, Browser(library: lib)).restore()
            p.expect(q.current == nil, "a damaged queue \(bad) loaded something")
        }
        return p.list
    }

    @MainActor static func commands(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated()
        let (tree, player, _) = AppSelfTests.window(lib, fonts)
        let registry = CommandRegistry()
        PlayerCommands.register(in: registry, player: player)
        player.play(lib.tracks[0], in: lib.tracks)
        // As the window routes a key alone: the focused view first, then the commands.
        func space() { if let press = KeyPress("space"), !tree.key(press) { registry.handleKeyPress(press) } }
        space()
        p.expect(!player.isPlaying, "Space does not pause")
        let field = SettingsSelfTests.tree(TextField("", text: .constant("")).accessibilityIdentifier("field"), Size(width: 200, height: 30))
        _ = field.click(id: "field")
        p.expect(KeyPress("space").map { field.key($0) } == true, "a text field leaves Space to the player")
        let menuBar = registry.systemMenuDescription(appName: "i2s")
        p.expect(!menuBar.menuBar.isEmpty, "no Playback menu")
        player.setVolume(0.5); player.toggleMute()
        p.expect(player.volume == 0, "mute")
        player.toggleMute()
        p.expect(player.volume == 0.5, "unmute gives \(player.volume)")
        p.expect(registry.execute("playback.sleep") && player.sleep.mode == .minutes(30), "the sleep command")
        tree.update()
        p.expect(tree.point(ofText: "30 min") != nil, "the player bar shows no time left")
        guard tree.click(id: "sleep-timer") else { return p.list + ["the sleep button cannot be clicked"] }
        tree.update()
        p.expect(tree.click(text: "45 Minutes") && player.sleep.mode == .minutes(45), "the sleep menu: \(player.sleep.mode)")
        p.expect(registry.execute("playback.sleep") && !player.sleep.isOn, "the sleep command does not turn it off")
        // Every shortcut belongs to one command.
        let full = SettingsScreens.models().commands?.allCommands ?? []
        let keys = full.compactMap { $0.shortcut?.label() }
        p.expect(keys.count > 15 && Set(keys).count == keys.count, "shortcuts used twice: \(keys.sorted())")
        return p.list
    }

    @MainActor static func finder() -> [String] {
        var p = MusicSelfTests.Problems()
        guard let http = Platform.http as? HeadlessHTTPClient else { return ["the network is not headless"] }
        let (lib, fs) = AppSelfTests.generated()
        func stub(_ t: MusicTrack, _ json: String) {
            let e = OnlineLookup.urlEncode
            http.stub("https://lrclib.net/api/get?track_name=\(e(t.title))&artist_name=\(e(t.artist))&album_name=\(e(t.album))&duration=\(Int(t.duration.rounded()))",
                      response: HTTPResponse(status: 200, body: Array(json.utf8)))
        }
        let t = lib.tracks
        stub(t[0], "{\"syncedLyrics\":\"[00:01.00]Hello\"}")
        stub(t[1], "{\"plainLyrics\":\"Only words\"}")
        stub(t[2], "{\"syncedLyrics\":\"[00:01.00]New\"}")
        let kept = LyricsStore.lrcPath(for: t[2].path)
        try? fs.write(Array("[00:01.00]Mine".utf8), to: kept)
        /// The search on another thread, waited for here (the test runs on the main actor).
        func find(syncedOnly: Bool) -> [LyricsFinder.Step] {
            let out = Mutex<[LyricsFinder.Step]?>(nil)
            Task.detached {
                var steps: [LyricsFinder.Step] = []
                for track in t { steps.append(await LyricsFinder.find(track, syncedOnly: syncedOnly, files: fs)) }
                out.withLock { $0 = steps }
            }
            let end = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < end {
                if let steps = out.withLock({ $0 }) { return steps }
            }
            return []
        }
        p.expect(find(syncedOnly: true) == [.kept, .nothing, .nothing, .nothing] && !fs.exists(LyricsStore.lrcPath(for: t[1].path)), "synced only")
        p.expect(find(syncedOnly: false) == [.nothing, .kept, .nothing, .nothing], "the second run")
        p.expect((try? fs.read(kept)) == Array("[00:01.00]Mine".utf8), "an existing .lrc was replaced")
        return p.list
    }
}
