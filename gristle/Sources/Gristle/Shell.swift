import Polymer

struct Shell: View {
    let studio: Studio
    @FocusState private var ready: Bool

    var body: some View {
        let accent = Ink.flesh(studio.shown.blend)
        VStack(spacing: 0) {
            TopBar(studio: studio)
            HairlineDivider()
            switch studio.room {
            case .body: BodyRoom(studio: studio)
            case .dissect: DissectRoom(studio: studio)
            case .life: LifeRoom(studio: studio)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Ink.ground)
        .font(Face.text(13)).foregroundStyle(Ink.bone)
        .theme(.gristle(accent))
        .dropDestination { paths, _ in studio.feed(paths) }
        .focusable()
        .focused($ready)
        // Held effects need to know when a key comes up, which commands do not.
        .onKeyPress(phases: .all) { press in
            guard press.modifiers.isEmpty, let n = Int(String(press.key.character)), let w = Wreck(rawValue: n - 1) else { return .ignored }
            if press.phase == .down { studio.wreck(w, true) } else if press.phase == .up { studio.wreck(w, false) }
            return .handled
        }
    }
}

struct TopBar: View {
    let studio: Studio

    var body: some View {
        let accent = Ink.flesh(studio.shown.blend), song = studio.song
        HStack(spacing: 8) {
            Text("Gristle").font(Face.bold(17)).padding(horizontal: 4)
            Push(studio.playing ? "Stop" : "Play", tint: accent, filled: true, hint: "Space") { studio.toggle() }.accessibilityIdentifier("play")
            Tempo(studio: studio)
            PolymerMenu(song.key.title, width: 180, entries: [.header("Root")] + Key.names.enumerated().map { i, n in
                .action(n, checked: i == song.key.root) { studio.setKey(Key(root: i, scale: song.key.scale)) }
            } + [.divider, .header("Scale")] + Scale.allCases.map { s in
                .action(s.title, checked: s == song.key.scale) { studio.setKey(Key(root: song.key.root, scale: s)) }
            })
            Text(studio.word).font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1).padding(horizontal: 8)
            Spacer(minLength: 8)
            Push("Undo", hint: "⌘Z") { studio.undo() }.disabled(!studio.canUndo)
            Push("Redo", hint: "⇧⌘Z") { studio.redo() }.disabled(!studio.canRedo)
            PolymerMenu("Song", width: 230, entries: [
                .action("New song", shortcut: KeyShortcut.label("cmd+n")) { studio.revive() },
                .action("Open…", shortcut: KeyShortcut.label("cmd+o")) { studio.openFile() },
                .action("Save", shortcut: KeyShortcut.label("cmd+s")) { studio.save() },
                .action("Save as…", shortcut: KeyShortcut.label("cmd+shift+s")) { studio.save(as: true) },
                .divider,
                .action("Export WAV…", shortcut: KeyShortcut.label("cmd+e"), enabled: !studio.exporting) { studio.exportWAV() },
                .action("Export MIDI…") { studio.exportMIDI() },
                .divider,
                .action("Use the built-in break", enabled: song.breakPath != nil) { studio.ownBreak() },
            ])
        }
        .padding(horizontal: 14)
        .frame(height: 50)
        .overlay(
            HStack(spacing: 0) {
                ForEach(Room.allCases, id: \.self) { r in Push(r.title, on: studio.room == r, tint: accent, hint: r.help) { studio.enter(r) }.accessibilityIdentifier("room." + r.rawValue) }
            }
        )
        .background(Ink.pane)
    }
}

/// The tempo: drag it up or down; double-click to hand it back to the creature.
struct Tempo: View {
    let studio: Studio
    @State private var from = 0.0
    @State private var pressed = Duration.zero

    var body: some View {
        Surface(onTouch: { t in
            if t.first {
                let now = Platform.clock.uptime
                if now - pressed < .milliseconds(350) { studio.freeTempo() }
                pressed = now; studio.grab(); from = studio.song.tempo
            }
            if t.distance > 3 { studio.setTempo(from + (t.start.y - t.at.y + t.at.x - t.start.x) / 4) }
        }, onRelease: { _ in studio.letGo() }) {
            HStack(spacing: 5) {
                Text(Format.decimal(studio.song.tempo, places: 0)).font(Face.mono(14))
                Text("bpm").font(Face.text(12)).foregroundStyle(Ink.soft)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).border(Ink.line)
        }
        .frame(width: 82, height: 28)
        .help(studio.song.tempoPinned ? "Drag to change. Double-click to let the genre decide." : "Follows the genre. Drag to change.")
    }
}

/// The eight organs, with their plain names, loudness and switches.
struct Organs: View {
    let studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Organ.allCases, id: \.self) { o in OrganRow(studio: studio, organ: o) }
        }
    }
}

struct OrganRow: View {
    let studio: Studio
    let organ: Organ
    @State private var hovered = false

    var body: some View {
        let f = studio.shown[organ], ch = studio.song.channels[organ.rawValue], tint = Ink.flesh(f.blend), picked = studio.organ == organ
        HStack(spacing: 0) {
            (picked ? tint : Color.clear).frame(width: 2)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(organ.name).font(Face.bold(14)).foregroundStyle(f.notes.isEmpty ? Ink.faint : Ink.bone)
                    if f.locked { Text("kept").font(Face.text(11)).foregroundStyle(tint) } else if f.edited { Text("yours").font(Face.text(11)).foregroundStyle(tint) }
                }
                Text(f.notes.isEmpty ? "\(organ.plain), asleep" : organ.plain).font(Face.text(12)).foregroundStyle(Ink.soft)
            }
            .padding(horizontal: 10)
            Spacer(minLength: 0)
            if hovered || ch.muted || ch.solo {
                Small("M", on: ch.muted, hint: "Mute") { studio.editChannel(organ) { $0.muted.toggle() } }
                Small("S", on: ch.solo, hint: "Solo") { studio.editChannel(organ) { $0.solo.toggle() } }
            }
            Meter(studio: studio, organ: organ, tint: tint).frame(width: 4).padding(horizontal: 8)
        }
        .frame(height: 46)
        .background(picked ? tint.opacity(0.1) : hovered ? Ink.wash : Color.clear)
        .contentShape(Rectangle())
        .onClick { click in studio.organ = organ; if click.count == 2 { studio.enter(.dissect) } }
        .onHover { hovered = $0 }
        .help(organ.help)
        .polymerContextMenu { organMenu(studio, organ) }
        .accessibilityIdentifier("organ.\(organ)")
    }
}

@MainActor func organMenu(_ s: Studio, _ o: Organ) -> [MenuEntry] {
    let ch = s.song.channels[o.rawValue], f = s.creature[o]
    return [
        .title(o.name, subtitle: o.plain),
        .action(f.notes.isEmpty ? "Wake" : "Mutate") { s.organ = o; s.mutate(o) },
        .action("Keep through mutations", checked: f.locked) { s.toggleLock(o) },
        .action("Dissect") { s.organ = o; s.enter(.dissect) },
        .divider,
        .action("Mute", checked: ch.muted) { s.editChannel(o) { $0.muted.toggle() } },
        .action("Solo", checked: ch.solo) { s.editChannel(o) { $0.solo.toggle() } },
        .divider,
        .action("Clear", enabled: !f.notes.isEmpty, destructive: true) { s.clear(o) },
    ]
}

struct Small: View {
    let title: String, on: Bool, hint: String
    let action: @MainActor () -> Void
    init(_ title: String, on: Bool, hint: String, action: @escaping @MainActor () -> Void) { self.title = title; self.on = on; self.hint = hint; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(Face.mono(11)).foregroundStyle(on ? Ink.ground : Ink.soft).frame(width: 22, height: 22).background(on ? Ink.bone : Color.clear).contentShape(Rectangle())
        }.help(hint)
    }
}

struct Meter: View {
    let studio: Studio, organ: Organ, tint: Color
    var body: some View {
        let tint = tint, o = organ.rawValue
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !studio.playing)) { _ in
            let v = studio.playing ? min(1, studio.glow[o] * 1.6).squareRoot() : 0
            Canvas { g, s in
                g.fill(Path(rect: Rect(x: 0, y: 8, width: s.width, height: s.height - 16)), with: .color(Ink.wash))
                let h = ((s.height - 16) * v).rounded()
                if h > 0 { g.fill(Path(rect: Rect(x: 0, y: s.height - 8 - h, width: s.width, height: h)), with: .color(tint)) }
            }
        }
    }
}
