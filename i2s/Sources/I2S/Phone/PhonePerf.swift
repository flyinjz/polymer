import Polymer

/// Frame costs of the iPhone app, headless at 3x on an iPhone's 393x852: the first frame, a
/// position tick, scrolling the library, raising Now Playing (its spring, frame by frame), a
/// lyrics line changing, and putting Now Playing away. Prints times to standard error; fails
/// when a position tick re-evaluates much more than the bar and the times that show it.
@MainActor
enum PhonePerf {
    static func run(fonts: UIFonts) -> [String] {
        var problems: [String] = []
        let made = PhoneScreens.make(fonts: fonts)
        let player = made.player
        var env = EnvironmentValues()
        env.displayScale = 3
        let tree = ViewTree(made.view, environment: env)
        tree.proposedSize = ProposedViewSize(PhoneScreens.size)
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        let pixels = 393.0 * 3 * 852 * 3
        @discardableResult
        func time(_ label: String, _ n: Int, _ step: (Int) -> Void) -> (bodies: Int, worst: Double) {
            let b0 = tree.bodyEvaluations
            var total = Duration.zero, upd = Duration.zero, worst = 0.0, damaged = 0.0
            for i in 0..<n {
                step(i)
                let t0 = Platform.clock.uptime
                tree.update()
                upd += Platform.clock.uptime - t0
                _ = tree.render(background: .black)
                let d = Platform.clock.uptime - t0
                total += d; worst = max(worst, ms(d))
                damaged += Double(tree.damage.reduce(0) { $0 + $1.width * $1.height })
            }
            let bodies = (tree.bodyEvaluations - b0) / max(1, n)
            let avg = ms(total) / Double(max(1, n))
            Platform.process.writeStandardError("phone \(label): \(bodies) bodies, update \(Format.decimal(ms(upd) / Double(max(1, n)), places: 2)) ms, frame \(Format.decimal(avg, places: 2)) ms, worst \(Format.decimal(worst, places: 2)) ms, damage \(Int(damaged / Double(max(1, n)) * 100 / pixels))%\n")
            return (bodies, worst)
        }
        time("first frame", 1) { _ in }
        time("second frame", 1) { _ in }
        let tick = time("position tick", 20) { i in player.seek(47.4 + Double(i + 1) * 0.25) }
        if tick.bodies > 12 { problems.append("a position tick re-evaluates \(tick.bodies) views (at most 12: the bar, the times, the lyrics)") }
        let mid = Point(x: 196, y: 420)
        time("scroll library 30pt", 30) { _ in _ = tree.scroll(at: mid, dy: 30) }
        time("scroll back", 30) { _ in _ = tree.scroll(at: mid, dy: -30) }
        guard tree.click(id: "phone-mini-player") else { return problems + ["the mini player does not open Now Playing"] }
        time("open Now Playing (spring, 120 Hz)", 60) { _ in _ = tree.tick(1.0 / 120) }
        if tree.point(ofID: "phone-np-play") == nil { problems.append("Now Playing did not open") }
        time("Now Playing tick", 20) { i in player.seek(60 + Double(i + 1) * 0.25) }
        guard tree.click(id: "phone-np-lyrics") else { return problems + ["no lyrics button"] }
        time("to lyrics (120 Hz)", 40) { _ in _ = tree.tick(1.0 / 120) }
        time("lyric line changes", 8) { i in player.seek(66.5 + Double(i) * 6.5); player.lyrics.sync(position: player.position); _ = tree.tick(1.0 / 120) }
        guard tree.click(id: "phone-np-close") else { return problems + ["no close button"] }
        time("close Now Playing (120 Hz)", 60) { _ in _ = tree.tick(1.0 / 120) }
        if tree.point(ofID: "phone-np-play") != nil { problems.append("Now Playing did not close") }
        return problems
    }
}

/// The phone's gestures, driven headless as a finger would: a swipe from the left edge takes a
/// page back, a sideways swipe on the mini player skips, and on Now Playing's cover too.
@MainActor
enum PhoneGestures {
    static func run(fonts: UIFonts) -> [String] {
        var p: [String] = []
        let key = PhoneShowcase.library().albums.first?.key ?? ""
        let made = PhoneScreens.make(PhoneStart(route: .album(key)), fonts: fonts)
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(made.view, environment: env)
        tree.proposedSize = ProposedViewSize(PhoneScreens.size)
        tree.update()
        func settle() { for _ in 0..<90 { _ = tree.tick(1.0 / 60) }; tree.update() }
        func swipe(_ from: Point, _ dx: Double, _ dy: Double = 0) {
            _ = tree.pointerDown(at: from)
            for k in 1...10 { tree.pointerMoved(to: Point(x: from.x + dx * Double(k) / 10, y: from.y + dy * Double(k) / 10)); _ = tree.tick(1.0 / 60) }
            _ = tree.pointerUp(at: Point(x: from.x + dx, y: from.y + dy))
            settle()
        }
        // A short pull from the edge springs back; a long one goes back.
        swipe(Point(x: 8, y: 400), 60)
        if tree.point(ofID: "phone-play") == nil && tree.point(ofText: "Play") == nil { p.append("a short edge swipe left the album") }
        swipe(Point(x: 8, y: 400), 220)
        if tree.point(ofID: "phone-edge-back") != nil { p.append("a long edge swipe did not go back") }
        // The mini player: left plays the next song.
        let player = made.player, first = player.current?.id
        if let mini = tree.point(ofID: "phone-mini-player") {
            swipe(Point(x: mini.x - 40, y: mini.y), -120)
            if player.current?.id == first { p.append("swiping the mini player left did not skip") }
        } else { p.append("no mini player") }
        // Now Playing: the cover, swiped right, goes back a song.
        let before = player.current?.id
        _ = tree.click(id: "phone-mini-player"); settle()
        if let cover = tree.point(ofID: "phone-np-cover") {
            swipe(cover, 140)
            if player.current?.id == before { p.append("swiping the cover right did not go back a song") }
            if tree.point(ofID: "phone-np-play") == nil { p.append("swiping the cover sideways put Now Playing away") }
        } else { p.append("no cover on Now Playing") }
        // On the lyrics a finger scrolls them and leaves Now Playing up.
        _ = tree.click(id: "phone-np-lyrics"); settle()
        if let pane = tree.point(ofID: "phone-np-lyrics-pane") {
            let touch = TouchTracker()
            touch.handle(.began, at: pane, time: 0, tree: tree)
            for k in 1...10 { touch.handle(.moved, at: Point(x: pane.x, y: pane.y - Double(k) * 18), time: Double(k) / 60, tree: tree) }
            touch.handle(.ended, at: Point(x: pane.x, y: pane.y - 180), time: 11.0 / 60, tree: tree)
            settle()
            if tree.point(ofID: "phone-np-play") == nil { p.append("a finger on the lyrics put Now Playing away") }
        } else { p.append("no lyrics pane") }
        return p
    }
}

/// Up next by finger: a row swiped left leaves the list, a vertical finger on a row scrolls
/// and removes nothing, a grip dragged down two rows moves its song two places.
@MainActor
enum PhoneQueueGestures {
    static func run(fonts: UIFonts) -> [String] {
        var p: [String] = []
        let made = PhoneScreens.make(PhoneStart(nowPlaying: true, mode: .queue), fonts: fonts)
        let player = made.player
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(made.view, environment: env)
        tree.proposedSize = ProposedViewSize(PhoneScreens.size)
        tree.update()
        let touch = TouchTracker()
        func settle() { for _ in 0..<60 { _ = tree.tick(1.0 / 60) }; tree.update() }
        func finger(_ from: Point, _ dx: Double, _ dy: Double) {
            touch.handle(.began, at: from, time: 0, tree: tree)
            for k in 1...10 { touch.handle(.moved, at: Point(x: from.x + dx * Double(k) / 10, y: from.y + dy * Double(k) / 10), time: Double(k) / 60, tree: tree) }
            touch.handle(.ended, at: Point(x: from.x + dx, y: from.y + dy), time: 0.5, tree: tree)
            settle()
        }
        let titles = { player.upNext.prefix(4).map(\.title) }
        let start = titles()

        guard let row = tree.point(ofID: "phone-queue-row-1") else { return ["no Up next rows"] }
        finger(row, 0, -90)
        if titles() != start { p.append("a vertical finger on a row changed Up next: \(titles())") }
        guard let row1 = tree.point(ofID: "phone-queue-row-1") else { return p + ["rows gone after scrolling"] }
        finger(row1, -220, 4)
        if player.upNext.contains(where: { $0.title == start[1] }) { p.append("a row swiped left stayed: \(titles())") }
        let now = titles()
        // Back to the top of the list, so the first row's grip is in view.
        if let any = tree.point(ofID: "phone-queue-row-3") { finger(any, 0, 200) }
        if let grip = tree.point(ofID: "phone-queue-grip-0") {
            touch.handle(.began, at: grip, time: 0, tree: tree)
            let mode = touch.mode
            touch.handle(.cancelled, at: grip, time: 0, tree: tree)
            if mode != .dragging { p.append("the grip does not take the finger (\(mode))") }
            finger(grip, 0, 120)
            if titles().firstIndex(of: now[0]) != 2 { p.append("the grip did not move the song down two rows: \(titles())") }
        } else { p.append("no grip") }
        return p
    }
}
