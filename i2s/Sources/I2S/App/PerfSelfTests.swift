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
        // The default look: the playing cover's blurred backdrop under the glass panes.
        // `I2S_PERF_LOOK=<n>` measures another look of the gallery, whole.
        let look = Platform.process.environment("I2S_PERF_LOOK").flatMap { Int($0) }.map { AppTheme.presets[$0] } ?? AppTheme()
        let settings = AppSettings(), customize = CustomizeStore()
        if let style = look.style {
            style.apply(to: &settings.data)
            IconTheme.shared.apply(settings.data)
            customize.setTokens { style.apply(to: &$0) }
        }
        let themes = ThemeManager(theme: look)
        themes.coverSource = { BackdropArtwork.fixtureCover($0) }
        themes.ingestNow(key: "rec:0")
        let tree = ViewTree(MainWindow(player: p, browser: browser, fonts: fonts, customize: customize, themes: themes, settings: settings), environment: env)
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        var top = ""
        func time(_ label: String, _ n: Int, _ step: (Int) -> Void) -> Int {
            let b0 = tree.bodyEvaluations
            var upd = Duration.zero, total = Duration.zero
            var damaged = 0, blits = 0
            tree.bodyLog = []
            for i in 0..<n {
                step(i)
                let t0 = Platform.clock.uptime
                tree.update()
                let t1 = Platform.clock.uptime
                _ = tree.render(background: Theme.i2s.colors.background)
                let t2 = Platform.clock.uptime
                upd += t1 - t0; total += t2 - t0
                damaged += tree.damage.reduce(0) { $0 + $1.width * $1.height }
                blits += tree.scrollBlits.count
            }
            var counts: [String: Int] = [:]
            for name in tree.bodyLog ?? [] { counts[name, default: 0] += 1 }
            tree.bodyLog = nil
            let bodies = (tree.bodyEvaluations - b0) / n
            Platform.process.writeStandardError("perf \(label): \(bodies) bodies, update \(Format.decimal(ms(upd) / Double(n), places: 2)) ms, frame \(Format.decimal(ms(total) / Double(n), places: 2)) ms, damage \(damaged / n / 1000) kpx (\(damaged / n * 100 / (2480 * 1560))%), \(blits) blits\n")
            top = counts.sorted { $0.value > $1.value }.prefix(6).map { "\($0.value) \($0.key.prefix(60))" }.joined(separator: ", ")
            return bodies
        }
        _ = time("first frame", 1) { _ in }
        if Platform.process.environment("I2S_PERF_ITEMS") != nil, let list = tree.displayList {
            let at = PixelRect(x: 1400, y: 1000, width: 1, height: 1)
            for (k, item) in list.items.enumerated() where item.bounds.x <= at.x && item.bounds.y <= at.y && item.bounds.x + item.bounds.width > at.x && item.bounds.y + item.bounds.height > at.y {
                Platform.process.writeStandardError("item \(k) \(item.bounds) clips \(item.clipPaths.count) \(String(describing: item.operation).prefix(160))\n")
            }
        }
        let tick = time("position tick", 20) { i in p.seek(2 + Double(i + 1) * 0.1) }
        _ = time("second tick", 20) { i in p.seek(5 + Double(i + 1)) }
        let mid = Point(x: 700, y: 500)
        if let n = Platform.process.environment("I2S_PERF_LOOP"), let k = Int(n) {
            if Platform.process.environment("I2S_PERF_RESIZE") != nil {
                _ = time("loop resize", k) { i in tree.proposedSize = ProposedViewSize(Size(width: 1240 - Double(i % 2), height: 780)) }
            } else if Platform.process.environment("I2S_PERF_HOVER") != nil {
                _ = time("loop hover", k) { i in tree.pointerMoved(to: Point(x: 700, y: 400 + Double(i % 2) * 21)) }
            } else {
                _ = time("loop scroll", k) { i in _ = tree.scroll(at: mid, dy: i % 40 < 20 ? 21 : -21) }
            }
        }
        _ = time("scroll 21pt", 20) { _ in _ = tree.scroll(at: mid, dy: 21) }
        let hover = time("hover row", 20) { i in tree.pointerMoved(to: Point(x: 700, y: 400 + Double(i % 2) * 21)) }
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
        _ = time("volume drag", 20) { i in p.setVolume(0.5 + Double(i % 10) * 0.05) }
        _ = time("filter typing", 6) { i in browser.filter = String("strand".prefix(i + 1)) }
        _ = time("filter clear", 1) { _ in browser.filter = "" }
        _ = time("page albums", 1) { _ in browser.open(.albums) }
        _ = time("page all", 1) { _ in browser.open(.all) }
        _ = time("resize 1px", 10) { i in tree.proposedSize = ProposedViewSize(Size(width: 1240 - Double(i % 2), height: 780)) }
        _ = time("resize back", 1) { _ in tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780)) }
        _ = time("pointer idle", 10) { i in tree.pointerMoved(to: Point(x: 30, y: 300 + Double(i % 2))) }
        // A selection change runs the table and the changed rows; playing also the views showing the song.
        if select > 12 { problems.append("a row click re-evaluated \(select) view bodies; only the table and the rows that changed should (\(selectTop))") }
        if play > 40 { problems.append("a row double-click re-evaluated \(play) view bodies (limit 40; 55 before the table): \(top)") }
        if hover > 4 { problems.append("moving between rows re-evaluated \(hover) view bodies; only the two rows should") }
        if tick > 6 { problems.append("a position tick re-evaluated \(tick) view bodies; only the seek bar and time labels should") }
        return problems
    }
}
