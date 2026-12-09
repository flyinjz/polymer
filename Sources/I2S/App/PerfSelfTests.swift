import Polymer

/// Frame costs of the main window, headless: what a position tick, a scroll, a hover and row
/// clicks cost to evaluate, lay out and draw. Prints times; fails when a change re-evaluates
/// more views than show it.
enum PerfSelfTests {
    @MainActor static func main(fonts: UIFonts) -> [String] {
        var problems: [String] = []
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let p = Player.preview(library: library, current: 0, position: 2, playing: true)
        let browser = Browser(library: library)
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(MainWindow(player: p, browser: browser, fonts: fonts), environment: env)
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        var top = ""
        func time(_ label: String, _ n: Int, _ step: (Int) -> Void) -> Int {
            let b0 = tree.bodyEvaluations
            var upd = Duration.zero, total = Duration.zero
            tree.bodyLog = []
            for i in 0..<n {
                step(i)
                let t0 = Platform.clock.uptime
                tree.update()
                let t1 = Platform.clock.uptime
                _ = tree.render(background: Theme.i2s.colors.background)
                let t2 = Platform.clock.uptime
                upd += t1 - t0; total += t2 - t0
            }
            var counts: [String: Int] = [:]
            for name in tree.bodyLog ?? [] { counts[name, default: 0] += 1 }
            tree.bodyLog = nil
            let bodies = (tree.bodyEvaluations - b0) / n
            Platform.process.writeStandardError("perf \(label): \(bodies) bodies, update \(Format.decimal(ms(upd) / Double(n), places: 2)) ms, frame \(Format.decimal(ms(total) / Double(n), places: 2)) ms\n")
            top = counts.sorted { $0.value > $1.value }.prefix(6).map { "\($0.value) \($0.key.prefix(60))" }.joined(separator: ", ")
            return bodies
        }
        _ = time("first frame", 1) { _ in }
        let tick = time("position tick", 20) { i in p.seek(2 + Double(i + 1) * 0.1) }
        _ = time("second tick", 20) { i in p.seek(5 + Double(i + 1)) }
        let mid = Point(x: 700, y: 500)
        _ = time("scroll 21pt", 20) { _ in _ = tree.scroll(at: mid, dy: 21) }
        _ = time("hover row", 20) { i in tree.pointerMoved(to: Point(x: 700, y: 400 + Double(i % 2) * 21)) }
        let rows = browser.rows
        let titles = (0..<5).compactMap { tree.point(ofText: rows[22 + $0].title) }
        let select = time("click row", titles.count) { i in _ = tree.click(at: titles[i]) }
        let selectTop = top
        if titles.count != 5 || browser.selection != [rows[26].id] {
            problems.append("clicking rows did not select them (\(titles.count) found, \(browser.selection.count) selected)")
        }
        let play = time("double-click row", titles.count) { i in _ = tree.click(at: titles[i], count: 2) }
        if p.current?.id != rows[26].id {
            problems.append("double-clicking rows did not play them (current \(p.current?.title ?? "none"))")
        }
        // A selection change runs the table and the changed rows; playing also the views showing the song.
        if select > 12 { problems.append("a row click re-evaluated \(select) view bodies; only the table and the rows that changed should (\(selectTop))") }
        if play > 40 { problems.append("a row double-click re-evaluated \(play) view bodies (limit 40; 55 before the table): \(top)") }
        if tick > 6 { problems.append("a position tick re-evaluated \(tick) view bodies; only the seek bar and time labels should") }
        return problems
    }
}
