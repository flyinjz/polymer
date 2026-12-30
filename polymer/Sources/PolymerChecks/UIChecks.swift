import PolymerBase
import PolymerPlatform
import PolymerText
import PolymerRender
import PolymerUI

// MARK: Sample screens (also used by `polymer render` and `polymer tree`)

/// A static sample screen.
public struct SampleAlbumsView: View {
    let mono: Font, sans: Font
    public init(mono: Font, sans: Font) { self.mono = mono; self.sans = sans }

    let albums = [("Album One", "Artist A", "12 tracks"), ("Second Record", "Artist B", "9 tracks"),
                  ("Third Volume", "Artist C", "14 tracks")]

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Albums").font(sans)
                Spacer()
                Text("3 of 48").font(mono).foregroundStyle(Color(white: 0.6))
            }
            .padding(horizontal: 16, vertical: 12)
            Divider()
            ForEach(albums.indices) { i in
                HStack(spacing: 12) {
                    Rectangle().foregroundStyle(Color(white: 0.22)).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(albums[i].0).font(sans)
                        Text(albums[i].1).font(mono).foregroundStyle(Color(white: 0.6))
                    }
                    Spacer()
                    Text(albums[i].2).font(mono).foregroundStyle(Color(white: 0.6))
                }
                .padding(horizontal: 16, vertical: 8)
            }
        }
        .frame(width: 360)
        .background(Color(white: 0.063))
        .border(Color(white: 1, opacity: 0.14))
    }
}

@MainActor
public func sampleAlbums(root: String) throws -> SampleAlbumsView {
    SampleAlbumsView(mono: Font(try TextReference.font(root: root, "GeistMono-Regular.otf"), size: 11),
                     sans: Font(try TextReference.font(root: root, "Geist-Regular.otf"), size: 13))
}

/// State for the counter sample: an observable object shared by several views.
@Observable
public final class CounterModel {
    public var count = 0
    public var title = "Counter"
    public var unrelated = 0
    public init() {}
}

struct TitleLabel: View {
    let model: CounterModel
    var body: some View { Text(model.title) }
}

struct CountLabel: View {
    let model: CounterModel
    var body: some View { Text("Count \(model.count)").foregroundStyle(Color(white: 0.6)) }
}

/// A row with state of its own.
struct StepRow: View {
    @State private var steps = 0
    var body: some View {
        HStack(spacing: 12) {
            Text("Steps \(steps)")
            Button("Step") { steps += 1 }
        }
    }
}

/// A small interactive sample: an observable model, a view with its own state, two buttons.
public struct SampleCounterView: View {
    let model: CounterModel
    let font: Font
    public init(model: CounterModel, font: Font) { self.model = model; self.font = font }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TitleLabel(model: model)
            CountLabel(model: model)
            Button(action: { model.count += 1 }) {
                Text("Add").padding(horizontal: 12, vertical: 6).border(Color(white: 1, opacity: 0.14))
            }
            StepRow()
        }
        .font(font)
        .padding(16)
        .frame(width: 240, alignment: .leading)
        .background(Color(white: 0.063))
    }
}

@MainActor
public func sampleCounter(root: String, model: CounterModel = CounterModel()) throws -> SampleCounterView {
    SampleCounterView(model: model, font: Font(try TextReference.font(root: root, "Geist-Regular.otf"), size: 13))
}

struct TrackRow: View {
    let index: Int
    @State private var picked = false
    var body: some View {
        Button(action: { picked.toggle() }) {
            Text(picked ? "Track \(index + 1) (picked)" : "Track \(index + 1)")
                .padding(horizontal: 16, vertical: 6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A list longer than its window: a header over a scroll view of forty rows.
public struct SampleListView: View {
    let font: Font
    public init(font: Font) { self.font = font }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Tracks").padding(horizontal: 16, vertical: 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<40) { TrackRow(index: $0) }
                }
            }
        }
        .font(font)
        .frame(width: 240, height: 200)
        .background(Color(white: 0.063))
    }
}

@MainActor
public func sampleList(root: String) throws -> SampleListView {
    SampleListView(font: Font(try TextReference.font(root: root, "Geist-Regular.otf"), size: 13))
}

/// A long list in a lazy stack: only the rows in view are built.
public struct SampleLibraryView: View {
    let font: Font, title: String, count: Int
    public init(font: Font, title: String = "Library", count: Int = 20_000) {
        self.font = font; self.title = title; self.count = count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).padding(horizontal: 16, vertical: 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<count) { TrackRow(index: $0) }
                }
            }
        }
        .font(font)
        .frame(width: 240, height: 200)
        .background(Color(white: 0.063))
    }
}

@MainActor
public func sampleLibrary(root: String, title: String = "Library", count: Int = 20_000) throws -> SampleLibraryView {
    SampleLibraryView(font: Font(try TextReference.font(root: root, "Geist-Regular.otf"), size: 13), title: title, count: count)
}

/// The sample screens by name, as live trees.
@MainActor
public func sampleTree(_ name: String, root: String, scale: Double = 1) throws -> ViewTree? {
    var e = EnvironmentValues()
    e.displayScale = scale
    switch name {
    case "sample", "albums": return ViewTree(try sampleAlbums(root: root), environment: e)
    case "counter": return ViewTree(try sampleCounter(root: root), environment: e)
    case "list": return ViewTree(try sampleList(root: root), environment: e)
    case "library": return ViewTree(try sampleLibrary(root: root), environment: e)
    default: return nil
    }
}
public let sampleScreenNames = ["albums", "counter", "list", "library"]

// MARK: Views used by the identity checks

@Observable
final class ListModel {
    var items = ["a", "b", "c"]
    var flag = true
    var epoch = 0
}

struct ItemRow: View {
    let name: String
    @State private var taps = 0
    var body: some View {
        Button("\(name) \(taps)") { taps += 1 }
    }
}

struct ListScreen: View {
    let model: ListModel
    let font: Font
    var body: some View {
        VStack(alignment: .leading) {
            ForEach(model.items, id: \.self) { ItemRow(name: $0) }
            if model.flag { ItemRow(name: "branch") } else { ItemRow(name: "branch") }
            ItemRow(name: "keyed").id(model.epoch)
        }
        .font(font)
    }
}

// MARK: Views used by the pointer check

/// Shows its state in text so a check can read it from the element tree.
struct ProbeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Text(configuration.isPressed ? "down" : "up")
        }
    }
}

@Observable
final class PointerModel {
    var presses = 0
    var hovering = false
}

struct PointerScreen: View {
    let model: PointerModel
    let font: Font
    var body: some View {
        VStack(alignment: .leading) {
            Button("Go") { model.presses += 1 }.buttonStyle(ProbeButtonStyle())
            Text(model.hovering ? "Hover on" : "Hover off").padding(8).onHover { model.hovering = $0 }
        }
        .font(font)
        .frame(width: 200, height: 200, alignment: .topLeading)
    }
}

// MARK: Views used by the disabled check

/// Reads `isEnabled` from the environment, as SwiftUI styles do.
struct EnabledProbeStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Text(isEnabled ? "enabled" : "disabled")
        }
    }
}

@Observable
final class DisabledModel {
    var locked = false
    var saves = 0
    var outerTaps = 0
}

struct DisabledScreen: View {
    let model: DisabledModel
    let font: Font
    var body: some View {
        VStack(alignment: .leading) {
            Button("Save") { model.saves += 1 }.buttonStyle(EnabledProbeStyle()).disabled(model.locked)
            Button("Other") {}
        }
        .padding(8)
        .onTapGesture { model.outerTaps += 1 }
        .font(font)
    }
}

struct InertOverlayScreen: View {
    let model: DisabledModel
    let font: Font
    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Button { model.saves += 1 } label: { Color.black.frame(width: 100, height: 20) }
                ScrollView { Color.black.frame(width: 100, height: 400) }.frame(width: 100, height: 80)
                Button { model.saves += 1 } label: { Color.black.frame(width: 100, height: 20) }
            }
            Canvas { g, size in g.fill(Path(rect: Rect(x: 0, y: 0, width: size.width, height: 1)), with: .color(.white)) }
                .frame(width: 100, height: 120)
                .allowsHitTesting(false)
            Color.white.frame(width: 100, height: 20).allowsHitTesting(false)
                .onTapGesture { model.outerTaps += 1 }
                .offset(x: 0, y: 100)
        }
        .font(font)
    }
}

struct PointerStyleScreen: View {
    let font: Font
    @State private var text = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.black.frame(width: 50, height: 20).pointerStyle(.link)
                Color.black.frame(width: 50, height: 20)
            }
            .pointerStyle(.grabIdle)
            Color.black.frame(width: 100, height: 20).gesture(DragGesture(minimumDistance: 1)).pointerStyle(.columnResize)
            TextField("Name", text: $text).frame(width: 100, height: 20)
            Color.black.frame(width: 100, height: 20)
        }
        .font(font)
    }
}

// MARK: Views used by the focus check

enum FocusField: Hashable { case name, notes }

@Observable
final class FocusModel {
    var presses = 0
    var log: [String] = []
}

struct FocusScreen: View {
    let model: FocusModel
    let font: Font
    @FocusState private var field: FocusField?
    @State private var showNotes = true
    var body: some View {
        VStack(alignment: .leading) {
            Text("Field \(field.map { "\($0)" } ?? "none")")
            Button("Add") { model.presses += 1 }
            Text("Name").padding(4).focusable().focused($field, equals: .name)
            if showNotes { Text("Notes").padding(4).focusable().focused($field, equals: .notes) }
            Button("Focus notes") { field = .notes }
            Button("Hide notes") { showNotes = false }
        }
        .onKeyPress(.downArrow) { model.log.append("down"); return .handled }
        .font(font)
    }
}

struct LazyListScreen: View {
    let model: ListModel
    let font: Font
    var body: some View {
        LazyVStack(alignment: .leading) { ForEach(model.items, id: \.self) { ItemRow(name: $0) } }.font(font)
    }
}

struct FieldEditor: View {
    @Binding var value: Int
    var body: some View { Button("Raise") { value += 10 } }
}

struct BindingScreen: View {
    @State private var value = 1
    @Environment(\.lineLimit) private var limit
    var body: some View {
        VStack {
            Text("Value \(value) limit \(limit ?? 0)")
            FieldEditor(value: $value)
        }
    }
}

@Observable
final class EquatableModel {
    var count = 0
    var title = "First"
    var other = 0
    var font: Font
    var limit: Int? = nil
    init(font: Font) { self.font = font }
}

/// Equatable with nothing but plain values: synthesised `==`.
struct EqualRow: View, Equatable {
    let title: String
    var body: some View { Text(title) }
}

/// Equatable and reads the environment: runs again when the environment changes.
struct EnvRow: View, Equatable {
    let title: String
    @Environment(\.lineLimit) private var limit
    nonisolated static func == (a: EnvRow, b: EnvRow) -> Bool { a.title == b.title }
    var body: some View { Text("\(title) \(limit ?? 0)") }
}

/// Equatable and observes a model: runs again when what it read changes.
struct ObservingRow: View, Equatable {
    let model: EquatableModel
    nonisolated let modelID: ObjectIdentifier
    init(model: EquatableModel) { self.model = model; self.modelID = ObjectIdentifier(model) }
    nonisolated static func == (a: ObservingRow, b: ObservingRow) -> Bool { a.modelID == b.modelID }
    var body: some View { Text("Other \(model.other)") }
}

/// Not Equatable: runs whenever its parent does.
struct PlainRow: View {
    let title: String
    var body: some View { Text(title) }
}

struct EquatableScreen: View {
    let model: EquatableModel
    var body: some View {
        VStack(spacing: 0) {
            Text("Count \(model.count)")
            EqualRow(title: "Same")
            EqualRow(title: model.title)
            EnvRow(title: "Env")
            PlainRow(title: "Plain")
            ObservingRow(model: model)
        }
        .font(model.font)
        .lineLimit(model.limit)
    }
}

@Observable
final class AnimModel {
    var shown = false
    var shifted = false
    var tag = 0
}

@Observable
final class TintModel {
    var lit = false
}

/// A fill, a border and a text whose colours follow `lit` under `.animation(_:value:)`.
struct TintScreen: View {
    let model: TintModel
    let font: Font
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color(white: model.lit ? 1 : 0).frame(width: 20, height: 20)
            Text("I").foregroundStyle(model.lit ? Color(red: 1, green: 0, blue: 0) : Color(red: 0, green: 0, blue: 1))
            Color.clear.frame(width: 20, height: 20).border(model.lit ? Color(red: 0, green: 1, blue: 0) : .clear)
        }
        .animation(.linear(duration: 0.2), value: model.lit)
        .font(font)
        .frame(width: 40, height: 80, alignment: .topLeading)
    }
}

struct AnimScreen: View {
    let model: AnimModel
    let font: Font
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .opacity(model.shown ? 1 : 0)
            Rectangle()
                .foregroundStyle(Color(red: 1, green: 0, blue: 0))
                .frame(width: 10, height: 10)
                .offset(x: model.shifted ? 40 : 0, y: 0)
                .animation(.linear(duration: 0.4), value: model.shifted)
        }
        .font(font)
        .frame(width: 80, height: 40, alignment: .topLeading)
        .background(Color.black)
    }
}

@Observable
final class ChangeModel {
    var count = 0
    var log: [String] = []
}

struct ChangeScreen: View {
    let model: ChangeModel
    let font: Font
    var body: some View {
        VStack(alignment: .leading) {
            Button("Inc") { model.count += 1 }
                .accessibilityIdentifier("inc-button")
            Text("Count \(model.count)")
                .accessibilityIdentifier("count-label")
        }
        .onChange(of: model.count, initial: true) { old, new in
            model.log.append("\(old)->\(new)")
        }
        .font(font)
    }
}

@MainActor let uiChecks: [Check] = [
    Check("ui.layout") { c in
        var r = ImageRenderer(content: try sampleAlbums(root: c.root))
        let tree = r.elementTree
        let lines = tree.split(separator: "\n")
        c.expect(lines.first?.hasPrefix("SampleAlbumsView (0, 0, 360x") == true, "the view itself is the root element: \(lines.first ?? "")")
        c.expect(lines.dropFirst().first?.hasPrefix("  Color (0, 0, 360x") == true, "the background comes first (drawing order)")
        c.expect(lines.contains { $0.hasPrefix("  VStack (0, 0, 360x") }, "its stack fills 360 points")
        c.expect(lines.last?.hasPrefix("  Border (0, 0, 360x") == true, "the border comes last")
        c.expect(tree.contains("Text (16, 12, ") && tree.contains("\"Albums\""), "title at the padding inset")
        c.expect(tree.contains("Divider (0, "), "divider spans the width")
        c.expect(lines.contains { $0.contains("Rectangle (16, ") && $0.contains("40x40") }, "artwork is 40x40 at the inset")
        // Deterministic: the same tree twice.
        c.expectEqual(r.elementTree, tree, "element tree is stable")
        r.scale = 2
        let bmp = r.bitmap
        c.expect(bmp.width == 720, "2x image is 720 pixels wide, got \(bmp.width)")
        try Platform.files.createDirectory(Path.join(c.outputDirectory, "ui"))
        try Platform.files.write(PNG.encode(bmp), to: Path.join(c.outputDirectory, "ui/sample-albums@2x.png"))
        try Platform.files.write(tree, to: Path.join(c.outputDirectory, "ui/sample-albums.txt"))
        c.note("sample screen and element tree in \(c.outputDirectory)/ui")
    },
    Check("ui.stack-distribution") { c in
        var r = ImageRenderer(content: HStack(spacing: 10) {
            Rectangle().frame(width: 50)
            Rectangle()
            Rectangle()
        })
        r.proposedSize = ProposedViewSize(width: 300, height: 20)
        let tree = r.elementTree
        // 300 - 2 gaps - 50 fixed = 230, split evenly between the flexible two.
        c.expect(tree.contains("Rectangle (60, 0, 115x20)") && tree.contains("Rectangle (185, 0, 115x20)"),
                 "flexible children share the rest:\n\(tree)")
    },
    Check("ui.text-between-scales") { c in
        // Snapped frames lose part of a pixel at 125 % or 150 %: labels with room for them stay whole and on one line.
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 11.5)
        let labels = ["Play", "Shuffle All", "Library", "Add Folder…", "3 hr 36 min", "FLAC"]
        let letters = labels.reduce(0) { $0 + TextLayout.lines($1, font: font.face, pixelSize: font.size)[0].glyphs.count }
        for percent in stride(from: 100, through: 300, by: 5) {
            var e = EnvironmentValues()
            e.displayScale = Double(percent) / 100
            let tree = ViewTree(VStack(alignment: .trailing, spacing: 3.3) {
                HStack(spacing: 5.7) { ForEach(labels, id: \.self) { Text($0).padding(horizontal: 7, vertical: 2.3) } }
            }.padding(4.1).font(font), environment: e)
            _ = tree.render()
            let drawn = (tree.displayList?.items ?? []).reduce(0) { n, k in if case .glyphs(let g) = k.operation { n + g.glyphs.count } else { n } }
            c.expectEqual(drawn, letters, "letters drawn at \(percent) %")
        }
    },
    Check("ui.state") { c in
        let model = CounterModel()
        let tree = ViewTree(try sampleCounter(root: c.root, model: model))
        c.expect(tree.elementTree.contains("\"Count 0\""), "starts at 0:\n\(tree.elementTree)")
        c.expectEqual(tree.bodyEvaluations, 4, "one evaluation per view with a body")

        // An observable property: only the view that reads it runs again.
        c.expect(tree.click(text: "Add"), "the Add button handles a click")
        c.expect(tree.needsUpdate, "a change the tree depends on asks for an update")
        c.expect(tree.update(), "update reports the change")
        c.expect(tree.elementTree.contains("\"Count 1\""), "count shown after the click")
        c.expectEqual(tree.bodyEvaluations, 5, "only CountLabel was evaluated again")

        // A property no view reads costs nothing.
        model.unrelated += 1
        c.expect(!tree.needsUpdate && !tree.update(), "an unread property does not invalidate anything")
        c.expectEqual(tree.bodyEvaluations, 5, "no evaluation for an unread property")

        // @State: kept between updates, and private to its view.
        c.expect(tree.click(text: "Step") && tree.click(text: "Step"), "the Step button handles clicks")
        c.expect(tree.elementTree.contains("\"Steps 2\""), "state counts two clicks")
        c.expectEqual(tree.bodyEvaluations, 7, "only StepRow was evaluated, once per click")

        // Several changes before an update are one evaluation.
        model.count += 1; model.count += 1; model.count += 1
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 8, "three changes, one evaluation")
        c.expect(tree.elementTree.contains("\"Count 4\""), "all three changes shown")

        // A change elsewhere leaves a view's state alone.
        model.title = "Renamed"
        tree.update()
        c.expect(tree.elementTree.contains("\"Renamed\"") && tree.elementTree.contains("\"Steps 2\""), "title changed, steps kept")
        c.expectEqual(tree.bodyEvaluations, 9, "only TitleLabel was evaluated")

        // Evaluating everything again (a new root value) keeps state and leaves no stale dependencies behind.
        for _ in 0..<3 { tree.setRoot(try sampleCounter(root: c.root, model: model)); tree.update() }
        c.expectEqual(tree.bodyEvaluations, 21, "three full evaluations of four views")
        c.expect(tree.elementTree.contains("\"Steps 2\""), "state survives a new root value")
        model.count += 1
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 22, "one change still means one evaluation")

        // Layout follows the new text.
        let before = tree.elementTree
        model.title = "A much longer title than before"
        tree.update()
        c.expect(tree.elementTree != before, "layout updated after a change")
        try Platform.files.createDirectory(Path.join(c.outputDirectory, "ui"))
        try Platform.files.write(PNG.encode(tree.render()), to: Path.join(c.outputDirectory, "ui/sample-counter.png"))
    },
    Check("ui.equatable") { c in
        let face = try TextReference.font(root: c.root, "Geist-Regular.otf")
        let model = EquatableModel(font: Font(face, size: 13))
        let tree = ViewTree(EquatableScreen(model: model))
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 6, "every view once at first")

        // The parent runs again: equal Equatable views keep their bodies; a plain view runs.
        model.count += 1
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 8, "only the screen and the plain row ran")
        c.expect(tree.elementTree.contains("\"Count 1\""), "the parent's own text changed")

        // A changed value runs that view only.
        model.title = "Second"
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 11, "the screen, the plain row and the one row whose value changed")
        c.expect(tree.elementTree.contains("\"Second\"") && tree.elementTree.contains("\"Same\""), "new title shown, the other row kept")

        // A new font from above reaches the text inside skipped views; only a view reading @Environment runs.
        model.font = Font(face, size: 20)
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 14, "the screen, the plain row and the row that reads the environment")
        // A view reading @Environment sees the new value.
        model.limit = 2
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 17, "a changed environment value runs the view that reads it")
        c.expect(tree.elementTree.contains("\"Env 2\""), "the environment reader shows the new value:\n\(tree.elementTree)")

        // A view invalidated by its own dependencies runs once, even when its parent runs too.
        model.other += 1
        model.count += 1
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 20, "the observing row ran once, with the screen and the plain row")
        c.expect(tree.elementTree.contains("\"Other 1\""), "the observing row shows its new value")

        // Same result as building it all from scratch: frames, text and pixels.
        let fresh = EquatableModel(font: Font(face, size: 20))
        fresh.count = 2; fresh.title = "Second"; fresh.other = 1; fresh.limit = 2
        let rebuilt = ViewTree(EquatableScreen(model: fresh))
        c.expectEqual(tree.elementTree, rebuilt.elementTree, "skipped views look as if built anew")
        c.expect(tree.render() == rebuilt.render(), "and draw the same pixels")

        // Nothing changed: nothing runs.
        tree.setRoot(EquatableScreen(model: model))
        tree.update()
        c.expectEqual(tree.bodyEvaluations, 22, "a new equal root value: the screen and the plain row only")
    },
    Check("ui.identity") { c in
        let model = ListModel()
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let tree = ViewTree(ListScreen(model: model, font: font))
        c.expect(tree.click(text: "b 0"), "row b handles a click")
        c.expect(tree.elementTree.contains("\"b 1\""), "row b counted the click")

        // ForEach: state follows the element's id through reordering and removal.
        model.items = ["c", "b", "a"]
        tree.update()
        let reordered = tree.elementTree
        c.expect(reordered.contains("\"b 1\"") && reordered.contains("\"a 0\"") && reordered.contains("\"c 0\""), "state follows ids:\n\(reordered)")
        let order = reordered.split(separator: "\n").filter { $0.contains("Text") }.prefix(3).map { String($0.split(separator: "\"")[1]) }
        c.expectEqual(order, ["c 0", "b 1", "a 0"], "rows are in the new order")
        model.items = ["c", "a"]
        tree.update()
        model.items = ["c", "a", "b"]
        tree.update()
        c.expect(tree.elementTree.contains("\"b 0\""), "a removed element comes back with fresh state")

        // if/else: each branch has its own state.
        c.expect(tree.click(text: "branch 0"), "branch row handles a click")
        c.expect(tree.elementTree.contains("\"branch 1\""), "branch row counted")
        model.flag = false
        tree.update()
        c.expect(tree.elementTree.contains("\"branch 0\""), "the other branch starts fresh")

        // .id: a new id rebuilds the view.
        c.expect(tree.click(text: "keyed 0"), "keyed row handles a click")
        c.expect(tree.elementTree.contains("\"keyed 1\""), "keyed row counted")
        model.epoch += 1
        tree.update()
        c.expect(tree.elementTree.contains("\"keyed 0\""), "a new id resets state")

        // @Binding writes through to the owner's @State; @Environment reads the value at the view's place.
        let b = ViewTree(BindingScreen().font(font).lineLimit(3))
        c.expect(b.elementTree.contains("\"Value 1 limit 3\""), "binding screen starts:\n\(b.elementTree)")
        c.expect(b.click(text: "Raise"), "the child button handles a click")
        c.expect(b.elementTree.contains("\"Value 11 limit 3\""), "the binding changed the owner's state")
    },
    Check("ui.input") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        var presses = 0, taps = 0
        let tree = ViewTree(VStack(spacing: 20) {
            Button(action: { presses += 1 }) { Text("Press").padding(20) }
            Text("Tap").onTapGesture { taps += 1 }
        }.padding(10).font(font))
        tree.update()
        // The button's padding is part of the button; the stack's padding and the gap are not.
        c.expect(tree.click(at: Point(x: 14, y: 14)), "a click on the label's padding presses the button")
        c.expectEqual(presses, 1, "button action ran once")
        c.expect(!tree.click(at: Point(x: 2, y: 2)), "a click on empty space does nothing")
        c.expect(tree.click(text: "Tap"), "a tap handler runs when its text is clicked")
        c.expectEqual(taps, 1, "tap action ran once")
        c.expect(!tree.click(text: "Missing"), "clicking text that is not there reports false")
    },
    Check("ui.scroll") { c in
        let tree = ViewTree(try sampleList(root: c.root))
        // The y position of the element line that contains `text`: "Text (16, 44, ...".
        @MainActor func y(_ text: String) -> Double? {
            guard let line = tree.elementTree.split(separator: "\n").first(where: { $0.contains("\"\(text)\"") }) else { return nil }
            let parts = line.split(separator: ",")
            return parts.count > 1 ? Double(parts[1].drop(while: { $0 == " " })) : nil
        }
        let first = tree.elementTree
        c.expect(first.contains("ScrollView (0, ") && first.contains("offset 0,0"), "scroll view starts at the top:\n\(first.prefix(400))")
        let evaluations = tree.bodyEvaluations
        guard let y1 = y("Track 1"), let y11 = y("Track 11") else { c.fail("rows are missing from the element tree"); return }
        let row = (y11 - y1) / 10
        c.expect(row > 20, "rows are laid out one under another (\(row) points apart)")
        c.expect(!tree.click(text: "Track 30"), "a row outside the window can't be clicked")
        let before = tree.render()

        // Scrolling moves the content without evaluating or laying out anything.
        c.expect(tree.scroll(at: Point(x: 120, y: 120), dy: row * 10), "the list scrolls")
        c.expect(!tree.needsUpdate, "scrolling needs no update")
        c.expectEqual(tree.bodyEvaluations, evaluations, "scrolling evaluates no body")
        c.expectEqual(y("Track 11"), y1, "row 11 is now where row 1 was")
        c.expect(tree.render() != before, "the image changed")
        c.expect(tree.click(text: "Track 12"), "a row scrolled into view can be clicked")
        c.expect(tree.elementTree.contains("\"Track 12 (picked)\""), "the clicked row changed")
        c.expectEqual(tree.bodyEvaluations, evaluations + 1, "only the clicked row was evaluated")

        // Limits, and where scrolling applies.
        c.expect(tree.scroll(at: Point(x: 120, y: 120), dy: 100_000), "scrolls to the end")
        c.expect(!tree.scroll(at: Point(x: 120, y: 120), dy: 10), "stops at the end")
        c.expect(tree.elementTree.contains("\"Track 40\""), "the last row exists")
        c.expect((y("Track 40") ?? 0) < 200, "the last row is inside the window at the end")
        c.expect(!tree.scroll(at: Point(x: 120, y: 10), dy: 10), "the header does not scroll")
        try Platform.files.createDirectory(Path.join(c.outputDirectory, "ui"))
        try Platform.files.write(PNG.encode(tree.render()), to: Path.join(c.outputDirectory, "ui/sample-list-end.png"))
    },
    Check("ui.lazy") { c in
        // The same forty rows draw identically in a lazy stack and in a plain one, scrolled or not.
        let plain = ViewTree(try sampleList(root: c.root))
        let lazy40 = ViewTree(try sampleLibrary(root: c.root, title: "Tracks", count: 40))
        c.expect(lazy40.render() == plain.render(), "a lazy stack draws like a plain one at the top")
        for (dy, at) in [(290.0, "the middle"), (100_000.0, "the end")] {
            plain.scroll(at: Point(x: 120, y: 120), dy: dy)
            lazy40.scroll(at: Point(x: 120, y: 120), dy: dy)
            c.expect(lazy40.render() == plain.render(), "a lazy stack draws like a plain one at \(at)")
        }

        let tree = ViewTree(try sampleLibrary(root: c.root))
        @MainActor func y(_ text: String) -> Double? {
            guard let line = tree.elementTree.split(separator: "\n").first(where: { $0.contains("\"\(text)\"") }) else { return nil }
            let parts = line.split(separator: ",")
            return parts.count > 1 ? Double(parts[1].drop(while: { $0 == " " })) : nil
        }
        let first = tree.elementTree
        let start = tree.bodyEvaluations
        c.expect(start < 20, "only the rows in view are built (\(start) bodies evaluated for 20,000 rows)")
        c.expect(first.contains("of 20000"), "the lazy stack knows all 20,000 rows:\n\(first.prefix(600))")
        c.expect(first.contains("\"Track 1\"") && !first.contains("\"Track 20\""), "the element tree lists only rows in view")
        guard let y1 = y("Track 1"), let y2 = y("Track 2") else { c.fail("rows are missing from the element tree"); return }
        let row = y2 - y1
        c.expect(first.contains("content 240x\(Int(row * 20_000))"), "content length is every row's length:\n\(first.prefix(600))")

        // Scrolling builds only the rows that come into view.
        c.expect(tree.scroll(at: Point(x: 120, y: 120), dy: row * 10), "the list scrolls")
        c.expect(tree.needsUpdate, "rows coming into view need an update")
        c.expectEqual(y("Track 11"), y1, "row 11 is now where row 1 was")
        let scrolled = tree.bodyEvaluations
        c.expect(scrolled - start <= 10, "scrolling ten rows builds about ten rows (\(scrolled - start))")
        c.expect(tree.scroll(at: Point(x: 120, y: 120), dy: 1), "the list scrolls by a point")
        c.expect(!tree.needsUpdate, "a scroll that brings no other row into view needs no update")
        c.expect(tree.click(text: "Track 12"), "a row scrolled into view can be clicked")
        c.expect(tree.elementTree.contains("\"Track 12 (picked)\""), "the clicked row changed")

        // State survives scrolling away and back.
        tree.scroll(at: Point(x: 120, y: 120), dy: -100_000)
        c.expect(!tree.elementTree.contains("Track 12"), "row 12 left the view")
        tree.scroll(at: Point(x: 120, y: 120), dy: row * 10)
        c.expect(tree.elementTree.contains("\"Track 12 (picked)\""), "row 12 kept its state")

        // The end, without building what lies between.
        let beforeEnd = tree.bodyEvaluations
        c.expect(tree.scroll(at: Point(x: 120, y: 120), dy: 1_000_000), "scrolls to the end")
        c.expect(tree.elementTree.contains("\"Track 20000\""), "the last row is built")
        c.expect((y("Track 20000") ?? 1000) < 200, "the last row is inside the window at the end")
        c.expect(tree.bodyEvaluations - beforeEnd <= 10, "jumping to the end builds only the rows there (\(tree.bodyEvaluations - beforeEnd))")
        c.expect(!tree.scroll(at: Point(x: 120, y: 120), dy: 10), "stops at the end")
        try Platform.files.createDirectory(Path.join(c.outputDirectory, "ui"))
        try Platform.files.write(PNG.encode(tree.render()), to: Path.join(c.outputDirectory, "ui/sample-library-end.png"))

        // Identity: state follows an element when the data changes; removed elements go.
        let model = ListModel()
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let ids = ViewTree(LazyListScreen(model: model, font: font))
        c.expect(ids.click(text: "b 0"), "an element of a lazy ForEach can be clicked")
        model.items = ["c", "b"]
        let after = ids.elementTree
        c.expect(after.contains("\"b 1\"") && after.contains("\"c 0\"") && !after.contains("\"a "), "state follows the element:\n\(after)")
    },
    Check("ui.focus") { c in
        let model = FocusModel()
        let tree = ViewTree(FocusScreen(model: model, font: Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)))
        @MainActor func focused() -> String { tree.focusedElement ?? "nothing" }
        c.expect(!tree.elementTree.contains("focused") && tree.elementTree.contains("\"Field none\""), "nothing has focus at first")

        // Tab, buttons and keys that travel outward.
        c.expect(tree.key("tab"), "Tab moves focus")
        c.expect(focused().hasPrefix("Button") && tree.elementTree.contains("focused"), "the first button has focus: \(focused())")
        c.expect(tree.key("space") && tree.key("return"), "Space and Return press the focused button")
        c.expectEqual(model.presses, 2, "button presses")
        c.expect(tree.key("tab"), "Tab again")
        c.expect(focused().contains("\"Name\""), "the focusable text has focus: \(focused())")
        c.expect(tree.elementTree.contains("\"Field name\""), "@FocusState follows focus moved by Tab")
        c.expect(tree.key("down"), "an arrow key reaches the stack's handler")
        c.expectEqual(model.log, ["down"], "keys go from the focused view outward")
        // interceptKeyPress: asked before a focused text field, which would take ↑ itself.
        let caught = FocusModel()
        let field = ViewTree(VStack { TextField("Search", text: .constant("ab")).frame(width: 160).accessibilityIdentifier("f") }
            .interceptKeyPress(keys: [.upArrow]) { _ in caught.log.append("up"); return .handled }
            .onKeyPress(keys: [.upArrow]) { _ in caught.log.append("bubbled"); return .handled }
            .font(Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)))
        field.proposedSize = ProposedViewSize(Size(width: 200, height: 40))
        c.expect(field.click(id: "f") && (field.focusedElement ?? "").contains("TextField"), "a click focuses the field: \(field.focusedElement ?? "nothing")")
        c.expect(field.key("up"), "↑ over a focused text field is handled")
        c.expectEqual(caught.log, ["up"], "the interceptor ran before the field, once")
        c.expect(!tree.key("x"), "a key nothing handles reports false")
        c.expect(tree.key("shift+tab"), "Shift-Tab moves back")
        c.expect(focused().hasPrefix("Button"), "back on the first button: \(focused())")
        c.expect(tree.elementTree.contains("\"Field none\""), "@FocusState is cleared when focus leaves its views")

        // @FocusState moves focus; clicks focus focusable views but not buttons.
        c.expect(tree.click(text: "Focus notes"), "the button runs")
        c.expect(focused().contains("\"Notes\""), "setting @FocusState moved focus: \(focused())")
        c.expect(tree.elementTree.contains("\"Field notes\""), "the screen shows the new focus")
        c.expect(tree.click(text: "Name"), "a click on a focusable view focuses it")
        c.expect(focused().contains("\"Name\""), "the clicked view has focus: \(focused())")
        for _ in 0..<4 { tree.key("tab") }
        c.expect(focused().contains("\"Add\""), "Tab wraps around to the first view: \(focused())")

        // Focus leaves a view that leaves the tree.
        tree.click(text: "Focus notes")
        c.expect(tree.click(text: "Hide notes"), "the notes view is removed")
        c.expectEqual(tree.focusedElement, nil, "nothing has focus once the focused view is gone")
        c.expect(tree.elementTree.contains("\"Field none\""), "@FocusState is cleared with it")
    },
    Check("ui.pointer") { c in
        let model = PointerModel()
        let tree = ViewTree(PointerScreen(model: model, font: Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)))
        let first = tree.elementTree
        c.expect(first.contains("\"up\"") && !first.contains("StyledButtonBody"), "a styled button starts up, and the style's own view stays out of the tree:\n\(first)")
        guard let go = tree.point(ofText: "Go") else { c.fail("the button is missing"); return }
        let far = Point(x: 190, y: 190)

        // Pressed while held over the button; the action runs on release over it.
        let before = tree.bodyEvaluations
        tree.pointerDown(at: go)
        c.expect(tree.elementTree.contains("\"down\""), "the style sees the button pressed")
        c.expectEqual(tree.bodyEvaluations - before, 1, "pressing evaluates only the style's body")
        c.expectEqual(model.presses, 0, "nothing runs on the way down")
        tree.pointerMoved(to: far)
        c.expect(tree.elementTree.contains("\"up\""), "moving off the held button shows it up")
        tree.pointerMoved(to: go)
        c.expect(tree.elementTree.contains("\"down\""), "moving back shows it pressed again")
        c.expect(tree.pointerUp(at: go), "releasing over the button runs it")
        c.expectEqual(model.presses, 1, "one press")
        c.expect(tree.elementTree.contains("\"up\""), "released")
        tree.pointerDown(at: go)
        c.expect(!tree.pointerUp(at: far), "releasing elsewhere runs nothing")
        c.expectEqual(model.presses, 1, "still one press")
        c.expect(tree.click(text: "Go"), "a click presses a styled button")
        c.expect(tree.key("tab") && tree.key("space"), "a styled button works from the keyboard")
        c.expectEqual(model.presses, 3, "presses from click and keyboard")

        // Hover.
        guard let hover = tree.point(ofText: "Hover off") else { c.fail("the hover text is missing"); return }
        tree.pointerMoved(to: Point(x: hover.x, y: hover.y - 7))
        c.expect(model.hovering, "entering the view's frame (its padding included) starts hover")
        c.expect(tree.elementTree.contains("\"Hover on\""), "the screen shows it")
        tree.pointerMoved(to: far)
        c.expect(!model.hovering, "leaving ends hover")
        tree.pointerMoved(to: hover)
        tree.pointerExited()
        c.expect(!model.hovering, "the pointer leaving the window ends hover")
    },
    Check("ui.disabled") { c in
        let model = DisabledModel()
        let tree = ViewTree(DisabledScreen(model: model, font: Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)))
        c.expect(tree.elementTree.contains("\"enabled\""), "a style reads isEnabled from the environment")
        c.expect(tree.click(text: "Save"), "an enabled button runs")
        c.expect(tree.key("tab"), "Tab focuses it")
        model.locked = true
        let t = tree.elementTree
        c.expect(t.contains("\"disabled\"") && t.contains(") disabled"), "the style and the element tree show it disabled:\n\(t)")
        c.expectEqual(tree.focusedElement, nil, "a button that becomes disabled gives up focus")
        c.expect(!tree.click(text: "Save"), "a disabled button does not run")
        c.expectEqual(model.saves, 1, "one save")
        c.expectEqual(model.outerTaps, 0, "the press does not pass to the tap handler around it")
        c.expect(tree.key("tab"), "Tab moves on")
        c.expect(tree.focusedElement?.contains("\"Other\"") == true, "Tab skips the disabled button: \(tree.focusedElement ?? "nothing")")
        model.locked = false
        c.expect(tree.elementTree.contains("\"enabled\""), "enabled again")
        c.expect(tree.click(text: "Save"), "and it runs")
        c.expectEqual(model.saves, 2, "two saves")
    },
    Check("ui.spacer-yields") { c in
        // A text beside a spacer keeps its full width while it fits; the spacer takes the rest.
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        @MainActor func textWidth(_ width: Double?) -> Double? {
            let tree = ViewTree(HStack(spacing: 4) { Spacer(minLength: 0); Text("Quality") }.font(font).frame(width: width))
            guard let line = tree.elementTree.split(separator: "\n").first(where: { $0.contains("Text (") }),
                  let size = line.split(separator: " ").first(where: { $0.contains("x") && $0.hasSuffix(")") }) else { return nil }
            return Double(size.split(separator: "x")[0])
        }
        guard let full = textWidth(400) else { c.fail("no text in the tree"); return }
        c.expectEqual(textWidth(full + 6), full, "a text that just fits beside a spacer is not cut")
        c.expect((textWidth(full - 10) ?? full) < full, "one that does not fit still is")
    },
    Check("ui.fixed-size") { c in
        // A wrapping text beside something that fills the height keeps all its lines.
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let words = "A long note under a setting, which has to keep every one of its lines to be read."
        @MainActor func height(fixed: Bool) -> Double? {
            let tree = ViewTree(VStack(spacing: 0) {
                if fixed { Text(words).fixedSize(horizontal: false, vertical: true) } else { Text(words) }
                Rectangle().frame(maxHeight: .infinity)
            }.font(font).frame(width: 120, height: 60))
            guard let line = tree.elementTree.split(separator: "\n").first(where: { $0.contains("Text (") }),
                  let size = line.split(separator: " ").first(where: { $0.contains("x") && $0.hasSuffix(")") }) else { return nil }
            return Double(size.split(separator: "x")[1].dropLast())
        }
        guard let cut = height(fixed: false), let whole = height(fixed: true) else { c.fail("no text in the tree"); return }
        c.expect(cut <= 60, "without it the text is cut to the room it has (\(cut))")
        c.expect(whole > 60, "with it every line stays (\(whole))")
    },
    Check("ui.hit-testing-off") { c in
        // A drawing laid over other views with `.allowsHitTesting(false)` is not in their way.
        let model = DisabledModel()
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let tree = ViewTree(InertOverlayScreen(model: model, font: font))
        c.expect(tree.click(at: Point(x: 50, y: 10)), "a button under an inert canvas runs")
        c.expectEqual(model.saves, 1, "one press")
        c.expect(tree.scroll(at: Point(x: 50, y: 60), dy: 20), "a scroll view under it scrolls")
        c.expect(tree.click(at: Point(x: 50, y: 110)), "an inert drawing inside a tap handler still clicks the handler")
        c.expectEqual(model.outerTaps, 1, "one tap")
        c.expectEqual(model.saves, 1, "and not the button behind the handler")
    },
    Check("ui.pointer-style") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let tree = ViewTree(PointerStyleScreen(font: font))
        c.expectEqual(tree.pointerStyle, .default, "no pointer, the ordinary shape")
        tree.pointerMoved(to: Point(x: 20, y: 10))
        c.expectEqual(tree.pointerStyle, .link, "the innermost style wins")
        tree.pointerMoved(to: Point(x: 80, y: 10))
        c.expectEqual(tree.pointerStyle, .grabIdle, "else the one around it")
        tree.pointerMoved(to: Point(x: 50, y: 50))
        c.expectEqual(tree.pointerStyle, .horizontalText, "an insertion bar over a text field")
        tree.pointerMoved(to: Point(x: 50, y: 70))
        c.expectEqual(tree.pointerStyle, .default)
        tree.pointerDown(at: Point(x: 50, y: 30))
        tree.pointerMoved(to: Point(x: 50, y: 75))
        c.expectEqual(tree.pointerStyle, .columnResize, "a drag keeps the shape it began with")
        tree.pointerUp(at: Point(x: 50, y: 75))
        c.expectEqual(tree.pointerStyle, .default, "until it ends")
    },
    Check("ui.text-size-zero") { c in
        // A view squeezed to nothing gives its text a font of size 0: nothing to show, and no crash.
        let face = try TextReference.font(root: c.root, "Geist-Regular.otf")
        for height in [0.0, 20] {
            let tree = ViewTree(Text("a b").font(Font(face, size: 0)).frame(width: 0, height: height))
            tree.proposedSize = ProposedViewSize(Size(width: 10, height: 10))
            tree.update()
            c.expect(tree.size.width.isFinite && tree.size.height.isFinite, "size \(tree.size)")
        }
    },
    Check("ui.text-wrapping") { c in
        let face = try TextReference.font(root: c.root, "Geist-Regular.otf")
        let text = "The quick brown fox jumps over the lazy dog and keeps running"
        let one = TextLayout.lines(text, font: face, pixelSize: 13)
        c.expectEqual(one.count, 1, "no width, one line")
        let wrapped = TextLayout.lines(text, font: face, pixelSize: 13, maxWidth: 120)
        c.expect(wrapped.count > 2, "wraps at 120: \(wrapped.count) lines")
        c.expect(wrapped.allSatisfy { $0.width <= 120 }, "no line is wider than the limit")
        c.expectEqual(wrapped.reduce(0) { $0 + $1.glyphs.count }, text.unicodeScalars.count - (wrapped.count - 1),
                      "every character is kept except the space at each break")
        let limited = TextLayout.lines(text, font: face, pixelSize: 13, maxWidth: 120, lineLimit: 2)
        c.expectEqual(limited.count, 2, "line limit respected")
        c.expect(limited[1].truncated && limited[1].width <= 120, "the last line is cut with an ellipsis inside the width")
        c.expectEqual(limited[1].glyphs.last?.glyph, face.glyph(for: "\u{2026}"), "ellipsis glyph at the end")
        c.expectEqual(TextLayout.lines("one\ntwo\n", font: face, pixelSize: 13).count, 3, "explicit line breaks, with an empty last line")
        let long = TextLayout.lines("Incomprehensibilities", font: face, pixelSize: 13, maxWidth: 40)
        c.expect(long.count > 1 && long.allSatisfy { $0.width <= 40 }, "a word wider than the line breaks between characters")
        c.expectEqual(TextLayout.lines("well-known fact", font: face, pixelSize: 13, maxWidth: 40).first?.glyphs.count, 5,
                      "a line may break after a hyphen")

        // In a view: the text takes the lines it needs, and they are evenly spaced.
        let font = Font(face, size: 13)
        var r = ImageRenderer(content: Text(text).font(font).frame(width: 120).background(Color(white: 0.063)))
        let tree = r.elementTree
        let single = ImageRenderer(content: Text("x").font(font)).elementTree
        // Height from an element line: "Text (0, 0, 120x85) ...".
        func height(_ line: String) -> Int {
            guard let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")") else { return 0 }
            return Int(line[line.index(after: open)..<close].split(separator: "x").last ?? "") ?? 0
        }
        c.expectEqual(height(String(tree.split(separator: "\n")[0])), height(single) * wrapped.count, "height is lines times line height:\n\(tree)")
        r.scale = 2
        try Platform.files.createDirectory(Path.join(c.outputDirectory, "ui"))
        try Platform.files.write(PNG.encode(r.bitmap), to: Path.join(c.outputDirectory, "ui/text-wrapping@2x.png"))
        let centred = ImageRenderer(content: Text(text).font(font).lineLimit(2).multilineTextAlignment(.center).frame(width: 120))
        c.expectEqual(height(String(centred.elementTree.split(separator: "\n")[0])), height(single) * 2, "lineLimit(2) gives two lines")

        // Offered less height than its lines need, text keeps the lines that fit and cuts the last.
        let lh = Double(height(single))
        func textLine(_ tree: String) -> String { tree.split(separator: "\n").first { $0.contains("Text (") }.map(String.init) ?? "" }
        var short = ImageRenderer(content: Text(text).font(font).frame(width: 120, height: lh * 2.5))
        c.expectEqual(height(textLine(short.elementTree)), Int(lh) * 2, "two and a half lines of height give two lines:\n\(short.elementTree)")
        short.scale = 2
        var limited2 = ImageRenderer(content: Text(text).font(font).lineLimit(2).frame(width: 120, height: lh * 2.5))
        limited2.scale = 2
        let cut = short.bitmap
        c.expect(cut == limited2.bitmap, "cut to the height, the text draws as with lineLimit(2): ellipsis on the last line")
        let tiny = ImageRenderer(content: Text(text).font(font).frame(width: 120, height: lh / 2))
        c.expectEqual(height(textLine(tiny.elementTree)), Int(lh), "less than a line of height still shows one line")
        let roomy = ImageRenderer(content: Text(text).font(font).frame(width: 120, height: lh * 20))
        c.expectEqual(height(textLine(roomy.elementTree)), Int(lh) * wrapped.count, "enough height: every line")
        let both = ImageRenderer(content: Text(text).font(font).lineLimit(1).frame(width: 120, height: lh * 3))
        c.expectEqual(height(textLine(both.elementTree)), Int(lh), "the smaller of lineLimit and the height wins")
        // In a stack of fixed height, the text gets what is left after its siblings.
        let stacked = ImageRenderer(content: VStack(spacing: 0) {
            Rectangle().frame(height: lh)
            Text(text).font(font)
        }.frame(width: 120, height: lh * 3))
        c.expectEqual(height(textLine(stacked.elementTree)), Int(lh) * 2, "a stack's leftover height cuts the text:\n\(stacked.elementTree)")
        try Platform.files.write(PNG.encode(cut), to: Path.join(c.outputDirectory, "ui/text-cut-to-height@2x.png"))
    },
    Check("ui.damage") { c in
        let bg = Color(white: 0.063)
        // The oracle: the frame's whole display list drawn into a new image.
        @MainActor func drawnWhole(_ t: ViewTree) -> Bitmap? {
            guard let l = t.displayList else { return nil }
            var canvas = Canvas(width: l.width, height: l.height, scale: l.scale, background: bg)
            canvas.draw(l)
            return canvas.bitmap
        }
        func area(_ rs: [PixelRect]) -> Int { rs.reduce(0) { $0 + $1.width * $1.height } }

        let model = CounterModel()
        var e = EnvironmentValues()
        e.displayScale = 2
        let tree = ViewTree(try sampleCounter(root: c.root, model: model), environment: e)
        let first = tree.render(background: bg)
        let whole = first.width * first.height
        c.expectEqual(area(tree.damage), whole, "the first frame draws everything")
        c.expect(tree.render(background: bg) == first && tree.damage.isEmpty, "nothing changed: nothing drawn")

        // A click changes one label: only around it is drawn again.
        c.expect(tree.click(text: "Add"), "Add clicked")
        let after = tree.render(background: bg)
        c.expect(!tree.damage.isEmpty && area(tree.damage) * 10 < whole,
                 "a small part is drawn again: \(tree.damage) of \(first.width)x\(first.height)")
        if let p = tree.point(ofText: "Count 1") {
            let px = Int(p.x * 2), py = Int(p.y * 2)
            c.expect(tree.damage.contains { px >= $0.x && px < $0.x + $0.width && py >= $0.y && py < $0.y + $0.height },
                     "the changed label is inside the damage")
        } else { c.fail("the new label is missing") }
        c.note("Add clicked: drew \(area(tree.damage)) of \(whole) pixels in \(tree.damage)")
        c.expect(after == drawnWhole(tree), "same pixels as drawing the whole list")
        c.expect(after == ViewTree(try sampleCounter(root: c.root, model: model), environment: e).render(background: bg),
                 "and as a new tree")

        // Every drawn pixel lies inside some item's bounds (the damage relies on it).
        if let l = tree.displayList {
            var canvas = Canvas(width: l.width, height: l.height, scale: l.scale)
            canvas.draw(l)
            let img = canvas.bitmap
            var outside = 0
            for y in 0..<img.height {
                for x in 0..<img.width where img[x, y].a > 0 {
                    if !l.items.contains(where: { x >= $0.bounds.x && x < $0.bounds.x + $0.bounds.width && y >= $0.bounds.y && y < $0.bounds.y + $0.bounds.height }) {
                        outside += 1
                    }
                }
            }
            c.expectEqual(outside, 0, "pixels drawn outside every item's bounds")
        }

        // Another background: everything again.
        _ = tree.render(background: .black)
        c.expectEqual(area(tree.damage), whole, "a new background draws everything")

        // Scrolling, plain and lazy: small steps use scroll blits (redrawing far less than the viewport)
        // and every frame equals a whole draw.
        for name in ["list", "library"] {
            guard let t = try sampleTree(name, root: c.root, scale: 2) else { c.fail("no \(name) screen"); continue }
            let firstImg = t.render(background: bg)
            let totalPixels = firstImg.width * firstImg.height
            for dy: Double in [40.0, 40, -25, 300, 7, -1000, 5000] {
                _ = t.scroll(at: Point(x: 120, y: 120), dy: dy)
                let img = t.render(background: bg)
                if abs(dy) <= 40 {
                    c.expect(!t.scrollBlits.isEmpty, "\(name): small scroll (\(dy)) uses scroll blit")
                    c.expect(area(t.damage) * 2 < totalPixels, "\(name): scroll (\(dy)) redraws less than half the screen (drew \(area(t.damage)) of \(totalPixels))")
                }
                c.expect(img == drawnWhole(t), "\(name): partial frame after scrolling \(dy) equals a whole draw")
            }
            _ = t.click(text: "Track 3")
            c.expect(t.render(background: bg) == drawnWhole(t), "\(name): partial frame after a click equals a whole draw")
        }
    },
    Check("ui.image-and-shapes") { c in
        // 4x2 image (2:1 aspect ratio): red left, blue right.
        var bmp = Bitmap(width: 4, height: 2)
        for y in 0..<2 {
            for x in 0..<4 {
                let o = (y * 4 + x) * 4
                bmp.pixels[o] = x < 2 ? 255 : 0
                bmp.pixels[o + 2] = x >= 2 ? 255 : 0
                bmp.pixels[o + 3] = 255
            }
        }
        let img = RenderImage(bmp)
        let view = VStack(alignment: .leading, spacing: 4) {
            Image(img).resizable().interpolation(.nearest).aspectRatio(contentMode: .fit).frame(width: 20, height: 20)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4).foregroundStyle(.white).frame(width: 16, height: 16)
                Circle().foregroundStyle(Color(red: 0, green: 1, blue: 0)).frame(width: 16, height: 16)
                Capsule().foregroundStyle(Color(red: 0, green: 0, blue: 1)).frame(width: 24, height: 10)
            }
            Rectangle().foregroundStyle(Color(white: 0.08, opacity: 0.6))
                .background(BackdropBlur(radius: 2))
                .frame(width: 40, height: 12)
        }
        .background(Color.black)
        let r = ImageRenderer(content: view)
        let tree = r.elementTree
        c.expect(tree.contains("Image (0, 5, 20x10) 4x2"), "aspectRatio(.fit) fits 4x2 into 20x20 as 20x10:\n\(tree)")
        c.expect(tree.contains("RoundedRectangle") && tree.contains("Circle") && tree.contains("Capsule") && tree.contains("BackdropBlur"),
                 "shapes and backdrop blur appear in element tree")
        let out = r.bitmap
        c.expectEqual(out[2, 10].r, 255, "left half of image is red")
        c.expectEqual(out[18, 10].b, 255, "right half of image is blue")
        // Corner of RoundedRectangle is anti-aliased (<255) while its centre is solid white.
        c.expect(out[0, 24].r < 128 && out[8, 32].r == 255, "RoundedRectangle rounds corners")
    },
    Check("ui.modifiers") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        // .accessibilityIdentifier, stablePath, click(id:), and .onChange.
        let model = ChangeModel()
        let tree = ViewTree(ChangeScreen(model: model, font: font))
        let dump = tree.elementTree
        c.expect(dump.contains("#inc-button") && dump.contains("#count-label"), "element tree shows #ids:\n\(dump)")
        c.expectEqual(model.log, ["0->0"], "onChange(initial: true) runs once on first update")
        c.expect(tree.click(id: "inc-button"), "click(id:) presses the button")
        tree.update()
        c.expectEqual(model.count, 1, "button ran")
        c.expectEqual(model.log, ["0->0", "0->1"], "onChange fired with old and new values")
        let path1 = tree.stablePath(ofID: "inc-button")
        let path2 = ViewTree(ChangeScreen(model: ChangeModel(), font: font)).stablePath(ofID: "inc-button")
        c.expect(path1 != nil && path1 == path2, "stablePath is deterministic across trees: \(path1 ?? "nil")")

        // .offset shifts drawing and hit-testing without changing layout; .opacity scales drawn alpha.
        var tapped = 0
        let shifted = ViewTree(
            ZStack(alignment: .topLeading) {
                Button(action: { tapped += 1 }) {
                    Rectangle().foregroundStyle(.white).frame(width: 20, height: 20)
                }
                .offset(x: 30, y: 10)
                .opacity(0.5)
            }
            .frame(width: 80, height: 40, alignment: .topLeading)
        )
        let img = shifted.render(background: .black)
        c.expectEqual(img[5, 5].r, 0, "original position is empty after offset")
        c.expectEqual(img[35, 15].r, 128, "offset rectangle drawn at half opacity")
        c.expect(!shifted.click(at: Point(x: 5, y: 5)), "clicking old position does not hit")
        c.expect(shifted.click(at: Point(x: 35, y: 15)) && tapped == 1, "clicking shifted position hits button")
    },
    Check("ui.focus-scroll") { c in
        // Focusing a row below the scroll viewport scrolls it into view automatically.
        let tree = ViewTree(try sampleList(root: c.root))
        tree.update()
        // Tab through 15 buttons inside the 40-row ScrollView (viewport fits ~7 rows).
        for _ in 0..<15 { _ = tree.key("tab") }
        let focused = tree.focusedElement ?? ""
        c.expect(focused.contains("\"Track 15\""), "focus reached Track 15: \(focused)")
        c.expect(!tree.elementTree.contains("offset 0,0"), "scroll view moved to keep focused row in view")
        if let p = tree.point(ofText: "Track 15") {
            c.expect(p.y >= 0 && p.y <= 200, "Track 15 is inside the 200pt window (y=\(p.y))")
        } else {
            c.fail("Track 15 missing from tree")
        }
    },
    Check("ui.animation") { c in
        // Curve checks: endpoints, monotonic easeInOut, spring settling.
        let linear = Animation.linear(duration: 0.4)
        c.expectClose(linear.evaluate(at: 0.2).progress, 0.5, tolerance: 1e-6, "linear midpoint")
        c.expect(linear.evaluate(at: 0.4).finished, "linear finishes at duration")
        let delayed = Animation.easeInOut(duration: 0.2).delay(0.1)
        c.expectEqual(delayed.evaluate(at: 0.05).progress, 0, "delay holds at 0")
        c.expectClose(delayed.evaluate(at: 0.2).progress, 0.5, tolerance: 1e-4, "easeInOut midpoint")
        c.expect(delayed.evaluate(at: 0.35).finished, "delayed finishes")
        for damping in [0.6, 1.0, 1.4] {
            let s = Animation.spring(response: 0.3, dampingFraction: damping)
            c.expect(s.evaluate(at: 0.1).progress > 0, "spring (\(damping)) moves forward")
            c.expect(s.evaluate(at: 5.0).finished, "spring (\(damping)) settles")
        }
        // The global speed: twice as fast, and 0 is at the end at once; a delay keeps its length.
        Animation.motionSpeed = 2
        c.expectClose(linear.evaluate(at: 0.1).progress, 0.5, tolerance: 1e-6, "twice the speed reaches the middle in half the time")
        c.expectEqual(delayed.evaluate(at: 0.09).progress, 0, "a delay keeps its length at another speed")
        Animation.motionSpeed = 0
        c.expect(linear.evaluate(at: 0.001).finished && Animation.spring(response: 0.3, dampingFraction: 0.6).evaluate(at: 0.001).finished, "speed 0 ends at once")
        c.expect(!delayed.evaluate(at: 0.05).finished, "speed 0 still waits for the delay")
        Animation.motionSpeed = 1

        // withAnimation + .opacity and .animation(_:value:) + .offset run on tick(dt) with zero body evaluations.
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = AnimModel()
        let tree = ViewTree(AnimScreen(model: model, font: font))
        let startImg = tree.render(background: .black)
        c.expectEqual(startImg[5, 5].r, 0, "starts invisible")
        c.expectEqual(startImg[5, 25].r, 255, "red box starts at x=0")

        withAnimation(.linear(duration: 0.4)) { model.shown = true }
        model.shifted = true
        tree.update()
        c.expect(tree.hasActiveAnimations, "animations became active")
        let evalsBeforeTick = tree.bodyEvaluations

        c.expect(tree.tick(0.2), "halfway through 0.4s animation, still active")
        c.expectEqual(tree.bodyEvaluations, evalsBeforeTick, "ticking animations evaluates zero view bodies")
        let midImg = tree.render(background: .black)
        c.expect(midImg[5, 5].r >= 125 && midImg[5, 5].r <= 130, "opacity is halfway (~128), got \(midImg[5, 5].r)")
        c.expectEqual(midImg[25, 25].r, 255, "red box is halfway at x=20")

        c.expect(!tree.tick(0.25), "animation finished and goes idle")
        c.expect(!tree.hasActiveAnimations, "no active animations when settled")
        let endImg = tree.render(background: .black)
        c.expectEqual(endImg[5, 5].r, 255, "opacity settled at 1")
        c.expectEqual(endImg[45, 25].r, 255, "red box settled at x=40")

        // Colours glide too: a fill, text and a border changed under an animation, with no body
        // evaluations while ticking.
        let tint = TintModel()
        let tintTree = ViewTree(TintScreen(model: tint, font: font))
        _ = tintTree.render(background: .black)
        tint.lit = true
        tintTree.update()
        let tintEvals = tintTree.bodyEvaluations
        c.expect(tintTree.tick(0.1), "colour animation runs")
        c.expectEqual(tintTree.bodyEvaluations, tintEvals, "colour ticks evaluate no bodies")
        let half = tintTree.render(background: .black)
        c.expect(half[5, 5].r >= 126 && half[5, 5].r <= 129, "fill halfway to white, got \(half[5, 5].r)")
        c.expect(half[0, 45].g >= 120 && half[0, 45].g <= 135, "border halfway in (green \(half[0, 45].g))")
        _ = tintTree.tick(0.15)
        let done = tintTree.render(background: .black)
        c.expectEqual(done[5, 5].r, 255, "fill settles on white")
        c.expectEqual(done[0, 45].g, 255, "border settles on green")
        c.expect(!tintTree.hasActiveAnimations, "colour animation goes idle")
        var reds = 0
        for y in 20..<40 { for x in 0..<20 where done[x, y].r > 128 && done[x, y].b < 64 { reds += 1 } }
        c.expect(reds > 0, "text settles on red")

        // A rounded border: an empty corner and centre, a line along each edge.
        let ring = ViewTree(Color.clear.frame(width: 40, height: 40).border(.white, cornerRadius: 12))
        let ringImage = ring.render(background: .black)
        c.expectEqual(ringImage[0, 0].r, 0, "rounded border: corner is empty")
        c.expectEqual(ringImage[20, 20].r, 0, "rounded border: centre is empty")
        for (x, y) in [(20, 0), (0, 20), (39, 20), (20, 39)] {
            c.expect(ringImage[x, y].r > 240, "rounded border: line at \(x), \(y), got \(ringImage[x, y].r)")
        }

        // Inertial scroll fling via ScrollPhysics.
        let list = ViewTree(try sampleList(root: c.root))
        list.update()
        c.expect(list.fling(at: Point(x: 120, y: 120), vy: 800), "fling starts")
        c.expect(list.hasActiveAnimations, "fling keeps tree active")
        var ticks = 0
        while list.tick(1.0 / 60.0), ticks < 300 { ticks += 1 }
        c.expect(ticks > 5 && ticks < 200, "fling decelerates and stops in \(ticks) frames")
        c.expect(!list.hasActiveAnimations, "fling goes idle once stopped")
        c.expect(!list.elementTree.contains("offset 0,0"), "fling moved scroll offset")
    },
]
