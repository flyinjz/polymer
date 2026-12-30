//   swift run -c release PolymerStudio                                  opens the window
//   swift run PolymerStudio --list-screens
//   swift run PolymerStudio --screen jungle --headless-render out.png
//   bash Tools/check.sh                                                 builds and runs every self-test
import Polymer

@main
struct PolymerStudio: PolymerApplication {
    let studio: Studio
    let commands = CommandRegistry()

    init() {
        let headless = (try? AppCommandLine.parse(Array(Platform.process.arguments.dropFirst())))?.isHeadless ?? false
        var system = SystemRandomNumberGenerator()
        studio = Studio(.jungle, seed: headless ? 5 : system.next(), live: !headless)
        let s = studio
        func add(_ id: String, _ title: String, _ category: String, _ key: String?, enabled: @escaping @MainActor @Sendable () -> Bool = { true }, _ run: @escaping @MainActor @Sendable () -> Void) {
            commands.register(Command(id: CommandID(id), title: title, category: category, shortcut: key.flatMap { KeyShortcut($0) }, isEnabled: enabled, perform: run))
        }
        for k in Kit.allCases { add("song.new." + k.rawValue, "New \(k.title) Song", "Song", k == .empty ? "cmd+n" : nil) { s.new(k) } }
        add("song.open", "Open…", "Song", "cmd+o") { s.openFile() }
        add("song.save", "Save", "Song", "cmd+s") { s.save() }
        add("song.saveAs", "Save As…", "Song", "cmd+shift+s") { s.save(as: true) }
        add("song.wav", "Export WAV…", "Song", "cmd+e") { s.exportWAV() }
        add("song.midi", "Export MIDI…", "Song", nil) { s.exportMIDI() }
        add("edit.undoSong", "Undo", "Change", "cmd+z", enabled: { s.canUndo }) { s.undo() }
        add("edit.redoSong", "Redo", "Change", "cmd+shift+z", enabled: { s.canRedo }) { s.redo() }
        add("edit.delete", "Delete Note", "Change", "delete", enabled: { s.selection != nil }) {
            if let i = s.selection, s.pattern[s.selected].indices.contains(i) { s.selection = nil; s.editNotes(s.selected) { $0.remove(at: i) } }
        }
        add("play.toggle", "Play or Stop", "Play", "space") { s.toggle() }
        add("play.record", "Record", "Play", "cmd+r") { s.toggleRecording() }
        add("play.drop", "Drop", "Play", "cmd+d") { s.drop() }
        for (name, kinds) in Kind.families { for k in kinds { add("track.add." + k.rawValue, "Add \(k.name)", name, nil, enabled: { s.song.freeSlot != nil }) { s.addTrack(k) } } }
        for (i, r) in Room.allCases.enumerated() { add("room." + r.rawValue, r.title, "View", "cmd+\(i + 1)") { s.enter(r) } }
        commands.registerGroup(CommandGroup(id: "song", title: "Song", commands: Kit.allCases.map { CommandID("song.new." + $0.rawValue) } + ["song.open", "song.save", "song.saveAs", "song.wav", "song.midi"]))
        commands.registerGroup(CommandGroup(id: "change", title: "Change", commands: ["edit.undoSong", "edit.redoSong", "edit.delete"]))
        commands.registerGroup(CommandGroup(id: "play", title: "Play", commands: ["play.toggle", "play.record", "play.drop"]))
        commands.registerGroup(CommandGroup(id: "track", title: "Track", commands: Kind.allCases.map { CommandID("track.add." + $0.rawValue) }))
        commands.registerGroup(CommandGroup(id: "view", title: "View", commands: Room.allCases.map { CommandID("room." + $0.rawValue) }))
        if !headless { studio.recall(from: Studio.sessionPath) }
        studio.start()
    }

    var windowConfig: WindowConfig { WindowConfig(id: "main", title: "Polymer Studio", initialSize: Size(width: 1400, height: 880), minSize: Size(width: 1160, height: 700)) }
    var backgroundColor: Color { Ink.ground }
    func makeBody() -> some View { Shell(studio: studio) }
    func willQuit() { studio.liftAll(); studio.remember(at: Studio.sessionPath); studio.stopEngine() }

    func registerScreens(in screens: ScreenRegistry) {
        func screen(_ name: String, _ about: String, _ kit: Kit, _ set: @escaping @MainActor (Studio) -> Void = { _ in }) {
            screens.register(name: name, description: about, defaultSize: windowConfig.initialSize, defaultScale: 2) {
                let s = Studio(kit, seed: 5); set(s); return Shell(studio: s)
            }
        }
        screen("house", "The house kit, playing", .house) { $0.selected = 4; $0.pose(tick: 410) }
        screen("dubstep", "The dubstep kit, playing", .dubstep) { $0.pose(tick: 300) }
        screen("jungle", "The jungle kit, playing", .jungle) { $0.pose(tick: 200) }
        screen("empty", "An empty song", .empty)
        screen("all", "All sixteen tracks", .jungle) { s in for k in [Kind.chaos, .voice, .metal, .chords, .hoover, .lead, .acid, .clap] { s.addTrack(k); s.editNotes(s.selected) { $0 = [Note(start: 0, length: 96, pitch: 60, velocity: 0.9), Note(start: 384, length: 192, pitch: 67, velocity: 0.7)] } } }
        screen("edit", "Notes of the growl", .dubstep) { $0.selected = 4; $0.enter(.edit); $0.selection = 1; $0.pose(tick: 300) }
        screen("edit-hits", "Steps of the hats", .house) { $0.selected = 2; $0.enter(.edit) }
        screen("edit-voice", "Notes of the voice", .house) { $0.selected = 7; $0.enter(.edit); $0.selection = 0 }
        screen("arrange-empty", "Nothing arranged", .house) { $0.enter(.arrange) }
        screen("arrange", "An arrangement", .jungle) { Checks.arrange($0); $0.enter(.arrange); $0.selectedSection = 2; $0.pose(tick: 9000) }
    }

    var selfTests: [AppSelfTest] { Checks.all }
}
