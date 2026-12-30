import Polymer

struct Shell: View {
    let studio: Studio
    @FocusState private var ready: Bool

    var body: some View {
        let accent = studio.track.map { Ink.of($0.kind) } ?? Ink.bone
        VStack(spacing: 0) {
            TopBar(studio: studio)
            HairlineDivider()
            HStack(spacing: 0) {
                if studio.room != .arrange {
                    TrackList(studio: studio).frame(width: 212)
                    HairlineDivider(axis: .vertical)
                }
                VStack(spacing: 0) {
                    switch studio.room {
                    case .loop: LoopView(studio: studio)
                    case .edit: EditView(studio: studio)
                    case .arrange: ArrangeView(studio: studio)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if studio.room != .arrange {
                    HairlineDivider(axis: .vertical)
                    SoundPanel(studio: studio).frame(width: 288)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Ink.ground)
        .font(Face.text(13)).foregroundStyle(Ink.bone)
        .theme(.studio(accent))
        .dropDestination { paths, _ in studio.feed(paths) }
        .focusable()
        .focused($ready)
        .onChange(of: true, initial: true) { _, _ in ready = true }
        // Playing needs to know when a key comes up, which commands do not.
        .onKeyPress(phases: .all) { press in
            if press.modifiers.contains(.command) || press.modifiers.contains(.control) || press.modifiers.contains(.option) { return .ignored }
            if press.key == .escape { studio.liftAll(); return .handled }
            guard let key = String(press.key.character).lowercased().first else { return .ignored }
            if let n = Int(String(key)), let w = HeldEffect(rawValue: n - 1) {
                if press.phase == .down { studio.hold(w, true) } else if press.phase == .up { studio.hold(w, false) }
                return .handled
            }
            if key == "z" || key == "x" { if press.phase == .down { studio.shift(key == "z" ? -1 : 1) }; return .handled }
            if press.phase == .up { studio.lift(key); return .handled }
            if press.phase == .down { return studio.press(key) ? .handled : .ignored }
            return studio.track.flatMap { studio.notes(for: key, on: $0) } == nil ? .ignored : .handled
        }
    }
}

struct TopBar: View {
    let studio: Studio

    var body: some View {
        let song = studio.song
        HStack(spacing: 8) {
            Push(studio.playing ? "Stop" : "Play", tint: Ink.bone, filled: true, hint: "Space") { studio.toggle() }.accessibilityIdentifier("play")
            Push(studio.recording ? "Recording" : "Record", on: studio.recording, tint: Color(hex: 0xFF5A4D), hint: "Keeps what you play on the letter keys (⌘R)") { studio.toggleRecording() }.accessibilityIdentifier("record")
            Drag(studio: studio, value: song.tempo, scale: 0.25, shows: Format.decimal(song.tempo, places: 0), unit: "bpm", hint: "Tempo. Drag to change") { studio.setTempo($0) }.accessibilityIdentifier("tempo")
            Drag(studio: studio, value: song.swing, scale: 0.005, shows: "\(Int((song.swing * 100).rounded()))", unit: "swing", hint: "Delays every second 16th. Drag to change") { studio.setSwing(min(max($0, 0), 1)) }
            PolymerMenu(song.key.title, width: 180, entries: [.header("Root")] + Key.names.enumerated().map { i, n in
                .action(n, checked: i == song.key.root) { studio.setKey(Key(root: i, scale: song.key.scale)) }
            } + [.divider, .header("Scale")] + Scale.allCases.map { s in
                .action(s.title, checked: s == song.key.scale) { studio.setKey(Key(root: song.key.root, scale: s)) }
            })
            Text(studio.word).font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1).padding(horizontal: 6).frame(maxWidth: 210, alignment: .leading)
            Spacer(minLength: 8)
            Push("Undo", hint: "⌘Z") { studio.undo() }.disabled(!studio.canUndo)
            Push("Redo", hint: "⇧⌘Z") { studio.redo() }.disabled(!studio.canRedo)
            PolymerMenu("Song", width: 230, entries: [
                .submenu("New", Kit.allCases.map { k in .action(k.title) { studio.new(k) } }),
                .action("Open…", shortcut: KeyShortcut.label("cmd+o")) { studio.openFile() },
                .action("Save", shortcut: KeyShortcut.label("cmd+s")) { studio.save() },
                .action("Save as…", shortcut: KeyShortcut.label("cmd+shift+s")) { studio.save(as: true) },
                .divider,
                .action("Export WAV…", shortcut: KeyShortcut.label("cmd+e"), enabled: !studio.exporting) { studio.exportWAV() },
                .action("Export MIDI…") { studio.exportMIDI() },
            ])
        }
        .padding(horizontal: 14)
        .frame(height: 50)
        .overlay(
            HStack(spacing: 0) {
                ForEach(Room.allCases, id: \.self) { r in Push(r.title, on: studio.room == r, hint: r.help) { studio.enter(r) }.accessibilityIdentifier("room." + r.rawValue) }
            }
        )
        .background(Ink.pane)
    }
}

/// A number dragged up or down.
struct Drag: View {
    let studio: Studio
    let value: Double, scale: Double, shows: String, unit: String, hint: String
    let set: @MainActor (Double) -> Void
    @State private var from = 0.0

    var body: some View {
        Surface(onTouch: { t in
            if t.first { studio.grab(); from = value }
            if t.distance > 3 { set(from + (t.start.y - t.at.y + t.at.x - t.start.x) * scale) }
        }, onRelease: { _ in studio.letGo() }) {
            HStack(spacing: 5) {
                Text(shows).font(Face.mono(14))
                Text(unit).font(Face.text(12)).foregroundStyle(Ink.soft)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).border(Ink.line)
        }
        .frame(width: 80, height: 28)
        .help(hint)
    }
}

struct TrackList: View {
    let studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { ForEach(studio.song.tracks, id: \.id) { t in TrackRow(studio: studio, track: t, height: 40) } }
            }
            .frame(maxHeight: .infinity)
            HairlineDivider()
            HStack(spacing: 0) {
                AddTrack(studio: studio)
                Spacer(minLength: 0)
                Text("\(studio.song.tracks.count) of \(Song.maxTracks)").font(Face.text(12)).foregroundStyle(Ink.faint)
            }
            .padding(12)
        }
    }
}

struct AddTrack: View {
    let studio: Studio
    var body: some View {
        PolymerMenu("Add track", width: 190, entries: Kind.families.flatMap { name, kinds in
            [.header(name)] + kinds.map { k in MenuEntry.action(k.name) { studio.addTrack(k) } }
        })
        .help("Twenty instruments. The unusual ones are at the bottom")
        .accessibilityIdentifier("add")
    }
}

struct TrackRow: View {
    let studio: Studio, track: Track, height: Double
    @State private var hovered = false

    var body: some View {
        let t = track, tint = Ink.of(t.kind), on = studio.selected == t.id, empty = studio.pattern[t.id].isEmpty
        HStack(spacing: 0) {
            Rectangle().foregroundStyle(tint.opacity(on ? 1 : 0.55)).frame(width: on ? 4 : 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(t.name).font(on ? Face.bold(13) : Face.text(13)).foregroundStyle(empty && !on ? Ink.soft : Ink.bone).lineLimit(1)
                Text(t.preset).font(Face.text(11)).foregroundStyle(Ink.faint).lineLimit(1)
            }
            .padding(horizontal: 10)
            Spacer(minLength: 0)
            if hovered || t.muted || t.solo {
                Small("M", on: t.muted, hint: "Mute") { studio.editTrack(t.id) { $0.muted.toggle() } }
                Small("S", on: t.solo, hint: "Solo") { studio.editTrack(t.id) { $0.solo.toggle() } }
            }
            Meter(studio: studio, slot: t.slot, tint: tint).frame(width: 4).padding(horizontal: 8)
        }
        .frame(height: height)
        .background(on ? tint.opacity(0.1) : hovered ? Ink.wash : Color.clear)
        .contentShape(Rectangle())
        .onClick { click in studio.selected = t.id; if click.count == 2 { studio.enter(.edit) } else { studio.audition() } }
        .onHover { hovered = $0 }
        .help(t.kind.help)
        .polymerContextMenu { trackMenu(studio, t) }
        .accessibilityIdentifier("track.\(t.id)")
    }
}

@MainActor func trackMenu(_ s: Studio, _ t: Track) -> [MenuEntry] {
    let i = s.song.tracks.firstIndex { $0.id == t.id } ?? 0
    return [
        .title(t.name, subtitle: t.preset),
        .action("Edit notes") { s.selected = t.id; s.enter(.edit) },
        .submenu("Sound", Preset.all(t.kind).map { p in .action(p.name, checked: p.name == t.preset) { s.selected = t.id; s.use(p, on: t.id) } }),
        .action("Random sound") { s.selected = t.id; s.randomSound(t.id) },
        .divider,
        .action("Mute", checked: t.muted) { s.editTrack(t.id) { $0.muted.toggle() } },
        .action("Solo", checked: t.solo) { s.editTrack(t.id) { $0.solo.toggle() } },
        .action("Duplicate", enabled: s.song.freeSlot != nil) { s.duplicateTrack(t.id) },
        .action("Move up", enabled: i > 0) { s.moveTrack(t.id, by: -1) },
        .action("Move down", enabled: i < s.song.tracks.count - 1) { s.moveTrack(t.id, by: 1) },
        .divider,
        .action("Clear notes", enabled: !s.pattern[t.id].isEmpty) { s.editNotes(t.id) { $0 = [] } },
        .action("Remove track", destructive: true) { s.removeTrack(t.id) },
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
    let studio: Studio, slot: Int, tint: Color
    var body: some View {
        let tint = tint, slot = slot
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !studio.playing)) { _ in
            let v = studio.playing ? min(1, studio.glow[slot] * 1.6).squareRoot() : 0
            Canvas { g, s in
                g.fill(Path(rect: Rect(x: 0, y: 7, width: s.width, height: s.height - 14)), with: .color(Ink.wash))
                let h = ((s.height - 14) * v).rounded()
                if h > 0 { g.fill(Path(rect: Rect(x: 0, y: s.height - 7 - h, width: s.width, height: h)), with: .color(tint)) }
            }
        }
    }
}

/// Everything about how the selected track sounds.
struct SoundPanel: View {
    let studio: Studio

    var body: some View {
        ScrollView {
            if let t = studio.track { content(t).padding(14) } else {
                Text("Add a track to begin.").foregroundStyle(Ink.soft).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func content(_ t: Track) -> some View {
        let tint = Ink.of(t.kind), s = studio
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(t.name).font(Face.bold(17)).foregroundStyle(tint).lineLimit(1)
                Spacer(minLength: 0)
                PolymerMenu(t.preset, width: 190, entries: Preset.all(t.kind).map { p in .action(p.name, checked: p.name == t.preset) { s.use(p, on: t.id) } }).accessibilityIdentifier("presets")
                Push("Random", hint: "A new sound. The notes stay") { s.randomSound(t.id) }.accessibilityIdentifier("random")
            }
            Text(t.kind.help).font(Face.text(12)).foregroundStyle(Ink.soft).padding(EdgeInsets(bottom: 6))
            if let i = s.selection, s.pattern[t.id].indices.contains(i), s.room == .edit { NotePanel(studio: s, track: t, index: i, tint: tint).padding(EdgeInsets(bottom: 10)) }
            ForEach(0..<6, id: \.self) { k in
                Pull(title: t.kind.knobs[k], value: t.sound[k], tint: tint, moves: t.movements.first { $0.knob == k }?.depth, studio: s) { s.setKnob(t.id, k, $0) }
                    .polymerContextMenu { movementMenu(t, k) }
            }
            if t.kind.usesSample {
                HStack(spacing: 6) {
                    Text(t.sample.map { Path.fileName($0) } ?? "Built-in break").font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1)
                    Spacer(minLength: 0)
                    if t.sample != nil { Push("Built-in") { s.editTrack(t.id) { $0.sample = nil; $0.sampleBars = 2 } } }
                    Push("Choose…", hint: "WAV, AIFF or FLAC. You can also drop a file on the window") { s.chooseSample() }
                }
            }
            HStack(spacing: 6) {
                Heading("Movement")
                Spacer(minLength: 0)
                PolymerMenu("Move a knob", width: 170, entries: (0..<6).map { k in .submenu(t.kind.knobs[k], movementMenu(t, k)) }).accessibilityIdentifier("move")
            }
            .padding(EdgeInsets(top: 10))
            ForEach(t.movements, id: \.knob) { m in
                Pull(title: t.kind.knobs[m.knob], value: m.depth, shows: "\(Int(((m.depth * 2 - 1) * 100).rounded()))", tint: tint, hint: "How far it moves. Below the middle it moves the other way", studio: s) { v in change(t, m.knob) { $0.depth = v } }
                HStack(spacing: 5) {
                    PolymerMenu(m.shape.title, width: 150, entries: Movement.Shape.allCases.map { h in .action(h.title, checked: h == m.shape) { change(t, m.knob) { $0.shape = h } } })
                    PolymerMenu(Movement.names[m.speed], width: 110, entries: Movement.names.enumerated().map { i, n in .action(n, checked: i == m.speed) { change(t, m.knob) { $0.speed = i } } })
                    Spacer(minLength: 0)
                    Small("×", on: false, hint: "Stop moving it") { s.editTrack(t.id) { $0.movements.removeAll { $0.knob == m.knob } } }
                }
            }
            HStack(spacing: 6) {
                Heading("Effect")
                Spacer(minLength: 0)
                PolymerMenu(t.insert.title, width: 130, entries: Insert.allCases.map { i in .action(i.title, checked: i == t.insert) { s.editTrack(t.id) { $0.insert = i }; s.audition() } }).help(t.insert.help).accessibilityIdentifier("effect")
            }
            .padding(EdgeInsets(top: 10))
            if t.insert != .none { Pull(title: "Amount", value: t.amount, tint: tint, hint: t.insert.help, studio: s) { v in s.editTrack(t.id) { $0.amount = v } } }
            Heading("Mix").padding(EdgeInsets(top: 10))
            MixPulls(studio: s, track: t, tint: tint)
        }
    }

    private func change(_ t: Track, _ knob: Int, _ f: (inout Movement) -> Void) {
        studio.editTrack(t.id) { if let i = $0.movements.firstIndex(where: { $0.knob == knob }) { f(&$0.movements[i]) } }
    }
    private func movementMenu(_ t: Track, _ k: Int) -> [MenuEntry] {
        let now = t.movements.first { $0.knob == k }
        func set(_ h: Movement.Shape?) {
            studio.editTrack(t.id) { t in
                let old = t.movements.first { $0.knob == k }
                t.movements.removeAll { $0.knob == k }
                if let h { var m = old ?? Movement(knob: k); m.shape = h; t.movements.append(m); t.movements.sort { $0.knob < $1.knob } }
            }
        }
        return [.action("Still", checked: now == nil) { set(nil) }] + Movement.Shape.allCases.map { h in .action(h.title, checked: now?.shape == h) { set(h) } }
    }
}

struct MixPulls: View {
    let studio: Studio, track: Track, tint: Color
    var body: some View {
        let t = track, s = studio
        VStack(spacing: 5) {
            Pull(title: "Level", value: t.level, shows: t.level < 0.005 ? "Off" : Format.decimal(40 * Math.log(t.level / 0.75) / Math.log(10), places: 1), tint: tint, studio: s) { v in s.editTrack(t.id) { $0.level = v } }
            Pull(title: "Pan", value: t.pan, shows: abs(t.pan - 0.5) < 0.01 ? "C" : t.pan < 0.5 ? "\(Int((100 - t.pan * 200).rounded())) L" : "\(Int((t.pan * 200 - 100).rounded())) R", tint: tint, studio: s) { v in s.editTrack(t.id) { $0.pan = abs(v - 0.5) < 0.02 ? 0.5 : v } }
            Pull(title: "Reverb", value: t.reverb, tint: tint, studio: s) { v in s.editTrack(t.id) { $0.reverb = v } }
            Pull(title: "Echo", value: t.echo, tint: tint, studio: s) { v in s.editTrack(t.id) { $0.echo = v } }
            Pull(title: "Duck", value: t.duck, tint: tint, hint: "How far the kick pushes it down", studio: s) { v in s.editTrack(t.id) { $0.duck = v } }
        }
    }
}
