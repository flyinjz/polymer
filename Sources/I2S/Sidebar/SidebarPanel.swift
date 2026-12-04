import Polymer

/// Left column: the now-playing card (cover, title, artist, record, format, plays, heart), then
/// the library list (All Music, Albums, Artists, Liked Songs) and collections.
struct SidebarPanel: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let type = PanelType(fonts: fonts)
        VStack(spacing: 7) {
            PanelBox { NowPlayingCard(player: player, type: type) }
                .frame(height: 375)
            PanelBox { LibraryList(player: player, type: type) }
        }
        .foregroundStyle(theme.colors.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NowPlayingCard: View {
    let player: Player
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        let track = player.current.map { player.tracks[$0] }
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let track {
                    CoverArt(index: track.cover, size: 274, type: type)
                } else {
                    theme.colors.surface.frame(width: 274, height: 274)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 12, leading: 0, bottom: 8, trailing: 0))
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(track?.title ?? "Nothing playing").font(type.mono(13)).lineLimit(1).frame(height: 19, alignment: .leading)
                    Text(track?.artist ?? " ").font(type.mono(11.5)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                        .frame(height: 17, alignment: .leading)
                    Text(track.map { "\($0.album) · \($0.year)" } ?? " ").font(type.mono(10.5)).foregroundStyle(theme.colors.textMuted)
                        .lineLimit(1).frame(height: 16, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let track {
                    Text(track.liked ? PanelGlyph.heartFilled : PanelGlyph.heart).font(type.icon(13))
                        .foregroundStyle(track.liked ? theme.colors.accent : theme.colors.textSecondary)
                        .padding(EdgeInsets(top: 5.5, leading: 0, bottom: 0, trailing: 6))
                }
            }
            if let track {
                HStack(spacing: 8) {
                    Text("\(track.format) · \(track.bitDepth)-bit · \(sampleRate(track.sampleRate))").lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(track.plays == 1 ? "1 play" : "\(track.plays) plays")
                }
                .font(type.mono(10.5))
                .foregroundStyle(theme.colors.textDisabled)
                .padding(EdgeInsets(top: 5.5, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .padding(horizontal: 12)
    }

    private func sampleRate(_ hz: Int) -> String {
        hz % 1000 == 0 ? "\(hz / 1000) kHz" : "\(hz / 1000).\(hz % 1000 / 100) kHz"
    }
}

private struct LibraryList: View {
    let player: Player
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        let tracks = player.tracks
        var albums = Set<String>(), artists = Set<String>(), liked = 0
        for t in tracks {
            albums.insert(t.album)
            artists.insert(t.artist.split(separator: " feat. ").first.map(String.init) ?? t.artist)
            if t.liked { liked += 1 }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section("library")
                item(PanelGlyph.note, "All Music", tracks.count, selected: true)
                item(PanelGlyph.album, "Albums", albums.count)
                item(PanelGlyph.artist, "Artists", artists.count)
                item(PanelGlyph.heart, "Liked Songs", liked)
                section("collections").padding(EdgeInsets(top: 10.5, leading: 0, bottom: 0, trailing: 0))
                item(PanelGlyph.clock, "Recently Added", nil)
                item(PanelGlyph.history, "Recently Played", nil)
                item(PanelGlyph.trending, "Most Played", nil)
            }
            .padding(EdgeInsets(top: 9.5, leading: 8, bottom: 8, trailing: 8))
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(type.mono(11)).foregroundStyle(theme.colors.textDisabled)
            .frame(height: 22, alignment: .leading)
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 1, trailing: 0))
    }

    private func item(_ glyph: String, _ title: String, _ count: Int?, selected: Bool = false) -> some View {
        HStack(spacing: 0) {
            Text(glyph).font(type.icon(12)).foregroundStyle(selected ? theme.colors.accent : theme.colors.textMuted)
                .frame(width: 22, alignment: .leading).padding(EdgeInsets(top: 0, leading: 1.5, bottom: 0, trailing: -1.5))
            Text(title).font(type.mono(12)).foregroundStyle(selected ? theme.colors.textPrimary : theme.colors.textSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let count {
                Text("\(count)").font(type.mono(10.5)).foregroundStyle(theme.colors.textDisabled)
            }
        }
        .padding(horizontal: 10)
        .frame(height: 27)
        .background(selected ? Color(white: 1, opacity: 0.04) : Color(white: 0, opacity: 0))
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 1, trailing: 0))
    }
}
