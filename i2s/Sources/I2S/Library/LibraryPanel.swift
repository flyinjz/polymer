import Polymer

/// Centre column (meimei LibraryHeaderView + the table): the section's eyebrow, heading and
/// summary, Filter, Rules (smart playlists), Group, Shuffle and Play, then the track table
/// (`TrackTable`), the album / artist list, or what an empty view says. An empty library shows
/// its folder and Choose Folder.
struct LibraryPanel: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    var settings: AppSettings? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        let type = PanelType(fonts: fonts)
        let data = settings?.data ?? AppSettingsData()
        PanelBox(.libraryPanel) {
            // Back and forward (meimei `NavigationSlide`): the new page comes in 44 pt from the side
            // it comes from, settling with a spring while it fades in; the last page goes at once.
            // A new visit shows at once.
            // Customize's Animations has other ways in.
            let slide = data.pageMotion.transition(move: Double(browser.navigationMove))
            ZStack(alignment: .topLeading) {
                // One page per place: a new place inserts its page and removes the last one.
                ForEach([browser.section.key], id: \.self) { _ in
                    page(type, data).transition(slide)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
        .foregroundStyle(theme.colors.textPrimary)
    }

    /// The section's page: the profile, the Albums page, an open album, or the header over the
    /// table, the artist cards or what an empty view says.
    @ViewBuilder
    private func page(_ type: PanelType, _ data: AppSettingsData) -> some View {
        let library = browser.library
        switch browser.section {
        case .profile:
            ProfilePage(browser: browser, history: browser.history ?? Self.noHistory, player: player, settings: settings, type: type)
        case .albums where library.trackCount > 0:
            // The latest addition heads this page in place of the usual header.
            AlbumsPage(player: player, browser: browser, type: type, striped: data.tableAlternatingRows)
        case .album(let key):
            if let album = library.albums.first(where: { $0.key == key }) {
                VStack(alignment: .leading, spacing: 0) {
                    AlbumDetailHeader(album: album, tracks: library.tracks(inAlbum: key), browser: browser, player: player, type: type)
                    content(type, data)
                }
            } else {
                standard(type, data)
            }
        default:
            standard(type, data)
        }
    }

    /// The section's header (avatar on an artist's page), then what it shows.
    private func standard(_ type: PanelType, _ data: AppSettingsData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    if case .artist(let name) = browser.section {
                        ArtistAvatar(library: browser.library, name: name, key: browser.library.artists.first { $0.name == name }?.coverKey, size: 46, type: type)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if let eyebrow {
                            Text(eyebrow).styledFont(type.mono(11)).foregroundStyle(theme.colors.accent).frame(height: 15, alignment: .leading)
                                .element(.librarySummary)
                        }
                        Text(browser.title).styledFont(type.heading(data)).lineLimit(1).frame(height: (data.headingSize * 1.28).rounded(), alignment: .leading).element(.libraryTitle)
                        Text(summary).styledFont(type.mono(11)).foregroundStyle(theme.colors.textMuted).lineLimit(1)
                            .frame(height: 17, alignment: .leading).element(.librarySummary)
                    }
                }
                toolbar(type, data).element(.libraryToolbar).padding(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
            }
            .padding(EdgeInsets(top: 16.5, leading: 18.5, bottom: 14, trailing: 17))
            if case .artist = browser.section, browser.library.trackCount > 0 {
                let keys = Set(browser.rows.map(\.albumKey))
                ArtistAlbumsStrip(albums: browser.library.albums.filter { keys.contains($0.key) }.sorted { ($0.year ?? 0) > ($1.year ?? 0) },
                                  browser: browser, player: player, type: type)
            }
            content(type, data)
        }
    }

    @ViewBuilder
    private func content(_ type: PanelType, _ data: AppSettingsData) -> some View {
        if browser.library.trackCount == 0 {
            if let kind = browser.library.service, let hub = browser.services {
                EmptyService(hub: hub, kind: kind, type: type)
            } else {
                EmptyLibrary(library: browser.library, type: type)
            }
        } else if browser.section == .artists {
            HairlineDivider()
            ArtistsPage(player: player, browser: browser, type: type)
        } else if browser.rows.isEmpty {
            EmptySection(browser: browser, type: type)
        } else {
            // Columns wider than the pane are cut; they never widen the page around them.
            TrackTable(player: player, browser: browser, type: type, settings: data).element(.tableText)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The profile's history when the app gave none (screens without one).
    private static let noHistory = ListenHistory(preview: [], device: UUID())

    private var eyebrow: String? {
        switch browser.section {
        case .artist: "Artist"
        case .genre: "Genre"
        case .playlist(let id): browser.library.playlist(id)?.isSmart == true ? "Smart Playlist" : "Playlist"
        case .recentlyAdded, .recentlyPlayed, .mostPlayed: "Collection"
        default: nil
        }
    }

    /// "N tracks · H hr M min" (artists lead with their albums; "filtered" while filtering).
    private var summary: String {
        switch browser.section {
        case .albums:
            let n = browser.albums.count
            return n == 1 ? "1 album" : "\(Format.grouped(n)) albums"
        case .artists:
            let n = browser.artists.count
            return n == 1 ? "1 artist" : "\(Format.grouped(n)) artists"
        default:
            let rows = browser.rows
            if rows.isEmpty { return browser.filter.isEmpty ? "No tracks" : "No matches" }
            var parts = [rows.count == 1 ? "1 track" : "\(Format.grouped(rows.count)) tracks", LibraryRules.longDuration(browser.shownDuration)]
            if case .artist = browser.section {
                let albums = Set(rows.map(\.albumKey)).count
                parts.insert(albums == 1 ? "1 album" : "\(albums) albums", at: 0)
            }
            if !browser.filter.isEmpty { parts.append("filtered") }
            return parts.joined(separator: " · ")
        }
    }

    private func toolbar(_ type: PanelType, _ data: AppSettingsData) -> some View {
        let browser = browser, player = player
        let empty = browser.section.isGrid ? browser.library.trackCount == 0 : browser.rows.isEmpty
        let grid = browser.section.isGrid, grouped = browser.groupBy != .none
        var smart = false
        if case .playlist(let id) = browser.section { smart = browser.library.playlist(id)?.isSmart == true }
        let field = data.showSearchField && !grid ? max(90, data.searchFieldWidth) : 0
        let group = grouped ? browser.groupBy.label : "Group"
        let showsWords = data.buttonContent != .icon
        let height = 25 + data.buttonSize.delta
        // The buttons' widths with their words (icon, gap, padding, 12 pt letters) and as icons.
        var titles = ["Shuffle", "Play"]
        if !grid { titles.append(group) }
        if smart { titles.append("Rules") }
        let words = titles.reduce(0.0) { $0 + 52 + 7.4 * Double($1.count) }
        let icons = Double(titles.count) * 46
        return GeometryReader { geo in
            // A narrow pane drops the words first, then narrows the filter.
            let labels = showsWords && field + words <= geo.size.width
            HStack(spacing: 10) {
                if field > 0 {
                    FilterField(browser: browser, type: type) {
                        // Return plays the first song the filter leaves, as a click on it would.
                        guard let first = browser.rows.first else { return }
                        browser.selection = [first.id]
                        player.open(first, in: browser.rows, as: data.songClick)
                    }
                    .frame(width: labels ? field : min(field, max(90, geo.size.width - icons)))
                }
                if smart, case .playlist(let id) = browser.section {
                    toolButton(PanelGlyph.rules, labels ? "Rules" : nil, type, data) { browser.editPlaylist(id) }
                        .help("Edit the rules")
                }
                if !grid {
                    PillHover { hovering in
                        toolLabel(PanelGlyph.group, labels ? group : nil, type, data, filled: grouped, hovering: hovering)
                    }
                        .contentShape(Rectangle())
                        .popupMenu {
                            PolymerMenuPanel(TableGroupMode.allCases.map { mode in
                                MenuEntry.action(mode.label, checked: browser.groupBy == mode) { browser.groupBy = mode }
                            }, width: 180)
                        }
                        .environment(\.drawsMenuSurface, false)
                        .help("Group the table")
                }
                toolButton(PanelGlyph.shuffle, labels ? "Shuffle" : nil, type, data, enabled: !empty) {
                    player.playShuffled(Self.playable(browser))
                }
                .help("Shuffle")
                toolButton(PanelGlyph.play, labels ? "Play" : nil, type, data, accent: data.buttonAccentPrimary, padding: 12, enabled: !empty) {
                    let rows = Self.playable(browser)
                    if let first = rows.first { player.play(first, in: rows) }
                }
                .help("Play")
            }
        }
        .frame(height: height)
    }

    /// What Play and Shuffle play: the shown songs, or the whole library on the grids.
    private static func playable(_ browser: Browser) -> [MusicTrack] {
        browser.section.isGrid ? browser.library.tracks : browser.rows
    }

    private func toolButton(_ glyph: String, _ title: String?, _ type: PanelType, _ data: AppSettingsData, filled: Bool = false, accent: Bool = false, padding: Double = 11,
                            enabled: Bool = true, action: @escaping @MainActor () -> Void) -> some View {
        PillHover(enabled: enabled, action: action) { hovering in
            toolLabel(glyph, title, type, data, filled: filled, accent: accent, padding: padding, hovering: hovering).opacity(enabled ? 1 : 0.4)
        }
    }

    private func toolLabel(_ glyph: String, _ title: String?, _ type: PanelType, _ data: AppSettingsData, filled: Bool = false, accent: Bool = false,
                           padding: Double = 11, hovering: Bool = false) -> some View {
        let c = theme.colors, clear = Color(white: 0, opacity: 0.0001), size = data.buttonSize.delta
        // meimei `ButtonLook`: a quiet pill brightens under the pointer (the accent one is full at rest, as in main-default).
        let quiet = pillLook(hovering, primary: c.textPrimary, rest: c.textSecondary, restFill: filled ? c.hover : Color(white: 0, opacity: 0), restBorder: c.border)
        // Filled, outlined or bare words, as the theme has its buttons.
        let solid = data.buttonFill == .solid, bare = data.buttonFill == .text
        let ink = accent ? (solid ? c.accentText : c.accent) : quiet.fg
        return HStack(spacing: 6) {
            if data.buttonContent != .text || title == nil { Text(glyph).font(type.icon(12 + size / 5)) }
            if let title { Text(title).font(type.mono(12 + size / 5)) }
        }
        .foregroundStyle(ink)
        .padding(horizontal: bare ? 4 : padding)
        .frame(height: 25 + size)
        .box(bare ? clear : accent && solid ? c.accent : quiet.fill,
             line: bare ? nil : accent ? c.accent : quiet.border)
    }
}

/// The library's live filter (meimei FilterField): every word must match; a clear button while
/// it holds text; Escape clears it; Return runs `onReturn` (plays the first song shown).
private struct FilterField: View {
    let browser: Browser
    let type: PanelType
    var onReturn: @MainActor () -> Void = {}
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    var body: some View {
        let browser = browser
        HStack(spacing: 6) {
            Text(PanelGlyph.filter).font(type.icon(12))
                .foregroundStyle(browser.filter.isEmpty ? theme.colors.textMuted : theme.colors.accent)
            ZStack(alignment: .leading) {
                if browser.filter.isEmpty { Text("Filter").font(type.mono(12)).foregroundStyle(theme.colors.textSecondary) }
                TextField("", text: Binding(get: { browser.filter }, set: { browser.filter = $0 }), onSubmit: { if !browser.filter.isEmpty { onReturn() } })
                    .font(type.mono(12)).foregroundStyle(theme.colors.textPrimary)
                    .accessibilityIdentifier("filter")
                    .focused($focused)
                    .onKeyPress(.escape) {
                        guard !browser.filter.isEmpty else { return .ignored }
                        browser.filter = ""
                        return .handled
                    }
            }
            if !browser.filter.isEmpty {
                Text(PanelGlyph.clear).font(type.icon(11)).foregroundStyle(theme.colors.textMuted)
                    .contentShape(Rectangle())
                    .onTapGesture { browser.filter = "" }
                    .help("Clear")
                    .accessibilityIdentifier("filter-clear")
            }
        }
        .padding(horizontal: 10)
        .frame(height: 25)
        .box(theme.colors.lift(0.035))
        .onChange(of: browser.findRequests) { _, _ in focused = true }
    }
}

/// Shown instead of an empty table (meimei EmptyLibraryView, for a library that has songs).
private struct EmptySection: View {
    let browser: Browser
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Text(icon).font(type.icon(30)).foregroundStyle(theme.colors.accent.opacity(0.8))
            Text(title).styledFont(type.bold(13)).foregroundStyle(theme.colors.textPrimary)
            if !message.isEmpty {
                Text(message).styledFont(type.mono(11.5)).foregroundStyle(theme.colors.textMuted)
                    .multilineTextAlignment(.center).frame(maxWidth: 300)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("empty-section")
    }

    private var playlistIsSmart: Bool {
        if case .playlist(let id) = browser.section { return browser.library.playlist(id)?.isSmart == true }
        return false
    }

    private var icon: String {
        if !browser.filter.isEmpty { return PanelGlyph.search }
        switch browser.section {
        case .liked: return PanelGlyph.heart
        case .playlist: return PanelGlyph.playlist
        default: return PanelGlyph.note
        }
    }

    private var title: String {
        if !browser.filter.isEmpty { return "No results for \u{201C}\(browser.filter)\u{201D}" }
        switch browser.section {
        case .liked: return "No liked songs yet"
        case .recentlyPlayed, .mostPlayed: return "Nothing played yet"
        case .playlist: return playlistIsSmart ? "Nothing matches these rules" : "This playlist is empty"
        default: return "Nothing here"
        }
    }

    private var message: String {
        if !browser.filter.isEmpty { return "Try fewer words, or clear the filter (Esc)." }
        switch browser.section {
        case .liked: return "Right-click a track and choose Like."
        case .recentlyPlayed, .mostPlayed: return "Songs you listen to will collect here."
        case .playlist:
            return playlistIsSmart ? "Edit the rules to widen what this playlist matches."
                : "Drag tracks onto the playlist in the sidebar, or right-click \u{2192} Add to Playlist."
        default: return ""
        }
    }
}

/// A streaming service with no songs here yet: how far reading it is, or what stands in the way.
private struct EmptyService: View {
    let hub: ServiceHub
    let kind: StreamingKind
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        let hub = hub, kind = kind
        VStack(spacing: 8) {
            Text(hub.work[kind].map(ServicesPage.words) ?? "Nothing saved in \(kind.name) yet").font(type.mono(14))
            if hub.work[kind] == nil {
                Text(hub.problems[kind] ?? "Songs you add there show here.").font(type.mono(11)).foregroundStyle(theme.colors.textMuted)
                    .multilineTextAlignment(.center).padding(horizontal: 18)
                Button { hub.refresh(kind) } label: { Text("Read Again") }
                    .buttonStyle(.polymerSecondary)
                    .accessibilityIdentifier("service-read")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// No songs yet: the folder being read, Choose Folder… and the drop it takes, or how far the first scan has got.
private struct EmptyLibrary: View {
    let library: MusicLibrary
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Text(library.isScanning ? "Scanning… \(Format.grouped(library.scanned)) files" : "Your library is empty")
                .font(type.mono(14))
            Text(library.musicFolder).font(type.mono(11)).foregroundStyle(theme.colors.textMuted).lineLimit(1).padding(horizontal: 18)
            if !library.isScanning {
                Button {
                    let library = library
                    Platform.fileDialogs.openFolder(FileDialogOptions(title: "Choose Music Folder", directory: library.musicFolder)) { path in
                        if let path { library.chooseMusicFolder(path) }
                    }
                } label: {
                    Text("Choose Folder…").font(type.mono(12)).foregroundStyle(theme.colors.accentText)
                        .padding(horizontal: 12).frame(height: 25)
                        .box(theme.colors.accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("choose-folder")
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                Text("or drop a folder of music on this window").font(type.mono(11)).foregroundStyle(theme.colors.textMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
