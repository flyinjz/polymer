import Polymer

struct LoopView: View {
    let studio: Studio

    var body: some View {
        VStack(spacing: 0) {
            Dial(studio: studio).frame(maxWidth: .infinity, maxHeight: .infinity)
            HairlineDivider()
            PatternBar(studio: studio)
            HairlineDivider()
            HoldBar(studio: studio)
        }
    }
}

/// The whole loop, to be pulled into shape by hand.
struct Dial: View {
    let studio: Studio
    @State private var grip: Grip?

    struct Grip { var track: Int; var start: Int; var existed: Bool; var moved = false }

    static func radius(_ s: Size) -> Double { max(60, min(s.width, s.height) / 2 * 0.92 - 8) }

    var body: some View {
        let song = studio.song, solo = song.tracks.contains { $0.solo }, quiet = song.tracks.filter { $0.muted || (solo && !$0.solo) }.map(\.id)
        let ring = Ring(song.tracks, studio.pattern), selected = studio.track?.id
        Surface(onTouch: touch, onRelease: release) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !studio.playing)) { t in
                let _ = studio.poll()
                let on = studio.playing
                let life = Ring.Life(phase: studio.phase, time: t.time, glow: on ? studio.glow : Array(repeating: 0, count: Song.maxTracks), wave: on ? studio.wave : [], selected: selected, quiet: quiet, playing: on)
                Canvas { g, s in ring.draw(&g, center: Point(x: s.width / 2, y: s.height / 2), radius: Dial.radius(s), life, fine: true) }
            }
            .overlay(Caption(studio: studio).allowsHitTesting(false))
        }
        .accessibilityIdentifier("dial")
    }

    private func touch(_ t: Touch) {
        let c = Point(x: t.size.width / 2, y: t.size.height / 2), R = Dial.radius(t.size), ring = Ring(studio.song.tracks, studio.pattern)
        if t.first {
            guard let hit = ring.hit(t.at, center: c, radius: R) else { grip = nil; return }
            studio.grab()
            let track = studio.song.tracks[hit.track], ticks = studio.pattern.ticks
            studio.selected = track.id
            let tick = Int(hit.turn * Double(ticks)), step = tick / studio.grid * studio.grid
            // A press on something that is there takes hold of it; anywhere else adds a note.
            let found = studio.pattern[track.id].last { tick >= $0.start && tick < max($0.end, $0.start / stepTicks * stepTicks + stepTicks) }
            grip = Grip(track: hit.track, start: found?.start ?? step, existed: found != nil)
            if found == nil { add(track, step, hit.reach) }
            return
        }
        guard var g = grip, t.distance > 4 || g.moved, studio.song.tracks.indices.contains(g.track) else { return }
        g.moved = true; grip = g
        let track = studio.song.tracks[g.track], kind = track.kind, reach = ring.reach(t.at, g.track, center: c, radius: R), key = studio.song.key, p = studio.pattern
        let turn = Ring.turn(t.at.x - c.x, t.at.y - c.y), grid = studio.grid, count = p.ticks / grid
        var held: Note?
        studio.editNotes(track.id) { notes in
            let ids = notes.indices.filter { notes[$0].start == g.start }
            guard let first = ids.min(by: { notes[$0].pitch < notes[$1].pitch }) else { return }
            switch kind.input {
            case .hit: for i in ids { notes[i].velocity = max(0.12, reach) }
            case .slice: for i in ids { notes[i].pitch = min(15, Int(reach * 16)) }
            case .tonal:
                let shift = key.pitch(Int((reach * Double(Kind.span)).rounded()), from: kind.low) - notes[first].pitch
                var steps = Int(turn * Double(count)) - g.start / grid + 1
                if steps < 1 { steps += count }
                let length = steps <= count / 2 ? min(steps * grid, p.ticks - g.start) : grid
                for i in ids {
                    var v = notes[i].pitch + shift
                    if !key.contains(v) { v += key.contains(v + 1) ? 1 : -1 }
                    notes[i].pitch = min(max(v, 0), 127)
                    // Only going around the circle changes how long it lasts.
                    if abs(turn - Ring.turn(t.start.x - c.x, t.start.y - c.y)) * Double(count) > 0.8 { notes[i].length = length }
                }
            }
            held = notes[first]
        }
        if let held { studio.touch(track, held) }
    }

    private func add(_ t: Track, _ start: Int, _ reach: Double) {
        let key = studio.song.key, degree = Int((reach * Double(Kind.span)).rounded()), grid = studio.grid, style = t.kind.styles?.first ?? 0
        var made: [Note]
        switch t.kind.input {
        case .hit: made = [Note(start: start, length: grid, pitch: 60, velocity: max(0.35, reach))]
        case .slice: made = [Note(start: start, length: grid * 2, pitch: min(15, Int(reach * 16)), velocity: 0.9)]
        case .tonal: made = (t.kind == .chords ? [0, 2, 4] : [0]).map { Note(start: start, length: grid * 2, pitch: key.pitch(degree + $0, from: t.kind.low), velocity: 0.85, style: style) }
        }
        let end = studio.pattern.ticks
        studio.editNotes(t.id) { notes in
            for var n in made {
                // One voice at a time: a new note ends where the next one starts.
                if !t.kind.isPoly, let next = notes.map(\.start).filter({ $0 > start }).min() { n.length = min(n.length, next - start) }
                n.length = min(n.length, end - start); notes.append(n)
            }
        }
        for n in made { studio.touch(t, n) }
    }

    private func release(_ t: Touch) {
        if let g = grip, g.existed, !g.moved, studio.song.tracks.indices.contains(g.track) { studio.editNotes(studio.song.tracks[g.track].id) { $0.removeAll { $0.start == g.start } } }
        grip = nil
        studio.letGo()
    }
}

struct Caption: View {
    let studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Pattern \(studio.pattern.name)").font(Face.light(30)).foregroundStyle(Ink.bone)
            if studio.song.tracks.isEmpty { Text("Add a track on the left.").foregroundStyle(Ink.soft) }
            Spacer(minLength: 0)
            Text("Click to add, click again to remove.\nPull out for louder or higher, around for longer.").font(Face.text(12)).foregroundStyle(Ink.faint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The patterns of this song.
struct PatternBar: View {
    let studio: Studio
    var body: some View {
        let list = studio.song.patterns, p = studio.pattern
        HStack(spacing: 6) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                Push(p.name, on: studio.current == i, hint: "Pattern \(p.name)") { studio.select(i) }
                    .polymerContextMenu { [.title("Pattern \(p.name)", subtitle: "\(p.bars) bar\(p.bars == 1 ? "" : "s")"), .action("Duplicate") { studio.select(i); studio.addPattern(copying: true) }, .divider,
                                           .action("Remove", enabled: list.count > 1, destructive: true) { studio.removePattern(i) }] }
                    .accessibilityIdentifier("pattern.\(i)")
            }
            Push("New", hint: "An empty pattern") { studio.addPattern(copying: false) }.accessibilityIdentifier("pattern.new")
            Push("Duplicate", hint: "A copy to change") { studio.addPattern(copying: true) }
            Spacer(minLength: 8)
            PolymerMenu("\(p.bars) bar\(p.bars == 1 ? "" : "s")", width: 120, entries: [1, 2, 4, 8].map { b in .action("\(b) bar\(b == 1 ? "" : "s")", checked: p.bars == b) { studio.setBars(b) } })
            GridMenu(studio: studio)
        }
        .padding(horizontal: 14).frame(height: 44)
    }
}

struct GridMenu: View {
    let studio: Studio
    static let sizes = [(48, "1/8"), (32, "1/8T"), (24, "1/16"), (16, "1/16T"), (12, "1/32")]
    var body: some View {
        PolymerMenu("Grid " + (GridMenu.sizes.first { $0.0 == studio.grid }?.1 ?? ""), width: 120, entries: GridMenu.sizes.map { g in .action(g.1, checked: g.0 == studio.grid) { studio.grid = g.0 } })
    }
}

/// Effects that last as long as you hold them, and the drop.
struct HoldBar: View {
    let studio: Studio
    var body: some View {
        HStack(spacing: 6) {
            ForEach(HeldEffect.allCases, id: \.self) { w in
                let on = studio.held.contains(w)
                Surface(onTouch: { t in if t.first { studio.hold(w, true) } }, onRelease: { _ in studio.hold(w, false) }) {
                    HStack(spacing: 7) {
                        Text("\(w.rawValue + 1)").font(Face.mono(11)).foregroundStyle(on ? Ink.ground : Ink.faint)
                        Text(w.title).font(Face.text(13)).foregroundStyle(on ? Ink.ground : Ink.bone).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(on ? Ink.bone : Ink.wash)
                }
                .frame(height: 36)
                .help("Hold, or hold \(w.rawValue + 1)")
            }
            Push("Drop", on: true, height: 36, hint: "Two bars of build, then the loop lands (⌘D)") { studio.drop() }.accessibilityIdentifier("drop")
        }
        .padding(horizontal: 14, vertical: 10)
    }
}
