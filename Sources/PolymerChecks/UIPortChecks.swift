// Checks for the PolymerUI pieces the i2s port needs (I2S_PORT.md P-ui):
// Canvas (G9), TimelineView (G10), GeometryReader (G11), transitions (G12),
// ScrollViewReader and scroll geometry (G15), matched geometry (G16) and
// in-app drag and drop (G6). The demo screen is `polymer render motion`.
import Observation
import PolymerBase
import PolymerRender
import PolymerText
import PolymerUI

// MARK: Demo screen

/// Names of the PolymerUI demo screens, for `polymer render <name>`.
public let uiPortScreenNames = ["motion"]

/// A PolymerUI demo screen by name, as a live tree.
@MainActor
public func uiPortScreenTree(_ name: String, root: String, scale: Double = 1) throws -> ViewTree? {
    guard name == "motion" else { return nil }
    var e = EnvironmentValues()
    e.displayScale = scale
    let font = Font(try TextReference.font(root: root, "Geist-Regular.otf"), size: 13)
    let mono = Font(try TextReference.font(root: root, "GeistMono-Regular.otf"), size: 11)
    let tree = ViewTree(MotionScreen(model: MotionModel(), font: font, mono: mono), environment: e)
    tree.tick(0.5)   // a spectrum that has moved
    return tree
}

@Observable
final class MotionModel {
    var tab = 0
    var dropped: [String] = []
    var targeted = false
}

/// 60 bars of a fake spectrum at `time` seconds.
@MainActor
func drawSpectrum(_ g: inout GraphicsContext, _ size: Size, time: Double) {
    let n = 60
    let w = size.width / Double(n)
    for i in 0..<n {
        let v = 0.5 + 0.5 * Math.sin(time * 3 + Double(i) * 0.37) * Math.cos(Double(i) * 0.11)
        let h = (max(0.04, v) * size.height).rounded()
        g.fill(Path(rect: Rect(x: (Double(i) * w).rounded(), y: size.height - h, width: max(1, w.rounded() - 1), height: h)),
               with: .color(Color(white: 0.85)))
    }
}

struct MotionScreen: View {
    let model: MotionModel
    let font: Font, mono: Font
    @Namespace private var tabs

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                ForEach(["Spectrum", "Lyrics", "Queue"].indices, id: \.self) { i in
                    VStack(spacing: 4) {
                        Text(["Spectrum", "Lyrics", "Queue"][i]).padding(horizontal: 12)
                        if model.tab == i {
                            Rectangle().foregroundStyle(Color(hex: 0x4C8DFF)).frame(height: 1)
                                .matchedGeometryEffect(id: "underline", in: tabs)
                        } else {
                            Color.clear.frame(height: 1)
                        }
                    }
                    .onTapGesture { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { model.tab = i } }
                }
            }
            TimelineView(.animation) { t in
                Canvas { g, size in
                    g.draw(Text("\(Int(t.time * 1000)) ms"), at: .zero, anchor: .topLeading)
                    g.translateBy(x: 0, y: 18)
                    drawSpectrum(&g, Size(width: size.width, height: size.height - 18), time: t.time)
                }
                .font(mono)
                .foregroundStyle(Color(white: 0.6))
                .frame(width: 300, height: 72)
                .accessibilityIdentifier("spectrum")
            }
            HStack(alignment: .top, spacing: 12) {
                GeometryReader { p in
                    Color(white: 0.22).frame(width: min(p.size.width, p.size.height), height: min(p.size.width, p.size.height))
                }
                .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Track A").draggable("Track A").accessibilityIdentifier("track")
                    Text(model.dropped.isEmpty ? "Drop on the playlist" : "Added: \(model.dropped.joined(separator: ", "))")
                        .foregroundStyle(Color(white: 0.6))
                }
                Text("Playlist")
                    .padding(8)
                    .border(model.targeted ? Color(hex: 0x4C8DFF) : Color(white: 1, opacity: 0.14))
                    .dropDestination(for: String.self, action: { items, _ in model.dropped += items; return true },
                                     isTargeted: { model.targeted = $0 })
                    .accessibilityIdentifier("playlist")
            }
        }
        .font(font)
        .padding(16)
        .frame(width: 360, height: 240, alignment: .topLeading)
        .background(Color(white: 0.063))
    }
}

// MARK: Helpers

/// The frame of the element with `#id` in the element tree, from its line.
@MainActor
private func frameOf(_ id: String, in tree: ViewTree) -> Rect? {
    for line in tree.elementTree.split(separator: "\n") where line.contains("#\(id)") {
        guard let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")") else { return nil }
        let parts = line[line.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: " ") }
        guard parts.count == 3 else { return nil }
        let wh = parts[2].split(separator: "x")
        guard let x = Double(parts[0]), let y = Double(parts[1]), wh.count == 2, let w = Double(wh[0]), let h = Double(wh[1]) else { return nil }
        return Rect(x: x, y: y, width: w, height: h)
    }
    return nil
}

private extension Substring {
    func trimmingCharacters(in c: Character) -> Substring {
        var s = self
        while s.first == c { s = s.dropFirst() }
        while s.last == c { s = s.dropLast() }
        return s
    }
}

private func inside(_ r: PixelRect, _ outer: PixelRect) -> Bool {
    r.x >= outer.x && r.y >= outer.y && r.x + r.width <= outer.x + outer.width && r.y + r.height <= outer.y + outer.height
}

private final class Counter { var n = 0 }

@Observable
private final class ShowModel {
    var show = true
    var y = 0.0
    var selected = 0
    var dropped: [String] = []
    var ints: [Int] = []
    var targeted = false
}

private struct SlideView: View {
    let model: ShowModel
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if model.show {
                Color(red: 1, green: 0, blue: 0).frame(width: 40, height: 40)
                    .transition(.move(edge: .leading))
                    .offset(x: 100)
            }
        }
        .frame(width: 200, height: 40)
    }
}

private struct TabsView: View {
    let model: ShowModel
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<3) { i in
                VStack(spacing: 0) {
                    Color(white: 0.2).frame(width: Double(60 + i * 20), height: 20)
                    if model.selected == i {
                        Rectangle().frame(width: Double(60 + i * 20), height: 2).accessibilityIdentifier("underline")
                            .matchedGeometryEffect(id: "u", in: ns)
                    } else {
                        Color.clear.frame(width: Double(60 + i * 20), height: 2)
                    }
                }
            }
        }
        .frame(width: 300, height: 40, alignment: .topLeading)
    }
}

// MARK: Checks

@MainActor
public let uiPortChecks: [Check] = [
    Check("ui.canvas.draw") { c in
        let calls = Counter()
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let tree = ViewTree(
            Canvas { g, size in
                calls.n += 1
                g.fill(Path(rect: Rect(x: 0, y: 0, width: 20, height: size.height)), with: .color(.white))
                var line = Path(); line.move(to: Point(x: 30, y: 10)); line.line(to: Point(x: 90, y: 10))
                g.stroke(line, with: .color(Color(red: 1, green: 0, blue: 0)), lineWidth: 4)
                g.translateBy(x: 0, y: 30)
                g.draw(Text("Hz"), at: Point(x: 60, y: 0), anchor: .top)
            }
            .font(font)
            .frame(width: 100, height: 60))
        let img = tree.render(background: .black)
        c.expectEqual(img[5, 30].r, 255, "a Path(rect:) fill covers its pixels")
        c.expect(img[60, 10].r > 200 && img[60, 10].g < 40, "the stroke covers the line (got \(img[60, 10]))")
        c.expect(img[60, 4].r < 40, "the stroke stays within its width")
        var ink = 0
        for y in 30..<50 { for x in 40..<80 where img[x, y].g > 100 { ink += 1 } }
        c.expect(ink > 10, "draw(Text) draws glyphs below its top anchor (ink \(ink))")
        _ = tree.render(background: .black)
        c.expectEqual(calls.n, 1, "the renderer does not run again when nothing changed")
        c.expect(tree.damage.isEmpty, "an unchanged canvas damages nothing (got \(tree.damage))")
        c.expect(tree.elementTree.contains("Canvas (0, 0, 100x60)"), "the canvas is in the element tree")
    },

    Check("ui.canvas.timeline.perf") { c in
        // A 60-bar spectrum redrawn every frame touches only its own pixels and evaluates no body.
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let calls = Counter()
        let tree = ViewTree(
            VStack(alignment: .leading, spacing: 0) {
                Text("Now playing").frame(height: 40)
                HStack(spacing: 0) {
                    Color(white: 0.3).frame(width: 20, height: 80)
                    TimelineView(.animation) { t in
                        Canvas { g, size in calls.n += 1; drawSpectrum(&g, size, time: t.time) }
                            .frame(width: 240, height: 80)
                    }
                    Text("Side")
                }
                Text("Footer")
            }
            .font(font)
            .frame(width: 320, height: 200, alignment: .topLeading))
        _ = tree.render(background: .black)
        let evaluations = tree.bodyEvaluations
        let canvas = PixelRect(x: 20, y: 40, width: 240, height: 80)
        c.expect(tree.hasActiveAnimations, "an on-screen .animation timeline asks for frames")
        let clock = ContinuousClock()
        var worst = Duration.zero
        for frame in 0..<30 {
            let t0 = clock.now
            tree.tick(1.0 / 60)
            _ = tree.render(background: .black)
            worst = max(worst, clock.now - t0)
            c.expect(!tree.damage.isEmpty, "frame \(frame) draws the moving bars")
            for r in tree.damage { c.expect(inside(r, canvas), "frame \(frame): damage \(r) stays inside the spectrum \(canvas)") }
        }
        c.expectEqual(tree.bodyEvaluations, evaluations, "no view body runs for timeline frames")
        c.expectEqual(calls.n, 31, "the renderer runs once per frame")
        c.note("spectrum frame (tick + render, debug or release as built): worst \(worst.milliseconds) ms")
    },

    Check("ui.timeline.schedule") { c in
        let tree = ViewTree(
            ScrollView {
                VStack(spacing: 0) {
                    TimelineView(.periodic(by: 0.5)) { t in
                        Text("\(t.frame)").frame(width: 50, height: 50)
                    }
                    Color.black.frame(width: 50, height: 500)
                }
            }
            .frame(width: 50, height: 100)
            .font(Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)))
        _ = tree.render()
        tree.tick(0.2); tree.tick(0.2)
        c.expect(tree.elementTree.contains("\"0\""), "a periodic timeline waits for its interval")
        tree.tick(0.2)
        c.expect(tree.elementTree.contains("\"1\""), "and updates once it has passed:\n\(tree.elementTree)")
        _ = tree.scroll(at: Point(x: 25, y: 50), dy: 300)
        _ = tree.render()
        c.expect(!tree.hasActiveAnimations, "a timeline scrolled out of view stops asking for frames")
        tree.tick(1)
        c.expect(tree.elementTree.contains("\"1\""), "and does not update")
        _ = tree.scroll(at: Point(x: 25, y: 50), dy: -300)
        _ = tree.render()
        c.expect(tree.hasActiveAnimations, "scrolled back, it asks for frames again")
        let paused = ViewTree(TimelineView(.animation(paused: true)) { t in Color(white: Double(t.frame)) })
        _ = paused.render()
        c.expect(!paused.hasActiveAnimations, "a paused timeline asks for no frames")
    },

    Check("ui.geometry.reader") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let builds = Counter()
        let tree = ViewTree(GeometryReader { p in
            let _ = builds.n += 1
            Text("\(Int(p.size.width))x\(Int(p.size.height))").accessibilityIdentifier("size")
        }.font(font))
        tree.proposedSize = ProposedViewSize(width: 300, height: 200)
        _ = tree.render()
        c.expect(tree.elementTree.contains("\"300x200\""), "content is built from the offered size:\n\(tree.elementTree)")
        c.expectEqual(frameOf("size", in: tree)?.origin, Point.zero, "content sits at the top-left corner")
        let n = builds.n
        _ = tree.render()
        c.expectEqual(builds.n, n, "content is not built again at the same size")
        tree.proposedSize = ProposedViewSize(width: 400, height: 120)
        _ = tree.render()
        c.expect(tree.elementTree.contains("\"400x120\""), "a new size builds the content again")
    },

    Check("ui.transition") { c in
        @MainActor func run(reduceMotion: Bool) -> (inMid: (UInt8, UInt8), outMid: (UInt8, UInt8), end: UInt8, idle: Bool) {
            let m = ShowModel()
            var e = EnvironmentValues()
            e.accessibilityReduceMotion = reduceMotion
            let tree = ViewTree(SlideView(model: m), environment: e)
            _ = tree.render(background: .black)
            withAnimation(.linear(duration: 1)) { m.show = false }
            _ = tree.render(background: .black)
            tree.tick(0.5)
            let out = tree.render(background: .black)
            let outMid = (out[85, 20].r, out[130, 20].r)
            tree.tick(0.6)
            let end = tree.render(background: .black)[110, 20].r
            withAnimation(.linear(duration: 1)) { m.show = true }
            _ = tree.render(background: .black)
            tree.tick(0.5)
            let inImg = tree.render(background: .black)
            let inMid = (inImg[85, 20].r, inImg[130, 20].r)
            tree.tick(0.6)
            _ = tree.render(background: .black)
            return (inMid, outMid, end, !tree.hasActiveAnimations)
        }
        let moving = run(reduceMotion: false)
        c.expect(moving.outMid.0 == 255 && moving.outMid.1 == 0, "halfway out, the view has moved 20 pt towards the leading edge (got \(moving.outMid))")
        c.expectEqual(moving.end, 0, "a removed view is gone once its transition ends")
        c.expect(moving.inMid.0 == 255 && moving.inMid.1 == 0, "halfway in, it is still 20 pt short of its place (got \(moving.inMid))")
        c.expect(moving.idle, "nothing animates afterwards")
        let reduced = run(reduceMotion: true)
        c.expect(reduced.outMid.0 == 0 && reduced.outMid.1 > 60 && reduced.outMid.1 < 230,
                 "with reduce motion, the view fades in place instead of moving (got \(reduced.outMid))")
        c.expect(reduced.inMid.0 == 0 && reduced.inMid.1 > 60 && reduced.inMid.1 < 230, "and fades in (got \(reduced.inMid))")
    },

    Check("ui.scroll.reader") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let m = ShowModel()
        let tree = ViewTree(
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    HStack {
                        Button("Go") { proxy.scrollTo(150, anchor: .top) }.accessibilityIdentifier("go")
                        Button("Glide") { withAnimation(.linear(duration: 1)) { proxy.scrollTo(20, anchor: .top) } }.accessibilityIdentifier("glide")
                        Button("Near") { proxy.scrollTo(25) }.accessibilityIdentifier("near")
                    }
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<200) { i in Text("Row \(i)").frame(height: 20) }
                        }
                    }
                    .frame(width: 200, height: 100)
                    .onScrollGeometryChange(for: Double.self, of: { $0.contentOffset.y }) { _, y in m.y = y }
                }
            }
            .font(font))
        _ = tree.render()
        c.expect(tree.click(id: "go"), "the button is there")
        _ = tree.render()
        c.expect(tree.elementTree.contains("offset 0,3000"), "scrollTo(id, anchor: .top) puts a lazy row that was never built at the top:\n\(tree.elementTree.split(separator: "\n").filter { $0.contains("ScrollView") }.joined())")
        c.expect(tree.elementTree.contains("\"Row 150\""), "and builds it")
        c.expectEqual(m.y, 3000, "onScrollGeometryChange reports the new offset")
        _ = tree.click(id: "glide")
        _ = tree.render()
        c.expect(tree.hasActiveAnimations, "inside withAnimation it glides")
        tree.tick(0.5)
        _ = tree.render()
        c.expect(tree.elementTree.contains("offset 0,1700"), "halfway through a linear glide it is halfway there")
        tree.tick(0.6)
        _ = tree.render()
        c.expect(tree.elementTree.contains("offset 0,400"), "and ends at the target")
        _ = tree.click(id: "near")
        _ = tree.render()
        c.expect(tree.elementTree.contains("offset 0,420"), "with no anchor it scrolls just enough to show the row")
        _ = tree.scroll(at: Point(x: 100, y: 60), dy: 15)
        _ = tree.render()
        c.expectEqual(m.y, 435, "wheel scrolling is reported too")
    },

    Check("ui.matched.geometry") { c in
        let m = ShowModel()
        let tree = ViewTree(TabsView(model: m))
        _ = tree.render()
        c.expectEqual(frameOf("underline", in: tree), Rect(x: 0, y: 20, width: 60, height: 2), "the underline sits under the first tab")
        withAnimation(.linear(duration: 1)) { m.selected = 2 }
        _ = tree.render()
        tree.tick(0.5)
        _ = tree.render()
        c.expectEqual(frameOf("underline", in: tree), Rect(x: 70, y: 20, width: 80, height: 2), "halfway, it is between the tabs, half resized")
        tree.tick(0.6)
        _ = tree.render()
        c.expectEqual(frameOf("underline", in: tree), Rect(x: 140, y: 20, width: 100, height: 2), "then under the third tab")
        m.selected = 1
        _ = tree.render()
        c.expectEqual(frameOf("underline", in: tree), Rect(x: 60, y: 20, width: 80, height: 2), "without an animation it moves at once")
    },

    Check("ui.drag.drop") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let m = ShowModel()
        let tree = ViewTree(
            HStack(spacing: 20) {
                Text("Track A").draggable("track-a").accessibilityIdentifier("track")
                Color(white: 0.2).frame(width: 80, height: 40)
                    .dropDestination(for: String.self, action: { items, p in m.dropped = items; m.y = p.x; return true },
                                     isTargeted: { m.targeted = $0 })
                    .accessibilityIdentifier("playlist")
                Color(white: 0.2).frame(width: 80, height: 40)
                    .dropDestination(for: Int.self, action: { items, _ in m.ints = items; return true })
                    .accessibilityIdentifier("ints")
            }
            .font(font))
        _ = tree.render(background: .black)
        guard let a = tree.point(ofID: "track"), let b = tree.point(ofID: "playlist"), let d = tree.point(ofID: "ints"),
              let pf = frameOf("playlist", in: tree) else { c.fail("views missing:\n\(tree.elementTree)"); return }
        _ = tree.pointerDown(at: a)
        tree.pointerMoved(to: Point(x: a.x + 2, y: a.y))
        c.expect(!tree.isDragging, "a drag starts only after the pointer moves 4 pt")
        tree.pointerMoved(to: d)
        c.expect(tree.isDragging, "then it starts")
        c.expect(!m.targeted, "a destination for another type is not targeted")
        tree.pointerMoved(to: b)
        c.expect(m.targeted, "a matching destination is told the drag is over it")
        _ = tree.render(background: .black)
        c.expect(!tree.damage.isEmpty, "the preview follows the pointer")
        _ = tree.pointerUp(at: b)
        c.expectEqual(m.dropped, ["track-a"], "the drop delivers the payload")
        c.expectClose(m.y, b.x - pf.minX, tolerance: 0.001, "in the destination's own coordinates")
        c.expect(!m.targeted && !tree.isDragging, "and ends the drag")
        c.expect(m.ints.isEmpty, "the other destination got nothing")
        _ = tree.render(background: .black)
    },

    Check("ui.motion.screen") { c in
        guard let tree = try uiPortScreenTree("motion", root: c.root) else { c.fail("no motion screen"); return }
        _ = tree.render(background: .black)
        c.expect(tree.elementTree.contains("#spectrum"), "the demo shows the spectrum")
        c.expect(tree.click(text: "Queue"), "tabs are clickable")
        tree.tick(1)
        _ = tree.render(background: .black)
    },
]
