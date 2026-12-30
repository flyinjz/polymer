import Polymer

/// The whole track: sections side by side, organs as lanes. A cell is one organ awake or asleep.
struct LifeRoom: View {
    let studio: Studio
    @State private var scale = 13.0
    static let row = 46.0, head = 58.0

    var body: some View {
        let song = studio.song
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Push(song.sections.isEmpty ? "Grow a life" : "Grow another", tint: Ink.flesh(studio.creature.blend), filled: true, hint: "A whole track from \(studio.creature.name)") { studio.growLife() }.accessibilityIdentifier("grow")
                Push("Add section", hint: "Eight bars of \(studio.creature.name)") { studio.addSection() }
                Text(song.sections.isEmpty ? "" : "\(studio.trackBars) bars, \(Format.clock(Int(Double(studio.trackBars) * 240 / song.tempo)))").font(Face.mono(12)).foregroundStyle(Ink.soft)
                Spacer(minLength: 8)
                if let i = studio.selectedSection, song.sections.indices.contains(i) { SectionTools(studio: studio, index: i) }
                Push("−", hint: "Zoom out") { scale = max(6, scale / 1.3) }
                Push("+", hint: "Zoom in") { scale = min(40, scale * 1.3) }
            }
            .padding(horizontal: 14).frame(height: 48)
            HairlineDivider()
            if song.sections.isEmpty {
                VStack(spacing: 12) {
                    Portrait(creature: studio.creature).frame(width: 220, height: 220)
                    Text("\(studio.creature.name) is only a loop").font(Face.light(28))
                    Text("Grow a life and it becomes a track, with an intro, builds, drops and an ending. Then change anything.").foregroundStyle(Ink.soft)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: LifeRoom.head)
                        Organs(studio: studio)
                    }
                    .frame(width: 212)
                    HairlineDivider(axis: .vertical)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(song.sections.enumerated()), id: \.element.id) { i, s in SectionColumn(studio: studio, index: i, section: s, scale: scale) }
                        }
                        .overlay(TrackHand(studio: studio, bars: studio.trackBars).allowsHitTesting(false))
                        .frame(height: LifeRoom.head + LifeRoom.row * 8, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity).frame(height: LifeRoom.head + LifeRoom.row * 8)
                }
                .frame(height: LifeRoom.head + LifeRoom.row * 8)
                HairlineDivider()
                Mixer(studio: studio)
                Spacer(minLength: 0)
                HairlineDivider()
                Text("Click a cell to wake an organ or put it to sleep. Drag a section's right edge to make it longer. Click its heading to play from there.")
                    .font(Face.text(12)).foregroundStyle(Ink.faint).padding(12)
            }
        }
    }
}

/// Level, place and space of all eight organs at once. The sends belong to the creature that is open.
struct Mixer: View {
    let studio: Studio
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Organ.allCases, id: \.self) { o in
                let ch = studio.song.channels[o.rawValue], f = studio.creature[o], tint = Ink.flesh(f.blend)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 0) {
                        Text(o.name).font(Face.bold(13)).lineLimit(1)
                        Spacer(minLength: 0)
                        Small("M", on: ch.muted, hint: "Mute") { studio.editChannel(o) { $0.muted.toggle() } }
                        Small("S", on: ch.solo, hint: "Solo") { studio.editChannel(o) { $0.solo.toggle() } }
                    }
                    Pull(title: "Level", value: ch.level, shows: Mixer.decibels(ch.level), tint: tint, studio: studio) { v in studio.editChannel(o) { $0.level = v } }
                    Pull(title: "Pan", value: ch.pan, shows: Mixer.side(ch.pan), tint: tint, studio: studio) { v in studio.editChannel(o) { $0.pan = abs(v - 0.5) < 0.02 ? 0.5 : v } }
                    Pull(title: "Reverb", value: f.sound[6], tint: tint, studio: studio) { studio.setKnob(o, 6, $0) }
                    Pull(title: "Echo", value: f.sound[7], tint: tint, studio: studio) { studio.setKnob(o, 7, $0) }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
    }
    static func decibels(_ v: Double) -> String { v < 0.005 ? "Off" : Format.decimal(40 * Math.log(v / 0.75) / Math.log(10), places: 1) }
    static func side(_ v: Double) -> String { abs(v - 0.5) < 0.01 ? "C" : v < 0.5 ? "\(Int((100 - v * 200).rounded())) L" : "\(Int((v * 200 - 100).rounded())) R" }
}

struct SectionTools: View {
    let studio: Studio, index: Int
    var body: some View {
        let s = studio.song.sections[index], names = studio.song.creatures.map(\.name)
        HStack(spacing: 6) {
            PolymerMenu(s.mood.title, width: 150, entries: Mood.allCases.map { m in .action(m.title, checked: m == s.mood) { studio.editSection(index) { $0.mood = m } } })
            PolymerMenu(names[s.creature], width: 180, entries: names.enumerated().map { i, n in .action(n, checked: i == s.creature) { studio.editSection(index) { $0.creature = i } } })
            Push("Earlier") { studio.moveSection(index, by: -1); studio.selectedSection = max(0, index - 1) }.disabled(index == 0)
            Push("Later") { studio.moveSection(index, by: 1); studio.selectedSection = min(studio.song.sections.count - 1, index + 1) }.disabled(index == studio.song.sections.count - 1)
            Push("Duplicate") { studio.duplicateSection(index) }
            Push("Remove") { studio.removeSection(index) }
        }
    }
}

struct SectionColumn: View {
    let studio: Studio, index: Int, section: Section, scale: Double
    @State private var from = 0

    var body: some View {
        let creature = studio.song.creatures[section.creature], tint = Ink.flesh(creature.blend), picked = studio.selectedSection == index, width = max(52, Double(section.bars) * scale)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(section.mood.title).font(Face.bold(13)).foregroundStyle(section.mood == .drop ? tint : Ink.bone).lineLimit(1)
                Text("\(section.bars)  \(creature.name)").font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1)
            }
            .padding(horizontal: 8).frame(width: width, height: LifeRoom.head, alignment: .leading)
            .background(picked ? tint.opacity(0.18) : section.mood == .drop ? tint.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
            .onClick { _ in
                studio.selectedSection = index
                studio.seek(Double(studio.song.sections.prefix(index).reduce(0) { $0 + $1.bars } * barTicks))
            }
            .accessibilityIdentifier("section.\(index)")
            ForEach(Organ.allCases, id: \.self) { o in
                Cell(notes: creature[o].notes, organ: o, ticks: creature.ticks, bars: section.bars, awake: section.awake[o.rawValue], tint: Ink.flesh(creature[o].blend))
                    .frame(width: width, height: LifeRoom.row)
                    .contentShape(Rectangle())
                    .onClick { _ in studio.organ = o; studio.editSection(index) { $0.awake[o.rawValue].toggle() } }
                    .accessibilityIdentifier("cell.\(index).\(o)")
            }
        }
        .overlay(HStack(spacing: 0) {
            Spacer(minLength: 0)
            Surface(onTouch: { t in
                if t.first { studio.grab(); from = section.bars }
                let bars = min(max(from + Int(((t.at.x - t.start.x) / scale).rounded()), 1), 64)
                if bars != section.bars { studio.editSection(index) { $0.bars = bars } }
            }, onRelease: { _ in studio.letGo() }) {
                HStack(spacing: 0) { Spacer(minLength: 0); Ink.bone.opacity(0.22).frame(width: 1) }
            }.frame(width: 9)
        })
    }
}

struct Cell: View, Equatable {
    let notes: [Note], organ: Organ, ticks: Int, bars: Int, awake: Bool, tint: Color
    nonisolated static func == (a: Cell, b: Cell) -> Bool { a.awake == b.awake && a.bars == b.bars && a.ticks == b.ticks && a.tint == b.tint && a.organ == b.organ && a.notes == b.notes }
    var body: some View {
        Canvas { g, s in
            g.fill(Path(rect: Rect(x: 0, y: 0, width: s.width, height: 1)), with: .color(Ink.line))
            guard awake, !notes.isEmpty else { return }
            g.fill(Path(rect: Rect(x: 2, y: 4, width: s.width - 4, height: s.height - 7)), with: .color(tint.opacity(0.13)))
            let total = Double(bars * barTicks), p = notes.map(\.pitch), low = p.min()!, span = Double(max(1, p.max()! - low)), h = s.height - 16
            for k in 0..<max(1, bars * barTicks / ticks) {
                for n in notes {
                    let x = Double(n.start + k * ticks) / total * (s.width - 4) + 2, w = max(1, Double(n.length) / total * (s.width - 4) - 0.5)
                    if organ.isHit { g.fill(Path(rect: Rect(x: x, y: s.height - 8 - h * n.velocity, width: 1, height: h * n.velocity)), with: .color(tint)) }
                    else { g.fill(Path(rect: Rect(x: x, y: 8 + (h - 3) * (1 - Double(n.pitch - low) / span), width: w, height: 3)), with: .color(tint)) }
                }
            }
        }
    }
}

struct TrackHand: View {
    let studio: Studio, bars: Int
    var body: some View {
        TimelineView(.animation(paused: !studio.playing)) { _ in
            let _ = studio.poll()
            let p = studio.pulse.tick / Double(max(1, bars) * barTicks), on = studio.playsTrack
            Canvas { g, s in if on, p <= 1 { g.fill(Path(rect: Rect(x: s.width * p, y: 0, width: 1.5, height: s.height)), with: .color(Ink.bone)) } }
        }
    }
}
