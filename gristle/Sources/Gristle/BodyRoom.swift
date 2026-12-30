import Polymer

struct BodyRoom: View {
    let studio: Studio

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Organs(studio: studio)
                Spacer(minLength: 0)
                Text("Pull an organ outward to play louder or higher. Drag around the circle to hold a note. Click a part to remove it.")
                    .font(Face.text(12)).foregroundStyle(Ink.faint).padding(12)
            }
            .frame(width: 212)
            HairlineDivider(axis: .vertical)
            VStack(spacing: 0) {
                Specimen(studio: studio).frame(maxWidth: .infinity, maxHeight: .infinity)
                HairlineDivider()
                WreckBar(studio: studio)
            }
            HairlineDivider(axis: .vertical)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Habitat(studio: studio)
                    Litter(studio: studio)
                    Shelf(studio: studio)
                }
                .padding(14)
            }
            .frame(width: 284)
        }
    }
}

/// The creature, alive and under your hands.
struct Specimen: View {
    let studio: Studio
    @State private var grip: Grip?

    struct Grip { var organ: Organ; var start: Int; var existed: Bool; var moved = false }

    static func radius(_ s: Size) -> Double { max(60, min(s.width, s.height) / 2 * 0.93 - 8) }

    var body: some View {
        Surface(onTouch: touch, onRelease: release) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !studio.playing)) { t in
                let _ = studio.poll()
                let life = Anatomy.Life(phase: studio.phase, time: t.time, glow: studio.playing ? studio.glow : Array(repeating: 0, count: 8), skin: studio.playing ? studio.skin : [],
                                        picked: studio.organ, quiet: quiet, playing: studio.playing)
                let creature = studio.shown
                Canvas { g, s in Anatomy.draw(&g, center: Point(x: s.width / 2, y: s.height / 2), radius: Specimen.radius(s), creature, life, fine: true) }
            }
            .overlay(Plate(studio: studio).allowsHitTesting(false))
        }
        .accessibilityIdentifier("specimen")
    }

    private var quiet: [Bool] {
        let ch = studio.song.channels, solo = ch.contains { $0.solo }
        return ch.map { $0.muted || (solo && !$0.solo) }
    }

    private func touch(_ t: Touch) {
        let c = Point(x: t.size.width / 2, y: t.size.height / 2), R = Specimen.radius(t.size)
        if t.first {
            guard let hit = Anatomy.hit(t.at, center: c, radius: R, studio.shown) else { grip = nil; return }
            studio.grab()
            studio.keepPup()
            let o = hit.organ, ticks = studio.creature.ticks
            studio.organ = o
            let tick = Int(hit.turn * Double(ticks)), step = tick / stepTicks * stepTicks
            // A press on something that is there takes hold of it; anywhere else grows something new.
            let found = studio.creature[o].notes.last { tick >= $0.start && tick < max($0.end, $0.start / stepTicks * stepTicks + stepTicks) }
            grip = Grip(organ: o, start: found?.start ?? step, existed: found != nil)
            if found == nil { grow(o, step, hit.reach) }
            return
        }
        guard var g = grip, t.distance > 4 || g.moved else { return }
        g.moved = true; grip = g
        let reach = Anatomy.reach(t.at, g.organ, center: c, radius: R, studio.creature), key = studio.song.key, creature = studio.creature
        let turn = Anatomy.turn(t.at.x - c.x, t.at.y - c.y)
        var held: Note?
        studio.editNotes(g.organ) { notes in
            let ids = notes.indices.filter { notes[$0].start == g.start }
            guard let first = ids.min(by: { notes[$0].pitch < notes[$1].pitch }) else { return }
            switch g.organ {
            case .heart, .jaw, .teeth: for i in ids { notes[i].velocity = max(0.12, reach) }
            case .ribs: for i in ids { notes[i].pitch = min(15, Int(reach * 16)) }
            default:
                let shift = key.pitch(Int((reach * Double(g.organ.reach.steps)).rounded()), from: g.organ.reach.low) - notes[first].pitch
                var steps = Int(turn * Double(creature.bars * 16)) - g.start / stepTicks + 1
                if steps < 1 { steps += creature.bars * 16 }
                let length = steps <= creature.bars * 8 ? min(steps * stepTicks, creature.ticks - g.start) : stepTicks
                for i in ids {
                    var p = notes[i].pitch + shift
                    if !key.contains(p) { p += key.contains(p + 1) ? 1 : -1 }
                    notes[i].pitch = p
                    // Only going around the circle changes how long it lasts.
                    if abs(turn - Anatomy.turn(t.start.x - c.x, t.start.y - c.y)) * Double(creature.bars * 16) > 0.8 { notes[i].length = length }
                }
            }
            held = notes[first]
        }
        if let held { studio.touch(g.organ, held) }
    }

    private func grow(_ o: Organ, _ start: Int, _ reach: Double) {
        let key = studio.song.key, r = o.reach, degree = Int((reach * Double(r.steps)).rounded())
        var made: [Note] = []
        switch o {
        case .heart, .jaw, .teeth: made = [Note(start: start, length: stepTicks, pitch: 60, velocity: max(0.35, reach))]
        case .ribs: made = [Note(start: start, length: stepTicks * 2, pitch: min(15, Int(reach * 16)), velocity: 0.9)]
        case .lungs: made = [0, 2, 4].map { Note(start: start, length: stepTicks * 2, pitch: key.pitch(degree + $0, from: r.low), velocity: 0.75) }
        default: made = [Note(start: start, length: stepTicks * 2, pitch: key.pitch(degree, from: r.low), velocity: 0.9, twist: o == .throat ? 4 : 0)]
        }
        let end = studio.creature.ticks
        studio.editNotes(o) { notes in
            for var n in made {
                // One voice at a time: a new note ends where the next one starts.
                if o != .lungs, let next = notes.map(\.start).filter({ $0 > start }).min() { n.length = min(n.length, next - start) }
                n.length = min(n.length, end - start); notes.append(n)
            }
        }
        for n in made { studio.touch(o, n) }
    }

    private func release(_ t: Touch) {
        if let g = grip, g.existed, !g.moved { studio.editNotes(g.organ) { $0.removeAll { $0.start == g.start } } }
        grip = nil
        studio.letGo()
    }
}

/// The name in the corner, as on a specimen drawing.
struct Plate: View {
    let studio: Studio
    var body: some View {
        let c = studio.shown, o = studio.organ
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(Face.light(34)).foregroundStyle(Ink.bone)
                    Text(studio.pup == nil ? c.blend.title : "\(c.blend.title), a pup you are trying").font(Face.text(13)).foregroundStyle(Ink.flesh(c.blend))
                }
                Spacer(minLength: 0)
                Text("\(c.bars) bars").font(Face.mono(11)).foregroundStyle(Ink.faint)
            }
            Spacer(minLength: 0)
            Text(o.name).font(Face.bold(14)).foregroundStyle(Ink.flesh(c[o].blend))
            Text(o.plain).font(Face.text(12)).foregroundStyle(Ink.soft)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Effects that last as long as you hold them, and the drop.
struct WreckBar: View {
    let studio: Studio
    var body: some View {
        let tint = Ink.flesh(studio.shown.blend)
        HStack(spacing: 8) {
            ForEach(Wreck.allCases, id: \.self) { w in
                let on = studio.held.contains(w)
                Surface(onTouch: { t in if t.first { studio.wreck(w, true) } }, onRelease: { _ in studio.wreck(w, false) }) {
                    HStack(spacing: 7) {
                        Text("\(w.rawValue + 1)").font(Face.mono(11)).foregroundStyle(on ? Ink.ground : Ink.faint)
                        Text(w.title).font(Face.text(13)).foregroundStyle(on ? Ink.ground : Ink.bone).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(on ? Ink.bone : Ink.wash)
                }
                .frame(height: 40)
                .help("Hold, or hold \(w.rawValue + 1)")
            }
            Push("Drop it", tint: tint, filled: true, height: 40, hint: "Two bars of build, then it lands (D)") { studio.drop() }.accessibilityIdentifier("drop")
        }
        .padding(horizontal: 14, vertical: 12)
    }
}

/// Where the creature lives: a triangle between three genres, and its temperament.
struct Habitat: View {
    let studio: Studio

    var body: some View {
        let c = studio.shown, tint = Ink.flesh(c.blend)
        VStack(alignment: .leading, spacing: 6) {
            Heading("Habitat")
            Surface(onTouch: { t in
                if t.first { studio.grab() }
                studio.setBlend(Habitat.blend(t.at, t.size))
            }, onRelease: { _ in studio.letGo(); studio.conceive() }) {
                Canvas { g, s in Habitat.draw(&g, s, c, tint) }.font(Face.text(12)).foregroundStyle(Ink.bone)
            }
            .frame(height: 178)
            .accessibilityIdentifier("habitat")
            pull("Filth", c.filth, "Drive, grit and growl", \.filth)
            pull("Swarm", c.swarm, "How much happens at once", \.swarm)
            pull("Depth", c.depth, "Darker, with more room around it", \.depth)
            pull("Panic", c.panic, "Rolls, stutters and reversed slices", \.panic)
        }
    }
    private func pull(_ name: String, _ v: Double, _ hint: String, _ path: WritableKeyPath<Creature, Double> & Sendable) -> some View {
        Pull(title: name, value: v, tint: Ink.flesh(studio.shown.blend), hint: hint, studio: studio) { x in studio.regrow { $0[keyPath: path] = x } }
    }

    static func corners(_ s: Size) -> (Point, Point, Point) {
        let h = s.height - 44, w = min(s.width - 20, h * 1.3), x = s.width / 2
        return (Point(x: x, y: 20), Point(x: x - w / 2, y: 20 + h), Point(x: x + w / 2, y: 20 + h))
    }
    static func blend(_ p: Point, _ s: Size) -> Blend {
        let (a, b, c) = corners(s), d = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
        let u = ((b.y - c.y) * (p.x - c.x) + (c.x - b.x) * (p.y - c.y)) / d, v = ((c.y - a.y) * (p.x - c.x) + (a.x - c.x) * (p.y - c.y)) / d
        return Blend(u, v, 1 - u - v)
    }
    @MainActor static func draw(_ g: inout GraphicsContext, _ s: Size, _ creature: Creature, _ tint: Color) {
        let (a, b, c) = corners(s)
        func point(_ m: Blend) -> Point { Point(x: a.x * m.house + b.x * m.dubstep + c.x * m.jungle, y: a.y * m.house + b.y * m.dubstep + c.y * m.jungle) }
        var web = Path()
        for i in 1..<8 {
            let t = Double(i) / 8
            for (p, q) in [(Blend(t, 1 - t, 0), Blend(t, 0, 1 - t)), (Blend(1 - t, t, 0), Blend(0, t, 1 - t)), (Blend(1 - t, 0, t), Blend(0, 1 - t, t))] { web.move(to: point(p)); web.line(to: point(q)) }
        }
        g.stroke(web, with: .color(Ink.bone.opacity(0.07)), lineWidth: 1)
        var edge = Path(); edge.move(to: a); edge.line(to: b); edge.line(to: c); edge.close()
        g.stroke(edge, with: .color(Ink.bone.opacity(0.4)), lineWidth: 1)
        g.draw(Text("House"), at: Point(x: a.x, y: 8)); g.draw(Text("Dubstep"), at: Point(x: b.x + 14, y: s.height - 11)); g.draw(Text("Jungle"), at: Point(x: c.x - 10, y: s.height - 11))
        // Organs bred or mutated elsewhere show where they came from.
        for o in Organ.allCases where creature[o].blend != creature.blend {
            let p = point(creature[o].blend)
            g.fill(Path(ellipseIn: Rect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(Ink.flesh(creature[o].blend).opacity(0.8)))
        }
        let p = point(creature.blend)
        g.fill(Path(ellipseIn: Rect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(tint))
        g.fill(Path(ellipseIn: Rect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Ink.ground))
    }
}

/// Six children to choose from by ear.
struct Litter: View {
    let studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Heading("Litter")
                Text(studio.mate.map { "with \(studio.song.creatures[$0].name)" } ?? "Click one to hear it").font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1)
                Spacer(minLength: 0)
            }
            VStack(spacing: 6) {
                ForEach([0, 3], id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach([0, 1, 2], id: \.self) { col in
                            if studio.litter.indices.contains(row + col) { Pup(creature: studio.litter[row + col], on: studio.pup == row + col, index: row + col) { studio.listen(row + col) } }
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                if studio.pup != nil {
                    Push("Keep", on: true, tint: Ink.flesh(studio.shown.blend), wide: true, hint: "It takes this creature's place (Return)") { studio.adopt() }.accessibilityIdentifier("keep")
                    Push("Add to shelf", wide: true, hint: "Keep both") { studio.shelve(studio.shown) }
                } else {
                    Push("Breed again", wide: true, hint: "Six new ones (B)") { studio.conceive() }.accessibilityIdentifier("breed")
                    Push("Start over", wide: true, hint: "Everything new except the organs you keep (R)") { studio.reroll() }
                }
            }
        }
    }
}

struct Pup: View {
    let creature: Creature, on: Bool, index: Int
    let action: @MainActor () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Portrait(creature: creature).frame(height: 72)
                Text(creature.name).font(Face.text(11)).foregroundStyle(on ? Ink.bone : Ink.soft).lineLimit(1).frame(height: 18)
            }
            .frame(maxWidth: .infinity)
            .background(on ? Ink.flesh(creature.blend).opacity(0.14) : hovered ? Ink.wash : Color.clear)
            .border(on ? Ink.flesh(creature.blend) : Ink.line)
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .accessibilityIdentifier("pup.\(index)")
    }
}

/// The creatures of this song.
struct Shelf: View {
    let studio: Studio
    var body: some View {
        let list = studio.song.creatures
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Heading("Shelf")
                Text("\(list.count) of \(Song.maxCreatures)").font(Face.text(12)).foregroundStyle(Ink.soft)
                Spacer(minLength: 0)
            }
            VStack(spacing: 6) {
                ForEach([0, 3], id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach([0, 1, 2], id: \.self) { col in
                            let i = row + col
                            if i < list.count {
                                Pup(creature: list[i], on: studio.current == i, index: 100 + i) { studio.select(i) }
                                    .polymerContextMenu { menu(i) }
                            } else if i == list.count {
                                Button(action: { studio.hatch() }) {
                                    Text("Hatch").font(Face.text(12)).foregroundStyle(Ink.soft).frame(maxWidth: .infinity).frame(height: 90).border(Ink.line).contentShape(Rectangle())
                                }.help("A stranger from anywhere in the habitat").accessibilityIdentifier("hatch")
                            } else { Color.clear.frame(maxWidth: .infinity).frame(height: 90) }
                        }
                    }
                }
            }
            if list.count > 1 { Text("Right-click a creature to breed it with this one.").font(Face.text(12)).foregroundStyle(Ink.faint) }
        }
    }
    private func menu(_ i: Int) -> [MenuEntry] {
        let s = studio, c = s.song.creatures[i]
        return [.title(c.name, subtitle: c.blend.title),
                .action("Breed with \(s.creature.name)", checked: s.mate == i, enabled: i != s.current) { s.mate = s.mate == i ? nil : i },
                .action("Duplicate", enabled: s.song.creatures.count < Song.maxCreatures) { s.shelve(c) },
                .submenu("Length", [1, 2, 4].map { b in .action("\(b) bar\(b == 1 ? "" : "s")", checked: c.bars == b) { s.select(i); s.setBars(b) } }),
                .divider,
                .action("Remove", enabled: s.song.creatures.count > 1, destructive: true) { s.remove(i) }]
    }
}
