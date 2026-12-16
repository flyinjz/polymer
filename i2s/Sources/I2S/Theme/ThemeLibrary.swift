import Polymer

// The theme creator's model (Customize studio, Theme tab): theme.json holds the active theme and
// the user's named themes; built-in presets to start from; undo and redo of theme edits; JSON
// import and export of one theme. A theme.json from before the library (a bare `AppTheme`) reads
// as the active theme with no saved ones, and is rewritten in the new shape on the next change.

/// theme.json: `{"version": 3, "theme": {…}, "saved": [{…}, …]}`.
enum ThemeFile {
    static func json(theme: AppTheme, saved: [AppTheme]) -> JSON {
        let encode = { (t: AppTheme) in (try? JSONEncoder().encodeJSON(t)) ?? .object([:]) }
        return ["version": 3, "theme": encode(theme), "saved": .array(saved.map(encode))]
    }

    /// Lenient: an unreadable file is the default theme; each theme keeps what it can.
    static func read(_ bytes: [UInt8]) -> (theme: AppTheme, saved: [AppTheme]) {
        guard let json = try? JSON.parse(bytes) else { return (AppTheme(), []) }
        return read(json)
    }

    static func read(_ json: JSON) -> (theme: AppTheme, saved: [AppTheme]) {
        guard let top = json.object, let theme = top["theme"], theme.object != nil else {
            return (AppTheme.decodeLeniently(from: json), [])
        }
        // Version 2's `coverTint` was a 0…0.4 accent tint; version 3 uses it as the 0…1 strength
        // of the full From Cover palette, so old values are scaled to keep the same strength.
        let version = Int(top["version"]?.double ?? 2)
        func migrated(_ t: AppTheme) -> AppTheme {
            guard version < 3 else { return t }
            var m = t
            m.glass.coverTint = min(1, max(0, m.glass.coverTint * 2.5))
            return m
        }
        let saved = (top["saved"]?.array ?? []).filter { $0.object != nil }.map { migrated(AppTheme.decodeLeniently(from: $0)) }
        return (migrated(AppTheme.decodeLeniently(from: theme)), saved)
    }
}

extension AppTheme {
    /// Starting points for the theme creator. The first is the design.
    static let presets: [AppTheme] = {
        var graphite = AppTheme()
        graphite.name = "Graphite"
        graphite.accentMode = .fixed
        graphite.backdrop = .solid
        graphite.colors.background = ThemeColor(0x111111)
        graphite.colors.accent = ThemeColor(0xD8D8D8)
        graphite.colors.accentText = ThemeColor(0x111111)
        graphite.colors.line = ThemeColor(0x303030)

        var midnight = AppTheme()
        midnight.name = "Midnight"
        midnight.accentMode = .fixed
        midnight.colors.background = ThemeColor(0x070B14)
        midnight.colors.surface = ThemeColor(0x0E1422)
        midnight.colors.surfaceElevated = ThemeColor(0x131A2B)
        midnight.colors.accent = ThemeColor(0x4F7CFF)
        midnight.colors.line = ThemeColor(0x1F2840)
        midnight.colors.tick = ThemeColor(0x6F7FA8)
        midnight.colors.textSecondary = ThemeColor(0x8C96AD)
        midnight.glass.coverTint = 0.12

        var ember = AppTheme()
        ember.name = "Ember"
        ember.accentMode = .fixed
        ember.colors.background = ThemeColor(0x0E0A08)
        ember.colors.accent = ThemeColor(0xE5793A)
        ember.colors.line = ThemeColor(0x2E241E)
        ember.colors.tick = ThemeColor(0x9A8676)
        ember.colors.textPrimary = ThemeColor(0xEFE6DE)
        ember.glass.coverTint = 0.08

        var glass = AppTheme()
        glass.name = "Clear Glass"
        glass.glass.panelOpacity = 0.32
        glass.glass.contentOpacity = 0.42
        glass.glass.backdropBlur = 10
        glass.glass.backdropVeil = 0.3
        glass.glass.coverTint = 0.18

        var mono = AppTheme()
        mono.name = "Monochrome"
        mono.accentMode = .fixed
        mono.backdrop = .solid
        mono.colors.background = ThemeColor(0x000000)
        mono.colors.accent = ThemeColor(0xFFFFFF)
        mono.colors.accentText = ThemeColor(0x000000)
        mono.colors.tick = ThemeColor(0xFFFFFF)
        mono.glass.topHighlight = 0
        return [AppTheme(), graphite, midnight, ember, glass, mono]
    }()
}

extension ThemeManager {
    // MARK: Editing (each call one undo step; the same `coalesce` tag merges a drag)

    func edit(coalesce: String? = nil, _ change: (inout AppTheme) -> Void) {
        var next = theme
        change(&next)
        guard next != theme else { return }
        if coalesce == nil || coalesce != lastCoalesce {
            undoStack.append(theme)
            if undoStack.count > 200 { undoStack.removeFirst() }
            onUndoStep?()
        }
        lastCoalesce = coalesce
        redoStack.removeAll()
        theme = next
        bumpHistory()
    }

    func endGesture() { lastCoalesce = nil }

    var canUndo: Bool { _ = historyRevision; return !undoStack.isEmpty }
    var canRedo: Bool { _ = historyRevision; return !redoStack.isEmpty }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(theme)
        lastCoalesce = nil
        theme = prev
        bumpHistory()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(theme)
        lastCoalesce = nil
        theme = next
        bumpHistory()
    }

    // MARK: The library

    /// Saves the active theme under its name (replacing a saved one of that name).
    func saveCurrent() {
        let name = theme.name.trimmingSpaces.isEmpty ? "Untitled" : theme.name.trimmingSpaces
        if theme.name != name { edit { $0.name = name } }
        if let i = saved.firstIndex(where: { $0.name == name }) { saved[i] = theme } else { saved.append(theme) }
    }

    /// A copy of the active theme under a free name ("Night copy", "Night copy 2"), made active and saved.
    func duplicateCurrent() {
        edit { $0.name = uniqueName(theme.name + " copy") }
        saved.append(theme)
    }

    /// Renames the active theme and its saved copy.
    func renameCurrent(_ name: String) {
        let n = name.trimmingSpaces
        guard !n.isEmpty, n != theme.name else { return }
        let old = theme.name
        let free = uniqueName(n)
        edit { $0.name = free }
        if let i = saved.firstIndex(where: { $0.name == old }) { saved[i].name = free }
    }

    func deleteSaved(_ name: String) { saved.removeAll { $0.name == name } }

    /// Makes `t` (a saved theme or a preset) the active theme: one undo step.
    func apply(_ t: AppTheme) { edit { $0 = t } }

    func uniqueName(_ base: String) -> String {
        let taken = Set(saved.map(\.name) + AppTheme.presets.map(\.name))
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: Files

    func exportJSON() -> JSON { (try? JSONEncoder().encodeJSON(theme)) ?? .object([:]) }

    /// Reads one theme (or a whole theme.json, taking its active theme and adding its saved ones)
    /// and makes it active. Returns nil, or what went wrong.
    func importJSON(_ json: JSON) -> String? {
        guard json.object != nil else { return "Not a theme: the file holds no JSON object." }
        let read = ThemeFile.read(json)
        for t in read.saved where !saved.contains(where: { $0.name == t.name }) { saved.append(t) }
        apply(read.theme)
        return nil
    }

    private func bumpHistory() { historyRevision += 1 }
}
