import Polymer

/// Patterns in order, one lane per track. A cell is one track playing or silent.
struct ArrangeView: View {
    let studio: Studio
    @State private var scale = 13.0
    @State private var mixing = true
    static let row = 34.0, head = 54.0, side = 212.0

    var body: some View {
        let song = studio.song
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Push("Add section", filled: true, hint: "Eight bars of pattern \(studio.pattern.name)") { studio.addSection() }.accessibilityIdentifier("section.add")
                ForEach(Array(song.patterns.enumerated()), id: \.element.id) { i, p in Push(p.name, on: studio.current == i, hint: "New sections use pattern \(p.name)") { studio.select(i) } }
                if !song.sections.isEmpty { Text("\(studio.songBars) bars, \(Format.clock(Int(Double(studio.songBars) * 240 / song.tempo)))").font(Face.mono(12)).foregroundStyle(Ink.soft) }
                Spacer(minLength: 8)
                if let i = studio.selectedSection, song.sections.indices.contains(i) { SectionTools(studio: studio, index: i) }
                Push("−", hint: "Zoom out") { scale = max(5, scale / 1.3) }
                Push("+", hint: "Zoom in") { scale = min(40, scale * 1.3) }
                Push("Mixer", on: mixing) { mixing.toggle() }
            }
            .padding(horizontal: 14).frame(height: 48)
            HairlineDivider()
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: ArrangeView.head)
                        ForEach(song.tracks, id: \.id) { t in TrackRow(studio: studio, track: t, height: ArrangeView.row) }
                        HStack { AddTrack(studio: studio); Spacer(minLength: 0) }.padding(12)
                    }
                    .frame(width: ArrangeView.side)
                    HairlineDivider(axis: .vertical)
                    if song.sections.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Nothing arranged yet").font(Face.light(28))
                            Text("Add sections, then click cells to bring tracks in and out.\nMark one Build and the next Drop to get a riser and an impact between them.").foregroundStyle(Ink.soft)
                        }
                        .padding(28)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    } else {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(Array(song.sections.enumerated()), id: \.element.id) { i, s in SectionColumn(studio: studio, index: i, section: s, scale: scale) }
                            }
                            .overlay(SongHand(studio: studio, bars: studio.songBars).allowsHitTesting(false))
                        }
                        .frame(maxWidth: .infinity).frame(height: ArrangeView.head + ArrangeView.row * Double(song.tracks.count))
                    }
                }
            }
            .frame(maxHeight: .infinity)
            if mixing, !song.tracks.isEmpty {
                HairlineDivider()
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(song.tracks, id: \.id) { t in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 0) {
                                    Text(t.name).font(Face.bold(13)).foregroundStyle(Ink.of(t.kind)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Small("M", on: t.muted, hint: "Mute") { studio.editTrack(t.id) { $0.muted.toggle() } }
                                    Small("S", on: t.solo, hint: "Solo") { studio.editTrack(t.id) { $0.solo.toggle() } }
                                }
                                MixPulls(studio: studio, track: t, tint: Ink.of(t.kind))
                            }
                            .frame(width: 138)
                        }
                    }
                    .padding(12)
                }
                .frame(height: 216)
            }
        }
    }
}

struct SectionTools: View {
    let studio: Studio, index: Int
    var body: some View {
        let s = studio.song.sections[index], last = studio.song.sections.count - 1
        HStack(spacing: 6) {
            PolymerMenu(s.part.title, width: 150, entries: Part.allCases.map { m in .action(m.title, checked: m == s.part) { studio.editSection(index) { $0.part = m } } }).accessibilityIdentifier("part")
            PolymerMenu("Pattern " + (studio.song.patterns.first { $0.id == s.pattern }?.name ?? ""), width: 150, entries: studio.song.patterns.map { p in .action("Pattern \(p.name)", checked: p.id == s.pattern) { studio.editSection(index) { $0.pattern = p.id } } })
            Push("Earlier") { studio.moveSection(index, by: -1) }.disabled(index == 0)
            Push("Later") { studio.moveSection(index, by: 1) }.disabled(index == last)
            Push("Duplicate") { studio.duplicateSection(index) }
            Push("Remove") { studio.removeSection(index) }
        }
    }
}

struct SectionColumn: View {
    let studio: Studio, index: Int, section: Section, scale: Double
    @State private var from = 0

    var body: some View {
        let p = studio.song.patterns.first { $0.id == section.pattern } ?? studio.pattern, on = studio.selectedSection == index, width = max(48, Double(section.bars) * scale)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(section.part.title).font(Face.bold(13)).lineLimit(1)
                Text("\(p.name), \(section.bars)").font(Face.text(12)).foregroundStyle(Ink.soft).lineLimit(1)
            }
            .padding(horizontal: 8).frame(width: width, height: ArrangeView.head, alignment: .leading)
            .background(on ? Ink.bone.opacity(0.14) : section.part == .drop ? Ink.bone.opacity(0.07) : Color.clear)
            .contentShape(Rectangle())
            .onClick { _ in
                studio.selectedSection = index
                studio.seek(Double(studio.song.sections.prefix(index).reduce(0) { $0 + $1.bars } * barTicks))
            }
            .polymerContextMenu { menu }
            .accessibilityIdentifier("section.\(index)")
            ForEach(studio.song.tracks, id: \.id) { t in
                Cell(notes: p[t.id], isHit: t.kind.isHit, ticks: p.ticks, bars: section.bars, on: !section.off.contains(t.id), tint: Ink.of(t.kind))
                    .frame(width: width, height: ArrangeView.row)
                    .contentShape(Rectangle())
                    .onClick { _ in studio.toggle(t.id, in: index) }
                    .accessibilityIdentifier("cell.\(index).\(t.id)")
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
    private var menu: [MenuEntry] {
        [.submenu("Part", Part.allCases.map { m in .action(m.title, checked: m == section.part) { studio.editSection(index) { $0.part = m } } }),
         .submenu("Pattern", studio.song.patterns.map { p in .action("Pattern \(p.name)", checked: p.id == section.pattern) { studio.editSection(index) { $0.pattern = p.id } } }),
         .divider, .action("Duplicate") { studio.duplicateSection(index) }, .action("Remove", destructive: true) { studio.removeSection(index) }]
    }
}

struct Cell: View, Equatable {
    let notes: [Note], isHit: Bool, ticks: Int, bars: Int, on: Bool, tint: Color
    nonisolated static func == (a: Cell, b: Cell) -> Bool { a.on == b.on && a.bars == b.bars && a.ticks == b.ticks && a.tint == b.tint && a.isHit == b.isHit && a.notes == b.notes }
    var body: some View {
        Canvas { g, s in
            g.fill(Path(rect: Rect(x: 0, y: 0, width: s.width, height: 1)), with: .color(Ink.line))
            guard on, !notes.isEmpty else { return }
            g.fill(Path(rect: Rect(x: 2, y: 3, width: s.width - 4, height: s.height - 5)), with: .color(tint.opacity(0.14)))
            let total = Double(bars * barTicks), p = notes.map(\.pitch), low = p.min()!, span = Double(max(1, p.max()! - low)), h = s.height - 12
            for k in 0...(bars * barTicks / ticks) {
                for n in notes where n.start + k * ticks < bars * barTicks {
                    let x = Double(n.start + k * ticks) / total * (s.width - 4) + 2, w = min(max(1, Double(n.length) / total * (s.width - 4) - 0.5), s.width - 2 - x)
                    if isHit { g.fill(Path(rect: Rect(x: x, y: s.height - 6 - h * n.velocity, width: 1, height: h * n.velocity)), with: .color(tint)) }
                    else { g.fill(Path(rect: Rect(x: x, y: 6 + (h - 3) * (1 - Double(n.pitch - low) / span), width: w, height: 2)), with: .color(tint)) }
                }
            }
        }
    }
}

struct SongHand: View {
    let studio: Studio, bars: Int
    var body: some View {
        TimelineView(.animation(paused: !studio.playing)) { _ in
            let _ = studio.poll()
            let p = studio.pulse.tick / Double(max(1, bars) * barTicks), on = studio.playsSong
            Canvas { g, s in if on, p <= 1 { g.fill(Path(rect: Rect(x: s.width * p, y: 0, width: 1.5, height: s.height)), with: .color(Ink.bone)) } }
        }
    }
}
