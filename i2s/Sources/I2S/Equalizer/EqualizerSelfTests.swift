// Self-tests of the Equalizer and Mini Player (`I2S --self-test eq-*`, `mini-*`): the engine's
// filters against meimei's response formula, presets and the saved file, an audible change on
// generated audio, the spectrum tap, and the mini player's controls in a headless window server.
import Polymer

enum EqualizerSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("eq-response", description: "Engine EQ curve (preamp + ten RBJ bells, Q √2) equals meimei's EqualizerResponse formula") { response() },
            AppSelfTest("eq-presets", description: "Built-in presets fitted to ten bands; user preset and settings round trip through equalizer.json; meimei's file reads") { presets() },
            AppSelfTest("eq-audible", description: "A cut through the playing EQ lowers the output; off restores it; the spectrum sees the tones") { audible() },
            AppSelfTest("mini-controls", description: "Mini Player transport, seek, volume and pin change the player and window; playback outlives the main window") { mini(fonts) },
        ]
    }

    static let testGains: [Double] = [6, -3.5, 0, 2, -12, 12, 4.5, -7, 1, -2]

    @MainActor static func response() -> [String] {
        var p = MusicSelfTests.Problems()
        var s = EqualizerSettings()
        s.preampGain = -4.5
        s.bands = EQProfile.graphic(gains: testGains)
        let eq = Equalizer(player: Player(library: ScratchLibrary.musicLibrary([]), outputEnabled: false))
        for (i, g) in testGains.enumerated() { eq.setGain(i, g) }
        eq.setPreamp(-4.5)
        eq.setEnabled(true)
        var worst = 0.0, worstUI = 0.0
        for k in 0...300 {
            let hz = SpectrumAnalyzer.frequency(Double(k) / 300)
            var engine = s.preampGain
            for (i, f) in EQProfile.graphicFrequencies.enumerated() {
                let c = BiquadCoefficients.design(.peaking(frequency: f, q: EQProfile.graphicQ, gainDB: testGains[i]), sampleRate: Player.sampleRate)
                engine += 20 * AudioMath.log10(c.magnitudeResponse(at: hz, sampleRate: Player.sampleRate))
            }
            let reference = EqualizerResponse.gain(atHz: hz, settings: s)
            worst = max(worst, abs(engine - reference))
            worstUI = max(worstUI, abs(eq.response(atHz: hz) - reference))
        }
        p.expect(worst < 1e-6, "engine filters differ from the reference formula by \(worst) dB")
        p.expect(worstUI < 1e-6, "the drawn curve differs from the reference formula by \(worstUI) dB")
        return p.list
    }

    @MainActor static func presets() -> [String] {
        var p = MusicSelfTests.Problems()
        let fs = InMemoryFileSystem()
        let player = Player(library: ScratchLibrary.musicLibrary([]), outputEnabled: false)
        let eq = Equalizer(player: player, folder: "/data", files: fs)
        p.expect(!eq.enabled && eq.isFlat && eq.activeName == "Flat", "new equalizer is off and flat: \(eq.gains) \(eq.activeName)")

        // Built-ins: the fitted ten bands follow the parametric curve at the band frequencies.
        for profile in EQProfile.builtIns {
            let g = Equalizer.builtInGains[profile.id] ?? []
            for f in EQProfile.graphicFrequencies {
                let target = profile.bands.reduce(0.0) { $0 + EqualizerResponse.gain(atHz: f, band: $1) }
                guard abs(target) < Equalizer.range - 1 else { continue }
                let got = EqualizerResponse.graphicGain(atHz: f, gains: g)
                p.expect(abs(got - target) < 0.75, "\(profile.name) at \(Int(f)) Hz: fitted \(got) dB, preset \(target) dB")
            }
        }
        let bass = EQProfile.builtIns[1]
        eq.apply(bass.id)
        p.expect(eq.enabled && eq.preamp == -5 && eq.gains[0] > 3 && eq.gains[1] > 3 && abs(eq.gains[9]) < 0.5 && eq.activeName == "Bass Boost",
                 "Bass Boost: \(eq.gains), preamp \(eq.preamp), \(eq.activeName)")

        eq.setGain(3, 4.5)
        p.expect(eq.activeProfileID == nil && eq.activeName == "Custom", "editing a band leaves the preset")
        let id = eq.saveProfile(named: "Mine")
        let saved = eq.gains
        eq.setGain(0, -3)
        eq.setShowAnalyzer(false)
        eq.saveNow()

        let eq2 = Equalizer(player: player, folder: "/data", files: fs)
        p.expect(eq2.userProfiles.map(\.name) == ["Mine"], "saved presets after reload: \(eq2.userProfiles.map(\.name))")
        p.expect(eq2.gains == eq.gains && eq2.preamp == eq.preamp && eq2.enabled && !eq2.showAnalyzer && eq2.activeProfileID == nil,
                 "settings after reload: \(eq2.gains) \(eq2.preamp) on \(eq2.enabled)")
        eq2.apply(id)
        p.expect(eq2.gains == saved && eq2.activeName == "Mine", "applying the saved preset: \(eq2.gains), want \(saved)")
        eq2.deleteProfile(id)
        p.expect(eq2.userProfiles.isEmpty && eq2.activeProfileID == nil, "delete")

        // meimei's EqualizerSettingsData (parametric bands) reads, fitted to the ten bands.
        let meimei = """
        {"enabled":true,"preampGain":-4,"autoPreamp":false,"gainRange":12,"showAnalyzer":false,
         "activeProfileID":"9E5B0000-0000-4000-8000-000000000005",
         "bands":[{"id":"6F1C2E3A-1B2C-4D5E-8F90-123456789ABC","type":"lowShelf","frequency":90,"gain":4,"q":0.71,"slope":12,"enabled":true}]}
        """
        try? fs.createDirectory("/meimei")
        try? fs.write(Array(meimei.utf8), to: "/meimei/equalizer.json")
        let eq3 = Equalizer(player: player, folder: "/meimei", files: fs)
        p.expect(eq3.enabled && eq3.preamp == -4 && eq3.gains[0] > 2.5 && abs(eq3.gains[7]) < 0.5 && !eq3.showAnalyzer && eq3.activeName == "Rock",
                 "meimei file: \(eq3.gains) preamp \(eq3.preamp) \(eq3.activeName)")

        // A/B compare, undo/redo, band solo, and Equalizer APO round-trip.
        let beforeEdit = eq3.gains
        eq3.setGain(2, 6.0)
        p.expect(eq3.canUndo && eq3.gains[2] == 6.0, "edit records undo")
        eq3.undo()
        p.expect(eq3.gains == beforeEdit && eq3.canRedo, "undo restores previous curve")
        eq3.redo()
        p.expect(eq3.gains[2] == 6.0, "redo reapplies edit")
        eq3.toggleAB()
        p.expect(eq3.slot == .b && eq3.isFlat, "slot B starts flat")
        eq3.toggleAB()
        p.expect(eq3.slot == .a && eq3.gains[2] == 6.0, "slot A keeps its curve")
        eq3.toggleSolo(2)
        p.expect(eq3.soloBand == 2 && eq3.effectiveGains[0] == 0 && eq3.effectiveGains[2] == 6.0, "band solo isolates band 2")
        eq3.toggleSolo(nil)
        let apo = eq3.exportAPO()
        eq3.reset()
        p.expect(eq3.importAPO(apo) && abs(eq3.gains[2] - 6.0) < 0.2 && abs(eq3.preamp - (-4.0)) < 0.2, "APO export/import round-trip")
        return p.list
    }

    @MainActor static func audible() -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 4)
        let player = Player(library: lib, outputEnabled: false)
        let eq = Equalizer(player: player)
        player.play(lib.tracks[0], in: lib.tracks)
        _ = AppSelfTests.run(player, 0.2)
        let flat = AppSelfTests.run(player, 0.3)
        // The tones are 440 Hz (left) and 880 Hz (right).
        eq.setEnabled(true)
        eq.setGain(4, -12)
        eq.setGain(5, -12)
        _ = AppSelfTests.run(player, 0.1)
        eq.analyzer.update()
        let cut = AppSelfTests.run(player, 0.3)
        p.expect(flat > 0.2 && cut < flat * 0.5, "a -12 dB cut at 500 Hz and 1 kHz: peak \(cut), flat \(flat)")
        for (i, f) in EQProfile.graphicFrequencies.enumerated() {
            let engine = 20 * AudioMath.log10(player.eq.bands[i].coefficients.magnitudeResponse(at: f, sampleRate: Player.sampleRate))
            let want = EqualizerResponse.gain(atHz: f, band: EQBand(frequency: f, gain: eq.gains[i], q: EQProfile.graphicQ))
            p.expect(abs(engine - want) < 1e-6, "playing band \(i) at \(Int(f)) Hz: \(engine) dB, want \(want)")
        }
        eq.analyzer.update()
        let levels = eq.analyzer.levels
        let top = levels.indices.max { levels[$0] < levels[$1] } ?? 0
        let hz = SpectrumAnalyzer.frequency((Double(top) + 0.5) / Double(levels.count))
        p.expect(levels[top] > -40 && hz > 380 && hz < 1000, "spectrum peak \(levels[top]) dB at \(Int(hz)) Hz, want a tone at 440 or 880")
        eq.setEnabled(false)
        _ = AppSelfTests.run(player, 0.1)
        let back = AppSelfTests.run(player, 0.3)
        p.expect(abs(back - flat) < flat * 0.05, "EQ off: peak \(back), want \(flat)")
        return p.list
    }

    @MainActor static func mini(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, _) = AppSelfTests.generated(seconds: 4)
        let player = Player(library: lib, outputEnabled: false)
        let eq = Equalizer(player: player)
        let customize = CustomizeStore()
        let server = HeadlessWindowServer()
        let manager = WindowManager(runner: server, framesFile: nil)
        manager.declare(id: "main") { env in
            WindowHost(windowConfig: WindowConfig(id: "main", title: "i2s", initialSize: Size(width: 1240, height: 780)), environment: env) {
                MainWindow(player: player, browser: Browser(library: lib), fonts: fonts, customize: customize)
            }
        }
        for window in [AppWindows.equalizerWindow(eq, fonts: fonts, customize: customize), AppWindows.miniWindow(player, fonts: fonts, customize: customize)] {
            let config = window.windowConfig
            manager.declare(id: config.id) { env in
                WindowHost(windowConfig: config, environment: env) {
                    WindowRoot(customize: customize, fonts: fonts) {
                        if config.id == AppWindows.mini { MiniPlayerView(player: player, fonts: fonts) } else { EqualizerView(eq: eq, fonts: fonts) }
                    }
                }
            }
        }
        p.expect(manager.open("main"), "main window: \(manager.lastError ?? "")")
        guard let main = manager.hosts["main"] else { return p.list + ["no main window"] }
        p.expect(main.tree.click(id: "open-equalizer") && manager.isOpen(AppWindows.equalizer), "the player bar's EQ icon opens the Equalizer")
        p.expect(manager.open(AppWindows.mini), "mini opens")
        guard let host = manager.hosts[AppWindows.mini], let window = server.window(id: AppWindows.mini) else { return p.list + ["no mini window"] }
        let o = window.options
        p.expect(o.floating && o.titleBarHidden && o.windowButtonsHidden && !o.resizable, "mini options: \(o)")
        let tree = host.tree

        player.play(lib.tracks[0], in: lib.tracks)
        _ = AppSelfTests.run(player, 0.2)
        p.expect(AppSelfTests.shows(tree, lib.tracks[0].title), "mini shows the playing title")
        tree.click(id: "mini-play")
        p.expect(!player.isPlaying, "play/pause pauses")
        tree.click(id: "mini-play")
        p.expect(player.isPlaying, "play/pause plays")
        tree.click(id: "mini-next")
        p.expect(player.currentIndex == 1, "next: \(String(describing: player.currentIndex))")
        tree.click(id: "mini-previous")
        p.expect(player.currentIndex == 0, "previous: \(String(describing: player.currentIndex))")
        tree.click(id: "mini-seek")
        p.expect(abs(player.position - player.duration / 2) < 0.3, "a click in the middle of the seek bar: \(player.position) of \(player.duration)")
        tree.click(id: "mini-volume")
        p.expect(abs(player.volume - 0.5) < 0.1, "a click in the middle of the volume bar: \(player.volume)")
        let level = player.volume
        tree.click(id: "mini-mute")
        p.expect(player.volume == 0, "mute")
        tree.click(id: "mini-mute")
        p.expect(player.volume == level, "unmute restores \(level), got \(player.volume)")
        p.expect(window.isFloating, "mini starts always on top")
        tree.click(id: "mini-pin")
        p.expect(!window.isFloating && server.log.contains("floating mini false"), "the pin turns always-on-top off")
        tree.click(id: "mini-pin")
        p.expect(window.isFloating, "the pin turns it back on")
        p.expect(tree.click(id: "mini-drag") && server.log.contains("drag mini"), "the window drags from its background")
        p.expect(tree.point(ofID: "mini-minimize") != nil && host.tree.point(ofID: "mini-close") != nil, "the mini player has its own buttons")

        manager.dismiss("main")
        p.expect(!manager.isOpen("main") && manager.isOpen(AppWindows.mini), "main closed, mini open")
        let peak = AppSelfTests.run(player, 0.3)
        p.expect(player.isPlaying && peak > 0.05, "playback goes on after the main window closes: peak \(peak)")
        tree.click(id: "mini-close")
        p.expect(!manager.isOpen(AppWindows.mini), "the close square closes the mini player")
        return p.list
    }
}
