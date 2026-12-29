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
