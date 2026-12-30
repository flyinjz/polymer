//   swift run -c release Gristle                                        opens the window
//   swift run Gristle --list-screens
//   swift run Gristle --screen body --headless-render out.png
//   bash Tools/check.sh                                                 builds and runs every self-test
import Polymer

@main
struct Gristle: PolymerApplication {
    let studio: Studio
    let commands = CommandRegistry()

    init() {
        let headless = (try? AppCommandLine.parse(Array(Platform.process.arguments.dropFirst())))?.isHeadless ?? false
        var system = SystemRandomNumberGenerator()
        studio = Studio(seed: headless ? 5 : system.next(), live: !headless)
        let s = studio
        func add(_ id: String, _ title: String, _ category: String, _ key: String?, enabled: @escaping @MainActor @Sendable () -> Bool = { true }, _ run: @escaping @MainActor @Sendable () -> Void) {
            commands.register(Command(id: CommandID(id), title: title, category: category, shortcut: key.flatMap { KeyShortcut($0) }, isEnabled: enabled, perform: run))
        }
        add("song.new", "New Song", "Song", "cmd+n") { s.revive() }
        add("song.open", "Open…", "Song", "cmd+o") { s.openFile() }
        add("song.save", "Save", "Song", "cmd+s") { s.save() }
        add("song.saveAs", "Save As…", "Song", "cmd+shift+s") { s.save(as: true) }
        add("song.wav", "Export WAV…", "Song", "cmd+e") { s.exportWAV() }
        add("song.midi", "Export MIDI…", "Song", nil) { s.exportMIDI() }
        add("edit.undoSong", "Undo", "Change", "cmd+z", enabled: { s.canUndo }) { s.undo() }
        add("edit.redoSong", "Redo", "Change", "cmd+shift+z", enabled: { s.canRedo }) { s.redo() }
        add("edit.delete", "Delete Note", "Change", "delete", enabled: { s.selection != nil }) {
            if let i = s.selection, s.creature[s.organ].notes.indices.contains(i) { s.selection = nil; s.editNotes(s.organ) { $0.remove(at: i) } }
        }
        add("play.toggle", "Play or Stop", "Creature", "space") { s.toggle() }
        add("play.drop", "Drop It", "Creature", "d") { s.drop() }
        add("breed", "Breed Again", "Creature", "b") { s.conceive() }
        add("keep", "Keep Pup", "Creature", "return", enabled: { s.pup != nil }) { s.adopt() }
        add("reroll", "Start Over", "Creature", "r") { s.reroll() }
        add("mutate", "Mutate Organ", "Creature", "m") { s.mutate(s.organ) }
        add("grow", "Grow a Life", "Creature", "g") { s.growLife() }
        for (i, r) in Room.allCases.enumerated() { add("room." + r.rawValue, r.title, "View", "cmd+\(i + 1)") { s.enter(r) } }
        commands.registerGroup(CommandGroup(id: "song", title: "Song", commands: ["song.new", "song.open", "song.save", "song.saveAs", "song.wav", "song.midi"]))
        commands.registerGroup(CommandGroup(id: "change", title: "Change", commands: ["edit.undoSong", "edit.redoSong", "edit.delete"]))
        commands.registerGroup(CommandGroup(id: "creature", title: "Creature", commands: ["play.toggle", "play.drop", "breed", "keep", "reroll", "mutate", "grow"]))
        commands.registerGroup(CommandGroup(id: "view", title: "View", commands: Room.allCases.map { CommandID("room." + $0.rawValue) }))
        studio.start()
    }

    var windowConfig: WindowConfig { WindowConfig(id: "main", title: "Gristle", initialSize: Size(width: 1400, height: 880), minSize: Size(width: 1120, height: 700)) }
    var backgroundColor: Color { Ink.ground }
    func makeBody() -> some View { Shell(studio: studio) }
    func willQuit() { studio.stopEngine() }

    func registerScreens(in screens: ScreenRegistry) {
        func screen(_ name: String, _ about: String, seed: UInt64 = 5, _ set: @escaping @MainActor (Studio) -> Void = { _ in }) {
            screens.register(name: name, description: about, defaultSize: windowConfig.initialSize, defaultScale: 2) {
                let s = Studio(seed: seed, live: false); set(s); return Shell(studio: s)
            }
        }
        screen("body", "A creature at rest")
        screen("house", "House, playing") { $0.setBlend(Blend(1, 0, 0)); $0.conceive(); $0.pose(tick: 410) }
        screen("dubstep", "Dubstep, playing") { $0.setBlend(Blend(0, 1, 0)); $0.conceive(); $0.pose(tick: 300) }
        screen("jungle", "Jungle, playing") { $0.setBlend(Blend(0, 0, 1)); $0.conceive(); $0.pose(tick: 200) }
        screen("chimera", "All three, with a pup being tried") { $0.setBlend(Blend(1, 1, 1)); $0.hatch(); $0.hatch(); $0.mate = 0; $0.listen(3); $0.pose(tick: 500) }
        screen("dissect", "The throat opened") { $0.setBlend(Blend(0, 1, 0)); $0.organ = .throat; $0.enter(.dissect); $0.selection = 1; $0.pose(tick: 300) }
        screen("dissect-hits", "The hats opened") { $0.setBlend(Blend(1, 0, 0)); $0.organ = .teeth; $0.enter(.dissect) }
        screen("dissect-chords", "The lungs opened") { $0.setBlend(Blend(1, 0, 0)); $0.organ = .lungs; $0.enter(.dissect) }
        screen("life-empty", "No track yet") { $0.enter(.life) }
        screen("life", "A whole track") { $0.setBlend(Blend(0.1, 0.4, 0.9)); $0.growLife(); $0.selectedSection = 3; $0.pose(tick: 9000) }
    }

    var selfTests: [AppSelfTest] { Checks.all }
}
