import Polymer

/// One track up close: piano roll or steps, velocities, and the sound beside it.
struct EditView: View {
    let studio: Studio

    var body: some View {
        if let t = studio.track {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Heading(t.name)
                    Text("Click to add, drag to move, drag the end to stretch, double-click to delete").font(Face.text(12)).foregroundStyle(Ink.faint).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(horizontal: 14).frame(height: 36)
                HairlineDivider()
                Roll(studio: studio, track: t)
                HairlineDivider()
                PatternBar(studio: studio)
            }
        } else { Text("Add a track on the left.").foregroundStyle(Ink.soft).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

struct NotePanel: View {
    let studio: Studio, track: Track, index: Int, tint: Color
    var body: some View {
        let n = studio.pattern[track.id][index], kind = track.kind
        VStack(alignment: .leading, spacing: 5) {
            Heading(kind.isTonal ? "Note \(Key.name(n.pitch))" : kind == .breaks ? "Slice \(n.pitch + 1)" : "Hit")
            Pull(title: "Velocity", value: n.velocity, tint: tint, studio: studio) { v in change { $0.velocity = max(0.05, v) } }
            if let s = kind.styles {
                Text(s.title).font(Face.text(12)).foregroundStyle(Ink.soft)
                ForEach(Array(stride(from: 0, to: s.names.count, by: 4)), id: \.self) { row in
                    HStack(spacing: 4) { ForEach(row..<min(row + 4, s.names.count), id: \.self) { i in Push(s.names[i], on: n.style == i, tint: tint, wide: true) { change { $0.style = i } } } }
                }
            }
            Push("Delete", wide: true, hint: "Delete") { let i = index; studio.selection = nil; studio.editNotes(track.id) { $0.remove(at: i) } }
        }
    }
    private func change(_ f: (inout Note) -> Void) { studio.editNotes(track.id) { if $0.indices.contains(index) { f(&$0[index]) } }; if let t = studio.track { studio.touch(t, studio.pattern[t.id][index]) } }
}

/// Click to add, drag to move, drag the end to stretch, double-click to delete.
struct Roll: View {
    let studio: Studio, track: Track
    @State private var low: [Int: Int] = [:]
    @State private var grip: Grip?
    @State private var length = stepTicks * 2
    @State private var pressed = Duration.seconds(-10)

    enum Mode { case move(dt: Int, dp: Int), stretch, velocity, level }
    struct Grip { var index: Int; var mode: Mode }
    static let rows = 30, keys = 44.0, foot = 74.0

    var body: some View {
        let track = track, o = track.kind, notes = studio.pattern[track.id], bars = studio.pattern.bars, low = bottom(), key = studio.song.key, picked = studio.selection, grid = studio.grid, tint = Ink.of(o)
        Surface(onTouch: touch, onRelease: { _ in grip = nil; studio.letGo() }) {
            Canvas { g, s in Roll.draw(&g, s, o, notes, bars: bars, low: low, key: key, picked: picked, grid: grid, tint: tint) }
                .font(Face.mono(10)).foregroundStyle(Ink.faint)
                .overlay(Canvas { g, s in Roll.label(&g, s, o, notes, bars: bars, low: low) }.font(Face.mono(11)).foregroundStyle(Ink.ground).allowsHitTesting(false))
                .overlay(Hand(studio: studio, inset: Roll.keys).allowsHitTesting(false))
        }
        .onScrollWheel { w in
            guard o.isTonal else { return false }
            self.low[place] = min(max(bottom() + Int((w.dy / 6).rounded(.awayFromZero)), 12), 96); return true
        }
        .accessibilityIdentifier("roll")
    }

    private var place: Int { studio.pattern.id * 64 + track.id }
    /// The lowest row shown: around the notes until the roll is touched or scrolled, then it stays put.
    private func bottom() -> Int {
        guard track.kind.isTonal else { return 0 }
        if let l = low[place] { return l }
        let p = studio.pattern[track.id].map(\.pitch)
        guard let a = p.min(), let b = p.max() else { return track.kind.low - 2 }
        return (a + b) / 2 - Roll.rows / 2
    }
    static func rowCount(_ o: Kind) -> Int { o.isTonal ? rows : o == .breaks ? 16 : 1 }

    private func touch(_ t: Touch) {
        let o = track.kind, id = track.id, ticks = studio.pattern.ticks, w = t.size.width - Roll.keys, h = t.size.height - (o.isHit ? 0 : Roll.foot), rows = Roll.rowCount(o), low = bottom(), grid = studio.grid
        let raw = (t.at.x - Roll.keys) / w * Double(ticks), tick = min(max(Int(raw), 0), ticks - 1), snapped = tick / grid * grid
        let pitch = low + min(max(Int((h - t.at.y) / h * Double(rows)), 0), rows - 1)
        if t.first {
            guard t.at.x >= Roll.keys else {
                if !o.isHit { studio.touch(track, Note(start: 0, length: 48, pitch: pitch, velocity: 0.9, style: o.styles?.first ?? 0)) }
                return
            }
            studio.grab(); 
            if o.isTonal { self.low[place] = low }
            let notes = studio.pattern[id], now = Platform.clock.uptime, again = now - pressed < .milliseconds(320)
            pressed = now
            if !o.isHit, t.at.y > h {
                if let i = notes.indices.min(by: { abs(notes[$0].start - tick) < abs(notes[$1].start - tick) }), abs(notes[i].start - tick) < 48 { grip = Grip(index: i, mode: .velocity); studio.selection = i }
                return
            }
            let found = notes.indices.last { tick >= notes[$0].start && tick < max(notes[$0].end, notes[$0].start + 10) && (o.isHit || notes[$0].pitch == pitch) }
            if let i = found {
                if again { studio.selection = nil; grip = nil; studio.editNotes(id) { $0.remove(at: i) }; return }
                studio.selection = i
                let end = Double(notes[i].end) / Double(ticks) * w + Roll.keys
                grip = Grip(index: i, mode: o.isHit ? .level : end - t.at.x < 8 ? .stretch : .move(dt: tick - notes[i].start, dp: pitch - notes[i].pitch))
                studio.touch(track, notes[i])
            } else {
                let n = Note(start: snapped, length: min(o.isHit ? grid : length, ticks - snapped), pitch: o.isHit ? 60 : pitch, velocity: o.isHit ? max(0.1, 1 - t.at.y / h) : 0.85, style: o.styles?.first ?? 0)
                pressed = .seconds(-10)             // a drag straight after adding is not a double-click
                studio.editNotes(id) { $0.append(n) }
                studio.selection = studio.pattern[id].count - 1
                grip = Grip(index: studio.selection!, mode: o.isHit ? .level : .stretch)
                studio.touch(track, n)
            }
            return
        }
        guard let g = grip, t.distance > 2, studio.pattern[id].indices.contains(g.index) else { return }
        let before = studio.pattern[id][g.index]
        studio.editNotes(id) { notes in
            switch g.mode {
            case .move(let dt, let dp):
                let s = Int((Double(tick - dt) / Double(grid)).rounded()) * grid
                notes[g.index].start = min(max(s, 0), ticks - min(notes[g.index].length, ticks))
                notes[g.index].pitch = min(max(pitch - dp, o == .breaks ? 0 : 12), o == .breaks ? 15 : 108)
            case .stretch:
                let end = max(snapped + grid, notes[g.index].start + min(grid, 12))
                notes[g.index].length = min(end, ticks) - notes[g.index].start
            case .velocity: notes[g.index].velocity = min(max(1 - (t.at.y - h - 6) / (Roll.foot - 12), 0.05), 1)
            case .level: notes[g.index].velocity = min(max(1 - t.at.y / h, 0.05), 1)
            }
        }
        let after = studio.pattern[id][g.index]
        if case .stretch = g.mode { length = after.length }
        if after.pitch != before.pitch { studio.touch(track, after) }
    }

    /// What a note does, written on it.
    static func label(_ g: inout GraphicsContext, _ s: Size, _ o: Kind, _ notes: [Note], bars: Int, low: Int) {
        guard o.isTonal, o != .growl, let styles = o.styles else { return }
        let per = (s.width - keys) / Double(bars * barTicks), h = s.height - foot, row = h / Double(rows)
        for n in notes where n.style != styles.first || o == .voice {
            let y = h - (Double(n.pitch - low) + 0.5) * row
            if Double(n.length) * per > 34, y > 0, y < h { g.draw(Text(styles.names[min(n.style, styles.names.count - 1)]), at: Point(x: keys + Double(n.start) * per + 5, y: y), anchor: .leading) }
        }
    }

    static func draw(_ g: inout GraphicsContext, _ s: Size, _ o: Kind, _ notes: [Note], bars: Int, low: Int, key: Key, picked: Int?, grid: Int, tint: Color) {
        let total = bars * barTicks, ticks = Double(total), w = s.width - keys, h = s.height - (o.isHit ? 0 : foot), rows = rowCount(o), row = h / Double(rows)
        func x(_ t: Int) -> Double { keys + Double(t) / ticks * w }
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Color) { g.fill(Path(rect: Rect(x: x.rounded(), y: y.rounded(), width: max(1, w.rounded()), height: max(1, h.rounded()))), with: .color(c)) }
        for r in 0..<rows {
            let p = low + r, y = h - Double(r + 1) * row
            if o.isTonal {
                if key.contains(p) { box(keys, y, w, row, Ink.bone.opacity(((p - key.root) % 12 + 12) % 12 == 0 ? 0.075 : 0.03)) }
                if ((p - key.root) % 12 + 12) % 12 == 0 || p % 12 == 0 { g.draw(Text(Key.name(p)), at: Point(x: keys - 8, y: y + row / 2), anchor: .trailing) }
            } else if o == .breaks {
                if r % 2 == 0 { box(keys, y, w, row, Ink.bone.opacity(0.03)) }
                g.draw(Text("\(r + 1)"), at: Point(x: keys - 8, y: y + row / 2), anchor: .trailing)
            }
        }
        var t = 0
        while t <= total { box(x(t), 0, 1, s.height, Ink.bone.opacity(t % barTicks == 0 ? 0.24 : t % ppq == 0 ? 0.12 : 0.045)); t += grid }
        if !o.isHit { box(0, h, s.width, 1, Ink.line) }
        for (i, n) in notes.enumerated() {
            let on = picked == i, a = x(n.start), wide = max(4, Double(n.length) / ticks * w - 1), fill = on ? Ink.bone : tint.opacity(0.45 + 0.55 * n.velocity)
            if o.isHit {
                box(a + 1, h * (1 - n.velocity), max(4, min(wide, w / Double(bars * 16)) - 2), h * n.velocity, on ? Ink.bone : n.style == 1 ? tint.opacity(0.45) : tint)
                continue
            }
            let y = h - Double(n.pitch - low + 1) * row
            if y > -row, y < h {
                box(a, y + 1, wide, min(row, h - y) - 2, fill)
                if o == .growl, wide > 30 {      // the wobble, drawn on the note
                    let rate = Kind.wobbles[min(max(n.style, 0), 7)], beats = Double(n.length) / Double(ppq)
                    var p = Path()
                    for k in 0...Int(wide / 2) { let u = Double(k) * 2 / wide, q = Point(x: a + Double(k) * 2, y: y + row / 2 - (rate > 0 ? sine(u * beats * rate + 0.25) : 0) * row * 0.28); if k == 0 { p.move(to: q) } else { p.line(to: q) } }
                    g.stroke(p, with: .color(Ink.ground), lineWidth: 1.4)
                }
                if o == .breaks, n.style == 1 { box(a + wide - 3, y + 1, 3, row - 2, Ink.ground.opacity(0.6)) }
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
