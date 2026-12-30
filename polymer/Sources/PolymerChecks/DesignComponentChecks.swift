// Checks for the PolymerDesign components the i2s port needs: the Customize
// engine (G35), Table (G1), Menu (G2), Sheet (G3) and Tooltip (G13). The demo
// screens here are also `polymer render`/`polymer tree` screens.
import Observation
import PolymerApp
import PolymerBase
import PolymerDesign
import PolymerPlatform
import PolymerRender
import PolymerText
import PolymerUI

// MARK: Demo screens

/// Names of the design demo screens, for `polymer render <name>`.
public let designScreenNames = ["customize", "table", "menu", "sheet", "tooltip"]

/// A design demo screen by name, as a live tree.
@MainActor
public func designScreenTree(_ name: String, root: String, scale: Double = 1) throws -> ViewTree? {
    var e = EnvironmentValues()
    e.displayScale = scale
    let font = Font(try TextReference.font(root: root, "Geist-Regular.otf"), size: 13)
    switch name {
    case "customize":
        let state = CustomizeState()
        state.isCustomizing = true
        state.select("header")
        return ViewTree(CustomizeScreen(font: font).theme(.pgr).customizeState(state), environment: e)
    case "table":
        let model = TableModel(count: 100_000)
        model.selection = [2]
        model.playing = 4
        let t = ViewTree(TableScreen(model: model, font: font).theme(.pgr), environment: e)
        t.proposedSize = ProposedViewSize(Size(width: 640, height: 400))
        return t
    case "menu":
        let model = MenuModel()
        let t = ViewTree(MenuScreen(model: model, font: font).theme(.pgr), environment: e)
        t.proposedSize = ProposedViewSize(Size(width: 520, height: 320))
        t.click(text: "Sort")
        if let p = t.point(ofText: "Group by") { t.pointerMoved(to: p) }
        return t
    case "sheet":
        let model = SheetModel()
        model.presented = true
        let t = ViewTree(SheetScreen(model: model, font: font).theme(.pgr), environment: e)
        t.proposedSize = ProposedViewSize(Size(width: 560, height: 360))
        return t
    case "tooltip":
        let t = ViewTree(TooltipScreen(font: font).theme(.pgr), environment: e)
        if let p = t.point(ofText: "Shuffle") { t.pointerMoved(to: p) }
        _ = t.tick(0.5); _ = t.tick(0.5)
        return t
    default: return nil
    }
}

struct CustomizeScreen: View {
    let font: Font
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.sm) {
            Text("Library").customizable("header")
            PolymerPanel {
                VStack(alignment: .leading, spacing: theme.spacing.xs) {
                    Text("Track title").customizable("title")
                    Button("Play") {}.buttonStyle(.polymerPrimary)
                }
            }
            .customizable("panel")
            Text("1,204 tracks").foregroundStyle(theme.colors.textSecondary).customizable("footer")
        }
        .font(font)
        .padding(12)
        .frame(width: 260, height: 180, alignment: .topLeading)
        .background(theme.colors.background)
    }
}

/// An app-defined style payload, shaped like i2s's `ElementStyle`.
private struct DemoStyle: Codable, Equatable {
    var borderSides: [String]?
    var ticks: Bool?
    var depth: Int?
    var tracking: Double?
    var weight: String?
}

private struct DemoPaneLayout: Codable, Equatable {
    var columns: [Double]
    var stacks: [[String]]
}

// MARK: Checks

@MainActor
public let designComponentChecks: [Check] = [
    Check("design.customize.engine") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let state = CustomizeState()
        let tree = ViewTree(CustomizeScreen(font: font).theme(.pgr).customizeState(state))
        let bg = Theme.pgr.colors.background
        let baseline = tree.render(background: bg)

        // Off: clicks reach the content, nothing is selected.
        c.expect(tree.click(id: "header") == false, "outside Customize mode a plain text takes no click")
        c.expectEqual(state.selection, [], "nothing selected outside Customize mode")

        // Select, multi-select (shift/cmd toggles), hover.
        state.isCustomizing = true
        c.expect(tree.click(id: "header"), "click selects in Customize mode")
        c.expectEqual(state.selection, ["header"], "click selects one target")
        tree.click(id: "footer", modifiers: .shift)
        c.expectEqual(state.selection, ["header", "footer"], "shift-click adds to the selection")
        tree.click(id: "footer", modifiers: .command)
        c.expectEqual(state.selection, ["header"], "cmd-click on a selected target removes it")
        tree.click(id: "title")
        c.expectEqual(state.selection, ["title"], "an inner customizable wins over the panel around it")
        if let p = tree.point(ofID: "footer") { tree.pointerMoved(to: p) }
        c.expectEqual(state.hoveredTarget, "footer", "hover tracks the target under the pointer")
        let outlined = tree.render(background: bg)
        c.expect(outlined != baseline, "Customize mode draws outlines")

        // Apply an app-defined style to the selection; undo/redo.
        state.select("header")
        state.select("footer", modifiers: .shift)
        let style = DemoStyle(borderSides: ["top", "bottom"], ticks: true, depth: 2, tracking: 0.5, weight: "bold")
        state.setStyle(style, for: state.selection)
        c.expectEqual(state.style(DemoStyle.self, for: "header"), style, "style payload stored on the first selected")
        c.expectEqual(state.style(DemoStyle.self, for: "#footer"), style, "and on the second, found with or without #")
        c.expect(state.canUndo, "the change can be undone")
        state.undo()
        c.expect(state.style(DemoStyle.self, for: "header") == nil, "undo removes the style")
        c.expect(state.canRedo, "and can be redone")
        state.redo()
        c.expectEqual(state.style(DemoStyle.self, for: "footer"), style, "redo restores it")
        var thin = style
        thin.depth = 1
        state.setStyles(["header": thin, "footer": style], coalesce: "slider")
        state.setStyles(["header": thin, "footer": thin], coalesce: "slider")
        c.expectEqual(state.style(DemoStyle.self, for: "footer"), thin, "per-key payloads in one call")
        state.undo()
        c.expectEqual(state.style(DemoStyle.self, for: "header")?.depth, 2, "a coalesced slider drag is one undo step")
        state.redo()
        state.undo()

        // Scroll-to-scale on the selection (one undo step for the gesture), drag to move.
        state.select("header")
        if let p = tree.point(ofID: "header") {
            c.expect(tree.scroll(at: p, dy: -10), "scroll wheel over a selected target is taken")
            tree.scroll(at: p, dy: -10)
        }
        c.expectClose(state.customization(for: "header").scale, 1.1, tolerance: 0.011, "two wheel steps scale by about 1.05 each")
        state.endGesture()
        state.undo()
        c.expectClose(state.customization(for: "header").scale, 1, tolerance: 1e-9, "one undo reverts the whole scroll gesture")
        // Free pixel drag (snapping off); snapping itself is checked in design.customize.snap.
        state.defaultSnapGrid = 1
        state.snapDistance = 0
        if let p = tree.point(ofID: "header") {
            tree.pointerDown(at: p)
            tree.pointerMoved(to: Point(x: p.x + 10, y: p.y))
            tree.pointerMoved(to: Point(x: p.x + 20, y: p.y + 4))
            tree.pointerUp(at: Point(x: p.x + 20, y: p.y + 4))
        }
        c.expectEqual(state.customization(for: "header").offset, Point(x: 20, y: 4), "dragging moves the target")
        state.undo()
        c.expectEqual(state.customization(for: "header").offset, .zero, "one undo reverts the whole drag")
        state.defaultSnapGrid = 4
        state.snapDistance = 6

        // Hidden is not drawn; every Polymer control is customizable by kind.
        state.isCustomizing = false
        state.hide("footer")
        c.expect(!tree.elementTree.contains("1,204 tracks"), "a hidden element is not built")
        let hidden = tree.render(background: bg)
        c.expect(hidden != baseline, "and not drawn")
        state.unhide("footer")
        c.expect(tree.render(background: bg) == baseline, "unhiding restores the pixels")
        state.hide("polymer.button")
        c.expect(!tree.elementTree.contains("\"Play\""), "hiding the polymer.button kind hides every Polymer button")
        state.unhide("polymer.button")

        // Sections and app-defined layouts.
        let defaults = ["latest", "recent", "list"]
        state.moveSection("list", in: "albums", defaults: defaults, to: 0)
        c.expectEqual(state.sectionOrder("albums", defaults: defaults), ["list", "latest", "recent"], "section moved first")
        c.expectEqual(state.sectionOrder("albums", defaults: ["recent", "list", "new"]), ["list", "recent", "new"],
                      "stored order drops removed sections and appends new ones")
        state.hide("recent")
        c.expectEqual(state.visibleSections("albums", defaults: defaults), ["list", "latest"], "hidden section left out")
        let layout = DemoPaneLayout(columns: [0.3, 0.7], stacks: [["browse"], ["library", "lyrics"]])
        state.setLayout(layout, named: "panes")
        c.expectEqual(state.layout(DemoPaneLayout.self, named: "panes"), layout, "pane layout stored")

        // Workspaces.
        state.saveWorkspace("Wide")
        let saved = state.document
        state.resetAll()
        c.expect(state.document.isEmpty, "reset clears the document")
        c.expect(state.applyWorkspace("Wide"), "workspace applies")
        c.expectEqual(state.document, saved, "workspace round trip")
        c.expectEqual(state.workspaceNames, ["Wide"], "workspace listed")

        // Export/import round trip and persisted JSON.
        let exported = state.exportJSON()
        let reparsed = try JSON.parse(exported.serialized)
        let other = CustomizeState()
        c.expectEqual(other.importJSON(reparsed), [], "nothing skipped on a clean import")
        c.expectEqual(other.document, state.document, "import restores the document")
        c.expectEqual(other.exportJSON().serialized, exported.serialized, "export is byte-deterministic")
        let path = PolymerPlatform.Path.join(c.outputDirectory, "design/customize-engine.json")
        try Platform.files.createDirectory(PolymerPlatform.Path.join(c.outputDirectory, "design"))
        let settings = SettingsStore(filePath: path)
        state.save(to: settings)
        try settings.save()
        let reloaded = SettingsStore(filePath: path)
        try reloaded.load()
        let restored = CustomizeState()
        restored.load(from: reloaded)
        c.expectEqual(restored.document, state.document, "persisted JSON round trip")
        c.expectEqual(restored.workspaceNames, ["Wide"], "workspaces persist")
        c.expect(!restored.canUndo, "loading starts a fresh undo history")

        // Lenient import: unknown elements and malformed entries are skipped, the rest kept.
        let messy = try JSON.parse("""
            {"version": 2, "future": true,
             "elements": {"#header": {"scale": 1.5, "style": {"ticks": true}}, "ghost": {"isHidden": true}, "footer": 5},
             "sections": {"albums": ["list", 3], "artists": "x"}}
            """)
        let lenient = CustomizeState()
        let skipped = lenient.importJSON(messy, knownIDs: ["header", "footer"])
        c.expectEqual(Set(skipped), ["ghost", "footer", "sections.artists"], "skipped entries reported")
        c.expectClose(lenient.customization(for: "header").scale, 1.5, tolerance: 1e-9, "known element imported")
        c.expectEqual(lenient.style(DemoStyle.self, for: "header"), DemoStyle(ticks: true), "its style imported")
        c.expectEqual(lenient.sectionOrder("albums", defaults: defaults), ["list", "latest", "recent"], "bad ids in a list dropped")
        let v1 = CustomizeState()
        v1.importJSON(try JSON.parse("{\"#hero\": {\"isHidden\": true}}"))
        c.expect(v1.customization(for: "hero").isHidden, "the first (bare map) format still imports")
    },

    Check("design.customize.snap") { c in
        let container = Rect(x: 100, y: 50, width: 400, height: 300)
        let start = Rect(x: 120, y: 80, width: 80, height: 20)
        // Text grid (2 pt): (13, 7) moved -> raw origin (133, 87) -> grid (134, 88), offset (14, 8).
        let text = CustomizeSnap.result(baseOffset: Point.zero, startFrame: start, translation: Size(width: 13, height: 7),
                                        container: container, grid: 2, distance: 6)
        c.expectEqual(text.offset, Point(x: 14, y: 8), "2 pt text grid snap offset")
        c.expectEqual(text.origin, Point(x: 134, y: 88), "2 pt text grid snap origin")
        c.expectEqual(text.label, "grid 2 pt", "2 pt grid label")
        c.expectEqual(text.guides, [], "grid snap shows no guides")
        // Images use a coarser 8 pt grid: same drag -> (132, 90), offset (12, 10).
        let image = CustomizeSnap.result(baseOffset: Point.zero, startFrame: start, translation: Size(width: 13, height: 7),
                                         container: container, grid: 8, distance: 6)
        c.expectEqual(image.offset, Point(x: 12, y: 10), "8 pt image grid snap")
        c.expectEqual(image.label, "grid 8 pt", "8 pt grid label")
        // Container edge: 18 pt left lands within 6 pt of the container's left edge (100).
        let edge = CustomizeSnap.result(baseOffset: Point.zero, startFrame: start, translation: Size(width: -18, height: 0),
                                        container: container, grid: 2, distance: 6)
        c.expectEqual(edge.origin, Point(x: 100, y: 80), "snaps to the container's left edge")
        c.expectEqual(edge.guides, [SnapGuide(axis: .x, position: 100)], "edge guide line")
        c.expectEqual(edge.label, "left edge", "edge label")
        c.expect(edge.snapped, "an aligned element counts as snapped")
        // Centre: target centre = 100 + 200 - 40 = 260; a 140 pt drag lands exactly there.
        let centred = CustomizeSnap.result(baseOffset: Point.zero, startFrame: start, translation: Size(width: 140, height: 0),
                                           container: container, grid: 2, distance: 6)
        c.expectEqual(centred.origin.x, 260, "centred origin")
        c.expectEqual(centred.guides, [SnapGuide(axis: .x, position: 300)], "centre guide at the container's midX")
        c.expectEqual(centred.label, "centered", "centre label")
        // Home: a small (3, 2) drag returns to the natural position (offset zero).
        let home = CustomizeSnap.result(baseOffset: Point.zero, startFrame: start, translation: Size(width: 3, height: 2),
                                        container: container, grid: 2, distance: 6)
        c.expectEqual(home.offset, Point.zero, "home snap offset")
        c.expectEqual(home.label, "home", "home label")
        c.expectEqual(home.guides, [], "home snap shows no guide")
        // A purely horizontal drag must not jump the other axis onto the grid.
        let horizontal = CustomizeSnap.result(baseOffset: Point(x: 10, y: 5), startFrame: Rect(x: 130, y: 85, width: 80, height: 20),
                                              translation: Size(width: 20, height: 0), container: container, grid: 2, distance: 6)
        c.expectClose(horizontal.offset.y, 5, tolerance: 0.001, "a horizontal drag leaves y untouched")
        // Clamping: a far drag stops at the container edge and reports that it is locked to the pane.
        let inside = CustomizeSnap.clamp(origin: Point(x: 500, y: 500), size: Size(width: 80, height: 20), container: container)
        c.expectEqual(inside, Point(x: 420, y: 330), "clamp keeps the element fully inside its container")
        let far = CustomizeSnap.result(baseOffset: Point.zero, startFrame: start, translation: Size(width: 900, height: 900),
                                       container: container, grid: 2, distance: 6)
        c.expectEqual(far.offset, Point(x: 300, y: 250), "a far drag clamps to the container")
        c.expect(far.label == "locked to pane" && far.guides.isEmpty, "clamped drag label \(far.label)")
        // Per-element snap steps and live state.
        let state = CustomizeState()
        state.snapGrid["title"] = 2
        c.expectEqual(state.snapStep(for: "#title"), 2, "per-key snap grid")
        c.expectEqual(state.snapStep(for: "other"), 4, "default snap grid")
        state.pinnedTargets = ["#cover"]
        c.expect(state.isPinned("cover") && state.isPinned("#cover") && !state.isPinned("title"), "pinned target lookup")
        state.snapGuides = [SnapGuide(axis: .x, position: 300)]
        state.dragInfo = CustomizeState.DragInfo(key: "title", offset: Point(x: 12, y: 4),
                                                 position: Point(x: 144, y: 88), label: "grid 2 pt")
        state.isCustomizing = true
        state.isCustomizing = false
        c.expectEqual(state.snapGuides, [], "guides clear when Customize ends")
        c.expect(state.dragInfo == nil, "drag info clears when Customize ends")
    },
]

// MARK: Table, Menu, Sheet, Tooltip demo screens

@MainActor
@Observable
final class TableModel {
    var count: Int
    var selection: Set<Int> = []
    var sort: TableSort? = nil
    var playing: Int? = nil
    var activated: [Int] = []
    var resized: [String: Double] = [:]
    var moved: [(String, Int)] = []
    var menuRan: [Set<Int>] = []
    var dropped: [Int] = []
    init(count: Int) { self.count = count }
}

struct TableScreen: View {
    let model: TableModel
    let font: Font
    @Environment(\.theme) private var theme

    var body: some View {
        let columns: [TableColumn<Int>] = [
            TableColumn("#", id: "number", width: .fixed(model.resized["number"] ?? 60), alignment: .trailing) { "\($0 + 1)" },
            TableColumn("Title", width: .flexible(min: 120, weight: 2)) { "Track \($0)" },
            TableColumn("Artist", width: .flexible(min: 80)) { "Artist \($0 % 97) with a rather long name that cannot fit in its column" },
        ]
        PolymerTable(rowCount: model.count, row: { $0 }, id: { $0 }, columns: columns,
                     selection: Binding(get: { model.selection }, set: { model.selection = $0 }),
                     sort: Binding(get: { model.sort }, set: { model.sort = $0 }),
                     playingRow: model.playing, striped: true, dragsRows: true,
                     onActivate: { model.activated.append($0) },
                     onColumnResize: { model.resized[$0] = $1 },
                     onColumnMove: { model.moved.append(($0, $1)) },
                     menu: { sel in [
                         .action("Play Next") { model.menuRan.append(sel) },
                         .divider,
                         .action("Remove", destructive: true) {},
                     ] })
            .overlay(VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Text("Drop here").padding(4).background(theme.colors.surface)
                        .dropDestination(for: Int.self) { rows, _ in model.dropped = rows.sorted(); return true }
                }
            })
            .font(font)
            .background(theme.colors.background)
    }
}

/// The table with a group heading every 10 rows (rows 0, 10, 20, ...), type-select and Delete.
struct GroupedTableScreen: View {
    let model: TableModel
    let font: Font

    var body: some View {
        let columns: [TableColumn<Int>] = [
            TableColumn("Title", width: .flexible(min: 120)) { $0 % 10 == 0 ? "" : "Track \($0)" },
        ]
        PolymerTable(rowCount: model.count, row: { $0 }, id: { $0 }, columns: columns,
                     selection: Binding(get: { model.selection }, set: { model.selection = $0 }),
                     sort: Binding(get: { model.sort }, set: { model.sort = $0 }), striped: true,
                     onActivate: { model.activated.append($0) },
                     headings: Array(stride(from: 0, to: model.count, by: 10)),
                     heading: { TableHeading("Group \($0 / 10)", detail: "9 tracks") },
                     typeSelect: { $0 == 15 ? "Zebra" : "Track \($0)" },
                     onDelete: { model.menuRan.append($0) })
            .font(font)
    }
}

/// Markers (a badge on even rows, a speaker replacing the number on the playing row), column
/// lines and play on a single click.
struct MarkerTableScreen: View {
    let model: TableModel
    let font: Font

    var body: some View {
        let columns: [TableColumn<Int>] = [
            TableColumn("#", width: .fixed(50), alignment: .trailing) { "\($0 + 1)" }
                .marker { _, playing in playing ? TableMarker("♪", accent: true, replacesValue: true) : nil },
            TableColumn("Title", width: .flexible(min: 120)) { "Track \($0)" }
                .marker { row, _ in row % 2 == 0 ? TableMarker("HR", accent: true, opacity: 0.7) : nil },
        ]
        PolymerTable(rowCount: model.count, row: { $0 }, id: { $0 }, columns: columns,
                     selection: Binding(get: { model.selection }, set: { model.selection = $0 }),
                     sort: Binding(get: { model.sort }, set: { model.sort = $0 }),
                     playingRow: model.playing, columnLines: true, activatesOnClick: true,
                     onActivate: { model.activated.append($0); model.playing = $0 })
            .font(font)
    }
}

@MainActor
@Observable
final class MenuModel {
    var ran: [String] = []
    var shuffle = true
}

struct MenuScreen: View {
    let model: MenuModel
    let font: Font
    @Environment(\.theme) private var theme

    var entries: [MenuEntry] {
        [
            .header("Sort"),
            .action("Title", shortcut: "Cmd+1", checked: true) { model.ran.append("Title") },
            .action("Artist", shortcut: "Cmd+2") { model.ran.append("Artist") },
            .action("Locked", enabled: false) { model.ran.append("Locked") },
            .divider,
            .submenu("Group by", [
                .action("Album") { model.ran.append("Album") },
                .action("Year") { model.ran.append("Year") },
            ]),
            .action("Shuffle", checked: model.shuffle) { model.shuffle.toggle(); model.ran.append("Shuffle") },
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PolymerMenu("Sort", entries: entries)
            Text("Right-click here")
                .padding(8)
                .border(theme.colors.border, width: 1)
                .polymerContextMenu { entries }
        }
        .font(font)
        .padding(12)
        .frame(width: 520, height: 320, alignment: .topLeading)
        .background(theme.colors.background)
    }
}

@MainActor
@Observable
final class SheetModel {
    var presented = false
    var behind = 0
    var created = 0
    var cancelled = 0
    var name = "New Playlist"
}

struct SheetScreen: View {
    let model: SheetModel
    let font: Font
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Open") { model.presented = true }.buttonStyle(.polymerSecondary)
            Button("Behind") { model.behind += 1 }.buttonStyle(.polymerSecondary)
        }
        .padding(12)
        .frame(width: 560, height: 360, alignment: .topLeading)
        .background(theme.colors.background)
        .polymerSheet(isPresented: Binding(get: { model.presented }, set: { model.presented = $0 }),
                      title: "New Playlist", subtitle: "Add tracks by dragging them onto it.", status: "\(model.name.count) letters",
                      buttons: [SheetButton("Cancel", role: .cancel) { model.cancelled += 1 },
                                SheetButton("Create", role: .primary, isEnabled: !model.name.isEmpty) { model.created += 1 }]) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Name").foregroundStyle(theme.colors.textSecondary)
                PolymerTextField("Name", text: Binding(get: { model.name }, set: { model.name = $0 }))
            }
        }
        .font(font)
    }
}

struct TooltipScreen: View {
    let font: Font
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text("Shuffle").padding(6).border(theme.colors.border, width: 1).help("Play the queue in random order")
            Text("Repeat").padding(6).border(theme.colors.border, width: 1).help("Repeat the queue")
        }
        .font(font)
        .padding(12)
        .frame(width: 360, height: 120, alignment: .topLeading)
        .background(theme.colors.background)
    }
}

private func countLines(_ dump: String, _ needle: String) -> Int {
    dump.split(separator: "\n").reduce(0) { $0 + ($1.contains(needle) ? 1 : 0) }
}

@MainActor
public let designWidgetChecks: [Check] = [
    Check("design.table") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = TableModel(count: 100_000)
        let tree = ViewTree(TableScreen(model: model, font: font).theme(.pgr))
        tree.proposedSize = ProposedViewSize(Size(width: 640, height: 400))
        let dump = tree.elementTree
        // (400 - 24 header - 1 line) / 24 → 16 rows fit, plus one partly shown.
        c.expectEqual(countLines(dump, "TableRowView"), 17, "only the rows that fit are built for 100,000 rows")
        c.expect(dump.contains("\"Track 0\"") && !dump.contains("\"Track 20\""), "the first rows are shown")
        let artist = dump.split(separator: "\n").first { $0.contains("\"Artist 0 ") }.map(String.init) ?? ""
        let width = artist.split(separator: ",").dropFirst(2).first.flatMap { Double(String($0.drop { $0 == " " }.prefix { $0 != "x" })) } ?? -1
        c.expect(width > 0 && width <= 206 - 12, "a long cell is cut to its column and ends in an ellipsis (width \(width)): \(artist)")

        // With a side inset the labels and the cells start on one line, and the columns end as far from the other side.
        let columns = [TableColumn<String>("Name", id: "name", width: .flexible(min: 40), value: { $0 })]
        let inset = ViewTree(PolymerTable(rowCount: 1, row: { _ in "Word" }, id: { $0 }, columns: columns, selection: .constant([]), sort: .constant(nil),
                                          cellPadding: 8, headerPadding: 8, sideInset: 10).font(font).theme(.pgr))
        inset.proposedSize = ProposedViewSize(Size(width: 300, height: 100))
        inset.update()
        c.expectEqual(inset.frame(ofID: "column-name"), Rect(x: 10, y: 0, width: 280, height: 24), "the header stands inside the inset")
        c.expectEqual(inset.frame(ofID: "row-0")?.width, 300, "a row fills the whole width")

        // Sort by header click.
        c.expect(tree.click(text: "Title"), "header click sorts")
        c.expectEqual(model.sort, TableSort(column: "Title", ascending: true), "ascending first")
        c.expect(tree.elementTree.contains("\"↑\""), "the header shows ↑")
        tree.click(text: "Title")
        c.expectEqual(model.sort, TableSort(column: "Title", ascending: false), "second click flips")
        c.expect(tree.elementTree.contains("\"↓\""), "the header shows ↓")

        // Selection: click, shift range, cmd toggle, double-click.
        tree.click(text: "Track 3")
        c.expectEqual(model.selection, [3], "click selects one row")
        tree.click(text: "Track 6", modifiers: .shift)
        c.expectEqual(model.selection, [3, 4, 5, 6], "shift-click extends from the anchor")
        tree.click(text: "Track 4", modifiers: .command)
        c.expectEqual(model.selection, [3, 5, 6], "cmd-click toggles a row")
        tree.click(text: "Track 8", count: 2)
        c.expectEqual(model.activated, [8], "double-click activates the row")
        c.expectEqual(model.selection, [8], "and selects it")

        // Keyboard.
        c.expect(tree.key("down"), "down arrow handled while the table has focus")
        c.expectEqual(model.selection, [9], "down moves the selection")
        tree.key("shift+down"); tree.key("shift+down")
        c.expectEqual(model.selection, [9, 10, 11], "shift+down extends it")
        tree.key("return")
        c.expectEqual(model.activated, [8, 11], "Return activates the cursor row")
        tree.key("end")
        c.expectEqual(model.selection, [99_999], "End selects the last row")
        c.expect(tree.elementTree.contains("\"Track 99999\""), "and scrolls it into view")
        c.expect(countLines(tree.elementTree, "TableRowView") <= 17, "built rows stay bounded at the end")
        tree.key("pageup")
        c.expectEqual(model.selection, [99_985], "Page Up moves the 15 rows that fit less one")
        tree.key("home")
        c.expectEqual(model.selection, [0], "Home selects the first row")
        c.expect(tree.elementTree.contains("\"Track 0\""), "and scrolls to the top")
        tree.key("cmd+a")
        c.expectEqual(model.selection.count, 100_000, "cmd+A selects every row")

        // Wheel scrolling.
        c.expect(tree.scroll(at: Point(x: 300, y: 200), dy: 24 * 1000), "the wheel scrolls the table")
        c.expect(tree.elementTree.contains("\"Track 1000\""), "row 1000 is at the top after scrolling 1000 rows")
        c.expect(!tree.scroll(at: Point(x: 300, y: 200), dy: -1e9) || tree.elementTree.contains("\"Track 0\""), "scrolling clamps at the top")

        // Right-click menu from the selection.
        model.selection = [1]
        c.expect(tree.rightClick(text: "Track 2"), "right-click opens the row menu")
        c.expectEqual(model.selection, [2], "right-click on an unselected row selects it")
        c.expect(tree.click(text: "Play Next"), "menu item runs")
        c.expectEqual(model.menuRan, [[2]], "the menu acts on the selection")
        c.expect(!tree.hasOpenContextMenu, "the menu closes after the item ran")

        // Playing marker draws; header hooks.
        let before = tree.render(background: Theme.pgr.colors.background)
        model.playing = 1
        c.expect(tree.render(background: Theme.pgr.colors.background) != before, "the playing row is marked")
        tree.pointerDown(at: Point(x: 57, y: 12))
        tree.pointerMoved(to: Point(x: 70, y: 12))
        tree.pointerMoved(to: Point(x: 87, y: 12))
        tree.pointerUp(at: Point(x: 87, y: 12))
        c.expectEqual(model.resized["number"], 90, "dragging a header edge reports the new width")
        c.expect(model.moved.isEmpty, "resizing is not a column move")
        if let p = tree.point(ofText: "Title") {
            tree.pointerDown(at: p)
            tree.pointerMoved(to: Point(x: p.x + 100, y: p.y))
            tree.pointerMoved(to: Point(x: p.x + 300, y: p.y))
            tree.pointerUp(at: Point(x: p.x + 300, y: p.y))
        }
        c.expectEqual(model.moved.first?.0, "Title", "dragging a header reports a move")
        c.expectEqual(model.moved.first?.1, 2, "past the next column's middle")

        // Dragging a selected row carries the selection; an unselected one carries itself.
        @MainActor func drag(_ text: String) {
            guard let p = tree.point(ofText: text), let d = tree.point(ofText: "Drop here") else { return }
            tree.pointerDown(at: p)
            tree.pointerMoved(to: Point(x: p.x + 10, y: p.y + 10))
            tree.pointerMoved(to: d)
            tree.pointerUp(at: d)
        }
        tree.scroll(at: Point(x: 300, y: 200), dy: -1e9)
        model.selection = [2, 3]
        drag("Track 3")
        c.expectEqual(model.dropped, [2, 3], "a selected row drags the selection")
        drag("Track 5")
        c.expectEqual(model.dropped, [5], "an unselected row drags itself")
        c.expectEqual(model.selection, [2, 3], "dragging does not change the selection")
    },

    Check("design.table.perf") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = TableModel(count: 100_000)
        let tree = ViewTree(TableScreen(model: model, font: font).theme(.pgr))
        tree.proposedSize = ProposedViewSize(Size(width: 640, height: 400))
        let bg = Theme.pgr.colors.background
        _ = tree.render(background: bg)
        // Within a row: pixels move, no body runs.
        var evals = tree.bodyEvaluations
        tree.scroll(at: Point(x: 300, y: 200), dy: 10)
        _ = tree.render(background: bg)
        let insideRow = tree.bodyEvaluations - evals

        c.expect(insideRow <= 10, "scrolling within a row runs no row bodies, only the table, header and scroll bar (\(insideRow) bodies)")
        // Past one row: one slot gets a new row, the others only move.
        evals = tree.bodyEvaluations
        tree.scroll(at: Point(x: 300, y: 200), dy: 24)
        _ = tree.render(background: bg)
        let oneRow = tree.bodyEvaluations - evals
        c.expect(oneRow <= insideRow + 3, "scrolling one row re-evaluates one row's bodies more than a scroll within a row (\(oneRow) vs \(insideRow))")
        // Across 300 frames of 7pt: bodies per frame bounded by the rows that fit.
        let clock = ContinuousClock()
        evals = tree.bodyEvaluations
        var worst = 0
        let start = clock.now
        for _ in 0..<300 {
            let e = tree.bodyEvaluations
            tree.scroll(at: Point(x: 300, y: 200), dy: 7)
            _ = tree.render(background: bg)
            worst = max(worst, tree.bodyEvaluations - e)
        }
        let elapsed = clock.now - start
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        c.expect(worst <= 17 * 3 + 2, "a frame evaluates at most a few bodies per visible row (worst \(worst))")
        c.expectEqual(countLines(tree.elementTree, "TableRowView"), 17, "built rows stay bounded after scrolling 2,100pt")
        c.note("table 100k rows: \(Format.decimal(ms / 300, places: 3)) ms per scrolled frame (scroll + render, 640x400)")
    },

    Check("design.menu") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = MenuModel()
        let tree = ViewTree(MenuScreen(model: model, font: font).theme(.pgr))
        tree.proposedSize = ProposedViewSize(Size(width: 520, height: 320))
        let closed = tree.render(background: Theme.pgr.colors.background)
        c.expect(tree.click(text: "Sort"), "the menu button opens its menu")
        c.expect(tree.hasOpenContextMenu, "menu open")
        let dump = tree.elementTree
        c.expect(dump.contains("\"Title\"") && dump.contains("\"Cmd+1\""), "rows show titles and the shortcuts column")
        c.expect(tree.hasActiveAnimations, "the menu fades in")
        _ = tree.tick(0.2)
        c.expect(!tree.hasActiveAnimations, "and settles within 0.13 s")
        c.expect(tree.render(background: Theme.pgr.colors.background) != closed, "the open menu draws")
        c.expect(!tree.click(text: "Locked"), "a disabled row takes no click")
        c.expectEqual(model.ran, [], "and runs nothing")
        // Submenu on hover.
        if let p = tree.point(ofText: "Group by") { tree.pointerMoved(to: p) }
        c.expect(tree.elementTree.contains("\"Album\""), "hovering a submenu row opens it")
        c.expect(tree.click(text: "Year"), "a submenu row runs")
        c.expectEqual(model.ran, ["Year"], "the submenu action ran")
        c.expect(!tree.hasOpenContextMenu, "and the menu closed")
        // Keyboard: arrows skip headers, disabled rows and dividers; → opens a submenu; Return runs.
        tree.click(text: "Sort")
        tree.key("down"); tree.key("down"); tree.key("down")
        tree.key("return")
        c.expectEqual(model.ran.last, "Year", "Return on a submenu row runs nothing")
        c.expect(tree.hasOpenContextMenu, "opening a submenu keeps the menu open")
        c.expect(tree.elementTree.contains("\"Album\""), "down ×3 lands on Group by and Return opens it")
        tree.key("return")
        c.expectEqual(model.ran.last, "Album", "Return runs the first submenu row")
        tree.click(text: "Sort")
        tree.key("s")
        tree.key("return")
        c.expectEqual(model.ran.last, "Shuffle", "type-select jumps to the row starting with the letter")
        c.expect(!model.shuffle, "checked row toggled")
        // Escape and outside click close.
        tree.click(text: "Sort")
        c.expect(tree.key("escape"), "Escape is handled")
        c.expect(!tree.hasOpenContextMenu, "Escape closes the menu")
        tree.click(text: "Sort")
        tree.click(at: Point(x: 500, y: 300))
        c.expect(!tree.hasOpenContextMenu, "a click outside closes the menu")
        // Right-click opens the same menu.
        c.expect(tree.rightClick(text: "Right-click here"), "right-click opens the context menu")
        c.expect(tree.click(text: "Artist"), "its row runs")
        c.expectEqual(model.ran.last, "Artist", "the context menu action ran")
    },

    Check("design.table-headings") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = TableModel(count: 100_000)
        let tree = ViewTree(GroupedTableScreen(model: model, font: font).theme(.pgr))
        tree.proposedSize = ProposedViewSize(Size(width: 400, height: 400))
        let dump = tree.elementTree
        c.expect(dump.contains("\"Group 0\"") && dump.contains("\"Group 1\"") && dump.contains("\"Track 1\""), "headings and rows are shown")
        c.expect(countLines(dump, "TableRowView") + countLines(dump, "TableHeadingView") <= 17, "only what fits is built")
        tree.click(text: "Group 1")
        c.expect(model.selection.isEmpty, "a heading is not selectable")
        tree.click(text: "Track 9")
        tree.key("down")
        c.expectEqual(model.selection, [11], "down skips the heading")
        tree.key("shift+up"); tree.key("shift+up")
        c.expectEqual(model.selection, [8, 9, 11], "a range leaves headings out")
        tree.key("cmd+a")
        c.expect(!model.selection.contains(0) && !model.selection.contains(10) && model.selection.count == 90_000, "⌘A selects rows, not headings")
        tree.key("delete")
        c.expectEqual(model.menuRan.last?.count, 90_000, "Delete runs onDelete with the selection")
        tree.click(text: "Track 1")
        tree.key("z")
        c.expectEqual(model.selection, [15], "type-select jumps to the row starting with the letter")
        tree.click(text: "Track 1")
        tree.key("t")
        c.expectEqual(model.selection, [2], "a click starts afresh; a letter finds the next row after the cursor")
        for k in ["r", "a", "c", "k", "space", "3"] { tree.key(k) }
        c.expectEqual(model.selection, [3], "typing on narrows to the row with that prefix")
        tree.click(text: "Track 4")
        c.expect(!tree.key("space") && model.selection == [4], "a space with nothing typed is left to the app (play and pause)")
        tree.key("end")
        c.expectEqual(model.selection, [99_999], "End selects the last row")
        let last = tree.elementTree
        c.expect(last.contains("\"Track 99999\"") && last.contains("\"Group 9999\""), "and scrolls the taller headings into account")
        let rendered = tree.render(background: Theme.pgr.colors.background)
        c.expect(rendered.width > 0, "renders")

        let marked = TableModel(count: 1_000)
        let mtree = ViewTree(MarkerTableScreen(model: marked, font: font).theme(.pgr))
        mtree.proposedSize = ProposedViewSize(Size(width: 400, height: 300))
        c.expect(countLines(mtree.elementTree, "\"HR\"") >= 5 && mtree.elementTree.contains("\"Track 1\""), "badges show after the text on even rows")
        mtree.click(text: "Track 3")
        c.expect(marked.activated == [3] && marked.selection == [3], "a single click plays with activatesOnClick")
        c.expect(mtree.elementTree.contains("\"♪\"") && !mtree.elementTree.contains("\"4\""), "the playing row's speaker replaces its number")
        mtree.click(text: "Track 5", modifiers: .command)
        c.expectEqual(marked.activated, [3], "a ⌘-click only selects")
    },

    Check("design.sheet") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let model = SheetModel()
        let tree = ViewTree(SheetScreen(model: model, font: font).theme(.pgr))
        tree.proposedSize = ProposedViewSize(Size(width: 560, height: 360))
        c.expect(tree.click(text: "Behind"), "the view works before the sheet opens")
        c.expectEqual(model.behind, 1, "button ran")
        tree.click(text: "Open")
        c.expect(tree.elementTree.contains("\"New Playlist\""), "the sheet shows its title")
        c.expect(tree.elementTree.contains("focused"), "focus moves into the sheet")
        tree.click(text: "Behind")
        c.expectEqual(model.behind, 1, "the view under the dim takes no clicks")
        for _ in 0..<6 {
            tree.key("tab")
            let line = tree.elementTree.split(separator: "\n").first { $0.contains("focused") }.map(String.init) ?? ""
            c.expect(!line.contains("Behind") && !line.contains("Open"), "Tab keeps focus inside the sheet: \(line)")
        }
        tree.key("escape")
        c.expect(!model.presented, "Escape closes the sheet")
        c.expectEqual(model.cancelled, 1, "through the cancel button")
        tree.click(text: "Open")
        tree.key("return")
        c.expectEqual(model.created, 1, "Return runs the primary button")
        c.expect(!model.presented, "and closes the sheet")
        tree.click(text: "Open")
        tree.click(text: "Create")
        c.expectEqual(model.created, 2, "clicking a sheet button runs it")
        c.expect(tree.click(text: "Behind"), "after closing, the view works again")
        c.expectEqual(model.behind, 2, "button ran again")
        model.name = ""
        tree.click(text: "Open")
        c.expect(tree.elementTree.contains("\"Add tracks by dragging them onto it.\"") && tree.elementTree.contains("\"0 letters\""),
                 "the subtitle and the status line show")
        tree.click(text: "Create")
        tree.key("return")
        c.expect(model.created == 2 && model.presented, "a disabled primary button runs neither on click nor on Return")
    },

    Check("design.tooltip") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        let tree = ViewTree(TooltipScreen(font: font).theme(.pgr))
        let bg = Theme.pgr.colors.background
        let plain = tree.render(background: bg)
        c.expect(!tree.elementTree.contains("random order"), "no tooltip is built before hovering")
        if let p = tree.point(ofText: "Shuffle") { tree.pointerMoved(to: p) }
        c.expect(tree.elementTree.contains("\"Play the queue in random order\""), "hovering builds the tooltip")
        c.expect(tree.render(background: bg) == plain, "it is not drawn before the delay")
        _ = tree.tick(Tooltip.delay / 2)
        c.expect(tree.render(background: bg) == plain, "nor halfway through it")
        _ = tree.tick(Tooltip.delay)
        c.expect(tree.render(background: bg) != plain, "it shows after the delay")
        tree.pointerMoved(to: Point(x: 350, y: 110))
        c.expect(!tree.elementTree.contains("random order"), "leaving removes it at once")
        c.expect(tree.render(background: bg) == plain, "and nothing is left drawn")
        if let p = tree.point(ofText: "Shuffle") {
            tree.pointerMoved(to: p)
            _ = tree.tick(Tooltip.delay * 2)
            c.expect(tree.render(background: bg) != plain, "it shows again")
            tree.pointerDown(at: p)
            c.expect(tree.render(background: bg) == plain, "a press hides it")
        }
    },

    Check("design.tooltip-on-top") { c in
        let font = Font(try TextReference.font(root: c.root, "Geist-Regular.otf"), size: 13)
        // A clipped cover with a title drawn after it, right where the label goes; one more at the
        // window's bottom right corner.
        let tree = ViewTree(ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Color(hex: 0x203040).frame(width: 120, height: 60).help("Show album").accessibilityIdentifier("cover").clipped()
                Color(hex: 0xFFFFFF).frame(width: 300, height: 60)
            }
            Color(hex: 0x203040).frame(width: 30, height: 20).help("A long line of help that wraps when the window is narrow").accessibilityIdentifier("corner")
                .frame(width: 300, height: 200, alignment: .bottomTrailing)
        }.frame(width: 300, height: 200).font(font).theme(.pgr))
        tree.proposedSize = ProposedViewSize(Size(width: 300, height: 200))
        let bg = Theme.pgr.colors.background
        let plain = tree.render(background: bg)
        guard let cover = tree.point(ofID: "cover"), let corner = tree.point(ofID: "corner") else { return c.fail("no cover") }
        tree.pointerMoved(to: cover)
        _ = tree.tick(Tooltip.delay * 2)
        let shown = tree.render(background: bg)
        guard let f = tree.frame(ofID: "tooltip") else { return c.fail("no label") }
        func pixel(_ b: Bitmap, _ x: Double, _ y: Double) -> [UInt8] {
            let i = (Int(y) * b.width + Int(x)) * 4
            return Array(b.pixels[i..<i + 3])
        }
        c.expect(f.minY >= 60 && f.minY < 80, "the label sits under the cover: \(f)")
        c.expect(pixel(shown, f.minX + 4, f.midY) != pixel(plain, f.minX + 4, f.midY), "it covers the view drawn after it")
        tree.pointerMoved(to: corner)
        _ = tree.tick(Tooltip.delay * 2)
        _ = tree.render(background: bg)
        guard let g = tree.frame(ofID: "tooltip") else { return c.fail("no label at the corner") }
        c.expect(g.minX >= 0 && g.maxX <= 300 && g.maxY <= 180, "by the corner it stays inside, above its view: \(g)")
        c.expect(g.height > f.height, "a long line wraps")
    },
]
