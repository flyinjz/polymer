import Polymer

// Ported from meimei macOS/Views/Library/ArtistGridView.swift and AlbumDetailView.swift: the
// artists' portrait, and the header over an open album's tracks. A portrait without a cover is
// the artist's initials.

/// An artist's square portrait: the picture the user chose, else a cover of theirs.
struct ArtistAvatar: View {
    let library: MusicLibrary
    let name: String
    let key: String?
    let size: Double
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            if let picture = library.artistPicture(name) {
                CoverView(library: library, key: picture, size: size, type: type, crops: true)
            } else if key != nil {
                CoverView(library: library, key: key, size: size, type: type)
            } else {
                ZStack {
                    skin.bgRaised
                    Text(initials).font(type.bold(size * 0.34)).foregroundStyle(skin.textTertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .coverRing(skin.lift(0.08), size: size)
    }

    private var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// The header shown above an album's tracks: cover, title, artist, and details.
struct AlbumDetailHeader: View {
    let album: MusicAlbum
    let tracks: [MusicTrack]
    let browser: Browser
    let player: Player
    let type: PanelType
    @Environment(\.skin) private var skin
    @Environment(\.appActions) private var actions

    var body: some View {
        let browser = browser, player = player, tracks = tracks, key = album.key, actions = actions
        return HStack(alignment: .bottom, spacing: 16) {
            CoverView(library: browser.library, key: album.coverKey, size: 132, type: type)
                .frame(width: 132, height: 132).clipped()
                .coverRing(skin.hairline, size: 132)
                .polymerContextMenu { actions?.albumMenu(key) ?? [] }
            VStack(alignment: .leading, spacing: 4) {
                Button { browser.goBack() } label: {
                    HStack(spacing: 4) {
                        Text(PageGlyph.chevronLeft).font(type.icon(11))
                        Text("Back").font(type.mono(11))
                    }
                    .foregroundStyle(skin.textTertiary)
                }
                .buttonStyle(.plain)
                .disabled(!browser.canGoBack)
                .onKeyPress(.escape) { browser.goBack(); return .handled }
                .accessibilityIdentifier("album-back")
                Spacer(minLength: 2)
                Text("Album").font(type.bold(9)).foregroundStyle(skin.accent)
                Text(album.title).styledFont(type.bold(20)).foregroundStyle(skin.textPrimary).lineLimit(2).element(.libraryTitle)
                Text(album.artist.isEmpty ? "Unknown Artist" : album.artist).font(type.mono(13)).foregroundStyle(skin.textSecondary).lineLimit(1)
                    .onTapGesture { browser.open(.artist(album.artist)) }
                Text(details).styledFont(type.mono(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
                    .padding(EdgeInsets(top: 1, leading: 0, bottom: 0, trailing: 0)).element(.librarySummary)
                HStack(spacing: 8) {
                    PagePill(title: "Play", glyph: PanelGlyph.play, prominent: true, type: type) { if let f = tracks.first { player.play(f, in: tracks) } }
                    PagePill(title: "Shuffle", glyph: PanelGlyph.shuffle, type: type) {
                        let s = tracks.shuffled()
                        if let f = s.first { player.play(f, in: s) }
                    }
                }
                .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                .element(.libraryToolbar)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 132)
        .padding(skin.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.pane == .solid ? skin.bgRaised : skin.textPrimary.opacity(0.04))
        .accessibilityIdentifier("album-header")
    }

    private var details: String {
        var parts: [String] = []
        if let year = album.year { parts.append(String(year)) }
        var genres: [String: Int] = [:]
        for t in tracks { genres[t.genre, default: 0] += 1 }
        if let genre = genres.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key, genre != "Unknown", !genre.isEmpty {
            parts.append(genre)
        }
        parts.append(tracks.count == 1 ? "1 track" : "\(tracks.count) tracks")
        parts.append(LibraryRules.longDuration(album.duration))
        if let sample = tracks.first {
            parts.append(sample.isLossless ? "\(sample.format) \(sample.bitDepth)/\(LibraryPagesModel.khz(Double(sample.sampleRate)))" : sample.format)
        }
        return parts.joined(separator: "  ·  ")
    }
}
