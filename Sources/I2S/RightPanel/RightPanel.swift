import Polymer

/// Right column: the listener header (library totals, settings) and the playlists, smart ones
/// counted from the library.
struct RightPanel: View {
    let browser: Browser
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let type = PanelType(fonts: fonts)
        let library = browser.library, now = MusicLibrary.now()
        var counts: [LibrarySection: Int] = [:], covers: [LibrarySection: String] = [:]
        for t in library.tracks {
            for s in LibrarySection.smart where s.includes(t, now: now) {
                counts[s, default: 0] += 1
                if covers[s] == nil, let key = t.coverKey { covers[s] = key }
            }
        }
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
                }
                .frame(height: 20)
                .padding(EdgeInsets(top: 23, leading: 15, bottom: 5, trailing: 20))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(LibrarySection.smart, id: \.self) { s in
                        playlist(s, count: counts[s] ?? 0, cover: covers[s], type)
                    }
                }
                .element(.railRows)
            }
        }
        .foregroundStyle(theme.colors.textPrimary)
    }

    private func playlist(_ section: LibrarySection, count: Int, cover: String?, _ type: PanelType) -> some View {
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
                Text(section.title).styledFont(type.mono(12)).lineLimit(1).frame(height: 16, alignment: .leading)
                Text("Smart · \(count) \(count == 1 ? "song" : "songs")").styledFont(type.mono(10))
                    .foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 42)
        .padding(EdgeInsets(top: 0, leading: 12.5, bottom: 0, trailing: 11))
        .background(browser.section == section ? Color(white: 1, opacity: 0.04) : Color(white: 0, opacity: 0.0001))
        .onTapGesture { browser.section = section }
    }
}
