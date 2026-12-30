// Customize's app side: element styles, design tokens and the pane layout on top of Polymer's
// `CustomizeState` (selection, hover, undo/redo, workspaces), saved as JSON in
// `<app data>/i2s-polymer/customize.v2.json` (`--data` moves it; screens and tests keep it in
// memory). Import is lenient and reads both Polymer's document and meimei's `customize.v2`
// shape (`styles` / `tokens` / `layout` / `workspaces`); unknown elements are skipped.
import Polymer

/// The panel's sections.
enum InspectorTab: String, CaseIterable, Sendable {
    case themes, mix, color, type, shape, layout, player, library, controls, animations, parts, saved
}

@MainActor
@Observable
final class CustomizeStore {
    static let fileName = "customize.v2.json"
    static let knownIDs = Set(CustomElement.allCases.map(\.rawValue))

    let engine = CustomizeState()
    var tab: InspectorTab = .themes
    /// The page on screen: a search shows its results where the parts are.
    var shownTab: InspectorTab { search.isEmpty ? tab : .parts }
    /// The studio's element search.
    var search = ""
    /// "Copy style" keeps it here for "Paste".
    var clipboard: ElementStyle?
    /// Keys the last import skipped.
    private(set) var skipped: [String] = []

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
        // i2s names every part itself: Polymer's table and menus are inside those parts.
        engine.selectsBuiltIns = false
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

    /// Each text part's weight in the design, noted as it draws (not observed: read by the
    /// Look panel and the quick bar, which draw after the part).
    @ObservationIgnored private var designWeights: [CustomElement: TextWeight] = [:]
    func noteDesignWeight(_ e: CustomElement, _ w: TextWeight) { if designWeights[e] == nil { designWeights[e] = w } }
    /// The weight the part shows: its own, else the design's.
    func weight(_ e: CustomElement) -> TextWeight { style(e).weight ?? designWeights[e] ?? .regular }
    /// The design's weight of a part.
    func designWeight(_ e: CustomElement) -> TextWeight { designWeights[e] ?? .regular }

    /// The window's tokens and pane layout, set only when they change (views reading them stay put otherwise).
    private(set) var tokens = DesignTokens()
    /// Tokens read from the file with values the theme now holds, until `link(themes:)` moves them.
    @ObservationIgnored private var legacyTokens: DesignTokens?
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
    /// Set only when they change, so a style edit does not re-evaluate the table.
    private(set) var tableColumns = TableColumns()

    func setTableColumns(_ columns: TableColumns, coalesce: String? = nil) {
        engine.setLayout(columns == TableColumns() ? nil : columns, named: "table", coalesce: coalesce)
        changed()
    }

    /// "Customize <element>…": the last entry of every right-click menu outside Customize mode.
    func menuEntry(_ e: CustomElement) -> MenuEntry {
        .action("Customize \(e.label.capitalizedFirst)…", icon: "paintbrush.pointed") { [self] in
            isCustomizing = true
            engine.select(e.rawValue)
        }
    }

    /// Selects `e` and shows its style (a search result, a list row).
    func reveal(_ e: CustomElement) {
        isCustomizing = true
        engine.select(e.rawValue)
        search = ""
        tab = .parts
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

    /// The panes to show and hide, for a pane's right-click menu.
    var panesMenu: MenuEntry {
        .submenu("Panes", ([.nowPlaying, .browse, .playlists, .lyrics] + PaneID.extras).map { p in
            .action(p.title, checked: !layout.hidden.contains(p)) { [self] in togglePane(p) }
        })
    }

    func reset(_ e: CustomElement) { engine.reset(e.key); changed() }

    func resetAll() { engine.resetAll(); changed() }

    func undo() { engine.undo(); changed() }
    func redo() { engine.redo(); changed() }

    // MARK: One undo for the studio (styles and the theme, in the order they were edited)

    enum UndoKind { case style, theme, setting }
    @ObservationIgnored private var undoOrder: [UndoKind] = []
    @ObservationIgnored private var redoOrder: [UndoKind] = []
    @ObservationIgnored private weak var themes: ThemeManager?
    /// The options' own steps (AppSettings keeps no history): what they were before each edit made
    /// while customizing. A slider's changes of one option merge.
    @ObservationIgnored private weak var settings: AppSettings?
    private var settingUndo: [AppSettingsData] = []
    private var settingRedo: [AppSettingsData] = []
    @ObservationIgnored private var lastSetting: (names: [String], at: Duration)?
    @ObservationIgnored private var restoresSettings = false

    private func settingsChanged(from old: AppSettingsData, to new: AppSettingsData) {
        guard isCustomizing, !restoresSettings else { return }
        let names = zip(Mirror(reflecting: old).children, Mirror(reflecting: new).children)
            .filter { String(describing: $0.value) != String(describing: $1.value) }.compactMap { $0.0.label }
        let now = Platform.clock.uptime
        defer { lastSetting = (names, now) }
        if let last = lastSetting, last.names == names, now - last.at < .milliseconds(700), undoOrder.last == .setting { return }
        settingUndo.append(old)
        if settingUndo.count > 200 { settingUndo.removeFirst() }
        settingRedo.removeAll()
        recordStep(.setting)
    }

    /// Sets the options without making a step.
    private func restore(_ d: AppSettingsData) {
        restoresSettings = true
        settings?.data = d
        restoresSettings = false
        lastSetting = nil
    }

    private func stepSettings(redo: Bool) {
        guard let settings, let d = redo ? settingRedo.popLast() : settingUndo.popLast() else { return }
        if redo { settingUndo.append(settings.data) } else { settingRedo.append(settings.data) }
        restore(d)
    }

    /// Orders the theme's undo steps with the styles' (the window's theme; called by the studio),
    /// and lets a look set the tokens and settings it carries.
    func link(themes: ThemeManager, settings: AppSettings) {
        guard self.themes !== themes else { return }
        self.themes = themes
        self.settings = settings
        settings.onEdit = { [weak self] old, new in self?.settingsChanged(from: old, to: new) }
        migrateTokens(into: themes)
        themes.onUndoStep = { [weak self] in self?.recordStep(.theme) }
        engine.onUndoStep = { [weak self] in self?.recordStep(.style) }
        themes.captureStyle = { [weak self] in LookStyle(tokens: self?.tokens ?? DesignTokens(), layout: self?.layout ?? .standard, settings: settings.data) }
        themes.applyStyle = { [weak self] style in
            if let self {
                var t = self.tokens
                style.apply(to: &t)
                self.engine.setLayout(t == DesignTokens() ? nil : t, named: "tokens", undoable: false)
                self.engine.setLayout(style.layout == .standard ? nil : style.layout, named: "panes", undoable: false)
                self.changed()
            }
            var d = settings.data
            style.apply(to: &d)
            if d != settings.data { if let self { self.restore(d) } else { settings.data = d } }
        }
    }

    /// The accent override, panel strength and border width once lived in the tokens as well as
    /// the theme; the theme is now their one home, so values found on load move there.
    private func migrateTokens(into themes: ThemeManager) {
        guard let t = legacyTokens else { return }
        legacyTokens = nil
        let d = DesignTokens()
        var theme = themes.theme
        if let hex = t.accent {
            theme.accentMode = .fixed
            theme.colors.accent = ThemeColor(hex)
        }
        if t.panelOpacity != d.panelOpacity {
            theme.glass.contentOpacity = min(1, max(0, theme.glass.contentOpacity + t.panelOpacity - theme.glass.panelOpacity))
            theme.glass.panelOpacity = t.panelOpacity
        }
        if t.borderWidth == 0 { theme.lineWidth = 0 }
        themes.theme = theme    // not an undo step: the look is the same as before
    }

    private func recordStep(_ kind: UndoKind) {
        undoOrder.append(kind)
        if undoOrder.count > 400 { undoOrder.removeFirst() }
        redoOrder.removeAll()
    }

    private func can(_ kind: UndoKind, redo: Bool) -> Bool {
        switch kind {
        case .style: redo ? engine.canRedo : engine.canUndo
        case .theme: redo ? themes?.canRedo ?? false : themes?.canUndo ?? false
        case .setting: redo ? !settingRedo.isEmpty : !settingUndo.isEmpty
        }
    }

    var canUndoAll: Bool { engine.canUndo || themes?.canUndo ?? false || !settingUndo.isEmpty }
    var canRedoAll: Bool { engine.canRedo || themes?.canRedo ?? false || !settingRedo.isEmpty }

    /// Undoes the newest edit, style or theme (⌘Z while customizing).
    func undoAll() { step(redo: false) }
    /// Redoes the newest undone edit (⇧⌘Z).
    func redoAll() { step(redo: true) }

    private func step(redo: Bool) {
        var kind: UndoKind?
        while let k = redo ? redoOrder.popLast() : undoOrder.popLast() {
            if can(k, redo: redo) { kind = k; break }
        }
        // Steps from before the link (or past its log) fall back to whichever side has one.
        guard let k = kind ?? ([UndoKind.style, .theme, .setting].first { can($0, redo: redo) }) else { return }
        if redo { undoOrder.append(k) } else { redoOrder.append(k) }
        switch (k, redo) {
        case (.style, false): self.undo()
        case (.style, true): self.redo()
        case (.theme, false): themes?.undo()
        case (.theme, true): themes?.redo()
        case (.setting, _): stepSettings(redo: redo)
        }
    }

    func copyStyle(_ e: CustomElement) { clipboard = style(e) }

    func pasteStyle(to elements: [CustomElement]) {
        guard let clipboard else { return }
        edit(elements) { $0 = clipboard }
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
        if let t = known.layout(DesignTokens.self, named: "tokens"), t.hasLegacy {
            legacyTokens = t
            let clean = t.withoutLegacy
            known.setLayout(clean == DesignTokens() ? nil : clean, named: "tokens")
        }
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
            let c = engine.layout(TableColumns.self, named: "table") ?? TableColumns()
            if c != tableColumns { tableColumns = c }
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

    /// Before quitting: writes a change still waiting its 0.4 s.
    func finishSaving() { if let saving, !saving.isCancelled { saveNow() } }

    func saveNow() {
        saving?.cancel()
        guard let file else { return }
        try? files.createDirectory(Path.parent(file))
        try? files.writeAtomically(Array(engine.exportJSON().pretty.utf8), to: file)
        savedRevision = engine.revision
    }
}

extension CustomizeStore {
    /// Customize mode's keys, live only while customizing: ⌘Z / ⇧⌘Z undo and redo style and theme
    /// edits in the order they were made, Escape leaves.
    /// Commands rather than a key handler on the window, so they work with nothing focused.
    func register(in registry: CommandRegistry) {
        let on: @MainActor @Sendable () -> Bool = { [weak self] in self?.isCustomizing ?? false }
        let list = [
            Command(id: "customize.undo", title: "Undo Customize Edit", category: "Customize", shortcut: KeyShortcut("z", modifiers: .command),
                    isEnabled: on) { [weak self] in self?.undoAll() },
            Command(id: "customize.redo", title: "Redo Customize Edit", category: "Customize", shortcut: KeyShortcut("z", modifiers: [.command, .shift]),
                    isEnabled: on) { [weak self] in self?.redoAll() },
            Command(id: "customize.done", title: "Done Customizing", category: "Customize", shortcut: KeyShortcut(.escape),
                    isEnabled: on) { [weak self] in
                // The first Escape closes the part's sheet; the next ends Customize.
                guard let self else { return }
                if self.engine.selection.isEmpty { self.isCustomizing = false } else { self.engine.clearSelection() }
            },
        ]
        registry.register(list)
    }
}

/// One element's style, observed on its own.
@MainActor
@Observable
final class StyleCell {
    var style: ElementStyle
    init(_ style: ElementStyle) { self.style = style }
}
