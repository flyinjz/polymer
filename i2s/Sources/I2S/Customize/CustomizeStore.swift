// Customize's app side: element styles, design tokens and the pane layout on top of Polymer's
// `CustomizeState` (selection, hover, undo/redo, workspaces), saved as JSON in
// `<app data>/i2s-polymer/customize.v2.json` (`--data` moves it; screens and tests keep it in
// memory). Import is lenient and reads both Polymer's document and meimei's `customize.v2`
// shape (`styles` / `tokens` / `layout` / `workspaces`); unknown elements are skipped.
//
// STATUS (studio redesign, 2026-12-12):
// Done: studio (CustomizeStudio.swift: Style/Elements/Theme/Window/Files, search, per-section reset),
// per-element observation (StyleCell here, per-key cells in Polymer's CustomizeState), theme creator +
// named themes + presets (Theme/ThemeLibrary.swift, theme.json v2 migrates), gradient/radius/tracking/shadow drawn.
// Left: wire studio screens' App registration, gradient under PanelBox glass (Sidebar/ is not ours), icon tint.
import Polymer

enum InspectorTab: String, CaseIterable, Sendable {
    case style, elements, theme, window, files
    // The inspector's older tab names (screens and tests use them).
    static let element = InspectorTab.style, layers = InspectorTab.elements
    static let global = InspectorTab.window, spaces = InspectorTab.files
}

@MainActor
@Observable
final class CustomizeStore {
    static let fileName = "customize.v2.json"
    static let knownIDs = Set(CustomElement.allCases.map(\.rawValue))

    let engine = CustomizeState()
    var tab: InspectorTab = .style
    /// The studio's element search.
    var search = ""
    /// "Copy style" keeps it here for "Paste".
    var clipboard: ElementStyle?
    /// Keys the last import skipped.
    private(set) var skipped: [String] = []
    /// Snap lines of the pane being resized.
    var guides: [PaneGuide] = []

    @ObservationIgnored let file: String?
    @ObservationIgnored private let files: any FileSystem
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var savedRevision = -1
    @ObservationIgnored private var cells: [CustomElement: StyleCell] = [:]
    @ObservationIgnored private var syncedDocument = CustomizeDocument()

    /// `folder` nil: nothing is read or written.
    init(folder: String? = nil, files: any FileSystem = Platform.files) {
        file = folder.map { Path.join($0, Self.fileName) }
        self.files = files
        load()
    }

    // MARK: Reading

    var isCustomizing: Bool {
        get { engine.isCustomizing }
        set {
            engine.isCustomizing = newValue
            if !newValue { engine.hoveredTarget = nil }
        }
    }

    /// Reads only `e`'s cell: an edit re-evaluates only the views of the elements it changed.
    func style(_ e: CustomElement) -> ElementStyle {
        if let c = cells[e] { return c.style }
        let c = StyleCell(engine.style(ElementStyle.self, for: e.key) ?? ElementStyle())
        cells[e] = c
        return c.style
    }

    func customization(_ e: CustomElement) -> ElementCustomization { engine.customization(for: e.key) }

    /// The window's tokens and pane layout, set only when they change (views reading them stay put otherwise).
    private(set) var tokens = DesignTokens()
    private(set) var layout = PaneLayout.standard

    var selected: [CustomElement] { engine.selection.compactMap(CustomElement.from(key:)) }

    var primary: CustomElement? { engine.selectedTarget.flatMap(CustomElement.from(key:)) }

    // MARK: Changing (each call one undo step; the same `coalesce` tag merges a drag)

    /// Changes the style of every selected element (or `elements`).
    func edit(_ elements: [CustomElement]? = nil, coalesce: String? = nil, _ change: (inout ElementStyle) -> Void) {
        var values: [String: ElementStyle] = [:]
        for e in elements ?? selected {
            var s = style(e)
            change(&s)
            values[e.key] = s
        }
        guard !values.isEmpty else { return }
        engine.setStyles(values, coalesce: coalesce)
        changed()
    }

    func setTokens(coalesce: String? = nil, _ change: (inout DesignTokens) -> Void) {
        var t = tokens
        change(&t)
        engine.setLayout(t == DesignTokens() ? nil : t, named: "tokens", coalesce: coalesce)
        changed()
    }

    func setLayout(_ layout: PaneLayout?, coalesce: String? = nil) {
        engine.setLayout(layout == .standard ? nil : layout, named: "panes", coalesce: coalesce)
        changed()
    }

    /// The track table's column order and widths, from header drags (part of the layout: undo, workspaces).
    var tableColumns: TableColumns { _ = engine.revision; return engine.layout(TableColumns.self, named: "table") ?? TableColumns() }

    func setTableColumns(_ columns: TableColumns, coalesce: String? = nil) {
        engine.setLayout(columns == TableColumns() ? nil : columns, named: "table", coalesce: coalesce)
        changed()
    }

    /// "Customize <element>…": the last entry of every right-click menu outside Customize mode.
    func menuEntry(_ e: CustomElement) -> MenuEntry {
        .action("Customize \(e.label.capitalizedFirst)…") { [self] in
            isCustomizing = true
            engine.select(e.rawValue)
            tab = .element
        }
    }

    /// Selects `e` and shows its style (a search result, a list row).
    func reveal(_ e: CustomElement) {
        isCustomizing = true
        engine.select(e.rawValue)
        search = ""
        tab = .style
    }

    /// Changes the scale, move or visibility of the selection (or `elements`): one undo step.
    func place(_ elements: [CustomElement]? = nil, coalesce: String? = nil, _ change: (inout ElementCustomization) -> Void) {
        engine.update((elements ?? selected).map(\.key), coalesce: coalesce, change)
        changed()
    }

    func unhide(_ e: CustomElement) {
        if let pane = PaneID.allCases.first(where: { $0.element == e }), layout.hidden.contains(pane) {
            var l = layout
            l.hidden.remove(pane)
            setLayout(l)
        }
        if customization(e).isHidden { engine.unhide(e.key); changed() }
    }

    func hide(_ e: CustomElement) {
        if let pane = PaneID.allCases.first(where: { $0.element == e }) {
            var l = layout
            l.hidden.insert(pane)
            setLayout(l)
        } else {
            engine.hide(e.key)
            changed()
        }
    }

    /// Shows a hidden pane or hides a shown one (the player bar's lyrics button).
    func togglePane(_ pane: PaneID) {
        var l = layout
        if l.hidden.contains(pane) { l.hidden.remove(pane) } else { l.hidden.insert(pane) }
        setLayout(l)
    }

    func reset(_ e: CustomElement) { engine.reset(e.key); changed() }

    func resetAll() { engine.resetAll(); changed() }

    func undo() { engine.undo(); changed() }
    func redo() { engine.redo(); changed() }

    func copyStyle(_ e: CustomElement) { clipboard = style(e) }

    func pasteStyle(to elements: [CustomElement]) {
        guard let clipboard else { return }
        edit(elements) { $0 = clipboard }
    }

    /// Arrow keys: nudge the selection by `dx`, `dy` points.
    func nudge(dx: Double, dy: Double) {
        engine.update(engine.selection, coalesce: "nudge") { $0.offset = Point(x: $0.offset.x + dx, y: $0.offset.y + dy) }
        changed()
    }

    // MARK: Workspaces

    func saveWorkspace(_ name: String) {
        let n = name.trimmingSpaces
        guard !n.isEmpty else { return }
        engine.saveWorkspace(n)
        changed(force: true)
    }

    func applyWorkspace(_ name: String) { engine.applyWorkspace(name); changed(force: true) }

    func deleteWorkspace(_ name: String) { engine.deleteWorkspace(name); changed(force: true) }

    // MARK: Files

    func exportJSON() -> JSON { engine.exportJSON() }

    /// Replaces everything from `json` (one undo step), leniently; returns the skipped keys.
    @discardableResult
    func importJSON(_ json: JSON) -> [String] {
        skipped = engine.importJSON(Self.fromMeimei(json) ?? json, knownIDs: Self.knownIDs)
        changed(force: true)
        return skipped
    }

    func importFile(_ path: String) -> String? {
        guard let bytes = try? files.read(path) else { return "Could not read \(path)." }
        guard let json = try? JSON.parse(bytes) else { return "\(Path.fileName(path)) is not JSON." }
        let s = importJSON(json)
        return s.isEmpty ? nil : "Skipped \(s.count) unknown \(s.count == 1 ? "entry" : "entries")."
    }

    func exportFile(_ path: String) -> Bool {
        (try? files.writeAtomically(Array(exportJSON().pretty.utf8), to: path)) != nil
    }

    /// meimei's stored `CustomizeState` as Polymer's document; nil when `json` is not in that shape.
    static func fromMeimei(_ json: JSON) -> JSON? {
        guard let top = json.object, top["elements"] == nil,
              top["styles"] != nil || top["tokens"] != nil || top["layout"] != nil else { return nil }
        func document(_ o: [String: JSON]) -> JSON {
            var elements: [String: JSON] = [:]
            for (k, v) in o["styles"]?.object ?? [:] { elements["#" + k] = ["style": v] }
            var layouts: [String: JSON] = [:]
            if let t = o["tokens"] { layouts["tokens"] = t }
            if let l = o["layout"] { layouts["panes"] = l }
            return ["version": 2, "elements": .object(elements), "layouts": .object(layouts)]
        }
        guard case .object(var out) = document(top) else { return nil }
        var spaces: [String: JSON] = [:]
        var active: String?
        for w in top["workspaces"]?.array ?? [] {
            guard let o = w.object, let name = o["name"]?.string else { continue }
            spaces[name] = document(o)
            if o["id"] == top["activeWorkspaceID"], top["activeWorkspaceID"] != nil { active = name }
        }
        if !spaces.isEmpty { out["workspaces"] = .object(spaces) }
        if let active { out["activeWorkspace"] = .string(active) }
        return .object(out)
    }

    // MARK: Persistence

    private func load() {
        guard let file, let bytes = try? files.read(file), let json = try? JSON.parse(bytes) else { return }
        // Through an in-memory store so loading starts a fresh undo history.
        let known = CustomizeState()
        skipped = known.importJSON(Self.fromMeimei(json) ?? json, knownIDs: Self.knownIDs)
        let settings = SettingsStore()
        settings.set(known.exportJSON(), forKey: "customize")
        engine.load(from: settings, key: "customize")
        savedRevision = engine.revision
        sync()
    }

    /// Copies what the last change touched into the cells and the token, layout and column values.
    private func sync() {
        let doc = engine.document
        guard doc != syncedDocument else { return }
        let old = syncedDocument
        syncedDocument = doc
        if old.styles != doc.styles {
            for (e, c) in cells where old.styles[e.key] != doc.styles[e.key] || old.styles[e.rawValue] != doc.styles[e.rawValue] {
                let s = engine.style(ElementStyle.self, for: e.key) ?? ElementStyle()
                if c.style != s { c.style = s }
            }
        }
        if old.layouts != doc.layouts {
            let t = engine.layout(DesignTokens.self, named: "tokens") ?? DesignTokens()
            if t != tokens { tokens = t }
            let l = engine.layout(PaneLayout.self, named: "panes") ?? .standard
            if l != layout { layout = l }
        }
    }

    /// Syncs, then writes 0.4 s after the last change (as meimei's coalescing writer).
    func changed(force: Bool = false) {
        sync()
        guard file != nil, force || engine.revision != savedRevision else { return }
        saving?.cancel()
        saving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saving?.cancel()
        guard let file else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(Array(engine.exportJSON().pretty.utf8), to: file)
        savedRevision = engine.revision
    }
}

/// One element's style, observed on its own.
@MainActor
@Observable
final class StyleCell {
    var style: ElementStyle
    init(_ style: ElementStyle) { self.style = style }
}

/// A line a resized pane's edge snapped to.
struct PaneGuide: Equatable, Hashable, Sendable {
    enum Axis: Sendable { case x, y }
    var axis: Axis
    var position: Double
}
