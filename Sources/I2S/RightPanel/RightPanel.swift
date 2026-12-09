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

    var body: some View {
        let type = PanelType(fonts: fonts)
        let library = browser.library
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
                    Text(PanelGlyph.cog).font(type.icon(12)).foregroundStyle(theme.colors.textMuted)
                }
                .padding(EdgeInsets(top: 10, leading: 11.5, bottom: 0, trailing: 17))
                HStack(spacing: 0) {
                    Text("playlists").styledFont(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
                        .element(.sectionLabels)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(PanelGlyph.plus).font(type.icon(15)).foregroundStyle(theme.colors.textMuted)
                        .onTapGesture { library.newPlaylist() }
                        .help("New Playlist")
                        .accessibilityIdentifier("new-playlist")
                }
                .frame(height: 20)
                .padding(EdgeInsets(top: 23, leading: 15, bottom: 5, trailing: 20))
                PlaylistRows(browser: browser, type: type)
                    .element(.railRows)
            }
        }
        .foregroundStyle(theme.colors.textPrimary)
    }
}

/// The smart playlists, counted from the library (plays change them), then the user's own.
private struct PlaylistRows: View {
    let browser: Browser
    let type: PanelType
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store

    var body: some View {
        let library = browser.library, now = MusicLibrary.now()
        var counts: [LibrarySection: Int] = [:], covers: [LibrarySection: String] = [:]
        for t in library.tracks {
            for s in LibrarySection.smart where s.includes(t, now: now) {
                counts[s, default: 0] += 1
                if covers[s] == nil, let key = t.coverKey { covers[s] = key }
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
                    ForEach(LibrarySection.smart, id: \.self) { s in
                        playlist(s, count: counts[s] ?? 0, cover: covers[s], type)
                    }
                    ForEach(library.playlists) { p in
                        playlist(.playlist(p.id), title: p.name, count: p.trackIDs.count,
                                 cover: p.trackIDs.lazy.compactMap { library.track(id: $0)?.coverKey }.first, type)
                            .dropDestination(for: UUID.self) { ids, _ in
                                library.add(ids, toPlaylist: p.id)
                                return !ids.isEmpty
                            }
                            .accessibilityIdentifier("playlist-" + p.name)
                    }
                }
    }

    private func playlist(_ section: LibrarySection, title: String? = nil, count: Int, cover: String?, _ type: PanelType) -> some View {
        PlaylistRow(browser: browser, section: section, title: title, count: count, cover: cover, isSelected: browser.section == section, type: type)
    }
}

/// One playlist: cover, name, how many songs. Compared by what it shows, so a play that changes
/// another playlist's count leaves it alone.
private struct PlaylistRow: View, Equatable {
    let browser: Browser
    let section: LibrarySection
    let title: String?
    let count: Int
    let cover: String?
    let isSelected: Bool
    let type: PanelType
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions
    @Environment(\.customizeStore) private var store

    nonisolated static func == (a: PlaylistRow, b: PlaylistRow) -> Bool {
        a.browser === b.browser && a.section == b.section && a.title == b.title && a.count == b.count && a.cover == b.cover
            && a.isSelected == b.isSelected
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let cover {
                    CoverView(library: browser.library, key: cover, size: 31, type: type)
                } else {
                    Text(PanelGlyph.cog).font(type.icon(10)).foregroundStyle(theme.colors.textDisabled)
                        .frame(width: 31, height: 31)
                        .background(Color(white: 0, opacity: 0.25))
                        .border(theme.colors.hairline)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title ?? section.title).styledFont(type.mono(12)).lineLimit(1).frame(height: 16, alignment: .leading)
                Text("\(title == nil ? "Smart · " : "")\(count) \(count == 1 ? "song" : "songs")").styledFont(type.mono(10))
                    .foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 42)
        .padding(EdgeInsets(top: 0, leading: 12.5, bottom: 0, trailing: 11))
        .background(isSelected ? Color(white: 1, opacity: 0.04) : Color(white: 0, opacity: 0.0001))
        .onTapGesture { browser.section = section }
        .sectionMenu(section, actions: actions, store: store, element: .railRows)
    }
}
