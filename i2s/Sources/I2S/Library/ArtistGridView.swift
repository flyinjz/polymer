import Polymer

// Ported from meimei macOS/Views/Library/ArtistGridView.swift and AlbumDetailView.swift: the
// artist page's portrait and album strip, and the header over an open album's tracks. The
// portrait without a cover is a flat tint with initials (the pgr look has no gradients).

/// An artist's square portrait (their first cover), for the artist page's header.
struct ArtistAvatar: View {
    let library: MusicLibrary
    let name: String
    let key: String?
    let size: Double
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            if key != nil {
                CoverView(library: library, key: key, size: size, type: type)
            } else {
                ZStack {
                    tint
                    Text(initials).font(type.bold(size * 0.34)).foregroundStyle(Color(white: 1, opacity: 0.92))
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

    private var tint: Color {
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        // Hue from the name, saturation 0.45, brightness 0.6 (HSB to RGB).
        let h = Double(hash % 360) / 60, v = 0.6, c = v * 0.45, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Double, Double, Double) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return Color(red: r + m, green: g + m, blue: b + m)
    }
}

/// The artist page's albums, as a row of covers above their tracks.
struct ArtistAlbumsStrip: View {
    let albums: [MusicAlbum]
    let browser: Browser
    let player: Player
    let type: PanelType

    var body: some View {
        let browser = browser, player = player
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(albums) { album in
                    StripAlbum(album: album, library: browser.library, type: type, onOpen: { browser.open(.album(album.key)) }) {
                        let tracks = browser.library.tracks(inAlbum: album.key)
                        if let f = tracks.first { player.play(f, in: tracks) }
                    }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 18, bottom: 12, trailing: 18))
        }
        .frame(height: 162)
        .accessibilityIdentifier("artist-albums")
    }

    private struct StripAlbum: View {
        let album: MusicAlbum
        let library: MusicLibrary
        let type: PanelType
        let onOpen: @MainActor () -> Void
        let onPlay: @MainActor () -> Void
        @State private var hovering = false
        @Environment(\.skin) private var skin
        @Environment(\.appActions) private var actions

        var body: some View {
            let key = album.key, actions = actions
            return VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .bottomTrailing) {
                    CoverView(library: library, key: album.coverKey, size: 108, type: type).frame(width: 108, height: 108).clipped()
                    if hovering {
                        Button(action: onPlay) {
                            Text(PanelGlyph.play).font(type.icon(11)).foregroundStyle(skin.textOnAccent)
                                .frame(width: 24, height: 24).box(skin.accent)
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                    }
                }
                .frame(width: 108, height: 108)
                Text(album.title).font(type.mono(11)).foregroundStyle(skin.textPrimary).lineLimit(1)
                Text(album.year.map(String.init) ?? "\(album.trackIDs.count) tracks").font(type.mono(10)).foregroundStyle(skin.textTertiary)
            }
            .frame(width: 108, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .onHover { hovering = $0 }
            .polymerContextMenu { actions?.albumMenu(key) ?? [] }
            .accessibilityIdentifier("strip-" + key)
        }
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.bgRaised)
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
