// Ported from meimei macOS/Views/Downloads/SearchPage.swift (the page; the filters are in
// SearchFilters.swift, the syntax in SearchSyntax.swift): a typed search, completion and
// correction as you type, the key that explains the syntax, and the result list. The results
// are a LazyVStack over the store's cached results, so 20,000 folders draw only what shows.
// Typing changes only this page's state: nothing in the main window reads it.
// Differences: no caret position in Polymer's field, so Tab/→ complete at the end of the text;
// struck-through problem tokens are drawn with a line over them.
import Polymer

struct SearchPage: View {
    let store: SoulseekStore
    var onBrowse: @MainActor (String) -> Void

    @State private var query: String
    /// Open with the key button; the key also shows while the field is blank.
    @State private var keyOpen: Bool
    @State private var problem: String?
    @State private var expanded: Set<String> = []
    @FocusState private var focused: Bool

    // Completion and correction
    /// The text as of the last change, to tell a typed space from an edit.
    @State private var lastQuery: String
    @State private var selection = 0
    /// Arrow keys moved through the list, so Return takes the selection.
    @State private var navigated = false
    /// The token whose suggestions were dismissed with Esc.
    @State private var dismissedFor: String?
    @State private var correction: Correction?
    /// Tokens the user restored after a correction: never corrected again.
    @State private var keepAsTyped: Set<String> = []
    @State private var flash: Flash?
    @Environment(\.skin) private var skin

    struct Correction: Equatable {
        let id = UUID()
        let from: String
        let to: String
    }

    /// A token just completed or corrected, briefly highlighted in place.
    struct Flash: Equatable {
        let id = UUID()
        let prefix: String
        let token: String
    }

    /// Screens only: show the list of suggestions as if the field had focus.
    private let showsAssist: Bool

    init(store: SoulseekStore, query: String? = nil, keyOpen: Bool = false, showsAssist: Bool = false,
         correction: (String, String)? = nil, onBrowse: @escaping @MainActor (String) -> Void) {
        self.store = store
        self.onBrowse = onBrowse
        self.showsAssist = showsAssist
        let current = store.searches.first { $0.id == store.selectedSearch } ?? store.searches.first
        let text = query ?? current?.query ?? ""
        _query = State(initialValue: text)
        _lastQuery = State(initialValue: text)
        _keyOpen = State(initialValue: keyOpen)
        _correction = State(initialValue: correction.map { Correction(from: $0.0, to: $0.1) })
    }

    private var blank: Bool { query.trimmingWhitespace.isEmpty }
    private var showsKey: Bool { keyOpen || blank || store.searches.isEmpty }
    private static var fieldFont: Font { SettingsType.font(14) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            searchBar
            ZStack(alignment: .topLeading) {
                Group {
                    if showsKey {
                        SearchKey(store: store, query: query, problem: problem, canClose: !blank && !store.searches.isEmpty,
                                  onInsert: insert, onReplace: { query = $0; focused = true },
                                  onSelect: select, onClose: { keyOpen = false })
                    } else {
                        resultsArea
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                suggestionList
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onKeyPress(phases: [.down]) { press in
            guard press.modifiers.contains(.command), press.key == KeyEquivalent("f") else { return .ignored }
            focused = true
            return .handled
        }
        .onChange(of: query) { _, new in queryChanged(new) }
        .onChange(of: 0, initial: true) { _, _ in if store.searches.isEmpty { focused = true } }
    }

    /// Adds a token from the key to the end of the search.
    private func insert(_ token: String) {
        let trimmed = query.trimmingWhitespace
        let base = trimmed.isEmpty ? "" : trimmed + " "
        lastQuery = base + token
        query = base + token
        light(prefix: base, token: token)
        keyOpen = true
        focused = true
    }

    private func select(_ id: UUID) {
        guard let s = store.searches.first(where: { $0.id == id }) else { return }
        store.selectedSearch = id
        lastQuery = s.query
        query = s.query
        expanded = []
        keyOpen = false
    }

    private func run() {
        // A misspelled filter at the very end is fixed before searching.
        if let t = SearchAssist.lastToken(query), !keepAsTyped.contains(t), let fix = SearchAssist.correction(for: t) {
            correct(base: String(query.dropLast(t.count)), from: t, to: fix, trailing: "")
        }
        let text = query.trimmingWhitespace
        guard !text.isEmpty else { return }
        if let existing = store.searches.first(where: { $0.query == text }), existing.id != current?.id {
            select(existing.id)
            return
        }
        if let p = store.search(text) {
            problem = p
            keyOpen = true
            return
        }
        problem = nil
        expanded = []
        keyOpen = false
    }

    private var current: SoulseekStore.Search? {
        store.searches.first { $0.id == store.selectedSearch } ?? store.searches.first
    }

    // MARK: Completion

    /// Names to complete after "@": starred, browsed, then this search's users, up to 200.
    /// Gathered only while an @name is being typed.
    private var knownUsers: [String] {
        guard let t = typedToken, t.hasPrefix("@") || t.hasPrefix("-@") else { return [] }
        var seen = Set<String>(), out: [String] = []
        func add(_ u: String) -> Bool {
            if seen.insert(u.lowercased()).inserted { out.append(u) }
            return out.count >= 200
        }
        for u in store.settings.starredUsers where add(u) { return out }
        for u in store.browsing.keys.sorted() where add(u) { return out }
        for g in current?.groups ?? [] where add(g.user) { return out }
        return out
    }

    private var typedToken: String? { SearchAssist.lastToken(query) }

    private var assist: (items: [SearchAssist.Suggestion], bare: Bool) {
        guard let t = typedToken, t != dismissedFor else { return ([], false) }
        return SearchAssist.suggestions(for: t, users: knownUsers)
    }

    /// The list under the field: syntax only, never for ordinary words.
    private var listItems: [SearchAssist.Suggestion] {
        let a = assist
        return a.bare ? [] : a.items
    }

    private var picked: SearchAssist.Suggestion? {
        let a = assist
        guard !a.items.isEmpty else { return nil }
        return a.bare ? a.items.first : a.items[min(selection, a.items.count - 1)]
    }

    /// The rest of the picked suggestion, drawn after the caret.
    private var ghost: String? {
        guard let t = typedToken, let s = picked, s.text.lowercased().hasPrefix(t.lowercased()), s.text.count > t.count else { return nil }
        return String(s.text.dropFirst(t.count))
    }

    private func accept(_ s: SearchAssist.Suggestion) {
        guard let t = typedToken else { return }
        let base = String(query.dropLast(t.count))
        let open = s.text.hasSuffix(":") || s.text.hasSuffix(",")
        let next = base + s.text + (open ? "" : " ")
        lastQuery = next
        query = next
        selection = 0
        navigated = false
        light(prefix: base, token: s.text)
    }

    private func queryChanged(_ new: String) {
        let old = lastQuery
        lastQuery = new
        problem = nil
        selection = 0
        navigated = false
        if dismissedFor != nil && dismissedFor != SearchAssist.lastToken(new) { dismissedFor = nil }
        // A space just ended a token: fix it if it's misspelled syntax.
        if new.count == old.count + 1, new.hasPrefix(old), new.last == " ",
           let t = SearchAssist.lastToken(old), !keepAsTyped.contains(t), let fix = SearchAssist.correction(for: t) {
            correct(base: String(old.dropLast(t.count)), from: t, to: fix, trailing: " ")
        }
    }

    private func correct(base: String, from: String, to: String, trailing: String) {
        let next = base + to + trailing
        lastQuery = next
        query = next
        let c = Correction(from: from, to: to)
        correction = c
        light(prefix: base, token: to)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            if correction?.id == c.id { correction = nil }
        }
    }

    private func undoCorrection() {
        guard let c = correction else { return }
        var words = query.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        if let i = words.lastIndex(of: c.to) { words[i] = c.from }
        keepAsTyped.insert(c.from)
        let next = words.joined(separator: " ")
        lastQuery = next
        query = next
        correction = nil
        focused = true
    }

    /// Highlights a token in the field for a moment.
    private func light(prefix: String, token: String) {
        let f = Flash(prefix: prefix, token: token)
        flash = f
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1000))
            if flash?.id == f.id { flash = nil }
        }
    }

    /// Tab completes, the arrows choose, Esc dismisses, Return takes a suggestion chosen with
    /// the arrows (otherwise it searches).
    private func key(_ press: KeyPress) -> KeyPress.Result {
        let items = listItems
        switch press.key {
        case .tab:
            guard let s = picked else { return .ignored }
            accept(s)
        case .downArrow, .upArrow:
            guard !items.isEmpty else { return .ignored }
            let step = press.key == .downArrow ? 1 : items.count - 1
            selection = (selection + step) % items.count
            navigated = true
        case .rightArrow:
            guard ghost != nil, let s = picked else { return .ignored }
            accept(s)
        case .escape:
            if let t = typedToken, !assist.items.isEmpty { dismissedFor = t; return .handled }
            if keyOpen && !blank && !store.searches.isEmpty { keyOpen = false; return .handled }
            return .ignored
        case .return:
            if navigated, !items.isEmpty { accept(items[min(selection, items.count - 1)]) } else { run() }
        default:
            return .ignored
        }
        return .handled
    }

    // MARK: Search bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            DLGlyph("magnifyingglass", size: 13).foregroundStyle(focused ? skin.textPrimary : skin.textTertiary)
            ZStack(alignment: .leading) {
                if let flash {
                    HStack(spacing: 0) {
                        Text(flash.prefix).opacity(0)
                        Text(flash.token).foregroundStyle(Color.clear).background(skin.accent.opacity(0.3))
                    }
                    .styledFont(Self.fieldFont)
                    .lineLimit(1)
                }
                TextField("Search Soulseek", text: $query, onSubmit: run)
                    .accessibilityIdentifier("dl-search-field")
                    .styledFont(Self.fieldFont)
                    .foregroundStyle(skin.textPrimary)
                    .focused($focused)
                    .interceptKeyPress(keys: [.tab, .upArrow, .downArrow, .rightArrow, .escape, .return]) { key($0) }
                if let ghost, focused || showsAssist {
                    HStack(spacing: 0) {
                        Text(query).opacity(0)
                        Text(ghost).foregroundStyle(skin.textTertiary)
                    }
                    .styledFont(Self.fieldFont)
                    .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            if ghost != nil && (focused || showsAssist) {
                Text("tab").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            if let c = correction {
                HStack(spacing: 6) {
                    Text(c.from).foregroundStyle(skin.textTertiary).overlay(skin.textTertiary.frame(height: 1))
                    Text("→").foregroundStyle(skin.textTertiary)
                    Text(c.to).foregroundStyle(skin.textSecondary)
                    TextAction(title: "Undo", id: "search-undo-correction", action: undoCorrection)
                }
                .styledFont(TypeScale.caption)
                .lineLimit(1)
                .help("Corrected a misspelled filter. Undo keeps what you typed.")
                .accessibilityIdentifier("dl-search-correction")
            }
            if !query.isEmpty {
                Button { query = ""; focused = true } label: { DLGlyph("xmark.circle.fill", size: 10) }
                    .buttonStyle(.plain)
                    .foregroundStyle(skin.textTertiary)
                    .help("Clear")
                    .accessibilityIdentifier("dl-search-clear")
            }
            if store.status != .online {
                Text(store.status == .connecting ? "connecting" : "offline")
                    .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            KeyButton(on: showsKey) { keyOpen = !keyOpen || !showsKey }
        }
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 8))
        .frame(height: 40)
        .background(skin.textPrimary.opacity(focused ? 0.07 : 0.045))
        .border(focused ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.14), width: 1)
        .fuiCorners(skin)
        .polymerContextMenu {
            [.action("Search", enabled: !blank) { run() },
             .action(showsKey ? "Hide Search Syntax" : "Search Syntax") { keyOpen = !keyOpen || !showsKey },
             .action("Clear", enabled: !query.isEmpty) { query = "" },
             .action("Paste") { query += Platform.clipboard.getString() ?? "" }]
        }
    }

    // MARK: Suggestions

    @ViewBuilder
    private var suggestionList: some View {
        let items = listItems
        if (focused || showsAssist) && !items.isEmpty, let typed = typedToken {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<items.count) { i in
                    let s = items[i]
                    SuggestionRow(suggestion: s, typed: typed, selected: i == min(selection, items.count - 1)) { accept(s); focused = true }
                }
                HStack(spacing: 12) {
                    hint("tab", "complete")
                    hint("↑↓", "choose")
                    hint("esc", "dismiss")
                }
                .padding(horizontal: 10)
                .frame(height: 26)
            }
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            .frame(width: 380, alignment: .leading)
            .background(Color(white: 0, opacity: 0.78))
            .border(Color(white: 1, opacity: 0.14), width: 1)
            .padding(EdgeInsets(top: 0, leading: 30, bottom: 0, trailing: 0))
            .zIndex(2)
            .accessibilityIdentifier("dl-search-suggestions")
        }
    }

    private func hint(_ key: String, _ text: String) -> some View {
        (Text(key).foregroundStyle(skin.textSecondary) + Text(" " + text).foregroundStyle(skin.textTertiary))
            .font(TypeScale.caption)
    }

    // MARK: Results

    private var resultsArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.searches.count > 1 { searchTabs }
            if let search = current {
                let shown = store.results(for: search)
                header(search, shown: shown)
                ResultColumnsHeader(sort: search.filters.sort) { store.setSort(search.id, $0) }
                results(search, shown.groups)
            }
        }
    }

    private var searchTabs: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(store.searches) { s in
                    let selected = s.id == current?.id
                    HStack(spacing: 6) {
                        Text(s.query).lineLimit(1)
                        Text("\(s.groups.count)").foregroundStyle(skin.textTertiary)
                        Button { close(s.id) } label: { DLGlyph("xmark.circle.fill", size: 9) }
                            .buttonStyle(.plain)
                            .foregroundStyle(skin.textTertiary)
                            .accessibilityIdentifier("dl-search-tab-close")
                    }
                    .styledFont(TypeScale.caption)
                    .foregroundStyle(selected ? skin.textPrimary : skin.textSecondary)
                    .padding(horizontal: 9)
                    .frame(height: 24)
                    .background(selected ? skin.textPrimary.opacity(0.1) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { select(s.id) }
                    .accessibilityIdentifier("dl-search-tab-\(s.query)")
                    .polymerContextMenu { [.action("Show") { select(s.id) }, .action("Close Search") { close(s.id) },
                                           .action("Copy Search") { Platform.clipboard.setString(s.query) }] }
                }
            }
        }
        .frame(height: 24)
    }

    private func close(_ id: UUID) {
        store.closeSearch(id)
        if let next = current { query = next.query }
    }

    private func header(_ search: SoulseekStore.Search, shown results: SoulseekStore.SearchResults) -> some View {
        let shown = results.groups
        let searching = store.clock().timeIntervalSince(search.started) < 20
        let hidden = search.groups.count - shown.count
        let kept = search.filters.summary
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 10) {
                SyntaxLine(tokens: SearchCommand(search.query).tokens, size: 15)
                if searching { Text("searching").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary) }
                Spacer(minLength: 8)
                if !shown.isEmpty {
                    TextAction(title: expanded.isEmpty ? "Expand All" : "Collapse All", id: "search-expand-all") {
                        expanded = expanded.isEmpty ? Set(shown.prefix(200).map(\.id)) : []
                    }
                }
            }
            Text("\(shown.count) folders · \(results.users) users · \(results.files) files"
                 + (search.scope.label.map { " · from " + $0 } ?? "")
                 + (hidden > 0 ? " · \(hidden) filtered out" : "")
                 + (search.filters.sort == .best && !search.filters.reversed ? "" : " · " + search.filters.sortTitle.lowercased()))
                .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).lineLimit(1)
            (Text("query ").foregroundStyle(skin.textTertiary) + Text(search.wire).foregroundStyle(skin.textSecondary)
             + Text(kept.isEmpty ? "" : "   filters ").foregroundStyle(skin.textTertiary)
             + Text(kept.joined(separator: ", ")).foregroundStyle(skin.textSecondary))
                .font(TypeScale.caption).lineLimit(1).truncationMode(.tail)
        }
        .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        .accessibilityIdentifier("dl-search-header")
        .polymerContextMenu { [.action("Copy Search") { Platform.clipboard.setString(search.query) },
                               .action("Close Search") { close(search.id) }] }
    }

    @ViewBuilder
    private func results(_ search: SoulseekStore.Search, _ groups: [SoulseekStore.SearchGroup]) -> some View {
        if groups.isEmpty {
            VStack(spacing: 10) {
                Text(search.groups.isEmpty ? "Waiting for responses" : "No results match this search's filters")
                    .styledFont(TypeScale.strong).foregroundStyle(skin.textSecondary)
                if search.groups.isEmpty {
                    DLProgress(fraction: nil).frame(width: 120, height: 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("dl-search-empty")
        } else {
            let queued = store.transferKeys
            let starred = Set(store.settings.starredUsers)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(groups) { g in
                        ResultGroupRow(group: g, expanded: expanded.contains(g.id), queued: queued,
                                       starred: starred.contains(g.user),
                                       onToggle: { toggle(g.id) },
                                       onDownload: { files in store.download(files, from: g.user) },
                                       onBrowse: { onBrowse(g.user) },
                                       onStar: { store.toggleStar(g.user) },
                                       onHideUser: { store.hideUser(g.user) })
                    }
                }
            }
            .clipped()
            .accessibilityIdentifier("dl-search-results")
        }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }
}

/// The small "?" that opens and closes the syntax key.
private struct KeyButton: View {
    var on: Bool
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            DLGlyph("help", size: 10)
                .foregroundStyle(on ? skin.textSecondary : hovering ? skin.textSecondary : skin.textTertiary.opacity(0.8))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(on ? "Hide the search syntax" : "Search syntax")
        .accessibilityIdentifier("dl-search-key-button")
    }
}

private struct SuggestionRow: View {
    var suggestion: SearchAssist.Suggestion
    var typed: String
    var selected: Bool
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        let n = min(typed.count, suggestion.text.count)
        let matches = suggestion.text.lowercased().hasPrefix(typed.lowercased())
        return Button(action: action) {
            HStack(spacing: 12) {
                // What's typed already in full, the rest lighter.
                (Text(matches ? String(suggestion.text.prefix(n)) : "").foregroundStyle(skin.textPrimary)
                 + Text(matches ? String(suggestion.text.dropFirst(n)) : suggestion.text).foregroundStyle(skin.textSecondary))
                    .font(SettingsType.font(12, bold: true))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(suggestion.detail).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).lineLimit(1)
            }
            .padding(horizontal: 10)
            .frame(height: 26)
            .background(selected ? skin.textPrimary.opacity(0.1) : hovering ? skin.textPrimary.opacity(0.05) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-suggestion-" + suggestion.text)
    }
}

/// A search written out with each part weighted by what it does: words in full, @users and
/// filters lighter, problems struck through.
struct SyntaxLine: View {
    var tokens: [SearchCommand.Token]
    var size = 12.0
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<tokens.count) { i in
                let t = tokens[i]
                HStack(spacing: 0) {
                    if i > 0 { Text(" ").font(SettingsType.font(size)) }
                    styled(t)
                }
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func styled(_ t: SearchCommand.Token) -> some View {
        switch t.kind {
        case .word, .phrase: Text(t.text).font(SettingsType.font(size, bold: true)).foregroundStyle(skin.textPrimary)
        case .user: Text(t.text).font(SettingsType.font(size)).foregroundStyle(skin.textPrimary)
        case .exclude, .filter: Text(t.text).font(SettingsType.font(size)).foregroundStyle(skin.textSecondary)
        case .invalid: Text(t.text).font(SettingsType.font(size)).foregroundStyle(skin.textTertiary).overlay(skin.textTertiary.frame(height: 1))
        }
    }
}

// MARK: - Key

/// The search syntax, shown over the results while the field is blank or the "?" is on: every
/// form with what it does, and, while typing, how the current search reads. Click a row to add it.
private struct SearchKey: View {
    let store: SoulseekStore
    var query: String
    var problem: String?
    var canClose: Bool
    var onInsert: @MainActor (String) -> Void
    var onReplace: @MainActor (String) -> Void
    var onSelect: @MainActor (UUID) -> Void
    var onClose: @MainActor () -> Void
    @Environment(\.skin) private var skin

    struct Entry {
        var form: String
        var meaning: String
        /// Added to the search when the row is clicked; empty for none.
        var insert: String
        /// Shown as written, not read as a search (number forms).
        var literal = false
    }

    static let groups: [(String, [Entry])] = [
        ("find", [
            Entry(form: "artist title", meaning: "Each word, anywhere in a path", insert: ""),
            Entry(form: "\"exact title\"", meaning: "These words together, in order", insert: "\""),
            Entry(form: "-word", meaning: "Leave out paths with this word", insert: "-"),
            Entry(form: "-\"exact phrase\"", meaning: "Leave out this phrase", insert: "-\""),
        ]),
        ("who", [
            Entry(form: "@username", meaning: "Ask only this user; add more", insert: "@"),
            Entry(form: "@*", meaning: "Ask only your starred users", insert: "@*"),
            Entry(form: "-@username", meaning: "Hide this user's results", insert: "-@"),
            Entry(form: "speed:>1m", meaning: "Uploading faster than 1 MB/s", insert: "speed:>"),
        ]),
        ("format", [
            Entry(form: ".flac", meaning: "Only this format", insert: ".flac"),
            Entry(form: ".flac .alac", meaning: "Any of these formats", insert: ".alac"),
            Entry(form: "-.mp3", meaning: "Leave out a format", insert: "-.mp3"),
            Entry(form: "ext:flac,wav", meaning: "Formats as one list", insert: "ext:"),
        ]),
        ("quality", [
            Entry(form: "is:lossless", meaning: "FLAC, ALAC, WAV, AIFF and more", insert: "is:lossless"),
            Entry(form: "is:hires", meaning: "Over 16-bit or over 48 kHz", insert: "is:hires"),
            Entry(form: "is:lossy", meaning: "MP3, AAC, Ogg, Opus and others", insert: "is:lossy"),
            Entry(form: "is:cbr is:vbr", meaning: "Constant or variable bitrate", insert: "is:"),
            Entry(form: "kbps:256..320", meaning: "Lossy bitrate; lossless kept", insert: "kbps:"),
            Entry(form: "bits:24", meaning: "Bit depth", insert: "bits:24"),
            Entry(form: "rate:96", meaning: "Sample rate, in kHz", insert: "rate:"),
        ]),
        ("folder", [
            Entry(form: "is:album", meaning: "\(SearchFilters.albumFiles) or more matching files", insert: "is:album"),
            Entry(form: "is:single", meaning: "Fewer than \(SearchFilters.albumFiles) matching files", insert: "is:single"),
            Entry(form: "files:>=10", meaning: "Matching files per folder", insert: "files:"),
            Entry(form: "folder:word", meaning: "Word in the folder path", insert: "folder:"),
            Entry(form: "year:1990..1999", meaning: "Year in the folder path", insert: "year:"),
        ]),
        ("file", [
            Entry(form: "file:word", meaning: "Word in the file name", insert: "file:"),
            Entry(form: "size:<50m", meaning: "File size: k, m or g", insert: "size:"),
            Entry(form: "length:>6m", meaning: "Track length: 90s, 4m or 3:30", insert: "length:"),
        ]),
        ("order", [
            Entry(form: "sort:size", meaning: "speed quality size files length year user name", insert: "sort:"),
            Entry(form: "sort:-size", meaning: "The same order, reversed", insert: "sort:-"),
        ]),
        ("numbers", [
            Entry(form: "320", meaning: "That much or more", insert: "", literal: true),
            Entry(form: ">320  <192", meaning: "More than, less than", insert: "", literal: true),
            Entry(form: ">=320  <=192", meaning: "At least, at most", insert: "", literal: true),
            Entry(form: "256..320", meaning: "Between, inclusive", insert: "", literal: true),
            Entry(form: "=2002", meaning: "Exactly", insert: "", literal: true),
        ]),
        ("not", [
            Entry(form: "-is:lossy", meaning: "A leading - reverses is:, folder:, file:, .format and @", insert: "-is:"),
        ]),
    ]

    static let examples = [
        "artist album .flac is:album -live",
        "@username title",
        "\"exact title\" kbps:320 sort:quality",
        "artist year:1990..1999 is:lossless",
        "title -remix length:<6m sort:-size",
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView { main.padding(18) }
                    .clipped()
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                ScrollView { side.padding(16) }
                    .clipped()
                    .frame(width: 176, alignment: .topLeading)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(skin.textPrimary.opacity(0.03))
            }
            .frame(maxHeight: .infinity, alignment: .top)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(skin.textPrimary.opacity(0.035))
        .border(skin.textPrimary.opacity(0.14), width: 1)
        .fuiCorners(skin)
        .accessibilityIdentifier("dl-search-key")
    }

    private func heading(_ text: String) -> some View {
        Text(text).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
    }

    // MARK: Main column

    private var main: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !query.trimmingWhitespace.isEmpty { readsAs }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.groups, id: \.0) { group in
                    labelled(group.0) {
                        ForEach(group.1, id: \.form) { entry in
                            KeyRow(entry: entry) { if !entry.insert.isEmpty { onInsert(entry.insert) } }
                        }
                    }
                }
                labelled("examples") {
                    ForEach(Self.examples, id: \.self) { ex in
                        ExampleRow(text: ex) { onReplace(ex) }
                    }
                }
            }
            Text("Soulseek receives the words, phrases and -words, and only the users named with @ are asked. Every other filter applies here, to what comes back.")
                .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                .frame(maxWidth: 480, alignment: .leading)
        }
    }

    private func labelled<C: View>(_ label: String, @ViewBuilder _ rows: () -> C) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                .frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { rows() }
        }
    }

    private var readsAs: some View {
        let cmd = SearchCommand(query)
        let shown = problem ?? cmd.problem
        let rows: [(String, String)] = [
            ("query", cmd.wire.isEmpty ? "none yet" : cmd.wire),
            ("scope", cmd.scope.label.map { $0 == "starred users" ? "starred users (\(store.settings.starredUsers.count))" : $0 } ?? "everyone"),
            ("filters", cmd.filters.summary.isEmpty ? "none" : cmd.filters.summary.joined(separator: ", ")),
            ("sort", cmd.filters.sortTitle.lowercased()),
        ]
        return VStack(alignment: .leading, spacing: 6) {
            SyntaxLine(tokens: cmd.tokens, size: 14)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(rows, id: \.0) { row in
                    HStack(alignment: .top, spacing: 14) {
                        Text(row.0).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).frame(width: 44, alignment: .leading)
                        Text(row.1).styledFont(TypeScale.body).foregroundStyle(skin.textSecondary).lineLimit(2)
                    }
                }
            }
            .padding(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
            ForEach(cmd.hints, id: \.self) { hint in
                Text(hint).styledFont(TypeScale.caption).foregroundStyle(skin.textSecondary)
            }
            if let shown {
                HStack(spacing: 6) {
                    DLGlyph("info.circle", size: 11)
                    Text(shown).styledFont(TypeScale.strong)
                }
                .foregroundStyle(skin.textPrimary)
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                .accessibilityIdentifier("dl-search-problem")
            } else {
                Text("Press Return to search.").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .accessibilityIdentifier("dl-search-reads-as")
    }

    // MARK: Side column

    private var side: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !store.searches.isEmpty {
                heading("open").padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                ForEach(store.searches) { s in
                    PanelListRow(title: s.query, selected: s.id == store.selectedSearch, detail: "\(s.groups.count)", id: "dl-key-open-\(s.query)") { onSelect(s.id) }
                        .polymerContextMenu { [.action("Show") { onSelect(s.id) }, .action("Close Search") { store.closeSearch(s.id) }] }
                }
                Color.clear.frame(height: 12)
            }
            HStack(alignment: .top) {
                heading("recent")
                Spacer()
                if !store.settings.searchHistory.isEmpty {
                    TextAction(title: "Clear", id: "key-clear-history") { store.clearSearchHistory() }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
            if store.settings.searchHistory.isEmpty {
                Text(store.settings.keepSearchHistory ? "No searches yet" : "History is off")
                    .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0))
            }
            ForEach(Array(store.settings.searchHistory.prefix(6)), id: \.self) { q in
                PanelListRow(title: q, selected: false, id: "dl-key-recent-\(q)") { onReplace(q) }
                    .polymerContextMenu { [.action("Use") { onReplace(q) },
                                           .action("Remove from History") { store.settings.searchHistory.removeAll { $0 == q } }] }
            }
            TextAction(title: store.settings.keepSearchHistory ? "Stop Keeping History" : "Keep History", id: "key-keep-history") {
                store.settings.keepSearchHistory.toggle()
                if !store.settings.keepSearchHistory { store.clearSearchHistory() }
            }
            .padding(EdgeInsets(top: 4, leading: 6, bottom: 0, trailing: 0))
            heading("starred").padding(EdgeInsets(top: 14, leading: 0, bottom: 4, trailing: 0))
            if store.settings.starredUsers.isEmpty {
                Text("Star users from a result's menu").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                    .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0))
            }
            ForEach(Array(store.settings.starredUsers.prefix(8)), id: \.self) { user in
                PanelListRow(title: user, selected: false, glyph: "star.fill", id: "dl-key-starred-\(user)") { onInsert("@" + user) }
                    .help("Add @\(user) to search only their files")
                    .polymerContextMenu { [.action("Search Only Their Files") { onInsert("@" + user) },
                                           .action("Unstar User") { store.toggleStar(user) }] }
            }
            if !store.settings.hiddenUsers.isEmpty {
                HStack(alignment: .top) {
                    heading("hidden")
                    Spacer()
                    TextAction(title: "Show All", id: "key-show-hidden") { store.settings.hiddenUsers = [] }
                }
                .padding(EdgeInsets(top: 14, leading: 0, bottom: 4, trailing: 0))
                ForEach(Array(store.settings.hiddenUsers.prefix(6)), id: \.self) { user in
                    PanelListRow(title: user, selected: false, id: "dl-key-hidden-\(user)") {
                        store.settings.hiddenUsers.removeAll { $0 == user }
                    }
                    .help("Show results from \(user) again")
                    .polymerContextMenu { [.action("Show Their Results Again") { store.settings.hiddenUsers.removeAll { $0 == user } }] }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            hint("↩", "search")
            hint("tab", "complete")
            hint("click a row", "add it")
            if canClose { hint("esc", "results") }
            hint("⌘F", "search field")
            Spacer(minLength: 8)
            if canClose {
                PillButton(title: "Show Results", compact: true, id: "dl-show-results", action: onClose)
            }
        }
        .padding(horizontal: 16)
        .frame(height: 42)
        .background(skin.textPrimary.opacity(0.03))
    }

    private func hint(_ key: String, _ text: String) -> some View {
        (Text(key).foregroundStyle(skin.textSecondary) + Text(" " + text).foregroundStyle(skin.textTertiary))
            .font(TypeScale.caption)
            .lineLimit(1)
    }
}

/// One form in the key: the form as typed, what it does. Click to add it.
private struct KeyRow: View {
    var entry: SearchKey.Entry
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if entry.literal {
                    Text(entry.form).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
                } else {
                    SyntaxLine(tokens: SearchCommand(entry.form).tokens)
                }
            }
            .lineLimit(1)
            .frame(width: 118, alignment: .leading)
            Text(entry.meaning).styledFont(TypeScale.body)
                .foregroundStyle(hovering && !entry.insert.isEmpty ? skin.textPrimary : skin.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
        .background(hovering && !entry.insert.isEmpty ? skin.textPrimary.opacity(0.05) : Color.clear)
        .padding(EdgeInsets(top: 0, leading: -8, bottom: 0, trailing: 0))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .help(entry.insert.isEmpty ? "" : "Add \(entry.insert) to the search")
        .accessibilityIdentifier("dl-key-" + entry.form)
        .polymerContextMenu { [.action("Add to Search", enabled: !entry.insert.isEmpty, action),
                               .action("Copy “\(entry.form)”") { Platform.clipboard.setString(entry.form) }] }
    }
}

private struct ExampleRow: View {
    var text: String
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SyntaxLine(tokens: SearchCommand(text).tokens)
                Spacer(minLength: 8)
                Text("use").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).opacity(hovering ? 1 : 0)
            }
            .padding(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
            .background(hovering ? skin.textPrimary.opacity(0.05) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(EdgeInsets(top: 0, leading: -8, bottom: 0, trailing: 0))
        .accessibilityIdentifier("dl-example-" + text)
        .polymerContextMenu { [.action("Use This Search", action)] }
    }
}

// MARK: - Results

enum ResultColumns {
    static let lead = 10.0
    static let spacing = 10.0
    static let format = 44.0
    static let quality = 50.0
    static let files = 40.0
    static let size = 64.0
    static let speed = 70.0
    static let action = 20.0
}

private struct ResultColumnsHeader: View {
    var sort: SearchFilters.Sort
    var onSort: @MainActor (SearchFilters.Sort) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: ResultColumns.spacing) {
            Color.clear.frame(width: ResultColumns.lead)
            column("Folder", .user, width: nil)
            column("Format", nil, width: ResultColumns.format)
            column("Quality", .quality, width: ResultColumns.quality)
            column("Files", .files, width: ResultColumns.files)
            column("Size", .size, width: ResultColumns.size)
            column("Speed", .speed, width: ResultColumns.speed)
            Color.clear.frame(width: ResultColumns.action)
        }
        .padding(horizontal: 12)
        .frame(height: 20)
        .accessibilityIdentifier("dl-result-columns")
        .polymerContextMenu { SearchFilters.Sort.allCases.map { s in .action("Sort by \(s.title)", checked: s == sort) { onSort(s) } } }
    }

    @ViewBuilder
    private func column(_ title: String, _ key: SearchFilters.Sort?, width: Double?) -> some View {
        let on = key != nil && key == sort
        let label = HStack(spacing: 4) {
            if width != nil { Spacer(minLength: 0) }
            Text(title)
            if on { DLGlyph("chevron.down", size: 6) }
            if width == nil { Spacer(minLength: 0) }
        }
        .styledFont(on ? TypeScale.strong : TypeScale.caption)
        .foregroundStyle(on ? skin.textPrimary : skin.textTertiary)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
        if let key {
            Button { onSort(on ? .best : key) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(on ? "Sorted by \(key.title.lowercased()). Click for best match." : "Sort by \(key.title.lowercased())")
                .accessibilityIdentifier("dl-sort-\(key.rawValue)")
        } else {
            label
        }
    }
}

struct ResultGroupRow: View, Equatable {
    var group: SoulseekStore.SearchGroup
    var expanded: Bool
    /// Keys from `SoulseekStore.transferKeys`.
    var queued: Set<String> = []
    var starred = false
    /// Off when browsing one user: their speed is not known.
    var showsPeer = true
    var onToggle: @MainActor () -> Void
    var onDownload: @MainActor ([SlskFile]) -> Void
    var onBrowse: @MainActor () -> Void
    var onStar: (@MainActor () -> Void)? = nil
    var onHideUser: (@MainActor () -> Void)? = nil
    @State private var hovering = false
    @Environment(\.skin) private var skin

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.group.id == b.group.id && a.group.files.count == b.group.files.count && a.expanded == b.expanded && a.starred == b.starred
            && a.showsPeer == b.showsPeer && a.allQueued == b.allQueued && (!a.expanded || a.queued == b.queued)
    }

    private func isQueued(_ f: SlskFile) -> Bool { queued.contains(group.user + "\u{0}" + f.path) }
    nonisolated private var allQueued: Bool { !queued.isEmpty && group.files.allSatisfy { queued.contains(group.user + "\u{0}" + $0.path) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                VStack(spacing: 0) {
                    ForEach(group.files, id: \.path) { f in
                        FileRow(file: f, queued: isQueued(f)) { onDownload([f]) }
                            .polymerContextMenu {
                                [.header(f.name), .action("Download") { onDownload([f]) },
                                 .action("Copy Name") { Platform.clipboard.setString(f.name) }]
                            }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
            }
        }
        .background(skin.textPrimary.opacity(expanded ? 0.045 : hovering ? 0.035 : 0.02))
        .border(skin.textPrimary.opacity(expanded ? 0.14 : 0.07), width: 1)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-result-" + group.id)
    }

    private var userEntries: [MenuEntry] {
        var entries: [MenuEntry] = [
            .action("Browse Their Files", onBrowse),
            .action("Copy Username") { Platform.clipboard.setString(group.user) },
        ]
        if let onStar { entries.append(.action(starred ? "Unstar User" : "Star User", onStar)) }
        if let onHideUser, !starred { entries.append(.action("Hide Results from User", onHideUser)) }
        return entries
    }

    private var header: some View {
        HStack(spacing: ResultColumns.spacing) {
            DLGlyph(expanded ? "chevron.down" : "chevron.right", size: 8).foregroundStyle(skin.textTertiary)
                .frame(width: ResultColumns.lead)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.folderName)
                    .styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary).lineLimit(1)
                HStack(spacing: 5) {
                    if starred { DLGlyph("star.fill", size: 8).foregroundStyle(skin.textSecondary) }
                    (Text(group.user).foregroundStyle(skin.textSecondary)
                     + Text(group.parentPath.isEmpty ? "" : "  " + group.parentPath).foregroundStyle(skin.textTertiary))
                        .font(TypeScale.caption).lineLimit(1).truncationMode(.tail)
                    if group.hasCover {
                        DLGlyph("photo", size: 9).foregroundStyle(skin.textTertiary)
                            .padding(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 0))
                            .help("Includes a cover image")
                    }
                    if group.hasLyrics {
                        DLGlyph("quote", size: 8).foregroundStyle(skin.textTertiary).help("Includes lyrics")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            cell(formats, width: ResultColumns.format, strong: true)
                .help(group.kinds.count > 1 ? group.kinds.map { $0.uppercased() }.joined(separator: ", ") : "")
            cell(group.qualityLabel, width: ResultColumns.quality, strong: true)
            cell("\(group.audioCount)", width: ResultColumns.files)
            cell(Format.bytes(group.size), width: ResultColumns.size)
            cell(showsPeer ? Format.speed(Double(group.speed)) : "", width: ResultColumns.speed)
            Group {
                if allQueued {
                    DLGlyph("checkmark.circle.fill", size: 10).foregroundStyle(skin.textSecondary).help("In Transfers")
                } else {
                    Button { onDownload(group.files) } label: {
                        DLGlyph("downloads", size: 11).frame(width: ResultColumns.action, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(hovering ? skin.textPrimary : skin.textTertiary)
                    .help("Download all \(group.files.count) files")
                    .accessibilityIdentifier("dl-result-download")
                }
            }
            .frame(width: ResultColumns.action)
        }
        .padding(horizontal: 12)
        .frame(height: 44)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .polymerContextMenu {
            [.header("\(group.folderName) · \(group.user) · \(group.files.count) files"),
             .action("Download Folder", shortcut: Format.bytes(group.size)) { onDownload(group.files) },
             .action(expanded ? "Collapse" : "Show Files", onToggle),
             .divider, .header(group.user)] + userEntries
                + [.divider, .action("Copy Folder Path") { Platform.clipboard.setString(group.folder) }]
        }
    }

    /// The folder's music format; "FLAC+" when it mixes formats (all are in the tooltip).
    private var formats: String {
        let kinds = group.kinds.map { $0.uppercased() }
        guard let first = kinds.first else { return "" }
        return kinds.count > 1 ? "\(first)+" : first
    }

    private func cell(_ text: String, width: Double, strong: Bool = false) -> some View {
        Text(text.isEmpty ? "–" : text)
            .styledFont(TypeScale.caption)
            .foregroundStyle(strong ? skin.textSecondary : skin.textTertiary)
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }
}

private struct FileRow: View {
    var file: SlskFile
    var queued: Bool
    var onDownload: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: ResultColumns.spacing) {
            Color.clear.frame(width: ResultColumns.lead)
            Text(file.name).styledFont(TypeScale.body).foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            cell(file.kind.uppercased(), width: ResultColumns.format)
            cell(file.qualityLabel, width: ResultColumns.quality)
            cell(file.durationLabel, width: ResultColumns.files)
            cell(Format.bytes(file.size), width: ResultColumns.size)
            Color.clear.frame(width: ResultColumns.speed)
            Group {
                if queued {
                    DLGlyph("checkmark.circle.fill", size: 9).foregroundStyle(skin.textSecondary).help("In Transfers")
                } else {
                    Button(action: onDownload) {
                        DLGlyph("downloads", size: 10).frame(width: ResultColumns.action, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(hovering ? skin.textPrimary : skin.textTertiary)
                    .help("Download this file")
                }
            }
            .frame(width: ResultColumns.action)
        }
        .padding(horizontal: 12)
        .frame(height: 25)
        .background(hovering ? skin.textPrimary.opacity(0.04) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onDownload)
        .accessibilityIdentifier("dl-file-" + file.name)
    }

    private func cell(_ text: String, width: Double) -> some View {
        Text(text).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }
}
