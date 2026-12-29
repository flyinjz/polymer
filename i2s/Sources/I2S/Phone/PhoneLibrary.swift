import Polymer

// The phone's pages: the library (albums, artists, songs), playlists, search, and the album,
// artist and playlist pages pushed over them.

private let margin = 20.0

/// The bottom room the dock and the mini player cover.
private struct DockRoom: View {
    @Environment(\.safeAreaInsets) private var safe
    var body: some View { Color.clear.frame(height: safe.bottom + 150) }
}

// MARK: Library

struct PhoneLibraryPage: View {
    let player: Player
    let library: MusicLibrary
    let width: Double
    let view: PhoneLibraryView
    let nav: PhoneNav
    let choose: (PhoneLibraryView) -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PhoneTitle(text: "Library")
                HStack(spacing: 8) {
                    PhoneChip(title: "Albums", on: view == .albums) { choose(.albums) }
                    PhoneChip(title: "Artists", on: view == .artists) { choose(.artists) }
                    PhoneChip(title: "Songs", on: view == .songs) { choose(.songs) }
                }
                .padding(horizontal: margin)
                if library.tracks.isEmpty {
                    PhoneEmptyLibrary()
                } else {
                    switch view {
                    case .albums: albums
                    case .artists: artists
                    case .songs: songs
                    }
                }
                DockRoom()
            }
            .frame(width: width, alignment: .leading)
        }
    }

    @ViewBuilder private var albums: some View {
        let recent = library.albums.sorted { added($0) > added($1) }.prefix(6)
        PhoneSection(title: "Recently added")
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(recent)) { album in
                    PhoneAlbumTile(player: player, library: library, album: album, side: 264, details: true) { nav.go(.album(album.key)) }
                }
            }
            .padding(horizontal: margin)
        }
        .frame(width: width, height: 340)
        let side = ((width - margin * 2 - 14) / 2).rounded(.down)
        PhoneSection(title: "Albums", note: "\(library.albums.count) · \(PhoneTime.span(library.totalDuration))")
        LazyVGrid(columns: [GridItem(.fixed(side), spacing: 14), GridItem(.fixed(side))], alignment: .leading, spacing: 22) {
            ForEach(library.albums) { album in
                PhoneAlbumTile(player: player, library: library, album: album, side: side) { nav.go(.album(album.key)) }
            }
        }
        .padding(horizontal: margin)
    }

    private func added(_ a: MusicAlbum) -> Double {
        a.trackIDs.first.flatMap { library.track(id: $0) }?.added.timeIntervalSinceReferenceDate ?? 0
    }

    @ViewBuilder private var artists: some View {
        PhoneSection(title: library.artists.count == 1 ? "1 artist" : "\(library.artists.count) artists")
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(library.artists) { artist in
                PhoneArtistRow(library: library, artist: artist) { nav.go(.artist(artist.name)) }
            }
        }
    }

    @ViewBuilder private var songs: some View {
        let sorted = library.tracks.sorted { $0.title.lowercased() < $1.title.lowercased() }
        PhoneSection(title: "\(sorted.count) songs", action: ("Shuffle", { player.playShuffled(sorted) }))
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(sorted) { track in
                PhoneSongRow(player: player, library: library, track: track, list: sorted, lead: .cover)
            }
        }
    }
}

private struct PhoneEmptyLibrary: View {
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No music yet").styledFont(type!.strong(21))
            Text("Copy music into the i2s folder in the Files app, under On My iPhone. It shows here the next time i2s opens.")
                .styledFont(type!.text(16)).foregroundStyle(ink!.ink2)
        }
        .padding(EdgeInsets(top: 40, leading: margin, bottom: 0, trailing: margin))
    }
}

/// An album: its cover, title and artist (and year and format for the larger ones).
struct PhoneAlbumTile: View {
    let player: Player
    let library: MusicLibrary
    let album: MusicAlbum
    let side: Double
    var details = false
    let open: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                PhoneCover(library: library, key: album.coverKey, size: side, radius: details ? 14 : 10)
                Text(album.title).styledFont(type!.strong(15)).lineLimit(1)
                    .frame(width: side, alignment: .leading).padding(EdgeInsets(top: 9, leading: 0, bottom: 1, trailing: 0))
                Text(album.artist).styledFont(type!.text(14)).foregroundStyle(ink!.ink2).lineLimit(1)
                    .frame(width: side, alignment: .leading)
                if details {
                    Text(PhoneLibraryText.albumLine(album, library)).styledFont(type!.mono(11)).foregroundStyle(ink!.ink3).lineLimit(1)
                        .frame(width: side, alignment: .leading).padding(EdgeInsets(top: 3, leading: 0, bottom: 0, trailing: 0))
                }
            }
        }
        .polymerContextMenu {
            let tracks = library.tracks(inAlbum: album.key)
            return [MenuEntry.action("Play", icon: "play.fill") { if let first = tracks.first { player.play(first, in: tracks) } },
                    MenuEntry.action("Shuffle", icon: "shuffle") { player.playShuffled(tracks) },
                    MenuEntry.action("Play Next", icon: "text.line.first.and.arrowtriangle.forward") { player.playNext(tracks) },
                    MenuEntry.action("Add to Queue", icon: "text.line.last.and.arrowtriangle.forward") { player.addToQueue(tracks) }]
        }
        .accessibilityIdentifier("phone-album-\(album.key)")
    }
}

enum PhoneLibraryText {
    static func trimmed(_ s: String) -> String {
        String(s.drop { $0 == " " }.reversed().drop { $0 == " " }.reversed())
    }

    /// "2021 · FLAC 24/96".
    @MainActor static func albumLine(_ album: MusicAlbum, _ library: MusicLibrary) -> String {
        var parts: [String] = []
        if let y = album.year { parts.append("\(y)") }
        if let t = album.trackIDs.first.flatMap({ library.track(id: $0) }) { parts.append(format(t)) }
        return parts.joined(separator: " · ")
    }

    /// "FLAC 24/96", "MP3 320".
    static func format(_ t: MusicTrack) -> String {
        guard t.isLossless else {
            let kbps = t.duration > 0 ? Int((Double(t.size) * 8 / t.duration / 1000).rounded()) : 0
            return kbps > 0 ? "\(t.format) \(kbps)" : t.format
        }
        let khz = t.sampleRate % 1000 == 0 ? "\(t.sampleRate / 1000)" : "\(t.sampleRate / 1000).\(t.sampleRate % 1000 / 100)"
        return "\(t.format) \(t.bitDepth)/\(khz)"
    }
}

/// How a song row starts: its cover, its track number, or its place in a list.
enum PhoneRowLead: Equatable { case cover, number, none }

/// One song: its cover or number, title and artist, the time; the playing one in the accent.
struct PhoneSongRow: View {
    let player: Player
    let library: MusicLibrary
    let track: MusicTrack
    let list: [MusicTrack]
    var lead = PhoneRowLead.cover
    var subtitle: String? = nil
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let playing = player.current?.id == track.id
        Button { player.play(track, in: list) } label: {
            VStack(spacing: 0) {
            ink!.line.frame(height: 1).padding(EdgeInsets(top: 0, leading: margin + (lead == .cover ? 58 : lead == .number ? 36 : 0), bottom: 0, trailing: 0))
            HStack(spacing: 12) {
                switch lead {
                case .cover: PhoneCover(library: library, key: track.coverKey, size: 46, radius: 7)
                case .number:
                    Text(track.trackNumber.map { "\($0)" } ?? "").styledFont(type!.mono(13))
                        .foregroundStyle(playing ? ink!.accent : ink!.ink3).frame(width: 24, alignment: .center)
                case .none: EmptyView()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).styledFont(type!.text(16)).foregroundStyle(playing ? ink!.accent : ink!.ink).lineLimit(1)
                    if lead != .number || subtitle != nil {
                        Text(subtitle ?? track.displayArtist).styledFont(type!.text(13.5)).foregroundStyle(ink!.ink2).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(PhoneTime.clock(track.duration)).styledFont(type!.mono(12.5)).foregroundStyle(ink!.ink3)
            }
            .padding(horizontal: margin)
            .frame(height: 59)
            .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .polymerContextMenu {
            [MenuEntry.action("Play Next", icon: "text.line.first.and.arrowtriangle.forward") { player.playNext([track]) },
             MenuEntry.action("Add to Queue", icon: "text.line.last.and.arrowtriangle.forward") { player.addToQueue([track]) },
             MenuEntry.action(track.liked ? "Unlike" : "Like", icon: track.liked ? "heart.fill" : "heart") { library.setLiked([track.id], !track.liked) }]
        }
        .accessibilityIdentifier("phone-song-\(track.id)")
    }
}

/// An artist: a round cover of their first record, the name, how many albums.
struct PhoneArtistRow: View {
    let library: MusicLibrary
    let artist: MusicArtist
    let open: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let cover = library.albums.first { $0.artist == artist.name }?.coverKey
        Button(action: open) {
            VStack(spacing: 0) {
            ink!.line.frame(height: 1).padding(EdgeInsets(top: 0, leading: margin + 70, bottom: 0, trailing: 0))
            HStack(spacing: 14) {
                PhoneCover(library: library, key: cover, size: 56, round: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(artist.name).styledFont(type!.text(16)).lineLimit(1)
                    Text(artist.albumCount == 1 ? "1 album" : "\(artist.albumCount) albums").styledFont(type!.text(13.5)).foregroundStyle(ink!.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(PanelGlyph.chevronRight).styledFont(type!.icon(13)).foregroundStyle(ink!.ink3)
            }
            .padding(horizontal: margin)
            .frame(height: 69)
            }
        }
        .accessibilityIdentifier("phone-artist-\(artist.name)")
    }
}

// MARK: Playlists

struct PhonePlaylistsPage: View {
    let player: Player
    let library: MusicLibrary
    let width: Double
    let nav: PhoneNav
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let side = ((width - margin * 2 - 14) / 2).rounded(.down)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PhoneTitle(text: "Playlists")
                LazyVGrid(columns: [GridItem(.fixed(side), spacing: 14), GridItem(.fixed(side))], alignment: .leading, spacing: 22) {
                    ForEach(library.playlists) { list in
                        let tracks = library.tracks(inPlaylist: list.id)
                        Button { nav.go(.playlist(list.id)) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                PhoneMosaic(library: library, tracks: tracks, side: side)
                                Text(list.name).styledFont(type!.strong(15)).lineLimit(1)
                                    .frame(width: side, alignment: .leading).padding(EdgeInsets(top: 9, leading: 0, bottom: 1, trailing: 0))
                                Text((list.isSmart ? "Smart · " : "") + (tracks.count == 1 ? "1 song" : "\(tracks.count) songs"))
                                    .styledFont(type!.text(14)).foregroundStyle(ink!.ink2).lineLimit(1).frame(width: side, alignment: .leading)
                            }
                        }
                        .accessibilityIdentifier("phone-playlist-\(list.name)")
                    }
                }
                .padding(horizontal: margin)
                DockRoom()
            }
            .frame(width: width, alignment: .leading)
        }
    }
}

/// Four covers of a playlist's records in a square, or one when it has fewer.
struct PhoneMosaic: View {
    let library: MusicLibrary
    let tracks: [MusicTrack]
    let side: Double
    @Environment(\.phoneInk) private var ink
    var body: some View {
        var keys: [String] = []
        for t in tracks { if let k = t.coverKey, !keys.contains(k) { keys.append(k) }; if keys.count == 4 { break } }
        let half = side / 2
        return Group {
            if keys.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { CoverView(library: library, key: keys[0], size: half, type: PanelType(fonts: UIFonts())); CoverView(library: library, key: keys[1], size: half, type: PanelType(fonts: UIFonts())) }
                    HStack(spacing: 0) { CoverView(library: library, key: keys[2], size: half, type: PanelType(fonts: UIFonts())); CoverView(library: library, key: keys[3], size: half, type: PanelType(fonts: UIFonts())) }
                }
            } else if let k = keys.first {
                CoverView(library: library, key: k, size: side, type: PanelType(fonts: UIFonts()))
            } else {
                ink!.fill.frame(width: side, height: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(Color.clear.border(ink!.line, width: 1, cornerRadius: 10).allowsHitTesting(false))
    }
}

// MARK: Search

struct PhoneSearchPage: View {
    let player: Player
    let library: MusicLibrary
    let width: Double
    @Binding var query: String
    let nav: PhoneNav
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink

    var body: some View {
        let q = PhoneLibraryText.trimmed(query).lowercased()
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PhoneTitle(text: "Search")
                HStack(spacing: 8) {
                    Text(Glyph.search).styledFont(type!.icon(17)).foregroundStyle(ink!.ink2)
                    TextField("Songs, albums, artists", text: $query)
                        .font(type!.text(17))
                        .accessibilityIdentifier("phone-search-field")
                    if !query.isEmpty {
                        Button { query = "" } label: { Text(PanelGlyph.clear).styledFont(type!.icon(16)).foregroundStyle(ink!.ink3) }
                    }
                }
                .padding(horizontal: 12)
                .frame(height: 44)
                .background(ZStack { RoundedRectangle(cornerRadius: 12).foregroundStyle(ink!.fill); Color.clear.border(ink!.line, width: 1, cornerRadius: 12) })
                .padding(horizontal: margin)
                if q.isEmpty { genres } else { results(q) }
                DockRoom()
            }
            .frame(width: width, alignment: .leading)
        }
    }

    /// Before typing: the genres, each with a cover of its own.
    @ViewBuilder private var genres: some View {
        let names = Array(Set(library.tracks.map(\.genre).filter { !$0.isEmpty })).sorted()
        let side = ((width - margin * 2 - 12) / 2).rounded(.down)
        PhoneSection(title: "Browse")
        LazyVGrid(columns: [GridItem(.fixed(side), spacing: 12), GridItem(.fixed(side))], alignment: .leading, spacing: 12) {
            ForEach(names, id: \.self) { g in
                let first = library.tracks.first { $0.genre == g }
                Button { query = g } label: {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 10).foregroundStyle(ink!.fill2)
                        Text(g).styledFont(type!.strong(16)).lineLimit(2).padding(EdgeInsets(top: 12, leading: 14, bottom: 0, trailing: 70))
                        PhoneCover(library: library, key: first?.coverKey, size: 64, radius: 6)
                            .offset(x: side - 72, y: 34)
                    }
                    .frame(width: side, height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(horizontal: margin)
    }

    @ViewBuilder private func results(_ q: String) -> some View {
        let songs = library.tracks.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) || $0.album.lowercased().contains(q) || $0.genre.lowercased().contains(q) }
        let albums = library.albums.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
        let artists = library.artists.filter { $0.name.lowercased().contains(q) }
        if songs.isEmpty && albums.isEmpty && artists.isEmpty {
            Text("Nothing matches \u{201C}\(query)\u{201D}").styledFont(type!.text(16)).foregroundStyle(ink!.ink3)
                .frame(maxWidth: .infinity).padding(EdgeInsets(top: 48, leading: margin, bottom: 0, trailing: margin))
        }
        if !artists.isEmpty {
            PhoneSection(title: "Artists")
            ForEach(Array(artists.prefix(3))) { a in PhoneArtistRow(library: library, artist: a) { nav.go(.artist(a.name)) } }
        }
        if !albums.isEmpty {
            PhoneSection(title: "Albums")
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(albums) { album in
                        PhoneAlbumTile(player: player, library: library, album: album, side: 150) { nav.go(.album(album.key)) }
                    }
                }
                .padding(horizontal: margin)
            }
            .frame(width: width, height: 210)
        }
        if !songs.isEmpty {
            PhoneSection(title: "Songs", note: "\(songs.count)")
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(songs.prefix(50))) { t in PhoneSongRow(player: player, library: library, track: t, list: songs, lead: .cover) }
            }
        }
    }
}

// MARK: Pushed pages

struct PhoneRoutePage: View {
    let player: Player
    let library: MusicLibrary
    let route: PhoneRoute
    let width: Double
    let nav: PhoneNav
    @Environment(\.phoneInk) private var ink
    var body: some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch route {
                    case .album(let key): PhoneAlbumPage(player: player, library: library, key: key, width: width, nav: nav)
                    case .artist(let name): PhoneArtistPage(player: player, library: library, name: name, width: width, nav: nav)
                    case .playlist(let id): PhonePlaylistPage(player: player, library: library, id: id, width: width)
                    }
                    DockRoom()
                }
                .frame(width: width, alignment: .leading)
            }
            PhoneBackButton(action: nav.back)
        }
    }
}

/// The round back button that floats at the top left of a pushed page.
private struct PhoneBackButton: View {
    let action: () -> Void
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    @Environment(\.safeAreaInsets) private var safe
    var body: some View {
        Button(action: action) {
            Text(IconTheme.shared.glyph("chevron.left", 0xF0141)).styledFont(type!.icon(18)).foregroundStyle(ink!.ink)
                .frame(width: 44, height: 44)
                .background(PhoneGlass(radius: 22))
        }
        .padding(EdgeInsets(top: safe.top + 2, leading: 14, bottom: 0, trailing: 0))
        .accessibilityIdentifier("phone-back")
    }
}

/// Play (the accent, filled) and Shuffle side by side.
private struct PhonePlayShuffle: View {
    let player: Player
    let tracks: [MusicTrack]
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        HStack(spacing: 12) {
            button(Glyph.play, "Play", filled: true) { if let first = tracks.first { player.play(first, in: tracks) } }
            button(Glyph.shuffle, "Shuffle", filled: false) { player.playShuffled(tracks) }
        }
        .padding(EdgeInsets(top: 18, leading: margin, bottom: 10, trailing: margin))
    }
    private func button(_ glyph: String, _ title: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(glyph).styledFont(type!.icon(16))
                Text(title).styledFont(type!.strong(16))
            }
            .foregroundStyle(filled ? ink!.onAccent : ink!.accent)
            .frame(maxWidth: .infinity).frame(height: 50)
            .background(ZStack {
                RoundedRectangle(cornerRadius: 13).foregroundStyle(filled ? ink!.accent : ink!.fill)
                if !filled { Color.clear.border(ink!.line, width: 1, cornerRadius: 13) }
            })
        }
        .accessibilityIdentifier("phone-\(title.lowercased())")
    }
}

private struct PhoneAlbumPage: View {
    let player: Player
    let library: MusicLibrary
    let key: String
    let width: Double
    let nav: PhoneNav
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    @Environment(\.safeAreaInsets) private var safe
    var body: some View {
        let album = library.albums.first { $0.key == key }
        let tracks = library.tracks(inAlbum: key)
        VStack(spacing: 0) {
            PhoneCover(library: library, key: album?.coverKey, size: min(270, width - 100), radius: 14)
                .padding(EdgeInsets(top: safe.top + 54, leading: 0, bottom: 20, trailing: 0))
            Text(album?.title ?? "").styledFont(type!.strong(24)).lineLimit(2).multilineTextAlignment(.center)
                .frame(width: width - 40)
            Button { if let a = album?.artist { nav.go(.artist(a)) } } label: {
                Text(album?.artist ?? "").styledFont(type!.text(19)).foregroundStyle(ink!.accent).lineLimit(1)
            }
            .padding(EdgeInsets(top: 3, leading: 0, bottom: 0, trailing: 0))
            Text(album.map { [$0.genre(in: library), PhoneLibraryText.albumLine($0, library)].filter { !$0.isEmpty }.joined(separator: " · ") } ?? "")
                .styledFont(type!.mono(11.5)).foregroundStyle(ink!.ink3).lineLimit(1)
                .padding(EdgeInsets(top: 7, leading: 0, bottom: 0, trailing: 0))
            PhonePlayShuffle(player: player, tracks: tracks)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(tracks) { t in PhoneSongRow(player: player, library: library, track: t, list: tracks, lead: .number) }
            }
            Text("\(tracks.count == 1 ? "1 song" : "\(tracks.count) songs"), \(PhoneTime.span(album?.duration ?? 0))")
                .styledFont(type!.text(13)).foregroundStyle(ink!.ink3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 14, leading: margin, bottom: 0, trailing: margin))
        }
        .frame(width: width)
    }
}

extension MusicAlbum {
    @MainActor func genre(in library: MusicLibrary) -> String {
        trackIDs.first.flatMap { library.track(id: $0) }?.genre ?? ""
    }
}

private struct PhoneArtistPage: View {
    let player: Player
    let library: MusicLibrary
    let name: String
    let width: Double
    let nav: PhoneNav
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    var body: some View {
        let albums = library.albums.filter { $0.artist == name }
        let tracks = albums.flatMap { library.tracks(inAlbum: $0.key) }
        let top = tracks.sorted { $0.plays > $1.plays }.prefix(5)
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                PhoneCover(library: library, key: albums.first?.coverKey, size: width, radius: 0)
                    .frame(width: width, height: 380, alignment: .center)
                    .clipped()
                // The name on frosted glass over the lower part of the cover, not on a dark band.
                ZStack(alignment: .leading) {
                    BackdropBlur(radius: 30)
                    ink!.ground.opacity(0.22)
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).styledFont(type!.strong(34)).foregroundStyle(Color(white: 1)).lineLimit(1)
                                .shadow(color: Color(white: 0, opacity: 0.35), radius: 8)
                            Text("\(albums.count) \(albums.count == 1 ? "album" : "albums") · \(tracks.count) songs")
                                .styledFont(type!.text(14)).foregroundStyle(Color(white: 1, opacity: 0.78))
                        }
                        Spacer(minLength: 8)
                        Button { player.playShuffled(tracks) } label: {
                            Text(Glyph.play).styledFont(type!.icon(22)).foregroundStyle(ink!.onAccent)
                                .frame(width: 54, height: 54)
                                .background(RoundedRectangle(cornerRadius: 27).foregroundStyle(ink!.accent))
                        }
                        .accessibilityIdentifier("phone-artist-play")
                    }
                    .padding(horizontal: margin)
                }
                .frame(width: width, height: 104)
            }
            .frame(width: width, height: 380)
            PhoneSection(title: "Top songs")
            ForEach(Array(top)) { t in PhoneSongRow(player: player, library: library, track: t, list: Array(top), lead: .cover, subtitle: t.album) }
            PhoneSection(title: "Albums")
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(albums) { album in
                        PhoneAlbumTile(player: player, library: library, album: album, side: 160, details: true) { nav.go(.album(album.key)) }
                    }
                }
                .padding(horizontal: margin)
            }
            .frame(width: width, height: 236)
        }
    }
}

private struct PhonePlaylistPage: View {
    let player: Player
    let library: MusicLibrary
    let id: UUID
    let width: Double
    @Environment(\.phoneType) private var type
    @Environment(\.phoneInk) private var ink
    @Environment(\.safeAreaInsets) private var safe
    var body: some View {
        let list = library.playlists.first { $0.id == id }
        let tracks = library.tracks(inPlaylist: id)
        VStack(spacing: 0) {
            PhoneMosaic(library: library, tracks: tracks, side: min(240, width - 120))
                .padding(EdgeInsets(top: safe.top + 54, leading: 0, bottom: 20, trailing: 0))
            Text(list?.name ?? "").styledFont(type!.strong(24)).lineLimit(1)
            Text((list?.isSmart == true ? "Smart playlist · " : "") + "\(tracks.count) songs · \(PhoneTime.span(tracks.reduce(0) { $0 + $1.duration }))")
                .styledFont(type!.mono(11.5)).foregroundStyle(ink!.ink3).padding(EdgeInsets(top: 7, leading: 0, bottom: 0, trailing: 0))
            PhonePlayShuffle(player: player, tracks: tracks)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(tracks) { t in PhoneSongRow(player: player, library: library, track: t, list: tracks, lead: .cover) }
            }
        }
        .frame(width: width)
    }
}
