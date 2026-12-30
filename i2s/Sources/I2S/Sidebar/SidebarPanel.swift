import Polymer

/// The browse list (meimei SidebarView): the library views with counts, the collections, then the
/// genres with counts, folded away under a chevron unless opened (or one is showing).
struct LibraryList: View {
    let browser: Browser
    let type: PanelType
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin

    var body: some View {
        let library = browser.library, side = skin.edge - Skin.rowInset
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section("library")
                item(PanelGlyph.note, .all, library.trackCount)
                item(PanelGlyph.album, .albums, library.albums.count)
                item(PanelGlyph.artist, .artists, library.artists.count)
                item(PanelGlyph.heart, .liked, library.likedCount)
                if let finder = browser.finder {
                    let active = finder.active.count
                    item(PanelGlyph.search, .findMusic, active == 0 ? nil : active)
                }
                section("collections").padding(EdgeInsets(top: 10.5, leading: 0, bottom: 0, trailing: 0))
                item(PanelGlyph.clock, .recentlyAdded, nil)
                item(PanelGlyph.history, .recentlyPlayed, nil)
                item(PanelGlyph.trending, .mostPlayed, nil)
                if !library.genres.isEmpty {
                    genresHeader(type)
                    if browser.genresExpanded || isGenreSelected {
                        ForEach(library.genres) { node in
                            if browser.genresExpanded || browser.section == .genre(node.name) {
                                item(PanelGlyph.genre, .genre(node.name), node.count, title: node.name.isEmpty ? "No Genre" : node.name)
                                    .accessibilityIdentifier("genre-" + node.name)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                    }
                }
            }
            .padding(EdgeInsets(top: max(4, skin.edge - 5), leading: side, bottom: max(4, side), trailing: side))
        }
    }

    private func section(_ title: String) -> some View {
        Text(title.capitalizedFirst).styledFont(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
            .frame(height: 22, alignment: .leading)
            .element(.sectionLabels)
            .padding(EdgeInsets(top: 0, leading: Skin.rowInset, bottom: 1, trailing: 0))
    }

    private var isGenreSelected: Bool {
        if case .genre = browser.section { return true }
        return false
    }

    private func genresHeader(_ type: PanelType) -> some View {
        let browser = browser
        return HStack(spacing: 0) {
            section("genres").frame(maxWidth: .infinity, alignment: .leading)
            Text(browser.genresExpanded ? PanelGlyph.chevronDown : PanelGlyph.chevronRight).font(type.icon(9))
                .foregroundStyle(theme.colors.textDisabled)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { browser.genresExpanded.toggle() } }
                .help(browser.genresExpanded ? "Hide genres" : "Show genres")
                .accessibilityIdentifier("genres-toggle")
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4))
        }
        .padding(EdgeInsets(top: 10.5, leading: 0, bottom: 0, trailing: 0))
    }

    private func item(_ glyph: String, _ target: LibrarySection, _ count: Int?, title: String? = nil) -> some View {
        LibraryListRow(browser: browser, type: type, glyph: glyph, target: target, count: count, title: title)
    }
}

/// One browse row (meimei `SidebarRow`): the hover fill fades in and out over 0.12 s.
private struct LibraryListRow: View {
    let browser: Browser
    let type: PanelType
    let glyph: String
    let target: LibrarySection
    let count: Int?
    let title: String?
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin

    var body: some View {
        let selected = browser.section == target
        let browser = browser, target = target
        return HStack(spacing: 0) {
            Text(glyph).font(type.icon(12)).foregroundStyle(selected ? theme.colors.accent : theme.colors.textMuted)
                .frame(width: 22, alignment: .leading)
            Text(title ?? target.title).styledFont(type.mono(12)).foregroundStyle(selected ? (skin.selectionStyle == .text ? theme.colors.accent : theme.colors.textPrimary) : theme.colors.textSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let count {
                Text("\(count)").styledFont(type.mono(10.5)).foregroundStyle(theme.colors.textDisabled)
            }
        }
        .padding(horizontal: Skin.rowInset)
        .frame(height: 27)
        .rowSelection(selected, skin, rest: hovering ? theme.colors.hover : Color(white: 0, opacity: 0.0001))
        .animation(Motion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { browser.open(target) }
        .sectionMenu(target, actions: actions, store: store, element: .sidebarRows)
        .likeDrop(target == .liked ? browser.library : nil)
        .element(.sidebarRows)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 1, trailing: 0))
    }
}

extension View {
    /// Open / Play / Shuffle for a browse-list or playlist row, then "Customize …".
    func sectionMenu(_ section: LibrarySection, actions: AppActions?, store: CustomizeStore?, element: CustomElement) -> some View {
        polymerContextMenu {
            (actions?.sectionMenu(section) ?? []) + (store.map { [.divider, $0.menuEntry(element)] } ?? [])
        }
    }

    /// Tracks dragged from the table onto Liked Songs are liked.
    @ViewBuilder
    func likeDrop(_ library: MusicLibrary?) -> some View {
        if let library {
            dropDestination(for: UUID.self) { ids, _ in
                library.setLiked(Set(ids), true)
                return !ids.isEmpty
            }
        } else {
            self
        }
    }
}
