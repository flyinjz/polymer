// Built-in Customize engine: per-element overrides for visibility, scale, offset,
// colours, padding, and corner radius keyed by `#id` or deterministic `Node.stablePath`.
import Observation
import PolymerApp
import PolymerBase
import PolymerUI

/// Per-element user customization overrides, deterministically serializable to JSON.
public struct ElementCustomization: Equatable, Hashable, Sendable {
    public static let minScale: Double = 0.5
    public static let maxScale: Double = 2.0

    public var isHidden: Bool
    public var scale: Double
    public var offset: Point
    public var foregroundColor: Color?
    public var backgroundColor: Color?
    public var accentColor: Color?
    public var paddingOverride: EdgeInsets?
    public var cornerRadiusOverride: Double?

    public init(
        isHidden: Bool = false,
        scale: Double = 1.0,
        offset: Point = .zero,
        foregroundColor: Color? = nil,
        backgroundColor: Color? = nil,
        accentColor: Color? = nil,
        paddingOverride: EdgeInsets? = nil,
        cornerRadiusOverride: Double? = nil
    ) {
        self.isHidden = isHidden
        self.scale = Self.clampScale(scale)
        self.offset = offset
        self.foregroundColor = foregroundColor
        self.backgroundColor = backgroundColor
        self.accentColor = accentColor
        self.paddingOverride = paddingOverride
        self.cornerRadiusOverride = cornerRadiusOverride
    }

    public static let `default` = ElementCustomization()

    public var isDefault: Bool { self == .default }

    public static func clampScale(_ value: Double) -> Double {
        min(max(value, minScale), maxScale)
    }

    // MARK: Deterministic JSON Serialization

    public func toJSON() -> JSON {
        var obj: [String: JSON] = [:]
        if isHidden { obj["isHidden"] = .bool(true) }
        if scale != 1.0 { obj["scale"] = .number(scale) }
        if offset != .zero {
            obj["offset"] = .object(["x": .number(offset.x), "y": .number(offset.y)])
        }
        if let fg = foregroundColor { obj["foregroundColor"] = Self.colorToJSON(fg) }
        if let bg = backgroundColor { obj["backgroundColor"] = Self.colorToJSON(bg) }
        if let acc = accentColor { obj["accentColor"] = Self.colorToJSON(acc) }
        if let pad = paddingOverride {
            obj["paddingOverride"] = .object([
                "top": .number(pad.top),
                "leading": .number(pad.leading),
                "bottom": .number(pad.bottom),
                "trailing": .number(pad.trailing),
            ])
        }
        if let cr = cornerRadiusOverride { obj["cornerRadiusOverride"] = .number(cr) }
        return .object(obj)
    }

    public static func fromJSON(_ json: JSON) -> ElementCustomization? {
        guard let obj = json.object else { return nil }
        let isHidden = obj["isHidden"]?.bool ?? false
        let scale = clampScale(obj["scale"]?.double ?? 1.0)
        var offset = Point.zero
        if let off = obj["offset"]?.object, let x = off["x"]?.double, let y = off["y"]?.double {
            offset = Point(x: x, y: y)
        }
        let fg = obj["foregroundColor"].flatMap(colorFromJSON)
        let bg = obj["backgroundColor"].flatMap(colorFromJSON)
        let acc = obj["accentColor"].flatMap(colorFromJSON)
        var pad: EdgeInsets? = nil
        if let p = obj["paddingOverride"]?.object,
           let top = p["top"]?.double,
           let leading = p["leading"]?.double,
           let bottom = p["bottom"]?.double,
           let trailing = p["trailing"]?.double {
            pad = EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
        }
        let cr = obj["cornerRadiusOverride"]?.double
        return ElementCustomization(
            isHidden: isHidden,
            scale: scale,
            offset: offset,
            foregroundColor: fg,
            backgroundColor: bg,
            accentColor: acc,
            paddingOverride: pad,
            cornerRadiusOverride: cr
        )
    }

    private static func colorToJSON(_ c: Color) -> JSON {
        .object([
            "r": .number(c.red),
            "g": .number(c.green),
            "b": .number(c.blue),
            "a": .number(c.opacity),
        ])
    }

    private static func colorFromJSON(_ json: JSON) -> Color? {
        guard let o = json.object,
              let r = o["r"]?.double,
              let g = o["g"]?.double,
              let b = o["b"]?.double else { return nil }
        let a = o["a"]?.double ?? 1.0
        return Color(red: r, green: g, blue: b, opacity: a)
    }
}

/// Everything Customize stores, as one value: snapshots of it are the undo steps and the workspaces.
public struct CustomizeDocument: Equatable, Sendable {
    /// Built-in overrides (hide, scale, move, colours) per target key.
    public var overrides: [String: ElementCustomization] = [:]
    /// App-defined style payload per target key (borders, ticks, depth, text, ...), as JSON.
    public var styles: [String: JSON] = [:]
    /// Section order per page id.
    public var sections: [String: [String]] = [:]
    /// App-defined layouts by name (for example the pane layout), as JSON.
    public var layouts: [String: JSON] = [:]

    public init() {}

    public var isEmpty: Bool { self == CustomizeDocument() }

    /// Deterministic JSON: `{"elements":{key:{...overrides, "style":payload}}, "sections":{...}, "layouts":{...}}`.
    public func toJSON() -> JSON {
        var elements: [String: JSON] = [:]
        for key in Set(overrides.keys).union(styles.keys) {
            var obj = overrides[key].flatMap { $0.isDefault ? nil : $0.toJSON().object } ?? [:]
            if let style = styles[key] { obj["style"] = style }
            if !obj.isEmpty { elements[key] = .object(obj) }
        }
        var out: [String: JSON] = ["elements": .object(elements)]
        if !sections.isEmpty { out["sections"] = .object(sections.mapValues { .array($0.map { .string($0) }) }) }
        if !layouts.isEmpty { out["layouts"] = .object(layouts) }
        return .object(out)
    }

    /// Reads a document leniently: malformed entries, and elements not in `knownIDs` (when given), are
    /// skipped and their keys added to `skipped`. A bare `{key: overrides}` map (the first format) also reads.
    public static func fromJSON(_ json: JSON, knownIDs: Set<String>? = nil, skipped: inout [String]) -> CustomizeDocument {
        var doc = CustomizeDocument()
        guard let top = json.object else { skipped.append("(document is not an object)"); return doc }
        let isV2 = top["elements"] != nil || top["version"] != nil
        let elements = isV2 ? (top["elements"]?.object ?? [:]) : top
        for (key, value) in elements {
            let bare = key.hasPrefix("#") ? String(key.dropFirst()) : key
            if let knownIDs, !knownIDs.contains(bare), !knownIDs.contains(key) { skipped.append(key); continue }
            guard let obj = value.object, let c = ElementCustomization.fromJSON(value) else { skipped.append(key); continue }
            if !c.isDefault { doc.overrides[key] = c }
            if let style = obj["style"], style.object != nil { doc.styles[key] = style }
        }
        if isV2 {
            for (page, list) in top["sections"]?.object ?? [:] {
                guard let ids = list.array?.compactMap(\.string) else { skipped.append("sections.\(page)"); continue }
                doc.sections[page] = ids
            }
            for (name, value) in top["layouts"]?.object ?? [:] { doc.layouts[name] = value }
        }
        return doc
    }
}

/// Observable store of element customizations and live Customize-mode state: selection,
/// hover, undo/redo, named workspaces and lenient import/export.
@MainActor
@Observable
public final class CustomizeState: Equatable {
    /// True when the user is actively inspecting/editing layout and styles in Customize mode.
    public var isCustomizing: Bool = false {
        didSet { if !isCustomizing { snapGuides = []; dragInfo = nil } }
    }
    /// Snap grid step (points) for moved elements: `snapGrid[key]` overrides `defaultSnapGrid`.
    /// Apps use a finer grid for text, a coarser one for images (and panels snap on the layout grid).
    public var snapGrid: [String: Double] = [:]
    public var defaultSnapGrid: Double = 4
    /// How close (points) an element must be to a container edge, centre or its home to snap there.
    public var snapDistance: Double = 6
    /// False: dragged elements move freely at whole points (no grid, edges or home snap).
    public var snapEnabled: Bool = true
    /// Targets whose position is part of the app's layout: they cannot be dragged, nudged, or
    /// carry a pixel offset (the album cover, lyrics block, table and list rows, shared labels).
    public var pinnedTargets: Set<String> = []
    /// False: Polymer's own parts (`polymer.table`, `polymer.menu`) are not parts of their own; a
    /// click on a table in an app's part selects that part. Apps that name every part turn it off.
    public var selectsBuiltIns: Bool = true
    /// Where each element is on screen, read when needed (`frame(of:)`); not observed.
    @ObservationIgnored private var anchors: [String: [FrameAnchor]] = [:]

    func register(_ key: String, _ anchor: FrameAnchor) {
        var list = anchors[key] ?? []
        guard !list.contains(where: { $0 === anchor }) else { return }
        if list.count >= 8 { list.removeAll { $0.frame == nil } }
        list.append(anchor)
        anchors[key] = list
    }

    /// The element's frame in the window (points from the top-left): the first place it is
    /// drawn, nil when it is not on screen. Read it when needed; it follows scrolling.
    public func frame(of key: String) -> Rect? {
        let k = key.hasPrefix("#") ? String(key.dropFirst()) : key
        return anchors[k]?.lazy.compactMap(\.frame).first { $0.width > 0 && $0.height > 0 }
    }
    /// Live guides while an element is dragged (window coordinates); read by `CustomizeSnapGuides`.
    public var snapGuides: [SnapGuide] = []
    /// The element being dragged right now: its snapped offset/position, for the selection tag.
    public struct DragInfo: Equatable, Sendable {
        public var key: String
        public var offset: Point
        public var position: Point
        public var label: String
        public init(key: String, offset: Point, position: Point, label: String) {
            self.key = key; self.offset = offset; self.position = position; self.label = label
        }
    }
    public var dragInfo: DragInfo? = nil
    /// Selected target keys, in the order picked; the last is the primary one.
    public private(set) var selection: [String] = [] {
        didSet { syncSelection(oldValue) }
    }
    /// The target under the pointer while customizing.
    public var hoveredTarget: String? = nil {
        didSet {
            guard oldValue != hoveredTarget else { return }
            if let o = oldValue { cells[Self.cellKey(o)]?.isHovered = false }
            if let n = hoveredTarget { cell(n).isHovered = true }
        }
    }
    /// Monotonic counter incremented on every change to the document so views refresh deterministically.
    public private(set) var revision: Int = 0
    /// The current document.
    public private(set) var document = CustomizeDocument()
    /// Saved workspaces by name.
    public private(set) var workspaces: [String: CustomizeDocument] = [:]
    /// The workspace last saved or applied, if any.
    public private(set) var activeWorkspace: String? = nil

    @ObservationIgnored private var undoStack: [CustomizeDocument] = []
    @ObservationIgnored private var redoStack: [CustomizeDocument] = []
    @ObservationIgnored private var lastCoalesce: String? = nil
    /// One observable cell per element key: a view reads only its own, so a change to one
    /// element (style, scale, selection, hover) re-evaluates only the views of that element.
    @ObservationIgnored private var cells: [String: CustomizeKeyCell] = [:]
    /// How many undo steps are kept.
    public static let undoLimit = 200
    /// Called each time a change becomes a new undo step (not for the later parts of a coalesced
    /// change), so an app can order this history with its own (one undo across both).
    @ObservationIgnored public var onUndoStep: (@MainActor () -> Void)?

    public init() {}

    nonisolated public static func == (lhs: CustomizeState, rhs: CustomizeState) -> Bool {
        lhs === rhs
    }

    /// Chooses the canonical stable key: prefers `#id` when an accessibility identifier is set,
    /// falling back to `Node.stablePath`.
    public static func targetKey(id: String?, stablePath: String) -> String {
        if let id, !id.isEmpty {
            return id.hasPrefix("#") ? id : "#\(id)"
        }
        return stablePath
    }

    // MARK: Selection

    /// The primary selected target (the last picked). Setting it replaces the selection.
    public var selectedTarget: String? {
        get { selection.last }
        set { selection = newValue.map { [$0] } ?? [] }
    }

    /// True when `key` (with or without `#`) is selected.
    public func isSelected(_ key: String) -> Bool { cell(key).isSelected }

    /// True when `key` is the target under the pointer (reads only that key's cell).
    public func isHovered(_ key: String) -> Bool { cell(key).isHovered }

    /// Selects `key`. With ⇧ or ⌘ held it is added to (or, if already there, taken out of) the selection.
    public func select(_ key: String, modifiers: EventModifiers = []) {
        if modifiers.contains(.shift) || modifiers.contains(.command) {
            if let i = selection.firstIndex(where: { Self.sameKey($0, key) }) { selection.remove(at: i) } else { selection.append(key) }
        } else {
            selection = [key]
        }
    }

    public func clearSelection() { selection = [] }

    /// The snap grid step for an element key (accepts it with or without `#`).
    public func snapStep(for key: String) -> Double {
        if let v = snapGrid[key] { return v }
        let bare = Self.cellKey(key)
        if let v = snapGrid[bare] { return v }
        if let v = snapGrid["#" + bare] { return v }
        return defaultSnapGrid
    }

    /// True when `key` is pinned to its layout position (accepts keys with or without `#`).
    public func isPinned(_ key: String) -> Bool {
        if pinnedTargets.contains(key) { return true }
        let bare = Self.cellKey(key)
        return pinnedTargets.contains(bare) || pinnedTargets.contains("#" + bare)
    }

    // MARK: Reading

    /// All customized target keys, sorted deterministically.
    public var targetKeys: [String] {
        Set(document.overrides.keys).union(document.styles.keys).sorted()
    }

    /// Snapshot of all non-default overrides.
    public var allOverrides: [String: ElementCustomization] { document.overrides }

    /// Returns the customization for `key` (or `.default` if none is stored).
    public func customization(for key: String) -> ElementCustomization { cell(key).customization }

    /// The app-defined style payload of `key`, as JSON.
    public func style(for key: String) -> JSON? { Self.lookup(document.styles, key) }

    /// The style payload of `key` decoded as `T`; nil when there is none or it does not decode.
    public func style<T: Decodable>(_ type: T.Type, for key: String) -> T? {
        guard let json = style(for: key) else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }

    /// The app-defined layout stored under `name`, decoded as `T`.
    public func layout<T: Decodable>(_ type: T.Type, named name: String) -> T? {
        guard let json = document.layouts[name] else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }

    /// The section order of `page`: stored ids that are still in `defaults`, then any new defaults.
    public func sectionOrder(_ page: String, defaults: [String]) -> [String] {
        let known = Set(defaults)
        var seen = Set<String>()
        var out: [String] = []
        for id in document.sections[page] ?? [] where known.contains(id) && seen.insert(id).inserted { out.append(id) }
        for id in defaults where seen.insert(id).inserted { out.append(id) }
        return out
    }

    /// `sectionOrder` without hidden sections.
    public func visibleSections(_ page: String, defaults: [String]) -> [String] {
        sectionOrder(page, defaults: defaults).filter { !customization(for: $0).isHidden }
    }

    // MARK: Changing (each call is one undo step)

    /// Replaces the customization for `key`. Setting `.default` removes the override.
    public func set(_ customization: ElementCustomization, for key: String) {
        update([key]) { $0 = customization }
    }

    /// Changes the customization of every key in `keys` as one undo step. Consecutive calls with
    /// the same `coalesce` tag (a drag, a scroll) merge into one step.
    public func update(_ keys: [String], coalesce: String? = nil, _ change: (inout ElementCustomization) -> Void) {
        var next = document
        for key in keys {
            let k = Self.storageKey(next.overrides, key)
            var c = next.overrides[k] ?? .default
            change(&c)
            c.scale = ElementCustomization.clampScale(c.scale)
            if c.isDefault { next.overrides.removeValue(forKey: k) } else { next.overrides[k] = c }
        }
        commit(next, coalesce: coalesce)
    }

    public func hide(_ key: String) { update([key]) { $0.isHidden = true } }

    public func unhide(_ key: String) { update([key]) { $0.isHidden = false } }

    public func setScale(_ scale: Double, for key: String) { update([key]) { $0.scale = scale } }

    public func setOffset(_ offset: Point, for key: String) { update([key]) { $0.offset = offset } }

    public func setOffset(x: Double, y: Double, for key: String) {
        setOffset(Point(x: x, y: y), for: key)
    }

    /// Multiplies the scale of every selected target by `factor` (scroll-to-scale); one undo step per gesture.
    public func scaleSelection(by factor: Double) {
        update(selection, coalesce: "scale") { $0.scale = ($0.scale * factor * 100).rounded() / 100 }
    }

    public func setStyle(
        foreground: Color? = nil,
        background: Color? = nil,
        accent: Color? = nil,
        padding: EdgeInsets? = nil,
        cornerRadius: Double? = nil,
        for key: String
    ) {
        update([key]) { c in
            if let foreground { c.foregroundColor = foreground }
            if let background { c.backgroundColor = background }
            if let accent { c.accentColor = accent }
            if let padding { c.paddingOverride = padding }
            if let cornerRadius { c.cornerRadiusOverride = cornerRadius }
        }
    }

    /// Stores the app-defined style payload of `key`; nil (or a value encoding to `{}`) removes it.
    public func setStyle<T: Encodable>(_ value: T?, for key: String) {
        setStyle(value, for: [key])
    }

    /// Stores the same style payload on every key in `keys` (for example the selection) as one undo step.
    public func setStyle<T: Encodable>(_ value: T?, for keys: [String]) {
        let json: JSON? = value.flatMap { try? JSONEncoder().encodeJSON($0) }.flatMap { $0.object?.isEmpty == false ? $0 : nil }
        var next = document
        for key in keys {
            let k = Self.storageKey(next.styles, key)
            if let json { next.styles[k] = json } else { next.styles.removeValue(forKey: k) }
        }
        commit(next)
    }

    /// Stores a different style payload per key as one undo step (each element of a multi-selection
    /// keeps its own other fields). A value encoding to `{}` removes that key's payload; consecutive
    /// calls with the same `coalesce` tag (a slider drag) merge into one step.
    public func setStyles<T: Encodable>(_ values: [String: T], coalesce: String? = nil) {
        var next = document
        for (key, value) in values {
            let k = Self.storageKey(next.styles, key)
            let json = (try? JSONEncoder().encodeJSON(value)).flatMap { $0.object?.isEmpty == false ? $0 : nil }
            if let json { next.styles[k] = json } else { next.styles.removeValue(forKey: k) }
        }
        commit(next, coalesce: coalesce)
    }

    /// Stores an app-defined layout under `name`; nil removes it.
    /// `undoable: false` changes it without an undo step, for a caller that keeps its own.
    public func setLayout<T: Encodable>(_ value: T?, named name: String, coalesce: String? = nil, undoable: Bool = true) {
        var next = document
        next.layouts[name] = value.flatMap { try? JSONEncoder().encodeJSON($0) }
        guard undoable else {
            if next != document { replace(next) }
            return
        }
        commit(next, coalesce: coalesce)
    }

    /// Moves section `id` of `page` to position `index` in its order.
    public func moveSection(_ id: String, in page: String, defaults: [String], to index: Int) {
        var order = sectionOrder(page, defaults: defaults)
        guard let from = order.firstIndex(of: id) else { return }
        order.remove(at: from)
        order.insert(id, at: max(0, min(index, order.count)))
        var next = document
        next.sections[page] = order
        commit(next)
    }

    public func reset(_ key: String) {
        var next = document
        next.overrides.removeValue(forKey: Self.storageKey(next.overrides, key))
        next.styles.removeValue(forKey: Self.storageKey(next.styles, key))
        commit(next)
    }

    public func resetAll() {
        selection = []
        commit(CustomizeDocument())
    }

    /// Ends a coalesced change (a drag or scroll), so the next one is its own undo step.
    public func endGesture() { lastCoalesce = nil }

    // MARK: Undo

    public var canUndo: Bool { _ = revision; return !undoStack.isEmpty }
    public var canRedo: Bool { _ = revision; return !redoStack.isEmpty }

    public func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document)
        replace(prev)
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        replace(next)
    }

    // MARK: Workspaces

    public var workspaceNames: [String] { workspaces.keys.sorted() }

    /// Saves the current document as workspace `name` (replacing one of that name).
    public func saveWorkspace(_ name: String) {
        workspaces[name] = document
        activeWorkspace = name
    }

    /// Makes workspace `name` the current document (one undo step). Returns false when there is none.
    @discardableResult
    public func applyWorkspace(_ name: String) -> Bool {
        guard let ws = workspaces[name] else { return false }
        commit(ws)
        activeWorkspace = name
        return true
    }

    public func deleteWorkspace(_ name: String) {
        workspaces.removeValue(forKey: name)
        if activeWorkspace == name { activeWorkspace = nil }
    }

    // MARK: Persistence

    /// Deterministic JSON of the document plus `"workspaces"` and `"activeWorkspace"`.
    public func exportJSON() -> JSON {
        guard case .object(var out) = document.toJSON() else { return .null }
        out["version"] = .number(2)
        if !workspaces.isEmpty { out["workspaces"] = .object(workspaces.mapValues { $0.toJSON() }) }
        if let activeWorkspace { out["activeWorkspace"] = .string(activeWorkspace) }
        return .object(out)
    }

    /// Replaces the document (one undo step) and workspaces from `json`, leniently: malformed entries
    /// and, when `knownIDs` is given, elements the app does not have are skipped. Returns the skipped keys.
    @discardableResult
    public func importJSON(_ json: JSON, knownIDs: Set<String>? = nil) -> [String] {
        var skipped: [String] = []
        let doc = CustomizeDocument.fromJSON(json, knownIDs: knownIDs, skipped: &skipped)
        var ws: [String: CustomizeDocument] = [:]
        for (name, value) in json["workspaces"]?.object ?? [:] {
            ws[name] = CustomizeDocument.fromJSON(value, knownIDs: knownIDs, skipped: &skipped)
        }
        workspaces = ws
        activeWorkspace = json["activeWorkspace"]?.string.flatMap { ws[$0] != nil ? $0 : nil }
        commit(doc)
        return skipped
    }

    /// Persists the document and workspaces into a `SettingsStore` under `key`.
    public func save(to settings: SettingsStore, key: String = "polymer.customize") {
        settings.set(exportJSON(), forKey: key)
    }

    /// Loads from a `SettingsStore` under `key`; starts a fresh undo history.
    public func load(from settings: SettingsStore, key: String = "polymer.customize") {
        if let json = settings.json(forKey: key) {
            importJSON(json)
        } else {
            workspaces = [:]
            activeWorkspace = nil
            resetAll()
        }
        undoStack.removeAll()
        redoStack.removeAll()
    }

    // MARK: Internals

    private func commit(_ next: CustomizeDocument, coalesce: String? = nil) {
        guard next != document else { return }
        if coalesce == nil || coalesce != lastCoalesce {
            undoStack.append(document)
            if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
            onUndoStep?()
        }
        lastCoalesce = coalesce
        redoStack.removeAll()
        let old = document
        document = next
        revision += 1
        syncOverrides(old)
    }

    private func replace(_ doc: CustomizeDocument) {
        lastCoalesce = nil
        let old = document
        document = doc
        revision += 1
        syncOverrides(old)
    }

    private static func cellKey(_ key: String) -> String { key.hasPrefix("#") ? String(key.dropFirst()) : key }

    private func cell(_ key: String) -> CustomizeKeyCell {
        let k = Self.cellKey(key)
        if let c = cells[k] { return c }
        let c = CustomizeKeyCell(customization: Self.lookup(document.overrides, k) ?? .default,
                                 isSelected: selection.contains { Self.sameKey($0, k) }, isHovered: hoveredTarget.map { Self.sameKey($0, k) } ?? false)
        cells[k] = c
        return c
    }

    /// Sets only the cells whose override changed.
    private func syncOverrides(_ old: CustomizeDocument) {
        guard old.overrides != document.overrides else { return }
        for key in Set(old.overrides.keys).union(document.overrides.keys) {
            guard let c = cells[Self.cellKey(key)] else { continue }
            let v = Self.lookup(document.overrides, Self.cellKey(key)) ?? .default
            if c.customization != v { c.customization = v }
        }
    }

    private func syncSelection(_ old: [String]) {
        guard old != selection else { return }
        for key in Set(old.map(Self.cellKey)).union(selection.map(Self.cellKey)) {
            guard let c = cells[key] else { continue }
            let v = selection.contains { Self.sameKey($0, key) }
            if c.isSelected != v { c.isSelected = v }
        }
    }

    private static func sameKey(_ a: String, _ b: String) -> Bool {
        a == b || (a.hasPrefix("#") && a.dropFirst() == b) || (b.hasPrefix("#") && b.dropFirst() == a)
    }

    private static func lookup<V>(_ map: [String: V], _ key: String) -> V? {
        if let v = map[key] { return v }
        if key.hasPrefix("#") { return map[String(key.dropFirst())] }
        return map["#\(key)"]
    }

    /// The key `key` is already stored under (with or without `#`), else `key`.
    private static func storageKey<V>(_ map: [String: V], _ key: String) -> String {
        if map[key] != nil { return key }
        let other = key.hasPrefix("#") ? String(key.dropFirst()) : "#\(key)"
        return map[other] != nil ? other : key
    }
}

/// The observable state of one element key (see `CustomizeState.cells`).
@MainActor
@Observable
final class CustomizeKeyCell {
    var customization: ElementCustomization
    var isSelected: Bool
    var isHovered: Bool

    init(customization: ElementCustomization, isSelected: Bool, isHovered: Bool) {
        self.customization = customization
        self.isSelected = isSelected
        self.isHovered = isHovered
    }
}

// MARK: Environment & `.customizable(_:)` Modifier

private enum CustomizeStateKey: EnvironmentKey {
    static var defaultValue: CustomizeState? { nil }
}

private enum CustomizeScaleKey: EnvironmentKey {
    static let defaultValue: Double = 1.0
}

extension EnvironmentValues {
    public var customizeState: CustomizeState? {
        get { self[CustomizeStateKey.self] }
        set { self[CustomizeStateKey.self] = newValue }
    }

    /// Scale multiplier applied by an enclosing `.customizable(_:)` modifier.
    public var customizeScale: Double {
        get { self[CustomizeScaleKey.self] }
        set { self[CustomizeScaleKey.self] = newValue }
    }
}

extension View {
    /// Installs a `CustomizeState` into the environment for this subtree.
    public func customizeState(_ state: CustomizeState?) -> some View {
        environment(\.customizeState, state)
    }

    /// Makes this view customizable (hide, scale, move, restyle) under `id` using the
    /// active `EnvironmentValues.customizeState`, and attaches `.accessibilityIdentifier(id)`.
    /// While customizing, clicking it selects it (⇧/⌘ adds to the selection), dragging moves it
    /// and the scroll wheel scales the selection.
    /// - Parameter freeMove: false locks the element to its layout (no free pixel drag or stored
    ///   offset); use for grid-managed panels that the app snaps into place itself.
    public func customizable(_ id: String, freeMove: Bool = true) -> some View {
        CustomizableView(id: id, marksElement: true, freeMove: freeMove, content: self)
    }

    /// What every Polymer control applies: customizable under its kind (for example
    /// `polymer.button`), so a style set there reaches every control of that kind. Adds no
    /// element id and no work when no `CustomizeState` is installed.
    func polymerCustomizable(_ kind: String) -> some View {
        CustomizableView(id: kind, marksElement: false, freeMove: true, content: self)
    }
}

/// One element drag in progress: where it started on screen and its stored offset at that moment.
private struct DragSnapSession {
    var startFrame: Rect
    var baseOffset: Point
    var container: Rect?
}

struct CustomizableView<Content: View>: View, HiddenFromElementTree {
    let id: String
    let marksElement: Bool
    let freeMove: Bool
    let content: Content

    @Environment(\.customizeState) private var state
    @Environment(\.theme) private var theme
    @Environment(\.font) private var envFont
    @Environment(\.foregroundColor) private var envForeground
    @Environment(\.allowsHitTesting) private var hitTesting
    @State private var dragAnchor = FrameAnchor()
    @State private var dragSession: DragSnapSession? = nil

    // One view (not a wrapper around a second one): every customizable element costs one body.
    var body: some View {
        if let state, marksElement || state.selectsBuiltIns {
            customized(state)
        } else if marksElement {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }

    @ViewBuilder
    private func customized(_ state: CustomizeState) -> some View {
        let customization = state.customization(for: id)
        if customization.isHidden {
            EmptyView()
        } else {
            let scaledFont: Font? = envFont.map { f in
                customization.scale == 1.0 ? f : Font(f.face, size: f.size * customization.scale)
            }
            let effectiveTheme = customization.accentColor.map { theme.withAccent($0) } ?? theme
            let effectiveForeground = customization.foregroundColor ?? envForeground

            let editing = state.isCustomizing
            let movable = freeMove && !state.isPinned(id)
            // While customizing, the content takes no clicks and the element's own handlers do
            // (an inner customizable turns its own back on, so the innermost one wins).
            let base = content
                .environment(\.font, scaledFont)
                .environment(\.foregroundColor, effectiveForeground)
                .environment(\.theme, effectiveTheme)
                .environment(\.customizeScale, customization.scale)
                .padding(customization.paddingOverride ?? .zero)
                .background(backgroundLayer(customization))
                .allowsHitTesting(editing ? false : hitTesting)
                .overlay(outline(state))
                .contentShape(Rectangle())
                .onClick { click in state.select(id, modifiers: click.modifiers) }
                .onHover { inside in
                    guard state.isCustomizing else { return }
                    if inside { state.hoveredTarget = id } else if state.hoveredTarget == id { state.hoveredTarget = nil }
                }
                .onScrollWheel { wheel in
                    guard state.isSelected(id), wheel.dy != 0 else { return false }
                    state.scaleSelection(by: wheel.dy < 0 ? 1.05 : 1 / 1.05)
                    return true
                }
            let _ = state.register(id, dragAnchor)
            let styled = withDrag(base, state: state)
                .frameAnchor(dragAnchor)
                .allowsHitTesting(editing)
            // Layout-managed and pinned elements ignore any stored pixel offset so they always sit
            // on the layout; pinned elements also ignore drags and nudges.
            let offset = movable ? customization.offset : .zero
            if marksElement {
                styled.accessibilityIdentifier(id).offset(offset)
            } else {
                styled.offset(offset)
            }
        }
    }

    @ViewBuilder
    private func withDrag<V: View>(_ content: V, state: CustomizeState) -> some View {
        if freeMove && state.isPinned(id) {
            // Pinned parts keep their layout place: swallow the drag so it neither moves the part
            // nor falls through to a parent (the window's pane drag), and show "pinned".
            content.gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { _ in
                        if !state.isSelected(id) { state.select(id) }
                        if state.dragInfo == nil, let f = dragAnchor.frame {
                            state.dragInfo = CustomizeState.DragInfo(key: id, offset: .zero, position: f.origin, label: "pinned")
                        }
                        state.snapGuides = []
                    }
                    .onEnded { _ in state.dragInfo = nil; state.snapGuides = []; state.endGesture() }
            )
        } else if freeMove {
            content.gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { v in
                        var session = dragSession
                        if session == nil {
                            let start = dragAnchor.frame ?? Rect(origin: .zero, size: .zero)
                            let base = state.customization(for: id).offset
                            session = DragSnapSession(startFrame: start, baseOffset: base, container: dragAnchor.containerFrame)
                            dragSession = session
                            if !state.isSelected(id) { state.select(id) }
                        }
                        guard let s = session else { return }
                        let snap: ElementSnap
                        if state.snapEnabled {
                            snap = CustomizeSnap.result(baseOffset: s.baseOffset, startFrame: s.startFrame,
                                                        translation: v.translation, container: s.container,
                                                        grid: state.snapStep(for: id), distance: state.snapDistance)
                        } else {
                            let offset = Point(x: (s.baseOffset.x + v.translation.width).rounded(),
                                               y: (s.baseOffset.y + v.translation.height).rounded())
                            let rawOrigin = Point(x: s.startFrame.minX - s.baseOffset.x + offset.x,
                                                  y: s.startFrame.minY - s.baseOffset.y + offset.y)
                            let clamped = CustomizeSnap.clamp(origin: rawOrigin, size: Size(width: s.startFrame.width, height: s.startFrame.height),
                                                              container: s.container)
                            let pinned = abs(clamped.x - rawOrigin.x) > 0.05 || abs(clamped.y - rawOrigin.y) > 0.05
                            snap = ElementSnap(
                                offset: Point(x: clamped.x - (s.startFrame.minX - s.baseOffset.x),
                                              y: clamped.y - (s.startFrame.minY - s.baseOffset.y)),
                                origin: clamped, guides: [], label: pinned ? "locked to pane" : "free", snapped: false)
                        }
                        state.snapGuides = snap.guides
                        state.dragInfo = CustomizeState.DragInfo(key: id, offset: snap.offset, position: snap.origin, label: snap.label)
                        state.update([id], coalesce: "move:\(id)") { $0.offset = snap.offset }
                    }
                    .onEnded { _ in
                        dragSession = nil
                        state.snapGuides = []
                        state.dragInfo = nil
                        state.endGesture()
                    }
            )
        } else {
            content
        }
    }

    @ViewBuilder
    private func backgroundLayer(_ c: ElementCustomization) -> some View {
        if let bg = c.backgroundColor {
            ThemedSurfaceFill(color: bg, cornerRadius: c.cornerRadiusOverride ?? 0)
        }
    }

    /// While customizing: nothing on untouched elements; a subtle dotted outline on hover,
    /// and a Photoshop-style animated marching-ants outline on selected elements.
    @ViewBuilder
    private func outline(_ state: CustomizeState) -> some View {
        if state.isCustomizing {
            let selected = state.isSelected(id)
            let hovered = state.isHovered(id)
            if selected {
                MarchingAntsOutline(primary: theme.colors.accent, secondary: Color(white: 1, opacity: 0.9), animated: true)
            } else if hovered {
                MarchingAntsOutline(primary: theme.colors.textSecondary.opacity(0.8), secondary: Color(white: 0, opacity: 0.45), animated: false)
            }
        }
    }
}

/// Photoshop-style dotted "marching ants" selection/hover border drawn with Canvas (1:1 on all OSes).
private struct MarchingAntsOutline: View {
    let primary: Color
    let secondary: Color
    let animated: Bool

    var body: some View {
        let speed = animated ? 28.0 : 12.0
        TimelineView(.animation) { ctx in
            let phase = (ctx.time * speed).truncatingRemainder(dividingBy: 10.0)
            borderCanvas(phase: phase)
        }
        .allowsHitTesting(false)
    }

    private func borderCanvas(phase: Double) -> some View {
        Canvas { g, size in
            let w = size.width, h = size.height
            guard w >= 2, h >= 2 else { return }
            let dash = 5.0, period = 10.0, t = animated ? 1.5 : 1.0
            // Draw top (left->right), right (top->bottom), bottom (right->left), left (bottom->top)
            // so the dashes march continuously clockwise around the perimeter.
            func drawEdge(length: Double, startPhase: Double, rect: (Double, Double) -> Rect) {
                var pos = -startPhase
                while pos < length {
                    let s0 = max(0, pos), e0 = min(length, pos + dash)
                    if e0 > s0 { g.fill(Path(rect: rect(s0, e0 - s0)), with: .color(primary)) }
                    let s1 = max(0, pos + dash), e1 = min(length, pos + period)
                    if e1 > s1 { g.fill(Path(rect: rect(s1, e1 - s1)), with: .color(secondary)) }
                    pos += period
                }
            }
            let p0 = phase
            drawEdge(length: w, startPhase: p0) { x, len in Rect(x: x, y: 0, width: len, height: t) }
            let p1 = (p0 + w).truncatingRemainder(dividingBy: period)
            drawEdge(length: h, startPhase: p1) { y, len in Rect(x: w - t, y: y, width: t, height: len) }
            let p2 = (p1 + h).truncatingRemainder(dividingBy: period)
            drawEdge(length: w, startPhase: p2) { x, len in Rect(x: w - x - len, y: h - t, width: len, height: t) }
            let p3 = (p2 + w).truncatingRemainder(dividingBy: period)
            drawEdge(length: h, startPhase: p3) { y, len in Rect(x: 0, y: h - y - len, width: t, height: len) }
        }
    }
}
