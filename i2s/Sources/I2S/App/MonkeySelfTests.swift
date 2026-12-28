// Random input on every registered screen: clicks, drags, keys, scrolls, resizes and animation
// frames in an order nobody would write a test for. It passes when nothing traps and every frame
// still draws. The seed makes a run repeatable (`I2S_MONKEY_SEED`, `I2S_MONKEY_STEPS`, and
// `I2S_MONKEY_SCREEN` for one screen); each action goes to stderr before it runs, so the last
// line of a crashed run names what caused it.
import Polymer

enum MonkeySelfTests {
    static let parts = 6

    @MainActor static func all(screens: @escaping @MainActor () -> ScreenRegistry) -> [AppSelfTest] {
        (0..<parts).map { part in
            AppSelfTest("monkey-\(part)", description: "Random input on every \(parts)th screen, from number \(part): nothing crashes") {
                run(screens(), part: part)
            }
        }
    }

    private struct Dice {
        var state: UInt64
        mutating func roll(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(1, n)))
        }
        mutating func pick<T>(_ list: [T]) -> T { list[roll(list.count)] }
    }

    private static let keys = ["up", "down", "left", "right", "return", "escape", "tab", "shift+tab", "space", "delete", "home", "end",
                               "pageup", "pagedown", "shift+down", "shift+up", "cmd+a", "cmd+z", "cmd+shift+z", "cmd+c", "cmd+v", "cmd+x",
                               "alt+left", "alt+delete", "a", "9", "-", ".", "é", "\u{1F3B5}"]

    @MainActor static func run(_ registry: ScreenRegistry, part: Int) -> [String] {
        let env = Platform.process
        let seed = env.environment("I2S_MONKEY_SEED").flatMap { UInt64($0) } ?? 1
        let steps = env.environment("I2S_MONKEY_STEPS").flatMap { Int($0) } ?? 60
        let only = env.environment("I2S_MONKEY_SCREEN")
        var problems: [String] = []
        for (k, screen) in registry.allScreens.enumerated() where only.map({ $0 == screen.name }) ?? (k % parts == part) {
            var dice = Dice(state: seed &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(k))
            func log(_ what: String) { env.writeStandardError("\(screen.name): \(what)\n") }
            log("open")
            var size = screen.defaultSize
            let tree = screen.makeTree(size, 1)
            func point() -> Point { Point(x: Double(dice.roll(Int(size.width) + 1)), y: Double(dice.roll(Int(size.height) + 1))) }
            _ = tree.render()
            for step in 0..<steps {
                switch dice.roll(20) {
                case 0..<8:
                    let p = point(), n = dice.roll(5) == 0 ? 2 : 1, m: EventModifiers = dice.pick([[], [], [], .shift, .command, .option])
                    log("click \(p) x\(n) \(m)")
                    _ = tree.click(at: p, modifiers: m, count: n)
                case 8, 9:
                    let p = point()
                    log("right click \(p)")
                    _ = tree.rightClick(at: p)
                case 10, 11, 12:
                    let a = point(), b = point(), stop = dice.roll(4) == 0
                    log("drag \(a) to \(b)")
                    _ = tree.pointerDown(at: a)
                    for i in 1...4 {
                        tree.pointerMoved(to: Point(x: a.x + (b.x - a.x) * Double(i) / 4, y: a.y + (b.y - a.y) * Double(i) / 4))
                        tree.update()
                    }
                    if stop { tree.pointerExited() }
                    _ = tree.pointerUp(at: b)
                case 13, 14:
                    let p = point(), dy = Double(dice.roll(2400) - 1200)
                    log("scroll \(p) by \(dy)")
                    _ = tree.scroll(at: p, dx: Double(dice.roll(200) - 100), dy: dy)
                case 15:
                    let p = point()
                    log("hover \(p)")
                    tree.pointerMoved(to: p)
                case 16, 17:
                    let key = dice.pick(keys)
                    log("key \(key)")
                    _ = tree.key(key)
                case 18:
                    size = dice.pick([screen.defaultSize, Size(width: 480, height: 320), Size(width: 1900, height: 1100),
                                      Size(width: 760, height: 1200), Size(width: 90, height: 60)])
                    log("resize \(size)")
                    tree.proposedSize = ProposedViewSize(size)
                default:
                    log("escape")
                    tree.dismissAllContextMenus()
                    _ = tree.key("escape")
                }
                tree.update()
                if dice.roll(3) == 0 { for _ in 0..<dice.roll(6) { _ = tree.tick(1.0 / 60) } }
                if step % 6 == 5 { _ = tree.render() }
            }
            log("last frame")
            let last = tree.render()
            if last.width <= 0 || last.height <= 0 { problems.append("\(screen.name): the last frame is empty") }
        }
        return problems
    }
}
