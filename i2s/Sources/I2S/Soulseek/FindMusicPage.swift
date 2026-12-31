// Find Music: search what others share, watch it arrive, look through one person's music. The first visit is a short
// setup (FindMusicSetup.swift). The network's name is only in the small print.
import Polymer

/// Where the page was left: the tab, the words typed, what is folded open, and the setup's answers.
@MainActor @Observable
final class FindMusicState {
    enum Tab: Hashable { case search, transfers, person(String), settings }
    enum Step: Int { case welcome, name, folder, sharing }
    var tab = Tab.search
    var query = ""
    var open: Set<String> = []
    var personFilter = ""
    /// Counts ⌘F presses.
    var focus = 0

    var step = Step.welcome
    var name = ""
    var password = ""
    var hasAccount = false
    var shares = false

    func toggle(_ id: String) { if open.contains(id) { open.remove(id) } else { open.insert(id) } }
}

struct FindMusicPage: View {
    let store: SoulseekStore
    let browser: Browser
    let type: PanelType
    let data: AppSettingsData
    @Environment(\.skin) private var skin
    @Environment(\.customizeStore) private var customize

    var body: some View {
        let store = store, state = store.page, edge = skin.edge, tab = state.tab
        return Group {
            if store.isSetUp {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Text("Find Music").styledFont(type.heading(data)).foregroundStyle(skin.textPrimary).lineLimit(1).element(.libraryTitle)
                            Spacer(minLength: 8)
                            FindStatus(store: store, type: type)
                        }
                        FindTabs(store: store, type: type)
                    }
                    .padding(EdgeInsets(top: edge, leading: edge, bottom: 14, trailing: edge))
                    GeometryReader { geo in
                        content(tab, width: max(0, geo.size.width - 2 * edge))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                FindMusicSetup(store: store, library: browser.library, type: type, data: data)
            }
        }
        .pageBackgroundMenu { menu }
        .onChange(of: browser.findRequests) { _, _ in state.tab = .search; state.focus += 1 }
        .accessibilityIdentifier("find-page")
    }

    @ViewBuilder private func content(_ tab: FindMusicState.Tab, width: Double) -> some View {
        switch tab {
        case .search: FindSearch(store: store, browser: browser, type: type, width: width)
        case .transfers: FindTransfers(store: store, browser: browser, type: type, width: width)
        case .person(let name):
            if let p = store.people.first(where: { $0.name == name }) { FindPerson(store: store, person: p, type: type, width: width) }
        case .settings: FindSettings(store: store, type: type, width: width)
        }
    }

    private var menu: [MenuEntry] {
        let store = store
        guard store.isSetUp else { return customize.map { [$0.menuEntry(.libraryTitle)] } ?? [] }
        var out: [MenuEntry] = [.header("Find Music"),
            .action("Downloads") { store.page.tab = .transfers },
            .action("Clear Finished", enabled: store.batches.contains(where: \.isDone)) { store.clearFinished() },
            .action(store.connection == .off ? "Go Online" : "Go Offline") { store.toggleOnline() }]
        if let customize { out += [.divider, customize.menuEntry(.pageTitles)] }
        return out
    }
}

// MARK: - Pieces

/// A word that is a button: brightens under the pointer.
struct FindLink: View {
    let title: String
    var size = 11.5
    var accent = false
    var id: String? = nil
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        PageText(title, .pageDetails, size: size, color: accent ? skin.accent : hovering ? skin.textPrimary : skin.textSecondary)
            .lineLimit(1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .accessibilityIdentifier(id ?? "find-" + settingsSlug(title))
    }
}

/// The square in front of a find: the library's cover when the album is here already, else a quiet disc or note.
struct FindArt: View {
    let library: MusicLibrary
    var cover: String? = nil
    var isAlbum = true
    let size: Double
    let type: PanelType
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if let cover { CoverView(library: library, key: cover, size: size, type: type) } else {
                Text(isAlbum ? PanelGlyph.album : PanelGlyph.note).font(type.icon(size * 0.42)).foregroundStyle(skin.textTertiary)
                    .frame(width: size, height: size)
                    .box(skin.textPrimary.opacity(0.06), radius: theme.coverCorner(size))
            }
        }
        .frame(width: size, height: size)
        .coverRing(skin.textPrimary.opacity(0.1), size: size)
    }
}

/// The connection in a few words, with a dot.
private struct FindStatus: View {
    let store: SoulseekStore
    let type: PanelType
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        let store = store
        let (words, color, help): (String, Color, String) = switch store.connection {
        case .on: ("Connected as \(store.saved.name)", theme.colors.success, store.isReachable == false ? "Some people can't reach you: no port could be opened." : "")
        case .connecting: ("Connecting\u{2026}", skin.textTertiary, "")
        case .waiting: ("Connection lost. Trying again\u{2026}", theme.colors.warning, "Click to try now")
        case .refused: ("Not connected", theme.colors.danger, "Click to see why")
        case .off: ("Offline", skin.textTertiary, "Click to go online")
        }
        HStack(spacing: 7) {
            Circle().foregroundStyle(color).frame(width: 7, height: 7)
            PageText(words, .pageDetails, size: 11.5, color: skin.textSecondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .help(help)
        .onTapGesture {
            switch store.connection { case .waiting, .off: store.connectNow(); default: store.page.tab = .settings }
        }
        .polymerContextMenu {
            [.action(store.connection == .off ? "Go Online" : "Go Offline") { store.toggleOnline() },
             .action("Account and Sharing\u{2026}") { store.page.tab = .settings }]
        }
        .accessibilityIdentifier("find-status")
    }
}

private struct FindTabs: View {
    let store: SoulseekStore
    let type: PanelType

    var body: some View {
        let store = store, active = store.active.count
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                FindTab(title: "Search", on: store.page.tab == .search, id: "search") { store.page.tab = .search }
                FindTab(title: "Downloads", count: active, on: store.page.tab == .transfers, id: "transfers") { store.page.tab = .transfers }
                ForEach(store.people) { p in
                    FindTab(title: p.name, on: store.page.tab == .person(p.name), id: "person-" + p.name, onClose: {
                        if store.page.tab == .person(p.name) { store.page.tab = .search }
                        store.close(p)
                    }, onBlock: { store.block(p.name) }) { store.page.tab = .person(p.name) }
                }
                FindTab(title: "Account", on: store.page.tab == .settings, id: "account") { store.page.tab = .settings }
            }
        }
        .frame(height: 27)
    }
}

private struct FindTab: View {
    let title: String
    var count = 0
    let on: Bool
    let id: String
    var onClose: (@MainActor () -> Void)? = nil
    var onBlock: (@MainActor () -> Void)? = nil
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 6) {
            PageText(title, .pageDetails, size: 12, bold: on, color: on || hovering ? skin.textPrimary : skin.textSecondary).lineLimit(1)
            if count > 0 { PageText("\(count)", .pageDetails, size: 10.5, color: skin.accent) }
            if let onClose {
                Text(PanelGlyph.clear).font(Font.icon(11)).foregroundStyle(skin.textTertiary)
                    .contentShape(Rectangle()).onTapGesture(perform: onClose).help("Close").accessibilityIdentifier("find-close-" + id)
            }
        }
        .padding(horizontal: 11)
        .frame(height: 27)
        .box(skin.textPrimary.opacity(on ? 0.1 : hovering ? 0.05 : 0))
        .contentShape(Rectangle())
        .animation(Motion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .polymerContextMenu {
            [.action("Open") { action() }] + (onClose.map { close in [.action("Close") { close() }] } ?? [])
                + (onBlock.map { block in [.divider, .action("Block \(title)", destructive: true) { block() }] } ?? [])
        }
        .accessibilityIdentifier("find-tab-" + id)
    }
}

/// A text field in the page's box. `glyph` in front, a clear button when there is something to clear.
struct FindField: View {
    let placeholder: String
    @Binding var text: String
    var glyph: String? = nil
    var secure = false
    var height = 34.0
    var focus = 0
    var id: String
    let type: PanelType
    var onReturn: @MainActor () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        let binding = $text, size = height > 36 ? 14.0 : 13.0
        HStack(spacing: 9) {
            if let glyph { Text(glyph).font(type.icon(size + 1)).foregroundStyle(focused ? skin.accent : skin.textTertiary) }
            ZStack(alignment: .leading) {
                if binding.wrappedValue.isEmpty { Text(placeholder).styledFont(type.mono(size)).foregroundStyle(skin.textTertiary).lineLimit(1) }
                Group {
                    if secure { SecureField("", text: binding, onSubmit: onReturn) } else { TextField("", text: binding, onSubmit: onReturn) }
                }
                .styledFont(type.mono(size)).foregroundStyle(skin.textPrimary)
                .accessibilityIdentifier(id)
                .focused($focused)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if glyph != nil, !binding.wrappedValue.isEmpty {
                Text(PanelGlyph.clear).font(type.icon(12)).foregroundStyle(skin.textTertiary)
                    .contentShape(Rectangle()).onTapGesture { binding.wrappedValue = "" }.help("Clear").accessibilityIdentifier(id + "-clear")
            }
        }
        .padding(horizontal: 12)
        .frame(height: height)
        .box(skin.textPrimary.opacity(0.06), line: focused ? skin.accent.opacity(0.7) : skin.textPrimary.opacity(0.1))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onChange(of: focus) { _, _ in focused = true }
    }
}

/// Words in the middle of an empty tab.
struct FindEmpty: View {
    let glyph: String, title: String, message: String
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(spacing: 10) {
            Text(glyph).font(type.icon(30)).foregroundStyle(skin.accent.opacity(0.8))
            PageText(title, .pageTitles, size: 14, bold: true, color: skin.textPrimary)
            PageText(message, .pageDetails, size: 12, color: skin.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum FindWords {
    static func size(_ n: UInt64) -> String { Format.bytes(Int64(clamping: n)) }
    static func time(_ s: Int) -> String {
        let m = s % 3600 / 60, rest = (s % 60 < 10 ? "0" : "") + "\(s % 60)"
        return s >= 3600 ? "\(s / 3600):\(m < 10 ? "0" : "")\(m):\(rest)" : "\(m):\(rest)"
    }
    static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(Format.grouped(n)) \(many)" }
    static func left(_ seconds: Double) -> String {
        if seconds < 60 { return "less than a minute left" }
        let m = Int(seconds / 60)
        return m < 60 ? "\(m) min left" : m < 2880 ? "\(m / 60) hr \(m % 60) min left" : "\(m / 1440) days left"
    }
}

// MARK: - Search

private struct FindSearch: View {
    let store: SoulseekStore
    let browser: Browser
    let type: PanelType
    let width: Double
    @Environment(\.skin) private var skin

    var body: some View {
        let store = store, state = store.page, edge = skin.edge
        VStack(alignment: .leading, spacing: 12) {
            FindField(placeholder: "Artist, album or song", text: Binding(get: { state.query }, set: { state.query = $0 }), glyph: PanelGlyph.search,
                      height: 40, focus: state.focus, id: "find-query", type: type) { store.search(state.query) }
                .padding(horizontal: edge)
            if let search = store.search {
                filters(search).padding(horizontal: edge)
                if search.found.isEmpty {
                    let isStopped = if case .refused = store.connection { true } else { false }
                    FindEmpty(glyph: PanelGlyph.search, title: search.total > 0 ? "Nothing with these filters" : isStopped ? "Not connected" : search.isOver ? "Nobody has it right now" : search.isSent ? "Asking around\u{2026}" : "Connecting\u{2026}",
                              message: search.total > 0 ? "\(FindWords.count(search.total, "find is", "finds are")) hidden." : isStopped ? "The Account tab says why." : search.isOver ? "Try fewer words, or only the album's name. Who is here changes by the hour." : "Answers come in over the next few seconds.", type: type)
                } else {
                    results(search)
                }
            } else {
                start.padding(horizontal: edge)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func filters(_ search: SoulseekStore.Search) -> some View {
        let store = store, saved = store.saved
        let summary = search.people == 0 ? "" : "\(FindWords.count(search.total, "find", "finds")) from \(FindWords.count(search.people, "person", "people"))"
        return HStack(spacing: 14) {
            if width > 440 {
                ForEach(FoundQuality.allCases, id: \.self) { q in
                    FindLink(title: q.title, accent: saved.quality == q, id: "find-quality-" + q.rawValue) { store.setFilter { $0.quality = q } }
                }
            } else {
                PageText(saved.quality.title, .pageDetails, size: 11.5, color: skin.accent).lineLimit(1)
                    .popupMenu { PolymerMenuPanel(FoundQuality.allCases.map { q in .action(q.title, checked: saved.quality == q) { store.setFilter { $0.quality = q } } }, width: 160) }
                    .environment(\.drawsMenuSurface, false)
                    .accessibilityIdentifier("find-quality")
            }
            FindLink(title: "Free now", accent: saved.freeOnly, id: "find-free") { store.setFilter { $0.freeOnly.toggle() } }
                .help("Only from people who can send right away")
            Spacer(minLength: 0)
            if width > 620 { PageText(summary, .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1) }
            SortLabel(value: saved.order.title, type: type)
                .popupMenu { PolymerMenuPanel(FoundOrder.allCases.map { o in .action(o.title, checked: saved.order == o) { store.setFilter { $0.order = o } } }, width: 160) }
                .environment(\.drawsMenuSurface, false)
                .accessibilityIdentifier("find-order")
        }
        .frame(height: 18)
    }

    private func results(_ search: SoulseekStore.Search) -> some View {
        let albums = search.found.filter(\.isAlbum), songs = search.found.filter { !$0.isAlbum }
        let owned = FindOwned.of(browser.library), store = store, width = width
        func rows(_ list: [FoundMusic]) -> some View {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list) { f in
                    FindRow(found: f, open: store.page.open.contains(f.id), cover: owned.cover(f), isOwned: owned.has(f), wide: width > 620, store: store, browser: browser, type: type)
                }
            }
            .frame(width: width)
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if !albums.isEmpty {
                    PageText("Albums", .pageHeadings, size: 15, color: skin.textPrimary)
                    rows(albums)
                }
                if !songs.isEmpty {
                    PageText("Songs", .pageHeadings, size: 15, color: skin.textPrimary).padding(EdgeInsets(top: albums.isEmpty ? 0 : 18, leading: 0, bottom: 0, trailing: 0))
                    rows(songs)
                }
            }
            .padding(EdgeInsets(top: 2, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onHover { search.held = $0 }
    }

    /// Before the first search: the last ones, and artists the listener already likes.
    private var start: some View {
        let store = store, recent = store.saved.recent
        let artists = ArtistRanking(LibraryPagesModel.of(browser.library).artists, browser.library).artists.prefix(12).map(\.artist)
        func go(_ s: String) { store.page.query = s; store.search(s) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            PageText("Recent", .pageHeadings, size: 15, color: skin.textPrimary)
                            Spacer()
                            FindLink(title: "Clear", size: 11) { store.forgetSearches() }
                        }
                        ForEach(recent.prefix(6).map { $0 }, id: \.self) { s in FindRecent(text: s, type: type) { go(s) } }
                    }
                }
                if !artists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        PageText("More from artists you play", .pageHeadings, size: 15, color: skin.textPrimary)
                        let columns = max(2, Int((width + 16) / 126)), size = (width - Double(columns - 1) * 16) / Double(columns)
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(stride(from: 0, to: min(artists.count, columns * 2), by: columns)), id: \.self) { at in
                                HStack(alignment: .top, spacing: 16) {
                                    ForEach(Array(artists[at..<min(artists.count, at + columns)])) { a in
                                        FindArtist(name: a.name, cover: a.cover, size: size, library: browser.library, type: type) { go(a.name) }
                                    }
                                }
                            }
                        }
                    }
                }
                if recent.isEmpty && artists.isEmpty {
                    PageText("Type what you're looking for and press Return.", .pageDetails, size: 12, color: skin.textSecondary)
                }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: skin.edge, trailing: 0))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

private struct FindRecent: View {
    let text: String
    let type: PanelType
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 10) {
            Text(PanelGlyph.history).font(type.icon(13)).foregroundStyle(skin.textTertiary)
            PageText(text, .pageTitles, size: 13, color: hovering ? skin.textPrimary : skin.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 28)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .polymerContextMenu { [.action("Search Again") { action() }] }
        .accessibilityIdentifier("find-recent")
    }
}

private struct FindArtist: View {
    let name: String, cover: String?, size: Double
    let library: MusicLibrary
    let type: PanelType
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FindArt(library: library, cover: cover, size: size, type: type).opacity(hovering ? 1 : 0.88)
            PageText(name, .pageTitles, size: 12.5, color: hovering ? skin.textPrimary : skin.textSecondary).lineLimit(1).frame(width: size, alignment: .leading)
        }
        .animation(Motion.hover, value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .polymerContextMenu { [.action("Search for \(name)") { action() }] }
        .accessibilityIdentifier("find-artist")
    }
}

/// What the library already has, by name.
@MainActor
struct FindOwned {
    private var albums: [String: [MusicAlbum]] = [:]
    private var songs: Set<String> = []
    private static var kept: (library: ObjectIdentifier, revision: Int, FindOwned)?

    static func of(_ library: MusicLibrary) -> FindOwned {
        if let k = kept, k.library == ObjectIdentifier(library), k.revision == library.tracksRevision { return k.2 }
        var o = FindOwned()
        for a in library.albums { o.albums[Collation.fold(a.title), default: []].append(a) }
        for t in library.tracks { o.songs.insert(Collation.fold(t.title) + "\n" + Collation.fold(t.artist)) }
        kept = (ObjectIdentifier(library), library.tracksRevision, o)
        return o
    }

    func album(_ name: FoundName) -> MusicAlbum? {
        albums[Collation.fold(name.title)]?.first { name.artist.isEmpty || Collation.fold($0.artist) == Collation.fold(name.artist) }
    }
    func cover(_ f: FoundMusic) -> String? { f.isAlbum ? album(f.name)?.coverKey : nil }
    func has(_ f: FoundMusic) -> Bool { f.isAlbum ? album(f.name) != nil : songs.contains(Collation.fold(f.name.title) + "\n" + Collation.fold(f.name.artist)) }
}

/// One find: what it is, how good, how many have it, and Get. A click opens its songs and who has them.
private struct FindRow: View {
    let found: FoundMusic
    let open: Bool
    let cover: String?
    let isOwned: Bool
    let wide: Bool
    let store: SoulseekStore
    let browser: Browser
    let type: PanelType
    @State private var hovering = false
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        let f = found, store = store, best = f.copies[0]
        let length = f.isAlbum ? FindWords.count(f.music.count, "song", "songs") : f.seconds > 0 ? FindWords.time(f.seconds) : ""
        let wait = best.free ? "" : best.queue > 0 ? "\(Format.grouped(best.queue)) waiting" : "Busy"
        let line = [f.name.artist, f.name.year.map(String.init) ?? "", wide ? "" : f.best.quality, isOwned ? "In your library" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                FindArt(library: browser.library, cover: cover, isAlbum: f.isAlbum, size: f.isAlbum ? 48 : 34, type: type)
                VStack(alignment: .leading, spacing: 3) {
                    PageText(f.name.title, .pageTitles, size: 14, color: skin.textPrimary).lineLimit(1)
                    PageText(line, .pageArtists, size: 12, color: skin.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if wide {
                    PageText(f.best.quality, .pageDetails, size: 11.5, color: f.best.isHiRes ? skin.accent : skin.textSecondary).lineLimit(1).frame(width: 92, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 3) {
                        PageText(length, .pageDetails, size: 11.5, color: skin.textSecondary).lineLimit(1)
                        PageText(FindWords.size(f.size), .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                    }
                    .frame(width: 76, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 3) {
                        PageText(FindWords.count(f.copies.count, "person", "people"), .pageDetails, size: 11.5, color: skin.textSecondary).lineLimit(1)
                        PageText(best.free ? "Ready" : wait, .pageDetails, size: 11, color: best.free ? skin.textSecondary : skin.textTertiary).lineLimit(1)
                    }
                    .frame(width: 78, alignment: .trailing)
                }
                FindGet(found: f, store: store, type: type)
            }
            .padding(vertical: f.isAlbum ? 9 : 6)
            .contentShape(Rectangle())
            .onTapGesture { store.page.toggle(f.id) }
            .onHover { hovering = $0 }
            .polymerContextMenu { menu }
            .accessibilityIdentifier("find-row")
            if open { details }
            skin.textPrimary.opacity(0.07).frame(height: 1)
        }
        .background(hovering ? skin.textPrimary.opacity(0.025) : .clear)
    }

    private var details: some View {
        let store = store, inset = found.isAlbum ? 62.0 : 48
        return VStack(alignment: .leading, spacing: 14) {
            if found.isAlbum {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(found.music, id: \.self) { file in
                        FindFileLine(file: file, type: type) { store.download(found, only: [file]) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(found.copies.prefix(8).map { $0 }, id: \.user) { c in
                    HStack(spacing: 10) {
                        Text(PanelGlyph.account).font(type.icon(13)).foregroundStyle(skin.textTertiary)
                        PageText(c.user, .pageDetails, size: 12, color: skin.textSecondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        PageText(c.speed > 0 ? FindWords.size(UInt64(c.speed)) + "/s" : "", .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                        PageText(c.free ? "Ready" : FindWords.count(c.queue, "waiting", "waiting"), .pageDetails, size: 11, color: c.free ? skin.textSecondary : skin.textTertiary)
                            .lineLimit(1).frame(width: 90, alignment: .trailing)
                        FindLink(title: "Browse", size: 11.5, id: "find-browse") { store.browse(c.user); store.page.tab = .person(c.user) }
                            .help("Everything \(c.user) shares")
                    }
                    .frame(height: 26)
                    .contentShape(Rectangle())
                    .polymerContextMenu {
                        [.action("Browse \(c.user)") { store.browse(c.user); store.page.tab = .person(c.user) }, .action("Copy Name") { Platform.clipboard.setString(c.user) },
                         .divider, .action("Block \(c.user)", destructive: true) { store.block(c.user) }]
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 0, leading: inset, bottom: 14, trailing: 0))
        .transition(.opacity)
    }

    private var menu: [MenuEntry] {
        let f = found, store = store, artist = f.name.artist
        var out: [MenuEntry] = [.action(f.isAlbum ? "Download Album" : "Download Song") { store.download(f) }]
        if !f.isAlbum { out.append(.action("Download the Whole Album") { store.downloadWhole(f) }) }
        if f.copies.count > 1 {
            out.append(.submenu("Download From", f.copies.prefix(12).map { c in
                .action(c.user) { store.download(FoundMusic(id: f.id, name: f.name, copies: [c] + f.copies.filter { $0.user != c.user }, isAlbum: f.isAlbum)) }
            }))
        }
        out += [.action("Browse \(f.copies[0].user)") { store.browse(f.copies[0].user); store.page.tab = .person(f.copies[0].user) }, .divider]
        if !artist.isEmpty { out.append(.action("Search for \(artist)") { store.page.query = artist; store.search(artist) }) }
        out.append(.action("Copy Name") { Platform.clipboard.setString((artist.isEmpty ? "" : artist + " - ") + f.name.title) })
        if FindOwned.of(browser.library).album(f.name) != nil, f.isAlbum { out.append(.action("Show in Library") { if let a = FindOwned.of(browser.library).album(f.name) { browser.open(.album(a.key)) } }) }
        return out
    }
}

private struct FindFileLine: View {
    let file: SlskFile
    let type: PanelType
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 12) {
            PageText(file.name, .pageTracks, size: 12, color: hovering ? skin.textPrimary : skin.textSecondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            FindLink(title: "Get", size: 11.5, accent: true, id: "find-get-file", action: action).opacity(hovering ? 1 : 0)
            PageText(file.seconds.map(FindWords.time) ?? "", .pageDetails, size: 11, color: skin.textTertiary).frame(width: 48, alignment: .trailing)
            PageText(FindWords.size(file.size), .pageDetails, size: 11, color: skin.textTertiary).frame(width: 66, alignment: .trailing)
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .polymerContextMenu { [.action("Download This Song") { action() }, .action("Copy Name") { Platform.clipboard.setString(file.name) }] }
    }
}

/// Get, how far it is, or a tick.
private struct FindGet: View {
    let found: FoundMusic
    let store: SoulseekStore
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        let store = store, found = found
        Group {
            if let b = store.batch(for: found) {
                if b.isDone {
                    Text(Glyph.role("checkmark.circle.fill")).font(type.icon(17)).foregroundStyle(skin.accent).help("Downloaded")
                } else {
                    VStack(alignment: .trailing, spacing: 5) {
                        PageText(b.received == 0 ? "Asked" : "\(Int(Double(b.received) / Double(max(1, b.size)) * 100))%", .pageDetails, size: 11, color: skin.accent)
                        FindBar(fraction: Double(b.received) / Double(max(1, b.size))).frame(width: 52)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { store.page.tab = .transfers }
                    .help("Show in Downloads")
                }
            } else {
                PagePill(title: "Get", glyph: Glyph.role("plus"), type: type) { store.download(found) }.accessibilityIdentifier("find-get")
            }
        }
        .frame(width: 66, alignment: .trailing)
    }
}

struct FindBar: View {
    let fraction: Double
    var color: Color? = nil
    var height = 3.0
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().foregroundStyle(skin.textPrimary.opacity(0.12)).frame(width: geo.size.width, height: height)
                Capsule().foregroundStyle(color ?? skin.accent).frame(width: geo.size.width * max(0, min(1, fraction)), height: height)
            }
        }
        .frame(height: height)
    }
}

// MARK: - Downloads

private struct FindTransfers: View {
    let store: SoulseekStore
    let browser: Browser
    let type: PanelType
    let width: Double
    @Environment(\.skin) private var skin

    var body: some View {
        let store = store, active = store.active, over = store.batches.filter(\.isOver), uploads = store.uploads
        if store.batches.isEmpty && uploads.isEmpty {
            FindEmpty(glyph: PanelGlyph.album, title: "Nothing here yet", message: "What you get shows here, and in your library as soon as it's whole.", type: type)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !active.isEmpty {
                        group("On the way", store.speed > 0 ? FindWords.size(UInt64(store.speed)) + "/s" : "") {
                            ForEach(active) { b in FindBatch(batch: b, open: store.page.open.contains("b\(b.id)"), store: store, browser: browser, type: type, wide: width > 560) }
                        }
                    }
                    if !uploads.isEmpty {
                        group("Going out", "") { ForEach(uploads) { u in FindUpload(upload: u, store: store, type: type) } }
                    }
                    if !over.isEmpty {
                        group("Finished", "", clear: over.contains(where: \.isDone)) {
                            ForEach(over) { b in FindBatch(batch: b, open: store.page.open.contains("b\(b.id)"), store: store, browser: browser, type: type, wide: width > 560) }
                        }
                    }
                }
                .padding(EdgeInsets(top: 2, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func group(_ title: String, _ detail: String, clear: Bool = false, @ViewBuilder rows: () -> some View) -> some View {
        let store = store
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PageText(title, .pageHeadings, size: 15, color: skin.textPrimary)
                PageText(detail, .pageDetails, size: 11.5, color: skin.textTertiary)
                Spacer()
                if clear { FindLink(title: "Clear", size: 11, id: "find-clear") { store.clearFinished() } }
            }
            VStack(alignment: .leading, spacing: 0) { rows() }
        }
    }
}

/// An album on its way: a piece of the bar for every song.
private struct FindBatch: View {
    let batch: SoulseekStore.Batch
    let open: Bool
    let store: SoulseekStore
    let browser: Browser
    let type: PanelType
    let wide: Bool
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        let b = batch, store = store, album = FindOwned.of(browser.library).album(FoundName(folder: (b.artist.isEmpty ? "" : b.artist + " - ") + b.title))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                FindArt(library: browser.library, cover: b.music.count > 1 ? album?.coverKey : nil, isAlbum: b.music.count > 1, size: 48, type: type)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        PageText(b.title, .pageTitles, size: 14, color: skin.textPrimary).lineLimit(1)
                        PageText(b.artist, .pageArtists, size: 12, color: skin.textSecondary).lineLimit(1)
                    }
                    if !b.isDone { segments }
                    PageText(status, .pageDetails, size: 11.5, color: b.isOver && !b.isDone ? theme.colors.warning : skin.textTertiary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 14) {
                    if b.isDone {
                        if let album { FindLink(title: "Open", accent: true, id: "find-open") { browser.open(.album(album.key)) } }
                    } else {
                        if b.isPaused { FindLink(title: "Resume", accent: true, id: "find-resume") { store.resume(b) } }
                        else if b.isOver { FindLink(title: "Try Again", accent: true, id: "find-retry") { store.resume(b) } }
                        else { FindLink(title: "Pause", id: "find-pause") { store.pause(b) } }
                        FindLink(title: "Cancel", id: "find-cancel") { store.cancel(b) }
                    }
                }
            }
            .padding(vertical: 9)
            .contentShape(Rectangle())
            .onTapGesture { store.page.toggle("b\(b.id)") }
            .polymerContextMenu { menu(album) }
            .accessibilityIdentifier("find-batch")
            if open {
                VStack(alignment: .leading, spacing: 0) { ForEach(b.items) { i in FindItemLine(item: i, type: type) } }
                    .padding(EdgeInsets(top: 0, leading: 62, bottom: 12, trailing: 0))
            }
            skin.textPrimary.opacity(0.07).frame(height: 1)
        }
    }

    @ViewBuilder private var segments: some View {
        let songs = batch.music
        if songs.count <= 40 {
            HStack(spacing: 2) {
                ForEach(songs) { i in FindBar(fraction: i.fraction, color: color(i)).frame(maxWidth: .infinity) }
            }
            .frame(height: 3)
        } else {
            FindBar(fraction: Double(batch.received) / Double(max(1, batch.size)))
        }
    }

    private func color(_ i: SoulseekStore.Item) -> Color? {
        switch i.state { case .paused: skin.textTertiary; case .failed: theme.colors.warning; default: nil }
    }

    private var status: String {
        let b = batch, songs = b.music, done = songs.count { $0.state == .done }
        if b.isDone { return [FindWords.count(songs.count, "song", "songs"), FindWords.size(b.size), songs.first?.file.quality ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
        if b.isOver {
            let why = b.items.lazy.compactMap { if case .failed(let w) = $0.state { w } else { nil } }.first ?? ""
            return done > 0 ? "\(done) of \(songs.count) songs · \(why)" : why
        }
        var parts = [songs.count > 1 ? "\(done) of \(songs.count) songs" : FindWords.size(b.size)]
        if b.isPaused { parts.append("Paused") }
        else if b.speed > 0 {
            parts.append(FindWords.size(UInt64(b.speed)) + "/s")
            parts.append(FindWords.left(Double(b.size - min(b.size, b.received)) / b.speed))
        } else {
            let next = b.items.first { !$0.state.isOver }
            switch next?.state {
            case .queued(let place): parts.append(place.map { "Number \(Format.grouped($0)) in line" } ?? "In line"); parts.append(next!.user)
            case .waiting where store.isOn: parts.append("Waiting for \(next!.user) to come back")
            case .waiting: parts.append("Waiting for the connection")
            case .asking: parts.append("Asking \(next!.user)")
            default: parts.append("Starting")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func menu(_ album: MusicAlbum?) -> [MenuEntry] {
        let b = batch, store = store, browser = browser
        var out: [MenuEntry] = []
        if let album { out.append(.action("Show in Library") { browser.open(.album(album.key)) }) }
        if let first = b.items.first(where: { $0.state == .done }) { out.append(AppActions.reveal(path: first.target)) }
        if !b.isDone {
            out.append(b.isPaused || b.isOver ? .action(b.isPaused ? "Resume" : "Try Again") { store.resume(b) } : .action("Pause") { store.pause(b) })
        }
        if let user = b.items.first?.user { out.append(.action("Browse \(user)") { store.browse(user); store.page.tab = .person(user) }) }
        out += [.divider, .action(b.isOver ? "Remove From List" : "Cancel", destructive: !b.isOver) { store.cancel(b) }]
        return out
    }
}

private struct FindItemLine: View {
    let item: SoulseekStore.Item
    let type: PanelType
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        let i = item
        let (words, color): (String, Color) = switch i.state {
        case .done: ("Done", skin.textTertiary)
        case .running: ("\(Int(i.fraction * 100))% · \(FindWords.size(UInt64(i.speed)))/s", skin.accent)
        case .starting: ("Starting", skin.accent)
        case .queued(let n): (n.map { "Number \(Format.grouped($0)) in line" } ?? "In line", skin.textTertiary)
        case .asking: ("Asking", skin.textTertiary)
        case .waiting: ("Waiting", skin.textTertiary)
        case .paused: ("Paused", skin.textTertiary)
        case .failed(let why): (why, theme.colors.warning)
        }
        HStack(spacing: 12) {
            PageText(i.file.name, .pageTracks, size: 12, color: i.state == .done ? skin.textPrimary : skin.textSecondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            PageText(words, .pageDetails, size: 11, color: color).lineLimit(1).layoutPriority(1)
        }
        .frame(height: 24)
    }
}

private struct FindUpload: View {
    let upload: SlskUpload
    let store: SoulseekStore
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        let u = upload, store = store
        let words = switch u.state {
        case .queued: "Waiting"
        case .offered: "Starting"
        case .running: "\(Int(Double(u.sent) / Double(max(1, u.size)) * 100))%"
        case .done: "Sent"
        case .failed: "Stopped"
        }
        HStack(spacing: 12) {
            PageText(SlskPath(u.path).name, .pageTracks, size: 12.5, color: skin.textSecondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            PageText("to \(u.user)", .pageDetails, size: 11.5, color: skin.textTertiary).lineLimit(1)
            if u.state == .running { FindBar(fraction: Double(u.sent) / Double(max(1, u.size))).frame(width: 60) }
            PageText(words, .pageDetails, size: 11.5, color: skin.textTertiary).frame(width: 52, alignment: .trailing)
        }
        .frame(height: 30)
        .contentShape(Rectangle())
        .polymerContextMenu {
            (u.isOver ? [] : [.action("Stop Sending") { store.stop(u) }, .divider]) + [.action("Block \(u.user)", destructive: true) { store.block(u.user) }]
        }
    }
}

// MARK: - One person's music

private struct FindPerson: View {
    let store: SoulseekStore
    let person: SoulseekStore.Person
    let type: PanelType
    let width: Double
    @Environment(\.skin) private var skin

    var body: some View {
        let store = store, p = person, state = store.page
        if let progress = p.progress {
            VStack(spacing: 12) {
                PageText("Getting \(p.name)'s list", .pageTitles, size: 14, color: skin.textPrimary)
                FindBar(fraction: progress).frame(width: 180)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if p.failed {
            VStack(spacing: 14) {
                PageText("\(p.name) can't be reached right now", .pageTitles, size: 14, color: skin.textPrimary)
                PillButton(title: "Try Again", id: "find-person-retry") { store.browse(p.name) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let words = LibraryRules.searchWords(state.personFilter)
            let shown = words.isEmpty ? p.folders : p.folders.filter { f in
                let hay = Collation.fold(f.path.text)
                return words.allSatisfy { w in hay.contains(w) || f.files.contains { Collation.fold($0.name).contains(w) } }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    FindField(placeholder: "Filter", text: Binding(get: { state.personFilter }, set: { state.personFilter = $0 }), glyph: PanelGlyph.filter, id: "find-person-filter", type: type)
                    PageText(FindWords.count(shown.count, "folder", "folders"), .pageDetails, size: 11.5, color: skin.textTertiary)
                }
                .padding(horizontal: skin.edge)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown, id: \.path) { f in
                            FindFolder(folder: f, user: p.name, open: state.open.contains(f.path.text), store: store, type: type)
                        }
                    }
                    .frame(width: width)
                    .padding(EdgeInsets(top: 0, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct FindFolder: View {
    let folder: SlskFolder
    let user: String
    let open: Bool
    let store: SoulseekStore
    let type: PanelType
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        let f = folder, name = FoundName(folder: f.path.text), music = f.files.filter(\.isMusic), store = store, user = user
        let line = [name.artist, name.year.map(String.init) ?? "", music.first?.quality ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        func get(_ files: [SlskFile]) { store.download(files, from: user, folder: f.path) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text(open ? PanelGlyph.chevronDown : PanelGlyph.chevronRight).font(type.icon(11)).foregroundStyle(skin.textTertiary).frame(width: 14)
                VStack(alignment: .leading, spacing: 3) {
                    PageText(name.title, .pageTitles, size: 13.5, color: skin.textPrimary).lineLimit(1)
                    PageText(line, .pageArtists, size: 11.5, color: skin.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PageText(FindWords.count(music.count, "song", "songs"), .pageDetails, size: 11.5, color: skin.textTertiary).lineLimit(1)
                FindLink(title: "Get", size: 12, accent: true, id: "find-get-folder") { get(f.files) }
            }
            .padding(vertical: 8)
            .contentShape(Rectangle())
            .onTapGesture { store.page.toggle(f.path.text) }
            .polymerContextMenu { [.action("Download Folder") { get(f.files) }, .action("Copy Name") { Platform.clipboard.setString(name.title) }] }
            if open {
                VStack(alignment: .leading, spacing: 0) { ForEach(music, id: \.self) { file in FindFileLine(file: file, type: type) { get([file]) } } }
                    .padding(EdgeInsets(top: 0, leading: 28, bottom: 12, trailing: 0))
            }
            skin.textPrimary.opacity(0.07).frame(height: 1)
        }
    }
}
