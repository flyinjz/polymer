import Polymer

/// Right column: the listener header (library totals, settings) and the playlists, smart ones
/// counted from the library.
struct RightPanel: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let type = PanelType(fonts: fonts)
        let tracks = player.tracks
        var albums = Set<String>()
        var hiRes = 0, recent = 0, unplayed = 0, firstUnplayed: Int?
        for t in tracks {
            albums.insert(t.album)
            if t.bitDepth > 16 || t.sampleRate > 48_000 { hiRes += 1 }
            if t.addedDaysAgo < 30 { recent += 1 }
            if t.plays == 0 { unplayed += 1; if firstUnplayed == nil { firstUnplayed = t.cover } }
        }
        return PanelBox {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(PanelGlyph.account).font(type.icon(20)).foregroundStyle(theme.colors.textSecondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Listener").font(type.mono(12)).frame(height: 16, alignment: .leading)
                        Text("\(Format.grouped(tracks.count)) tracks · \(albums.count) albums").font(type.mono(10))
                            .foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(PanelGlyph.cog).font(type.icon(12)).foregroundStyle(theme.colors.textMuted)
                }
                .padding(EdgeInsets(top: 10, leading: 11.5, bottom: 0, trailing: 17))
                HStack(spacing: 0) {
                    Text("playlists").font(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(PanelGlyph.plus).font(type.icon(15)).foregroundStyle(theme.colors.textMuted)
                }
                .frame(height: 20)
                .padding(EdgeInsets(top: 23, leading: 15, bottom: 5, trailing: 20))
                playlist("Hi-Res", count: hiRes, cover: nil, type)
                playlist("Recently Added", count: recent, cover: nil, type)
                playlist("Unplayed", count: unplayed, cover: firstUnplayed, type)
            }
        }
        .foregroundStyle(theme.colors.textPrimary)
    }

    private func playlist(_ name: String, count: Int, cover: Int?, _ type: PanelType) -> some View {
        HStack(spacing: 10) {
            Group {
                if let cover {
                    CoverArt(index: cover, size: 31, type: type)
                } else {
                    Text(PanelGlyph.cog).font(type.icon(10)).foregroundStyle(theme.colors.textDisabled)
                        .frame(width: 31, height: 31)
                        .background(Color(white: 0, opacity: 0.25))
                        .border(theme.colors.hairline)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(type.mono(12)).lineLimit(1).frame(height: 16, alignment: .leading)
                Text("Smart · \(count) \(count == 1 ? "song" : "songs")").font(type.mono(10))
                    .foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 42)
        .padding(EdgeInsets(top: 0, leading: 12.5, bottom: 0, trailing: 11))
    }
}
