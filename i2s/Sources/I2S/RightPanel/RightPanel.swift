import Polymer

/// Right column: the listener header (library totals, settings) and the playlists, smart ones
/// counted from the library, then the user's own (tracks dragged from the table drop onto them;
/// + makes a new one).
struct RightPanel: View {
    let browser: Browser
    let fonts: UIFonts
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store
    @Environment(\.appUI) private var ui
    @Environment(\.skin) private var skin

    var body: some View {
        let type = PanelType(fonts: fonts)
        let library = browser.library, edge = skin.edge
        return PanelBox(.collectionRail) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(PanelGlyph.account).font(type.icon(20)).foregroundStyle(theme.colors.textSecondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Listener").styledFont(type.mono(12)).frame(height: 16, alignment: .leading)
                        Text("\(Format.grouped(library.trackCount)) tracks · \(library.albums.count) \(library.albums.count == 1 ? "album" : "albums")").font(type.mono(10))
                            .foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { browser.open(.profile) }
                    .help("Your profile")
                    .accessibilityIdentifier("profile")
                    Text(PanelGlyph.cog).font(type.icon(12)).foregroundStyle(theme.colors.textMuted)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                        .onTapGesture { ui?.openSettings() }
                        .help("Settings (⌘,)")
                        .accessibilityIdentifier("rail-settings")
                        .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: -7))
                }
                .padding(EdgeInsets(top: max(8, edge - 3), leading: edge, bottom: 0, trailing: edge))
                HStack(spacing: 0) {
                    Text("Playlists").styledFont(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
                        .element(.sectionLabels)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(PanelGlyph.plus).font(type.icon(15)).foregroundStyle(theme.colors.textMuted)
                        .onTapGesture { browser.newPlaylist() }
                        .help("New Playlist (⌘N)")
                        .accessibilityIdentifier("new-playlist")
                }
                .frame(height: 20)
                .padding(EdgeInsets(top: 20, leading: edge, bottom: 5, trailing: edge))
                PlaylistRows(browser: browser, type: type)
                    .padding(horizontal: edge - Skin.rowInset)
                    .element(.railRows)
            }
        }
        .foregroundStyle(theme.colors.textPrimary)
    }
}

/// The playlists in their order (meimei CollectionRailView): smart ones counted live from their
/// rules, manual ones by their tracks; tracks dropped on a manual one are added to it.
private struct PlaylistRows: View {
    let browser: Browser
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        let library = browser.library
        return VStack(alignment: .leading, spacing: 0) {
            if library.playlists.isEmpty {
                Text("No playlists yet").styledFont(type.mono(11)).foregroundStyle(theme.colors.textMuted)
                    .padding(EdgeInsets(top: 6, leading: Skin.rowInset, bottom: 6, trailing: Skin.rowInset))
            }
            ForEach(library.playlists) { p in
                let tracks = library.tracks(inPlaylist: p.id)
                PlaylistRow(browser: browser, section: .playlist(p.id), title: p.name, isSmart: p.isSmart, count: tracks.count,
                            cover: tracks.lazy.compactMap(\.coverKey).first, isSelected: browser.section == .playlist(p.id), type: type)
                    .playlistDrop(p.isSmart ? nil : { ids in library.add(ids, toPlaylist: p.id) })
                    .accessibilityIdentifier("playlist-" + p.name)
            }
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func playlistDrop(_ add: (@MainActor ([UUID]) -> Void)?) -> some View {
        if let add {
            dropDestination(for: UUID.self) { ids, _ in
                add(ids)
                return !ids.isEmpty
            }
        } else {
            self
        }
    }
}

/// One playlist: cover, name, how many songs. Compared by what it shows, so a play that changes
/// another playlist's count leaves it alone.
private struct PlaylistRow: View, Equatable {
    let browser: Browser
    let section: LibrarySection
    let title: String
    let isSmart: Bool
    let count: Int
    let cover: String?
    let isSelected: Bool
    let type: PanelType
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store
    @Environment(\.skin) private var skin

    nonisolated static func == (a: PlaylistRow, b: PlaylistRow) -> Bool {
        a.browser === b.browser && a.section == b.section && a.title == b.title && a.isSmart == b.isSmart && a.count == b.count && a.cover == b.cover
            && a.isSelected == b.isSelected
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let cover {
                    CoverView(library: browser.library, key: cover, size: 31, type: type)
                } else {
                    Text(isSmart ? PanelGlyph.cog : PanelGlyph.playlist).font(type.icon(10)).foregroundStyle(theme.colors.textDisabled)
                        .frame(width: 31, height: 31)
                        .box(skin.sink(0.25), line: theme.colors.hairline)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).styledFont(type.mono(12)).foregroundStyle(isSelected && skin.selectionStyle == .text ? theme.colors.accent : theme.colors.textPrimary).lineLimit(1).frame(height: 16, alignment: .leading)
                Text("\(isSmart ? "Smart · " : "")\(count) \(count == 1 ? "song" : "songs")").styledFont(type.mono(10))
                    .foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 42)
        .padding(EdgeInsets(top: 0, leading: Skin.rowInset, bottom: 0, trailing: Skin.rowInset))
        .rowSelection(isSelected, skin)
        .onTapGesture { browser.open(section) }
        .sectionMenu(section, actions: actions, store: store, element: .railRows)
    }
}
