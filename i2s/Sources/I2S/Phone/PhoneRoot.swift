import Polymer

// i2s on iPhone: the same library, player, themes and settings as the desktop app, laid out for
// one hand. The library scrolls under a floating mini player; tapping it raises Now Playing,
// glass over the playing cover, which a downward swipe puts away. Taps, scrolls, flings and long
// presses come from Polymer's touch input (`TouchTracker`); the safe area pads the edges.

/// Where the phone's library is.
enum PhonePage: Equatable {
    case albums, songs
    case album(String)
}

/// The type the phone draws in: the theme's typeface, larger than on the desktop.
@MainActor
struct PhoneType {
    let regular: FontFace, bold: FontFace, fonts: UIFonts
    init(_ family: AppFontFamily, _ variant: FontVariant) {
        fonts = UIFonts.of(family, variant)
        regular = Fonts.face(family, .regular, variant)
        bold = Fonts.face(family, .bold, variant)
    }
    func text(_ size: Double) -> Font { Font(regular, size: size, fallbacks: Fonts.fallbacks) }
    func strong(_ size: Double) -> Font { Font(bold, size: size, fallbacks: Fonts.fallbacks) }
    func icon(_ size: Double) -> Font { PanelType(fonts: fonts).icon(size) }
    func mono(_ size: Double) -> Font { Font(Fonts.face(.geistMono, .regular), size: size, fallbacks: Fonts.fallbacks) }
}

/// The phone's whole screen, themed as the main window is.
struct PhoneRoot: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    var customize = CustomizeStore()
    var themes = ThemeManager()
    var settings = AppSettings()
    var page: PhonePage = .albums
    var nowPlaying = false

    var body: some View {
        let t = customize.tokens
        let skin = themes.skin(tokens: t)
        let theme = Theme.i2s(skin)
        let type = PhoneType(t.typeface ?? .plexSans, t.variant)
        let backdrop = WindowBackdrop(skin: skin, themes: themes, player: player, ambientKey: browser.library.ambientCoverKey,
                                      fade: settings.data.coverFade)
        PhoneShell(player: player, library: browser.library, type: type, skin: skin, backdrop: backdrop, page: page, nowPlaying: nowPlaying)
            .font(type.text(15))
            .foregroundStyle(theme.colors.textPrimary)
            .environment(\.skin, skin)
            .environment(\.appActions, AppActions(player: player, browser: browser))
            .environment(\.appSettings, settings)
            .environment(\.menuLook, WindowRoot<EmptyView>.menuLook(t.typeface ?? .plexSans, t.variant))
            .environment(\.accessibilityReduceMotion, SystemLook.shared.reducesMotion(settings.data.motion))
            .environment(\.coverInk, settings.data.coverInk)
            .background(backdrop)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .theme(theme)
    }
}

/// The library, the mini player and Now Playing over it.
private struct PhoneShell: View {
    let player: Player
    let library: MusicLibrary
    let type: PhoneType
    let skin: Skin
    let backdrop: WindowBackdrop
    @State var page: PhonePage
    @State var nowPlaying: Bool
    /// How far a downward swipe has pulled Now Playing, in points.
    @State private var pull = 0.0
    @Environment(\.safeAreaInsets) private var safe

    init(player: Player, library: MusicLibrary, type: PhoneType, skin: Skin, backdrop: WindowBackdrop, page: PhonePage, nowPlaying: Bool) {
        self.player = player; self.library = library; self.type = type; self.skin = skin; self.backdrop = backdrop
        _page = State(initialValue: page)
        _nowPlaying = State(initialValue: nowPlaying)
    }

    static let open = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let close = Animation.spring(response: 0.42, dampingFraction: 1)

    var body: some View {
        // Read here, not inside the reader, so a change re-evaluates this view.
        let page = page, nowPlaying = nowPlaying, pull = pull, playing = player.hasTrack
        return GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .bottom) {
                Group {
                    switch page {
                    case .album(let key):
                        PhoneAlbumPage(player: player, library: library, key: key, type: type, skin: skin, width: size.width) {
                            withAnimation(Self.close) { self.page = .albums }
                        }
                        .transition(.opacity.animation(.easeOut(duration: 0.18)))
                    case .albums, .songs:
                        PhoneLibraryPage(player: player, library: library, type: type, skin: skin, width: size.width, page: page,
                                         choose: { p in withAnimation(Self.close) { self.page = p } })
                            .transition(.opacity.animation(.easeOut(duration: 0.18)))
                    }
                }
                .frame(width: size.width, height: size.height)
                if playing && !nowPlaying {
                    PhoneMiniPlayer(player: player, type: type, skin: skin, width: size.width - 20) {
                        withAnimation(Self.open) { self.nowPlaying = true; self.pull = 0 }
                    }
                    .padding(EdgeInsets(top: 0, leading: 10, bottom: max(10, safe.bottom), trailing: 10))
                    .transition(.opacity.animation(.easeOut(duration: 0.15)))
                }
                if nowPlaying {
                    PhoneNowPlaying(player: player, type: type, skin: skin, backdrop: backdrop, size: size,
                                    pulled: { dy in self.pull = max(0, dy) },
                                    released: { dy, speed in
                                        if dy > size.height * 0.22 || speed > 900 {
                                            withAnimation(Self.close) { self.nowPlaying = false; self.pull = 0 }
                                        } else {
                                            withAnimation(Self.open) { self.pull = 0 }
                                        }
                                    },
                                    dismiss: { withAnimation(Self.close) { self.nowPlaying = false; self.pull = 0 } },
                                    showAlbum: { key in withAnimation(Self.close) { self.nowPlaying = false; self.pull = 0; self.page = .album(key) } })
                        .offset(y: pull)
                        .transition(.move(edge: .bottom).animation(Self.open))
                }
            }
        }
    }
}

// MARK: Library

private struct PhoneLibraryPage: View {
    let player: Player
    let library: MusicLibrary
    let type: PhoneType
    let skin: Skin
    let width: Double
    let page: PhonePage
    let choose: (PhonePage) -> Void
    @Environment(\.safeAreaInsets) private var safe
    @Environment(\.theme) private var theme

    static let margin = 20.0, gap = 16.0

    var body: some View {
        let side = ((width - Self.margin * 2 - Self.gap) / 2).rounded(.down)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Library").styledFont(type.strong(34)).lineLimit(1)
                    .padding(EdgeInsets(top: safe.top + 14, leading: Self.margin, bottom: 14, trailing: Self.margin))
                HStack(spacing: 8) {
                    PhonePill(title: "Albums", on: page == .albums, type: type, skin: skin) { choose(.albums) }
                    PhonePill(title: "Songs", on: page == .songs, type: type, skin: skin) { choose(.songs) }
                    Spacer(minLength: 0)
                    Text(Self.count(library)).styledFont(type.mono(12)).foregroundStyle(theme.colors.textMuted).lineLimit(1)
                }
                .padding(EdgeInsets(top: 0, leading: Self.margin, bottom: 18, trailing: Self.margin))
                if library.tracks.isEmpty {
                    PhoneEmptyLibrary(type: type)
                } else if page == .songs {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(library.tracks) { track in
                            PhoneSongRow(player: player, library: library, track: track, list: library.tracks, type: type, skin: skin, cover: true)
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.fixed(side), spacing: Self.gap), GridItem(.fixed(side))], alignment: .leading, spacing: 22) {
                        ForEach(library.albums) { album in
                            PhoneAlbumTile(player: player, library: library, album: album, side: side, type: type) { choose(.album(album.key)) }
                        }
                    }
                    .padding(horizontal: Self.margin)
                }
                Color.clear.frame(height: safe.bottom + 96)
            }
            .frame(width: width, alignment: .leading)
        }
    }

    static func count(_ l: MusicLibrary) -> String {
        "\(l.albums.count) albums · \(l.tracks.count) songs"
    }
}

private struct PhoneEmptyLibrary: View {
    let type: PhoneType
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No music yet").styledFont(type.strong(20))
            Text("Copy music into the i2s folder in the Files app, under On My iPhone. i2s finds it the next time it opens.")
                .styledFont(type.text(15)).foregroundStyle(theme.colors.textSecondary)
        }
        .padding(horizontal: PhoneLibraryPage.margin)
    }
}

/// A rounded segment, filled when chosen.
private struct PhonePill: View {
    let title: String
    let on: Bool
    let type: PhoneType
    let skin: Skin
    let action: () -> Void
    @Environment(\.theme) private var theme
    var body: some View {
        Button(action: action) {
            Text(title).styledFont(type.strong(14))
                .foregroundStyle(on ? skin.textOnAccent : theme.colors.textPrimary)
                .padding(horizontal: 16, vertical: 8)
                .background(RoundedRectangle(cornerRadius: 17).foregroundStyle(on ? skin.accent : skin.lift(0.1)))
        }
        .accessibilityIdentifier("phone-tab-\(title.lowercased())")
    }
}

private struct PhoneAlbumTile: View {
    let player: Player
    let library: MusicLibrary
    let album: MusicAlbum
    let side: Double
    let type: PhoneType
    let open: () -> Void
    @Environment(\.theme) private var theme
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                CoverView(library: library, key: album.coverKey, size: side, type: PanelType(fonts: type.fonts))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(album.title).styledFont(type.strong(14)).lineLimit(1)
                    .frame(width: side, alignment: .leading).padding(EdgeInsets(top: 8, leading: 0, bottom: 1, trailing: 0))
                Text(album.artist).styledFont(type.text(13)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                    .frame(width: side, alignment: .leading)
            }
        }
        .polymerContextMenu {
            let tracks = library.tracks(inAlbum: album.key)
            return [MenuEntry.action("Play", icon: "play.fill") { if let first = tracks.first { player.play(first, in: tracks) } },
                    MenuEntry.action("Shuffle", icon: "shuffle") { player.playShuffled(tracks) },
                    MenuEntry.action("Play Next", icon: "text.line.first.and.arrowtriangle.forward") { player.playNext(tracks) }]
        }
        .accessibilityIdentifier("phone-album-\(album.key)")
    }
}

/// One song: its cover or number, title and artist, the time; the playing one in the accent.
private struct PhoneSongRow: View {
    let player: Player
    let library: MusicLibrary
    let track: MusicTrack
    let list: [MusicTrack]
    let type: PhoneType
    let skin: Skin
    let cover: Bool
    @Environment(\.theme) private var theme
    var body: some View {
        let playing = player.current?.id == track.id
        Button { player.play(track, in: list) } label: {
            HStack(spacing: 12) {
                if cover {
                    CoverView(library: library, key: track.coverKey, size: 44, type: PanelType(fonts: type.fonts))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Text(track.trackNumber.map { "\($0)" } ?? "").styledFont(type.mono(13))
                        .foregroundStyle(playing ? skin.accent : theme.colors.textMuted).frame(width: 24, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).styledFont(type.text(16)).foregroundStyle(playing ? skin.accent : theme.colors.textPrimary).lineLimit(1)
                    if cover {
                        Text(track.displayArtist).styledFont(type.text(13)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(PhoneTime.clock(track.duration)).styledFont(type.mono(12)).foregroundStyle(theme.colors.textMuted)
            }
            .padding(horizontal: PhoneLibraryPage.margin, vertical: 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .polymerContextMenu {
            [MenuEntry.action("Play Next", icon: "text.line.first.and.arrowtriangle.forward", enabled: true) { player.playNext([track]) },
             MenuEntry.action("Add to Queue", icon: "text.line.last.and.arrowtriangle.forward", enabled: true) { player.addToQueue([track]) }]
        }
        .accessibilityIdentifier("phone-song-\(track.id)")
    }
}

// MARK: Album

private struct PhoneAlbumPage: View {
    let player: Player
    let library: MusicLibrary
    let key: String
    let type: PhoneType
    let skin: Skin
    let width: Double
    let back: () -> Void
    @Environment(\.safeAreaInsets) private var safe
    @Environment(\.theme) private var theme

    var body: some View {
        let album = library.albums.first { $0.key == key }
        let tracks = library.tracks(inAlbum: key)
        let side = (width - 80).rounded(.down)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: back) {
                    HStack(spacing: 4) {
                        Text(IconTheme.shared.glyph("chevron.left", 0xF0141)).styledFont(type.icon(17))
                        Text("Library").styledFont(type.text(17))
                    }
                    .foregroundStyle(skin.accent)
                    .padding(EdgeInsets(top: safe.top + 8, leading: 14, bottom: 14, trailing: 14))
                }
                .accessibilityIdentifier("phone-back")
                CoverView(library: library, key: album?.coverKey, size: side, type: PanelType(fonts: type.fonts))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .frame(width: width)
                VStack(spacing: 3) {
                    Text(album?.title ?? "").styledFont(type.strong(22)).lineLimit(2).multilineTextAlignment(.center)
                    Text(album?.artist ?? "").styledFont(type.text(18)).foregroundStyle(skin.accent).lineLimit(1)
                    Text(Self.details(album, tracks)).styledFont(type.mono(12)).foregroundStyle(theme.colors.textMuted).lineLimit(1)
                        .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                }
                .frame(width: width - 40)
                .padding(EdgeInsets(top: 16, leading: 20, bottom: 18, trailing: 20))
                HStack(spacing: 12) {
                    PhoneWideButton(glyph: Glyph.play, title: "Play", filled: true, type: type, skin: skin) {
                        if let first = tracks.first { player.play(first, in: tracks) }
                    }
                    PhoneWideButton(glyph: Glyph.shuffle, title: "Shuffle", filled: false, type: type, skin: skin) {
                        player.playShuffled(tracks)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 20, bottom: 14, trailing: 20))
                skin.hairline.frame(height: 1).padding(horizontal: 20)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(tracks) { track in
                        PhoneSongRow(player: player, library: library, track: track, list: tracks, type: type, skin: skin, cover: false)
                    }
                }
                Color.clear.frame(height: safe.bottom + 96)
            }
            .frame(width: width, alignment: .leading)
        }
    }

    /// "2019 · 12 songs · 48 min".
    static func details(_ album: MusicAlbum?, _ tracks: [MusicTrack]) -> String {
        var parts: [String] = []
        if let y = album?.year { parts.append("\(y)") }
        parts.append(tracks.count == 1 ? "1 song" : "\(tracks.count) songs")
        let minutes = Int(((album?.duration ?? 0) / 60).rounded())
        if minutes > 0 { parts.append("\(minutes) min") }
        return parts.joined(separator: " · ")
    }
}

/// Half-width Play and Shuffle: the accent filled, or a quiet fill.
private struct PhoneWideButton: View {
    let glyph: String
    let title: String
    let filled: Bool
    let type: PhoneType
    let skin: Skin
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(glyph).styledFont(type.icon(15))
                Text(title).styledFont(type.strong(16))
            }
            .foregroundStyle(filled ? skin.textOnAccent : skin.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 12).foregroundStyle(filled ? skin.accent : skin.lift(0.1)))
        }
        .accessibilityIdentifier("phone-\(title.lowercased())")
    }
}

enum PhoneTime {
    /// "3:07", or "1:02:45" past an hour.
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = s % 3600 / 60, r = s % 60
        let ss = r < 10 ? "0\(r)" : "\(r)"
        if h > 0 { return "\(h):" + (m < 10 ? "0\(m)" : "\(m)") + ":" + ss }
        return "\(m):" + ss
    }
}
