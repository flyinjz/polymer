import Polymer

/// The browse list (meimei SidebarView): the library views with counts, the collections, then the
/// genres with counts, folded away under a chevron unless opened (or one is showing).
struct LibraryList: View {
    let browser: Browser
    let type: PanelType
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store

    var body: some View {
        let library = browser.library
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let hub = browser.services, !hub.connected.isEmpty {
                    section("listen from")
                    SourceRow(hub: hub, type: type, kind: nil)
                    ForEach(StreamingKind.allCases.filter { hub.connected.contains($0) }) { SourceRow(hub: hub, type: type, kind: $0) }
                    Color.clear.frame(height: 10.5)
                }
                section("library")
                item(PanelGlyph.note, .all, library.trackCount)
                item(PanelGlyph.album, .albums, library.albums.count)
                item(PanelGlyph.artist, .artists, library.artists.count)
                item(PanelGlyph.heart, .liked, library.likedCount)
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
            .padding(EdgeInsets(top: 9.5, leading: 8, bottom: 8, trailing: 8))
        }
    }

    private func section(_ title: String) -> some View {
        Text(title.capitalizedFirst).styledFont(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
            .frame(height: 22, alignment: .leading)
            .element(.sectionLabels)
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 1, trailing: 0))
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
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 6))
        }
        .padding(EdgeInsets(top: 10.5, leading: 0, bottom: 0, trailing: 0))
    }

    private func item(_ glyph: String, _ target: LibrarySection, _ count: Int?, title: String? = nil) -> some View {
        LibraryListRow(browser: browser, type: type, glyph: glyph, target: target, count: count, title: title)
    }
}

/// The user's files or a connected streaming service, in the browse list once there is a choice.
private struct SourceRow: View {
    let hub: ServiceHub
    let type: PanelType
    let kind: StreamingKind?
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.skin) private var skin

    var body: some View {
        let hub = hub, kind = kind, selected = hub.showing == kind
        return HStack(spacing: 0) {
            Text(kind == nil ? PanelGlyph.note : Glyph.role("play.circle.fill")).font(type.icon(12))
                .foregroundStyle(selected ? theme.colors.accent : theme.colors.textMuted)
                .frame(width: 22, alignment: .leading).padding(EdgeInsets(top: 0, leading: 1.5, bottom: 0, trailing: -1.5))
            Text(kind?.name ?? "Your Files").styledFont(type.mono(12)).foregroundStyle(selected ? (skin.selectionStyle == .text ? theme.colors.accent : theme.colors.textPrimary) : theme.colors.textSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let kind, hub.work[kind] != nil {
                Text("Reading…").styledFont(type.mono(10.5)).foregroundStyle(theme.colors.textDisabled)
            } else if let kind, hub.problems[kind] != nil {
                Text("!").styledFont(type.mono(10.5)).foregroundStyle(theme.colors.accent)
            }
        }
        .padding(horizontal: 10)
        .frame(height: 27)
        .rowSelection(selected, skin, rest: hovering ? theme.colors.hover : Color(white: 0, opacity: 0.0001))
        .animation(Motion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { hub.show(kind) }
        .help(kind.flatMap { hub.problems[$0] } ?? (kind == nil ? "Shows the music on this computer" : "Shows your library there"))
        .polymerContextMenu {
            [.action("Show", icon: "arrow.up.forward") { hub.show(kind) }]
                + (kind.map { k in [.action("Read Again", icon: "arrow.counterclockwise", enabled: hub.work[k] == nil) { hub.refresh(k) }] } ?? [])
        }
        .accessibilityIdentifier("source-" + (kind?.rawValue ?? "files"))
        .element(.sidebarRows)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 1, trailing: 0))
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
                .frame(width: 22, alignment: .leading).padding(EdgeInsets(top: 0, leading: 1.5, bottom: 0, trailing: -1.5))
            Text(title ?? target.title).styledFont(type.mono(12)).foregroundStyle(selected ? (skin.selectionStyle == .text ? theme.colors.accent : theme.colors.textPrimary) : theme.colors.textSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let count {
                Text("\(count)").styledFont(type.mono(10.5)).foregroundStyle(theme.colors.textDisabled)
            }
        }
        .padding(horizontal: 10)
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
