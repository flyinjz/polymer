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
            AppSelfTest("play-settings", description: "Shuffle by albums, Previous, skip length, when a play counts, double clicks, unplugging") { choices() },
            AppSelfTest("play-device-taken", description: "Bit-perfect on the system's output: the system naming another output while i2s holds the device does not move the sound; a new device or the user's own choice does") { deviceTaken() },
            AppSelfTest("play-device-slow", description: "A device that takes its time to open (a DAC changing its rate) never holds up a click, a setting or the screen") { deviceSlow() },
            AppSelfTest("play-bit-perfect", description: "Each rate goes to the device's own or its nearest kin; the output status is bit-perfect only when nothing touches the samples") { bitPerfect() },
            AppSelfTest("library-sorting", description: "The, A and An are skipped in sorting when asked, and only then") { sorting() },
            AppSelfTest("data-backup", description: "A backup holds the data files and the history, never replaces another; the history clears and pauses") { backup() },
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

    @MainActor static func bitPerfect() -> [String] {
        var p = MusicSelfTests.Problems()
        let dac: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        let rates = Player.nativeRates(dac)
        p.expect(rates(96_000) == 96_000 && rates(44_100) == 44_100, "a rate the device has is kept")
        p.expect(rates(352_800) == 176_400 && rates(384_000) == 192_000, "DXD goes to the highest rate of its own family")
        p.expect(rates(24_000) == 48_000 && rates(22_050) == 44_100, "a rate below the device's goes to the nearest of its family")
        p.expect(Player.nativeRates([])(88_200) == 88_200, "a device that names no rates gets the track's own")
        let (lib, _) = made()
        guard var t = lib.tracks.first else { return ["no generated song"] }
        t.sampleRate = 96_000; t.bitDepth = 24; t.format = "FLAC"
        let clean = PlaybackSignal(sourceRate: 96_000, outputRate: 96_000, sourceBits: 24, resampled: false, gainApplied: false,
                                   processed: false, channelsChanged: false, crossfades: false)
        let alone = AudioOutputPath(deviceRate: 96_000, encoding: .int32(validBits: 24), exclusive: true)
        let ok = OutputStatus(signal: clean, path: alone, track: t, bitPerfectMode: true)
        p.expect(ok?.isBitPerfect == true && ok?.reasons == [], "untouched 24/96 to an exclusive 24-bit device: \(String(describing: ok))")
        p.expect(ok?.device == "96 kHz, 24-bit, exclusive", "device line: \(ok?.device ?? "")")
        var loud = clean; loud.processed = true
        p.expect(OutputStatus(signal: loud, path: alone, track: t, bitPerfectMode: true)?.isBitPerfect == false, "a volume below 100% still reads bit-perfect")
        // Shared: bit-perfect for as long as nobody else plays.
        var open = AudioOutputPath(deviceRate: 96_000, encoding: .int32(validBits: 24), isAlone: true)
        let lone = OutputStatus(signal: clean, path: open, track: t, bitPerfectMode: true)
        p.expect(lone?.isBitPerfect == true && lone?.device == "96 kHz, 24-bit, shared", "alone on a shared device: \(String(describing: lone))")
        open.isAlone = false
        p.expect(OutputStatus(signal: clean, path: open, track: t, bitPerfectMode: true)?.reasons == ["Other apps are mixed in"], "another app is not named as the reason")
        p.expect(AppSettingsData().bitPerfect && !AppSettingsData().exclusiveOutput, "i2s takes the device from other apps unasked")
        let mixed = AudioOutputPath(deviceRate: 96_000, refusal: "it is in use by another app")
        let shared = OutputStatus(signal: clean, path: mixed, track: t, bitPerfectMode: true)
        p.expect(shared?.isBitPerfect == false && shared?.reasons.first?.contains("in use") == true, "a refused device is not explained: \(String(describing: shared))")
        let narrow = AudioOutputPath(deviceRate: 96_000, encoding: .int16, exclusive: true)
        p.expect(OutputStatus(signal: clean, path: narrow, track: t, bitPerfectMode: true)?.isBitPerfect == false, "a 16-bit device reads bit-perfect for 24-bit")
        return p.list
    }

    /// Outputs as macOS has them: the default is the first in `order` that no stream has to itself,
    /// so taking the default device makes another one the default.
    private final class TakingOutputs: AudioOutputBackend, @unchecked Sendable {
        final class Stream: AudioOutputStream, @unchecked Sendable {
            let format: AudioStreamFormat, device: String
            var isRunning = false
            init(_ format: AudioStreamFormat, _ device: String) { self.format = format; self.device = device }
            var path: AudioOutputPath { AudioOutputPath(deviceRate: format.sampleRate, encoding: .int32(validBits: 24), exclusive: format.exclusive) }
            func start() {}
            func stop() {}
        }
        var order: [String]
        var opened: [String] = []
        var formats: [AudioStreamFormat] = []
        private weak var last: Stream?
        private var told: String?
        private var handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?
        /// How long opening a stream takes, as a DAC changing its rate does.
        var delay = Duration.zero
        @MainActor weak var player: Player?
        init(_ order: [String]) { self.order = order }
        private var normal: String? { order.first { !(last?.format.exclusive == true && last?.device == $0) } }
        func listDevices() -> [AudioDeviceInfo] {
            order.map { AudioDeviceInfo(id: $0, name: $0, isDefault: $0 == normal, sampleRates: [44_100, 48_000, 96_000], channelCount: 2) }
        }
        func defaultDevice() -> AudioDeviceInfo? { listDevices().first(where: \.isDefault) }
        @MainActor func setDeviceChangeHandler(_ h: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) { handler = h }
        func openStream(device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback) throws(AudioOutputError) -> any AudioOutputStream {
            let end = ContinuousClock.now + delay
            while ContinuousClock.now < end {}
            let s = Stream(format, device?.id ?? "")
            opened.append(s.device)
            formats.append(format)
            last = s
            return s
        }
        /// Tells of the default device until it stays the same (at most 20 times).
        @MainActor func settle() {
            player?.worker.finish()
            for _ in 0..<20 where normal != told { told = normal; handler?(.defaultOutputChanged(deviceID: told)); player?.worker.finish() }
        }
    }

    @MainActor static func deviceTaken() -> [String] {
        var p = MusicSelfTests.Problems()
        let was = Platform.audioOutput, outputs = TakingOutputs(["dac", "speakers"])
        Platform.installDesktop(audioOutput: outputs)
        defer { Platform.installDesktop(audioOutput: was) }
        let (lib, _) = AppSelfTests.generated(seconds: 3)
        let player = Player(library: lib, outputEnabled: true)
        outputs.player = player
        var d = AppSettingsData()
        func bitPerfect(_ on: Bool) { d.bitPerfect = on; d.exclusiveOutput = true; player.apply(PlayerOptions(d)); outputs.settle() }
        bitPerfect(true)
        player.followDevices()
        player.play(lib.tracks[0], in: lib.tracks)
        outputs.settle()
        p.expect(outputs.opened == ["dac"], "taking the device moved the sound: \(outputs.opened)")
        bitPerfect(false); bitPerfect(true)
        p.expect(outputs.opened == ["dac", "dac", "dac"], "opening it again moved the sound: \(outputs.opened)")
        // The user picks another output, then plugs in a new one.
        outputs.order = ["airpods", "dac", "speakers"]
        outputs.settle()
        p.expect(outputs.opened.count == 4 && outputs.opened.last == "airpods", "a new device is not followed: \(outputs.opened)")
        outputs.order = ["airpods", "speakers", "dac"]
        outputs.settle()
        p.expect(outputs.opened.count == 5 && outputs.opened.last == "speakers", "another default is not followed: \(outputs.opened)")
        // The device goes away: the sound goes to the system's, once.
        outputs.order = ["dac"]
        outputs.settle()
        p.expect(outputs.opened.count == 6 && outputs.opened.last == "dac", "a device gone: \(outputs.opened)")
        player.stop()
        return p.list
    }

    /// Songs, and the settings that reopen the output, never wait for the device.
    @MainActor static func deviceSlow() -> [String] {
        var p = MusicSelfTests.Problems()
        let was = Platform.audioOutput, outputs = TakingOutputs(["dac", "speakers"])
        Platform.installDesktop(audioOutput: outputs)
        defer { Platform.installDesktop(audioOutput: was) }
        outputs.delay = .milliseconds(300)
        let (lib, _) = AppSelfTests.generated(seconds: 3)
        let player = Player(library: lib, outputEnabled: true)
        outputs.player = player
        player.followDevices()
        var d = AppSettingsData()
        d.bitPerfect = true                      // shared, as it comes
        player.apply(PlayerOptions(d))
        func quick(_ what: String, _ action: () -> Void) {
            let took = ContinuousClock().measure(action)
            p.expect(took < .milliseconds(100), "\(what) waited \(took) for the device")
        }
        quick("the first song") { player.play(lib.tracks[0], in: lib.tracks) }
        quick("another song while the device opens") { player.play(lib.tracks[1], in: lib.tracks) }
        d.bitPerfect = false
        quick("a setting while the device opens") { player.apply(PlayerOptions(d)) }
        quick("the screen") { player.refresh() }
        outputs.settle()
        p.expect(player.isPlaying && player.current?.id == lib.tracks[1].id, "the last song asked for does not play")
        p.expect(outputs.formats.first.map { $0.matchesDevice && !$0.exclusive } == true, "bit-perfect takes the device from other apps: \(outputs.formats)")
        p.expect(outputs.opened.count == 2, "opened \(outputs.opened.count) times, want once and once more for the setting")
        player.refresh()
        p.expect(player.output?.device.contains("shared") == true, "the output does not show as it is: \(player.output?.device ?? "none")")
        player.stop()
        return p.list
    }

    @MainActor static func choices() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, player) = made(seconds: 10)
        var d = AppSettingsData()
        func set(_ edit: (inout AppSettingsData) -> Void) { edit(&d); player.apply(PlayerOptions(d)) }
        func pass(_ seconds: Double) { for _ in 0..<Int((seconds * 50).rounded()) { _ = player.renderForTest(frames: 960) } }
        // Albums stay whole and in order; the song chosen leads, what came before it on its album comes last.
        let big = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6)).tracks
        let mixed = big.shuffled(), first = mixed.firstIndex { $0.trackNumber == 3 }!
        let order = SongRules.shuffled(mixed, first: first, by: .albums).map { mixed[$0] }
        p.expect(Set(order.map(\.id)).count == big.count && order[0].id == mixed[first].id, "not every song once, the chosen one first")
        p.expect(order.prefix(4).compactMap(\.trackNumber) == [3, 4, 5, 6] && order.suffix(2).compactMap(\.trackNumber) == [1, 2], "the chosen album is broken up")
        let middle = Array(order.dropFirst(4).dropLast(2))
        p.expect(stride(from: 0, to: middle.count, by: 6).allSatisfy { i in
            Set(middle[i..<i + 6].map(\.albumKey)).count == 1 && middle[i..<i + 6].compactMap(\.trackNumber) == [1, 2, 3, 4, 5, 6]
        }, "an album is not whole or out of order")
        set { $0.shuffleBy = .albums }
        player.playShuffled(lib.tracks)
        p.expect(player.shuffle && player.current?.trackNumber == 1, "shuffling albums starts inside one")
        player.toggleShuffle()
        // Previous: back to the start, or straight to the song before.
        player.play(1); player.seek(5); pass(0.1)
        player.previous()
        p.expect(player.currentIndex == 1 && player.position < 0.5, "Previous did not restart the song")
        set { $0.previousRestarts = false }
        player.seek(5); pass(0.1); player.previous()
        p.expect(player.currentIndex == 0, "Previous did not go to the song before")
        // The skip commands take the length from Settings.
        let commands = CommandRegistry()
        PlayerCommands.register(in: commands, player: player)
        set { $0.skipSeconds = 5 }
        player.play(0); player.seek(1)
        _ = commands.execute("playback.skipForward")
        p.expect(abs(player.position - 6) < 0.1, "skipped to \(player.position), want 6")
        // Plays: halfway through, by listening, not by seeking; a skipped song does not count.
        set { $0.countPlay = .half }
        let ids = lib.tracks.map(\.id)
        func plays(_ i: Int) -> Int { lib.track(id: ids[i])?.plays ?? -1 }
        player.play(lib.tracks[2], in: lib.tracks)
        let before = plays(2)
        pass(1); player.seek(8); pass(1)
        p.expect(plays(2) == before, "seeking ahead counted as listening")
        player.seek(0); pass(3.5)
        p.expect(plays(2) == before + 1, "half the song did not count: \(plays(2) - before)")
        pass(2)
        p.expect(plays(2) == before + 1, "one listen counted twice")
        let next = plays(3)
        player.next(); pass(1); player.next()
        p.expect(plays(3) == next, "a skipped song counted")
        p.expect(CountPlay.seconds.needed(200) == 30 && CountPlay.seconds.needed(20) == 18 && CountPlay.start.needed(200) == 0, "lengths")
        // A double click queues instead of playing.
        set { $0.countPlay = .start }
        player.play(lib.tracks[0], in: Array(lib.tracks.prefix(2)))
        player.open(lib.tracks[3], in: lib.tracks, as: .next)
        p.expect(player.currentIndex == 0 && player.upNext.first?.id == ids[3], "Play it next: \(player.upNext.map(\.title))")
        player.open(lib.tracks[2], in: lib.tracks, as: .queue)
        p.expect(player.upNext.last?.id == ids[2] && player.isPlaying, "Add it to the queue: \(player.upNext.map(\.title))")
        // Headphones unplugged: paused, or left playing when asked.
        set { $0.pauseOnDisconnect = false }
        player.outputLost()
        p.expect(player.isPlaying, "paused though switched off")
        set { $0.pauseOnDisconnect = true }
        pass(0.5)
        let place = player.position
        player.outputLost()
        p.expect(!player.isPlaying && player.renderForTest(frames: 960) == 0, "still playing after the device went away")
        player.toggle(); pass(0.2)
        p.expect(player.isPlaying && player.position > place, "does not carry on afterwards")
        return p.list
    }

    @MainActor static func sorting() -> [String] {
        var p = MusicSelfTests.Problems()
        defer { SortNames.ignoresArticles = false }
        func song(_ title: String, _ artist: String) -> FixtureTrack { FixtureTrack(artist: artist, album: "Record", title: title, number: 1) }
        let lib = ScratchLibrary.musicLibrary([song("Z", "The Alphas"), song("A Kind", "Betas"), song("M", "Theory"), song("B", "The"), song("C", "An Echo")])
        p.expect(lib.artists.map(\.name) == ["An Echo", "Betas", "The", "The Alphas", "Theory"], "as written: \(lib.artists.map(\.name))")
        SortNames.ignoresArticles = true
        lib.resort()
        p.expect(lib.artists.map(\.name) == ["The Alphas", "Betas", "An Echo", "The", "Theory"], "without articles: \(lib.artists.map(\.name))")
        p.expect(lib.tracks.map(\.displayArtist) == ["The Alphas", "Betas", "An Echo", "The", "Theory"], "songs follow: \(lib.tracks.map(\.displayArtist))")
        p.expect(MusicSort.title.sorted(lib.tracks).map(\.title) == ["B", "C", "A Kind", "M", "Z"], "titles: \(MusicSort.title.sorted(lib.tracks).map(\.title))")
        return p.list
    }

    @MainActor static func backup() -> [String] {
        var p = MusicSelfTests.Problems()
        let fs = InMemoryFileSystem()
        do {
            try fs.createDirectory("/data/History"); try fs.createDirectory("/data/artwork"); try fs.createDirectory("/out")
            for name in ["library.json", "settings.json", "History/listens.jsonl", "artwork/a.png"] { try fs.write(Array(name.utf8), to: "/data/" + name) }
            let one = try DataBackup.write(from: "/data", into: "/out", day: "2026-12-28", files: fs)
            let two = try DataBackup.write(from: "/data", into: "/out", day: "2026-12-28", files: fs)
            p.expect(one == "/out/i2s backup 2026-12-28" && two == "/out/i2s backup 2026-12-28 (2)", "names: \(one), \(two)")
            p.expect((try? fs.read(one + "/History/listens.jsonl")) == Array("History/listens.jsonl".utf8) && fs.exists(one + "/library.json")
                     && !fs.exists(one + "/artwork"), "contents: \((try? fs.list(one)) ?? [])")
        } catch { p.expect(false, "\(error)") }
        // The history: cleared it is empty on disk too and takes new listens; switched off nothing is added.
        let now = MusicLibrary.now(), track = ScratchTracks.track(title: "t", artist: "a", album: "A")
        func listen(_ log: ListenLog, _ at: Double) throws {
            let start = now.addingTimeInterval(at)
            try log.append(Listen(id: UUID(), trackID: track.id, trackKey: Listen.key(for: track), title: "t", artist: "a", album: "A", albumArtist: "",
                                  trackDuration: 240, startedAt: start, endedAt: start.addingTimeInterval(240), heardSeconds: 240, device: log.identity.device),
                           now: start.addingTimeInterval(240))
        }
        do {
            let log = try ListenLog(dir: "/h", files: fs, now: now)
            try listen(log, 10)
            log.clear()
            let empty = try ListenLog(dir: "/h", files: fs, now: now.addingTimeInterval(600))
            p.expect(log.listens.isEmpty && empty.listens.isEmpty, "not empty after clearing")
            try listen(log, 300)
            let later = try ListenLog(dir: "/h", files: fs, now: now.addingTimeInterval(600))
            p.expect(later.listens.count == 1, "a cleared history takes no new listens")
        } catch { p.expect(false, "history: \(error)") }
        let history = ListenHistory(preview: [], device: UUID()), tracker = ListenTracker(history: history)
        var clock = 0.0
        tracker.uptime = { clock }
        func hear() { tracker.begin(track, audible: true); clock += 300; tracker.finish() }
        hear()
        history.records = false
        hear()
        p.expect(history.listens.count == 1, "kept \(history.listens.count) listens, want the one before it was switched off")
        return p.list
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
        // Quitting right after a change: it is written then, not lost with its delay; with nothing waiting, nothing is written.
        let disk = InMemoryFileSystem(), kept = AppSettings(folder: "/q", files: disk)
        kept.data.skipSeconds += 5
        kept.finishSaving()
        p.expect(AppSettings(folder: "/q", files: disk).data.skipSeconds == kept.data.skipSeconds, "a change made just before quitting is lost")
        let look = CustomizeStore(folder: "/q2", files: disk)
        look.finishSaving()
        p.expect(!disk.exists("/q2"), "quitting without a change wrote a file")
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
