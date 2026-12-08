import Observation
import PolymerBase
import PolymerPlatform
import PolymerText
import PolymerRender
import PolymerUI
import PolymerApp
import PolymerDesign
import PolymerChecks

@MainActor
let toolScreenNames = sampleScreenNames + ["design"] + designScreenNames + uiPortScreenNames

/// `polymer zoom <in.png> <out.png> x y width height factor`: crop and enlarge (nearest neighbour), for inspecting pixels.
func zoomCommand(_ a: [String]) throws {
    guard a.count == 7, let x = Int(a[2]), let y = Int(a[3]), let w = Int(a[4]), let h = Int(a[5]), let f = Int(a[6]) else {
        print("usage: polymer zoom <in.png> <out.png> x y width height factor")
        Platform.process.exit(2)
    }
    let src = try PNG.decode(try Platform.files.read(a[0]))
    var out = Bitmap(width: w * f, height: h * f)
    for oy in 0..<h * f {
        for ox in 0..<w * f {
            let sx = min(src.width - 1, x + ox / f), sy = min(src.height - 1, y + oy / f)
            let s = (sy * src.width + sx) * 4, o = (oy * w * f + ox) * 4
            for c in 0..<4 { out.pixels[o + c] = src.pixels[s + c] }
        }
    }
    try Platform.files.write(PNG.encode(out), to: a[1])
}

@MainActor
@Observable
private final class DesignShowcaseModel {
    var themeIndex = 0
    var notificationsOn = true
    var volume = 0.65
    var query = "Polymer"
    var status = "Ready"
    var selectedMode = "Grid"

    var activeTheme: Theme {
        switch themeIndex % 3 {
        case 0: .pgr
        case 1: .dark
        default: .light
        }
    }

    func cycleTheme() {
        themeIndex = (themeIndex + 1) % 3
        status = "Theme: \(activeTheme.name)"
    }
}

private struct DesignShowcaseView: View {
    let model: DesignShowcaseModel
    let font: Font

    var body: some View {
        let theme = model.activeTheme
        let commands = [
            Command(id: "theme.cycle", title: "Cycle Theme", category: "View", shortcut: KeyShortcut("cmd+t")) {
                model.cycleTheme()
            },
            Command(id: "status.reset", title: "Reset Status", category: "View") {
                model.status = "Reset"
            },
        ]
        VStack(alignment: .leading, spacing: theme.spacing.md) {
            HStack(spacing: theme.spacing.sm) {
                Text("Workspace")
                    .accessibilityIdentifier("workspace.title")
                PolymerBadge(theme.name, tone: .accent)
                Spacer()
                Text(model.status)
                    .foregroundStyle(theme.colors.textSecondary)
            }
            HairlineDivider()
            PolymerPanel {
                VStack(alignment: .leading, spacing: theme.spacing.sm) {
                    PolymerTextField("Search", text: Binding(get: { model.query }, set: { model.query = $0 }))
                        .accessibilityIdentifier("workspace.search")
                    HStack(spacing: theme.spacing.md) {
                        PolymerToggle("Notifications", isOn: Binding(get: { model.notificationsOn }, set: { model.notificationsOn = $0 }))
                            .layoutPriority(1)
                        Spacer()
                        PolymerSegmentedControl(
                            options: [("Grid", "Grid"), ("List", "List"), ("Compact", "Compact")],
                            selection: Binding(get: { model.selectedMode }, set: { model.selectedMode = $0 })
                        )
                        .layoutPriority(1)
                    }
                    PolymerSlider(value: Binding(get: { model.volume }, set: { model.volume = $0 }), in: 0...1, width: 220)
                    PolymerProgressBar(value: model.volume, label: "Level", showsPercentage: true)
                    HStack(spacing: theme.spacing.sm) {
                        Button("Cycle Theme") { model.cycleTheme() }
                            .buttonStyle(.polymerPrimary)
                        Button("Reset") { model.status = "Reset" }
                            .buttonStyle(.polymerSecondary)
                    }
                }
            }
            .accessibilityIdentifier("workspace.panel")
            .contextMenu {
                PolymerContextMenu(commands: commands)
            }
        }
        .padding(theme.spacing.md)
        .frame(width: 480, height: 340, alignment: .topLeading)
        .background(theme.colors.background)
        .font(font)
        .theme(theme)
    }
}

@MainActor
private func buildDesignScreen(root: String, scale: Double) throws -> ViewTree {
    let face = try TextReference.font(root: root, "Geist-Regular.otf")
    let model = DesignShowcaseModel()
    var env = EnvironmentValues()
    env.displayScale = scale
    return ViewTree(DesignShowcaseView(model: model, font: Font(face, size: 13)), environment: env)
}

/// A sample screen as a live tree, after the input steps have been applied in order.
@MainActor
func screenTree(_ name: String, scale: Double, steps: [(option: String, value: String)]) throws -> ViewTree {
    let tree: ViewTree
    if name == "design" {
        tree = try buildDesignScreen(root: ".", scale: scale)
    } else if let sample = try sampleTree(name, root: ".", scale: scale) {
        tree = sample
    } else if let demo = try designScreenTree(name, root: ".", scale: scale) {
        tree = demo
    } else if let demo = try uiPortScreenTree(name, root: ".", scale: scale) {
        tree = demo
    } else {
        print("Unknown screen \"\(name)\". Available: \(toolScreenNames.joined(separator: ", "))")
        Platform.process.exit(2)
    }
    for step in steps {
        do { try tree.apply(HeadlessStep(step.option, step.value), inspect: "polymer tree \(name)") } catch {
            print(error.message)
            Platform.process.exit(error.status)
        }
    }
    tree.update()
    return tree
}
