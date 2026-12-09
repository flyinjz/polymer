import Polymer

/// The browse list: the library (All Music, Albums, Artists, Liked Songs) and collections.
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
                section("library")
                item(PanelGlyph.note, .all, library.trackCount)
                item(PanelGlyph.album, .albums, library.albums.count)
                item(PanelGlyph.artist, .artists, library.artists.count)
                item(PanelGlyph.heart, .liked, library.likedCount)
                section("collections").padding(EdgeInsets(top: 10.5, leading: 0, bottom: 0, trailing: 0))
                item(PanelGlyph.clock, .recentlyAdded, nil)
                item(PanelGlyph.history, .recentlyPlayed, nil)
                item(PanelGlyph.trending, .mostPlayed, nil)
            }
            .padding(EdgeInsets(top: 9.5, leading: 8, bottom: 8, trailing: 8))
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).styledFont(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
            .frame(height: 22, alignment: .leading)
            .element(.sectionLabels)
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 1, trailing: 0))
    }

    private func item(_ glyph: String, _ target: LibrarySection, _ count: Int?) -> some View {
        let selected = browser.section == target
        return HStack(spacing: 0) {
            Text(glyph).font(type.icon(12)).foregroundStyle(selected ? theme.colors.accent : theme.colors.textMuted)
                .frame(width: 22, alignment: .leading).padding(EdgeInsets(top: 0, leading: 1.5, bottom: 0, trailing: -1.5))
            Text(target.title).styledFont(type.mono(12)).foregroundStyle(selected ? theme.colors.textPrimary : theme.colors.textSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let count {
                Text("\(count)").styledFont(type.mono(10.5)).foregroundStyle(theme.colors.textDisabled)
            }
        }
        .padding(horizontal: 10)
        .frame(height: 27)
        .background(selected ? Color(white: 1, opacity: 0.04) : Color(white: 0, opacity: 0.0001))
        .onTapGesture { browser.section = target }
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
