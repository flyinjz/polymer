// Headless checks for the OS services in PolymerPlatform/Services.swift and
// their PolymerApp wiring. Only the headless fakes are used: nothing here
// opens a dialog, posts a notification, takes the media keys or keeps the
// machine awake.
import PolymerApp
import PolymerBase
import PolymerPlatform
import PolymerUI

@MainActor
private final class ServiceProbe {
    var playPause = 0
    var next = 0
    var seeks: [Double] = []
    var drops: [(String, [String])] = []
    var menuRuns: [String] = []
}

@MainActor
private final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}

@MainActor
private func installFakes() -> (HeadlessMediaControls, HeadlessSystemMenu) {
    let media = HeadlessMediaControls()
    let menu = HeadlessSystemMenu()
    Platform.installServices(
        fileDialogs: HeadlessFileDialogs(), mediaControls: media, systemMenu: menu,
        notifications: HeadlessNotifications(), power: HeadlessPowerAssertion())
    return (media, menu)
}

@MainActor public let platformServicesChecks: [Check] = [
    Check("platform.services.media-keys") { c in
        let (media, _) = installFakes()
        let probe = ServiceProbe()
        let commands = CommandRegistry()
        commands.register([
            Command(id: .mediaPlayPause, title: "Play/Pause") { probe.playPause += 1 },
            Command(id: .mediaNext, title: "Next") { probe.next += 1 },
        ])
        let host = WindowHost(commands: commands) { Rectangle() }
        host.mediaCommandHandler = { command in
            guard case .seek(let t) = command else { return false }
            probe.seeks.append(t)
            return true
        }
        try host.run(using: HeadlessWindowRunner(events: [.closed]))
        c.expect(media.hasHandler, "run() listens to media keys")

        c.expect(media.simulate(.playPause), "play/pause delivered")
        media.simulate(.play)   // no media.play command: falls back to play/pause
        media.simulate(.pause)
        media.simulate(.next)
        media.simulate(.previous) // not registered: ignored
        media.simulate(.seek(to: 42.5))
        c.expectEqual(probe.playPause, 3, "play/pause, play and pause ran media.playPause")
        c.expectEqual(probe.next, 1, "next ran media.next")
        c.expectEqual(probe.seeks, [42.5], "seek reached mediaCommandHandler")

        let info = NowPlaying(title: "Song", artist: "Artist", album: "Album", duration: 200, position: 12,
                              isPlaying: true, artwork: NowPlayingArtwork(bytes: [0x89, 0x50]))
        Platform.mediaControls.publish(info)
        c.expectEqual(media.nowPlaying, info, "now playing recorded")
        Platform.mediaControls.publish(nil)
        c.expect(media.nowPlaying == nil && media.publishCount == 2, "publish(nil) clears now playing")

        Platform.mediaControls.setHandler(nil)
        c.expect(!media.simulate(.playPause), "no handler after setHandler(nil)")
    },

    Check("platform.services.drop") { c in
        _ = installFakes()
        let probe = ServiceProbe()
        let host = WindowHost(windowConfig: WindowConfig(initialSize: Size(width: 200, height: 100))) {
            VStack(spacing: 0) {
                Rectangle()
                    .frame(width: 200, height: 50)
                    .dropDestination { paths, _ in probe.drops.append(("top", paths)); return true }
                // The inner handler declines, so the outer one gets the files.
                Rectangle()
                    .frame(width: 200, height: 50)
                    .dropDestination { _, _ in false }
                    .dropDestination { paths, _ in probe.drops.append(("bottom", paths)); return true }
            }
        }
        let events: [WindowEvent] = [
            .resized(size: Size(width: 200, height: 100), scale: 1),
            .filesDropped(paths: ["/music/a.flac", "/music/b.mp3"], at: Point(x: 20, y: 10)),
            .filesDropped(paths: ["/music/c.flac"], at: Point(x: 20, y: 80)),
            .filesDropped(paths: ["/music/d.flac"], at: Point(x: 20, y: 300)),
            .closed,
        ]
        try host.run(using: HeadlessWindowRunner(events: events))
        c.expectEqual(probe.drops.count, 2, "two drops landed, the one outside the window did not")
        if probe.drops.count == 2 {
            c.expectEqual(probe.drops[0].0, "top")
            c.expectEqual(probe.drops[0].1, ["/music/a.flac", "/music/b.mp3"])
            c.expectEqual(probe.drops[1].0, "bottom", "declined drop bubbles to the enclosing destination")
        }
    },

    Check("platform.services.app-data") { c in
        // App data written under AppPaths.appData through the in-memory file system and read back.
        let savedFiles = Platform.files, savedProcess = Platform.process
        let memory = InMemoryFileSystem()
        Platform.install(files: memory, process: savedProcess)
        defer { Platform.install(files: savedFiles, process: savedProcess) }

        let paths = AppPaths.headless
        let file = Path.join(paths.appData, "TestApp", "settings.json")
        let store = SettingsStore(filePath: file)
        store.set("dark", forKey: "theme")
        store.set(0.75, forKey: "volume")
        try store.save()
        c.expect(memory.exists(file), "settings file written under appData")
        c.expectEqual(try memory.list(paths.appData), ["TestApp"], "app folder created in appData")

        let reloaded = SettingsStore(filePath: file)
        try reloaded.load()
        c.expectEqual(reloaded.string(forKey: "theme"), "dark")
        c.expectEqual(reloaded.double(forKey: "volume"), 0.75)

        do throws(FileError) {
            try memory.write([1], to: "/nowhere/file")
            c.fail("writing into a missing folder must fail")
        } catch {
            c.expect(error.message.contains("folder"), "error says what is wrong: \(error.message)")
        }
    },

    Check("platform.services.system-menu") { c in
        let (_, menu) = installFakes()
        let probe = ServiceProbe()
        let commands = CommandRegistry()
        commands.register([
            Command(id: "file.open", title: "Open...", shortcut: KeyShortcut("o", modifiers: .command)) { probe.menuRuns.append("file.open") },
            Command(id: .mediaNext, title: "Next", shortcut: KeyShortcut(.rightArrow, modifiers: [.command])) { probe.menuRuns.append("next") },
            Command(id: "file.export", title: "Export", isEnabled: { false }) { probe.menuRuns.append("export") },
        ])
        commands.registerGroup(CommandGroup(id: "file", title: "File", items: [.command("file.open"), .separator, .command("file.export")]))
        commands.registerGroup(CommandGroup(id: CommandGroup.quickActionsID, title: "", commands: [.mediaNext]))
        let host = WindowHost(windowConfig: WindowConfig(title: "Player"), commands: commands) { Rectangle() }
        try host.run(using: HeadlessWindowRunner(events: [.closed]))

        let expected = SystemMenuDescription(
            appName: "Player",
            menuBar: [SystemMenuGroup(title: "File", items: [
                .command(id: "file.open", title: "Open...", shortcut: SystemMenuShortcut(key: "o", command: true)),
                .separator,
                .command(id: "file.export", title: "Export", shortcut: nil),
            ])],
            quickActions: [.command(id: "media.next", title: "Next", shortcut: SystemMenuShortcut(key: "right", command: true))]
        )
        c.expectEqual(menu.current, expected, "menu built from the command registry")
        c.expect(menu.click("file.open"), "enabled item runs")
        c.expect(!menu.click("file.export"), "disabled item does not run")
        c.expect(menu.click("media.next"), "quick action runs")
        c.expect(!menu.click("missing"), "unknown id does not run")
        c.expectEqual(probe.menuRuns, ["file.open", "next"])

        // A command registered later reaches the menu on the next event.
        let before = menu.updateCount
        commands.register(Command(id: "file.close", title: "Close") {})
        host.handle(.pointerMoved(Point(x: 1, y: 1)))
        c.expectEqual(menu.updateCount, before + 1, "menu re-sent after commands changed")
        host.handle(.pointerMoved(Point(x: 2, y: 2)))
        c.expectEqual(menu.updateCount, before + 1, "menu not re-sent when nothing changed")
    },

    Check("platform.serial-worker") { c in
        // Jobs run one at a time in order, results come back on the main actor in order, `finish` waits for all of them,
        // and a job may ask for another from its result.
        // Many rounds: `finish` races the worker's own thread for each job.
        var wrong = 0, unfinished = 0
        for _ in 0..<500 {
            let worker = SerialWorker(), first = Box<[Int]>([]), second = Box<[Int]>([])
            for i in 0..<5 {
                worker.run({ i }, then: { v in
                    first.value.append(v)
                    if v == 4 {
                        worker.run({ let end = ContinuousClock.now + .microseconds(50); while ContinuousClock.now < end {}; return 5 },
                                   then: { second.value.append($0) })
                    }
                })
            }
            worker.finish()
            if first.value != Array(0..<5) { wrong += 1 }
            if second.value != [5] { unfinished += 1 }
        }
        c.expectEqual(wrong, 0, "rounds with results out of order")
        c.expectEqual(unfinished, 0, "rounds where a job started from a result was not waited for")
    },

    Check("platform.services.fakes") { c in
        // File dialogs: answered from the queue, recorded, cancelled when empty.
        let dialogs = HeadlessFileDialogs()
        dialogs.respond(with: ["/m/a.flac", "/m/b.flac"])
        dialogs.respond(with: ["/m"])
        let opened = Box<[String]>([])
        let folder = Box<String?>("unset")
        let saved = Box<String?>("unset")
        let audio = [FileTypeFilter("Audio", extensions: ["flac", "mp3"])]
        dialogs.openFiles(FileDialogOptions(title: "Add Music", filters: audio, allowsMultipleSelection: true)) { opened.value = $0 }
        dialogs.openFolder(FileDialogOptions(title: "Choose Library")) { folder.value = $0 }
        dialogs.saveFile(FileDialogOptions(suggestedName: "playlist.m3u")) { saved.value = $0 }
        c.expectEqual(opened.value, ["/m/a.flac", "/m/b.flac"])
        c.expectEqual(folder.value, "/m")
        c.expectEqual(saved.value, nil, "no queued answer: cancelled")
        c.expectEqual(dialogs.requests.map(\.kind), [.openFiles, .openFolder, .saveFile])
        c.expectEqual(dialogs.requests.first?.options.filters, audio)

        // Notifications: same id replaces, remove withdraws.
        let notes = HeadlessNotifications()
        let allowed = Box(false)
        notes.requestAuthorization { allowed.value = $0 }
        notes.post(LocalNotification(id: "track", title: "Now Playing", body: "A"))
        notes.post(LocalNotification(id: "scan", title: "Library", body: "Scan finished"))
        notes.post(LocalNotification(id: "track", title: "Now Playing", body: "B"))
        c.expect(allowed.value, "headless notifications are allowed")
        c.expectEqual(notes.posted.map(\.body), ["Scan finished", "B"])
        notes.remove(id: "scan")
        c.expectEqual(notes.posted.map(\.id), ["track"])

        // Power: only real flips count.
        let power = HeadlessPowerAssertion()
        power.preventSleep(true, reason: "Playing music")
        power.preventSleep(true, reason: "Playing music")
        c.expect(power.isPreventingSleep && power.reason == "Playing music", "assertion held with reason")
        power.preventSleep(false, reason: "")
        c.expect(!power.isPreventingSleep, "assertion released")
        c.expectEqual(power.changeCount, 2, "repeated calls do nothing")

        // Audio: default output change reaches the handler and defaultDevice().
        let backend = HeadlessAudioOutputBackend(devices: [
            AudioDeviceInfo(id: "speakers", name: "Speakers", isDefault: true, sampleRates: [48_000], channelCount: 2),
            AudioDeviceInfo(id: "dac", name: "USB DAC", isDefault: false, sampleRates: [96_000], channelCount: 2),
        ])
        let events = Box<[AudioDeviceEvent]>([])
        backend.setDeviceChangeHandler { events.value.append($0) }
        backend.simulateDefaultOutputChange(to: "dac")
        c.expectEqual(events.value, [.defaultOutputChanged(deviceID: "dac")])
        c.expectEqual(backend.defaultDevice()?.id, "dac")
        backend.setDeviceChangeHandler(nil)
        backend.simulateDefaultOutputChange(to: "speakers")
        c.expectEqual(events.value.count, 1, "no events after the handler is removed")
    },
]
