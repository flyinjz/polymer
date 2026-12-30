import Polymer

/// One organ opened up: the classic view, with a piano roll, velocities and every sound control.
struct DissectRoom: View {
    let studio: Studio

    var body: some View {
        let o = studio.organ, f = studio.shown[o], tint = Ink.flesh(f.blend), ch = studio.song.channels[o.rawValue]
        HStack(spacing: 0) {
            VStack(spacing: 0) { Organs(studio: studio); Spacer(minLength: 0) }.frame(width: 212)
            HairlineDivider(axis: .vertical)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Heading(o.name)
                    Text(f.edited ? "Yours: growing leaves these notes alone" : o.help).font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1)
                    Spacer(minLength: 8)
                    ForEach([48, 24, 16, 12], id: \.self) { g in Push(["48": "1/8", "24": "1/16", "16": "1/16T", "12": "1/32"]["\(g)"]!, on: studio.grid == g, tint: tint, hint: "Grid") { studio.grid = g } }
                    PolymerMenu("\(studio.creature.bars) bars", width: 120, entries: [1, 2, 4].map { b in .action("\(b)", checked: studio.creature.bars == b) { studio.setBars(b) } })
                }
                .padding(horizontal: 12).frame(height: 44)
                HairlineDivider()
                Roll(studio: studio)
            }
            HairlineDivider(axis: .vertical)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let i = studio.selection, studio.creature[o].notes.indices.contains(i) { NotePanel(studio: studio, organ: o, index: i, tint: tint).padding(EdgeInsets(bottom: 12)) }
                    Heading("Sound")
                    ForEach(0..<6, id: \.self) { k in Pull(title: o.knobs[k], value: f.sound[k], tint: tint, studio: studio) { studio.setKnob(o, k, $0) } }
                    Heading("Mix").padding(EdgeInsets(top: 12))
                    Pull(title: "Level", value: ch.level, shows: Mixer.decibels(ch.level), tint: tint, studio: studio) { v in studio.editChannel(o) { $0.level = v } }
                    Pull(title: "Pan", value: ch.pan, shows: Mixer.side(ch.pan), tint: tint, studio: studio) { v in studio.editChannel(o) { $0.pan = abs(v - 0.5) < 0.02 ? 0.5 : v } }
                    Pull(title: "Reverb", value: f.sound[6], tint: tint, studio: studio) { studio.setKnob(o, 6, $0) }
                    Pull(title: "Echo", value: f.sound[7], tint: tint, studio: studio) { studio.setKnob(o, 7, $0) }
                    HStack(spacing: 6) {
                        Push(f.notes.isEmpty ? "Wake" : "Mutate", tint: tint, wide: true, hint: "New notes and a new sound") { studio.mutate(o) }.accessibilityIdentifier("mutate")
                        Push(f.locked ? "Kept" : "Keep", on: f.locked, tint: tint, wide: true, hint: "Leave this organ alone when the creature changes") { studio.toggleLock(o) }
                    }.padding(EdgeInsets(top: 12))
                }
                .padding(14)
            }
            .frame(width: 284)
        }
    }
}

struct NotePanel: View {
    let studio: Studio, organ: Organ, index: Int, tint: Color
    var body: some View {
        let n = studio.creature[organ].notes[index]
        VStack(alignment: .leading, spacing: 6) {
            Heading(organ.isTonal ? "Note \(Key.name(n.pitch))" : organ == .ribs ? "Slice \(n.pitch + 1)" : "Hit")
            Pull(title: "Velocity", value: n.velocity, tint: tint, studio: studio) { v in change { $0.velocity = max(0.05, v) } }
            if organ == .throat {
                Text("Wobble").font(Face.text(12)).foregroundStyle(Ink.soft)
                ForEach([0, 4], id: \.self) { row in
                    HStack(spacing: 4) { ForEach([0, 1, 2, 3], id: \.self) { c in Push(Wobble.names[row + c], on: n.twist == row + c, tint: tint, wide: true) { change { $0.twist = row + c } } } }
                }
            }
            if organ == .teeth || organ == .ribs { Push(organ == .teeth ? "Open" : "Reversed", on: n.twist == 1, tint: tint, wide: true) { change { $0.twist = 1 - min($0.twist, 1) } } }
            Push("Delete", wide: true, hint: "Delete") { let i = index; studio.selection = nil; studio.editNotes(organ) { $0.remove(at: i) } }
        }
    }
    private func change(_ f: (inout Note) -> Void) { studio.editNotes(organ) { if $0.indices.contains(index) { f(&$0[index]) } } }
}

/// Click to add, drag to move, drag the end to stretch, double-click to delete.
struct Roll: View {
    let studio: Studio
    @State private var low: [Int: Int] = [:]
    @State private var grip: Grip?
    @State private var length = stepTicks * 2
    @State private var pressed = Duration.zero

    enum Mode { case move(dt: Int, dp: Int), stretch, velocity, level }
    struct Grip { var index: Int; var mode: Mode }
    static let rows = 30, keys = 44.0, foot = 74.0

    var body: some View {
        let o = studio.organ, c = studio.shown, low = bottom(o), key = studio.song.key, picked = studio.selection, grid = studio.grid, tint = Ink.flesh(c[o].blend)
        Surface(onTouch: touch, onRelease: { _ in grip = nil; studio.letGo() }) {
            Canvas { g, s in Roll.draw(&g, s, o, c, low: low, key: key, picked: picked, grid: grid, tint: tint) }
                .font(Face.mono(10)).foregroundStyle(Ink.faint)
                .overlay(Hand(studio: studio, inset: Roll.keys).allowsHitTesting(false))
        }
        .onScrollWheel { w in
            guard o.isTonal else { return false }
            self.low[place(o)] = min(max(bottom(o) + Int((w.dy / 6).rounded(.awayFromZero)), 12), 96); return true
        }
        .accessibilityIdentifier("roll")
    }

    private func place(_ o: Organ) -> Int { studio.current * 8 + o.rawValue }
    /// The lowest row shown: around the notes until the roll is touched or scrolled, then it stays put.
    private func bottom(_ o: Organ) -> Int {
        guard o.isTonal else { return 0 }
        if let l = low[place(o)] { return l }
        let p = studio.shown[o].notes.map(\.pitch)
        guard let a = p.min(), let b = p.max() else { return o.reach.low }
        return (a + b) / 2 - Roll.rows / 2
    }
    static func rowCount(_ o: Organ) -> Int { o.isTonal ? rows : o == .ribs ? 16 : 1 }

    private func touch(_ t: Touch) {
        let o = studio.organ, ticks = studio.creature.ticks, w = t.size.width - Roll.keys, h = t.size.height - (o.isHit ? 0 : Roll.foot), rows = Roll.rowCount(o), low = bottom(o), grid = studio.grid
        let raw = (t.at.x - Roll.keys) / w * Double(ticks), tick = min(max(Int(raw), 0), ticks - 1), snapped = tick / grid * grid
        let pitch = low + min(max(Int((h - t.at.y) / h * Double(rows)), 0), rows - 1)
        if t.first {
            guard t.at.x >= Roll.keys else {
                if !o.isHit { studio.touch(o, Note(start: 0, length: 48, pitch: pitch, velocity: 0.9, twist: o == .throat ? 4 : 0)) }
                return
            }
            studio.grab(); studio.keepPup()
            if o.isTonal { self.low[place(o)] = low }
            let notes = studio.creature[o].notes, now = Platform.clock.uptime, again = now - pressed < .milliseconds(320)
            pressed = now
            if !o.isHit, t.at.y > h {
                if let i = notes.indices.min(by: { abs(notes[$0].start - tick) < abs(notes[$1].start - tick) }), abs(notes[i].start - tick) < 48 { grip = Grip(index: i, mode: .velocity); studio.selection = i }
                return
            }
            let found = notes.indices.last { tick >= notes[$0].start && tick < max(notes[$0].end, notes[$0].start + 10) && (o.isHit || notes[$0].pitch == pitch) }
            if let i = found {
                if again { studio.selection = nil; grip = nil; studio.editNotes(o) { $0.remove(at: i) }; return }
                studio.selection = i
                let end = Double(notes[i].end) / Double(ticks) * w + Roll.keys
                grip = Grip(index: i, mode: o.isHit ? .level : end - t.at.x < 8 ? .stretch : .move(dt: tick - notes[i].start, dp: pitch - notes[i].pitch))
                studio.touch(o, notes[i])
            } else {
                let n = Note(start: snapped, length: min(o.isHit ? grid : length, ticks - snapped), pitch: o.isHit ? 60 : pitch, velocity: o.isHit ? max(0.1, 1 - t.at.y / h) : 0.85, twist: o == .throat ? 4 : 0)
                pressed = .zero             // a drag straight after adding is not a double-click
                studio.editNotes(o) { $0.append(n) }
                studio.selection = studio.creature[o].notes.count - 1
                grip = Grip(index: studio.selection!, mode: o.isHit ? .level : .stretch)
                studio.touch(o, n)
            }
            return
        }
        guard let g = grip, t.distance > 2, studio.creature[o].notes.indices.contains(g.index) else { return }
        let before = studio.creature[o].notes[g.index]
        studio.editNotes(o) { notes in
            switch g.mode {
            case .move(let dt, let dp):
                let s = Int((Double(tick - dt) / Double(grid)).rounded()) * grid
                notes[g.index].start = min(max(s, 0), ticks - min(notes[g.index].length, ticks))
                notes[g.index].pitch = min(max(pitch - dp, o == .ribs ? 0 : 12), o == .ribs ? 15 : 108)
            case .stretch:
                let end = max(snapped + grid, notes[g.index].start + min(grid, 12))
                notes[g.index].length = min(end, ticks) - notes[g.index].start
            case .velocity: notes[g.index].velocity = min(max(1 - (t.at.y - h - 6) / (Roll.foot - 12), 0.05), 1)
            case .level: notes[g.index].velocity = min(max(1 - t.at.y / h, 0.05), 1)
            }
        }
        let after = studio.creature[o].notes[g.index]
        if case .stretch = g.mode { length = after.length }
        if after.pitch != before.pitch { studio.touch(o, after) }
    }

    static func draw(_ g: inout GraphicsContext, _ s: Size, _ o: Organ, _ c: Creature, low: Int, key: Key, picked: Int?, grid: Int, tint: Color) {
        let ticks = Double(c.ticks), w = s.width - keys, h = s.height - (o.isHit ? 0 : foot), rows = rowCount(o), row = h / Double(rows)
        func x(_ t: Int) -> Double { keys + Double(t) / ticks * w }
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Color) { g.fill(Path(rect: Rect(x: x.rounded(), y: y.rounded(), width: max(1, w.rounded()), height: max(1, h.rounded()))), with: .color(c)) }
        for r in 0..<rows {
            let p = low + r, y = h - Double(r + 1) * row
            if o.isTonal {
                if key.contains(p) { box(keys, y, w, row, Ink.bone.opacity(((p - key.root) % 12 + 12) % 12 == 0 ? 0.075 : 0.03)) }
                if ((p - key.root) % 12 + 12) % 12 == 0 || p % 12 == 0 { g.draw(Text(Key.name(p)), at: Point(x: keys - 8, y: y + row / 2), anchor: .trailing) }
            } else if o == .ribs {
                if r % 2 == 0 { box(keys, y, w, row, Ink.bone.opacity(0.03)) }
                g.draw(Text("\(r + 1)"), at: Point(x: keys - 8, y: y + row / 2), anchor: .trailing)
            }
        }
        var t = 0
        while t <= c.ticks { box(x(t), 0, 1, s.height, Ink.bone.opacity(t % barTicks == 0 ? 0.24 : t % ppq == 0 ? 0.12 : 0.045)); t += grid }
        if !o.isHit { box(0, h, s.width, 1, Ink.line) }
        for (i, n) in c[o].notes.enumerated() {
            let on = picked == i, a = x(n.start), wide = max(4, Double(n.length) / ticks * w - 1), fill = on ? Ink.bone : tint.opacity(0.45 + 0.55 * n.velocity)
            if o.isHit {
                box(a + 1, h * (1 - n.velocity), max(4, min(wide, w / Double(c.bars * 16)) - 2), h * n.velocity, on ? Ink.bone : n.twist == 1 ? tint.opacity(0.45) : tint)
                continue
            }
            let y = h - Double(n.pitch - low + 1) * row
            if y > -row, y < h {
                box(a, y + 1, wide, min(row, h - y) - 2, fill)
                if o == .throat, wide > 30 {      // the wobble, drawn on the note
                    let rate = Wobble.rates[min(max(n.twist, 0), 7)], beats = Double(n.length) / Double(ppq)
                    var p = Path()
                    for k in 0...Int(wide / 2) { let u = Double(k) * 2 / wide, q = Point(x: a + Double(k) * 2, y: y + row / 2 - (rate > 0 ? sine(u * beats * rate + 0.25) : 0) * row * 0.28); if k == 0 { p.move(to: q) } else { p.line(to: q) } }
                    g.stroke(p, with: .color(Ink.ground), lineWidth: 1.4)
                }
                if o == .ribs, n.twist == 1 { box(a + wide - 3, y + 1, 3, row - 2, Ink.ground.opacity(0.6)) }
            }
            let v = (foot - 12) * n.velocity
            box(a, s.height - 6 - v, 3, v, on ? Ink.bone : tint)
        }
    }
}

/// The line that shows where the loop is.
struct Hand: View {
    let studio: Studio, inset: Double
    var body: some View {
        TimelineView(.animation(paused: !studio.playing)) { _ in
            let _ = studio.poll()
            let p = studio.phase, on = studio.playing
            Canvas { g, s in
                if on { g.fill(Path(rect: Rect(x: inset + (s.width - inset) * p, y: 0, width: 1.5, height: s.height)), with: .color(Ink.bone)) }
            }
        }
    }
}
