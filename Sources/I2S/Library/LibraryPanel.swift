import Polymer

/// Centre column: "All Music" heading, count line, Filter field, Group / Shuffle / Play and the
/// scrolling track table. A click on a row plays it.
struct LibraryPanel: View {
    let player: Player
    let fonts: UIFonts
    @State private var filter = ""
    @State private var grouped = false
    @Environment(\.theme) private var theme

    var body: some View {
        let type = PanelType(fonts: fonts)
        let rows = visibleRows()
        let seconds = player.tracks.reduce(0) { $0 + $1.seconds }
        PanelBox {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("All Music").font(type.bold(22)).frame(height: 28, alignment: .leading)
                    Text("\(Format.grouped(player.tracks.count)) tracks · \(panelDuration(seconds))")
                        .font(type.mono(11)).foregroundStyle(theme.colors.textMuted).frame(height: 17, alignment: .leading)
                    toolbar(type).padding(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
                }
                .padding(EdgeInsets(top: 16.5, leading: 18.5, bottom: 16, trailing: 17))
                LibraryHeader()
                .font(type.mono(10.5))
                .foregroundStyle(theme.colors.textMuted)
                .frame(height: 24)
                HairlineDivider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Spacer().frame(height: 2)
                        ForEach(0..<rows.count) { r in
                            let i = rows[r]
                            if i < 0 {
                                Text(player.tracks[-i - 1].album).font(type.mono(10.5)).foregroundStyle(theme.colors.textMuted)
                                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                                    .padding(horizontal: 74)
                            } else {
                                LibraryRow(track: player.tracks[i], isCurrent: player.current == i, isPlaying: player.isPlaying,
                                           type: type) { player.play(i) }
                            }
                        }
                    }
                }
            }
        }
        .foregroundStyle(theme.colors.textPrimary)
    }

    /// Track indices to show, filtered; when grouped, `-i - 1` marks an album heading before track `i`.
    private func visibleRows() -> [Int] {
        let needle = filter.lowercased()
        var out: [Int] = []
        var lastAlbum: String?
        for (i, t) in player.tracks.enumerated() {
            if !needle.isEmpty, !(t.title.lowercased().contains(needle) || t.artist.lowercased().contains(needle)
                || t.album.lowercased().contains(needle) || t.genre.lowercased().contains(needle)) { continue }
            if grouped, t.album != lastAlbum { out.append(-i - 1); lastAlbum = t.album }
            out.append(i)
        }
        return out
    }

    private func toolbar(_ type: PanelType) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(PanelGlyph.filter).font(type.icon(12)).foregroundStyle(theme.colors.textMuted)
                ZStack(alignment: .leading) {
                    if filter.isEmpty { Text("Filter").font(type.mono(12)).foregroundStyle(theme.colors.textSecondary) }
                    TextField("", text: $filter).font(type.mono(12)).foregroundStyle(theme.colors.textPrimary)
                }
            }
            .padding(horizontal: 10)
            .frame(width: 200, height: 25)
            .background(Color(white: 1, opacity: 0.035))
            toolButton(PanelGlyph.group, "Group", type, filled: grouped) { grouped.toggle() }
            toolButton(PanelGlyph.shuffle, "Shuffle", type) {
                if !player.tracks.isEmpty { player.play((player.current ?? 0) * 7_919 % player.tracks.count) }
            }
            toolButton(PanelGlyph.play, "Play", type, accent: true, padding: 12) { if !player.tracks.isEmpty { player.play(0) } }
        }
    }

    private func toolButton(_ glyph: String, _ title: String, _ type: PanelType, filled: Bool = false, accent: Bool = false, padding: Double = 11,
                            action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(glyph).font(type.icon(12))
                Text(title).font(type.mono(12))
            }
            .foregroundStyle(accent ? theme.colors.accentText : theme.colors.textSecondary)
            .padding(horizontal: padding)
            .frame(height: 25)
            .background(accent ? theme.colors.accent : filled ? theme.colors.hover : Color(white: 0, opacity: 0))
            .border(accent ? theme.colors.accent : theme.colors.border)
        }
        .buttonStyle(.plain)
    }
}

/// Column titles; the same widths as `LibraryRow`, labels 5pt left of the row text.
private struct LibraryHeader: View {
    var body: some View {
        HStack(spacing: 0) {
            Text("#").frame(width: 50, alignment: .trailing)
            Text("Title").frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 0))
            Text("Artist").frame(width: 106, alignment: .leading)
            Text("Album").frame(width: 127, alignment: .leading)
            Text("Time").frame(width: 44, alignment: .trailing)
            Text("Genre").frame(width: 86, alignment: .leading).padding(EdgeInsets(top: 0, leading: 15, bottom: 0, trailing: 0))
            Text("Format").frame(width: 52, alignment: .leading)
            Spacer().frame(width: 28)
        }
    }
}

private struct LibraryRow: View {
    let track: FixtureTrack
    let isCurrent: Bool
    let isPlaying: Bool
    let type: PanelType
    let play: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let main = isCurrent ? theme.colors.accent : theme.colors.textPrimary
        let other = isCurrent ? theme.colors.accent : theme.colors.textSecondary
        HStack(spacing: 0) {
            Group {
                if isCurrent {
                    Text(PanelGlyph.speaker).font(type.icon(11)).foregroundStyle(theme.colors.accent).offset(x: 5)
                } else {
                    Text("\(track.number)").font(type.mono(11.5)).foregroundStyle(theme.colors.textSecondary)
                }
            }
            .frame(width: 45, alignment: .trailing)
            LibraryCell.text(track.title, main, width: nil, type)
            LibraryCell.text(track.artist, other, width: 106, trailing: 25, type)
            LibraryCell.text(track.album, other, width: 127, type)
            Text(Format.clock(track.seconds)).font(type.mono(11.5)).foregroundStyle(other)
                .frame(width: 40, alignment: .trailing).padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4))
            LibraryCell.text(track.genre, other, width: 86, trailing: 20, type).padding(EdgeInsets(top: 0, leading: 15, bottom: 0, trailing: 0))
            LibraryCell.text(track.format, other, width: 52, type)
            Text(PanelGlyph.note).font(type.icon(9)).foregroundStyle(theme.colors.textMuted).frame(width: 28)
        }
        .frame(height: 21)
        .onTapGesture(perform: play)
    }
}

private enum LibraryCell {
    @MainActor @ViewBuilder
    static func text(_ s: String, _ color: Color, width: Double?, trailing: Double = 4, _ type: PanelType) -> some View {
        let t = Text(s).font(type.mono(11.5)).foregroundStyle(color).lineLimit(1)
            .padding(EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: trailing))
        if let width {
            t.frame(width: width, alignment: .leading)
        } else {
            t.frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 0, leading: 19, bottom: 0, trailing: 0))
        }
    }
}
