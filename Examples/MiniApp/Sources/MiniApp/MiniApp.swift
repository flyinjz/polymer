// A whole Polymer app: a counter and a list. The same source on every OS.
//   swift run --package-path Examples/MiniApp MiniApp                       opens the window
//   swift run --package-path Examples/MiniApp MiniApp --headless-render a.png
//   swift run --package-path Examples/MiniApp MiniApp --list-screens
//   swift run --package-path Examples/MiniApp MiniApp --screen filled --size 320x240 --scale 2 --headless-render b.png
//   swift run --package-path Examples/MiniApp MiniApp --screen filled --click Add --tree
//   swift run --package-path Examples/MiniApp MiniApp --self-test tally
import Polymer

@MainActor
@Observable
final class Tally {
    var count = 0
    var entries: [String] = []

    func add() {
        count += 1
        entries.append("Entry \(count)")
    }
}

@main
struct MiniApp: PolymerApplication {
    let tally = Tally()
    let font: Font

    init() {
        font = Font(Self.face("GeistMono-Regular.otf"), size: 13)
    }

    var windowConfig: WindowConfig {
        WindowConfig(id: "mini", title: "MiniApp", initialSize: Size(width: 320, height: 240))
    }

    func makeBody() -> some View { TallyView(tally: tally, font: font) }

    /// Named states for headless renders and trees (`--screen <name>`).
    func registerScreens(in screens: ScreenRegistry) {
        let font = font
        screens.register(name: "filled", description: "Three entries", defaultSize: windowConfig.initialSize) {
            let tally = Tally()
            for _ in 0..<3 { tally.add() }
            return TallyView(tally: tally, font: font)
        }
    }

    /// App checks (`--self-test tally`).
    var selfTests: [AppSelfTest] {
        [AppSelfTest("tally", description: "Add counts and lists entries") {
            let tally = Tally()
            tally.add(); tally.add()
            return tally.count == 2 && tally.entries == ["Entry 1", "Entry 2"] ? [] : ["got \(tally.count) \(tally.entries)"]
        }]
    }

}

/// The counter and its list; a view so it redraws when the tally changes.
struct TallyView: View {
    let tally: Tally
    let font: Font

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Count \(tally.count)")
            Button(action: { tally.add() }) {
                Text("Add").padding(horizontal: 12, vertical: 6).border(Color(white: 1, opacity: 0.14))
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tally.entries, id: \.self) { Text($0).foregroundStyle(Color(white: 0.6)) }
                }
            }
        }
        .font(font)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension MiniApp {
    /// Polymer has no bundled default font yet, so the example reads one of the repository's fixtures.
    static func face(_ name: String) -> FontFace {
        for dir in ["Tests/Fixtures/Fonts", "../../Tests/Fixtures/Fonts"] {
            if let bytes = try? Platform.files.read(Path.join(dir, name)), let face = try? FontFace(data: bytes) {
                return face
            }
        }
        Platform.process.writeStandardError("MiniApp: cannot find \(name). Run from the repository root or from Examples/MiniApp.\n")
        Platform.process.exit(1)
    }
}
