import Polymer

// Ported from meimei macOS/Views/CommandPalette/CommandPaletteView.swift: the ⌘K overlay, a
// Spotlight-style search over songs, albums, artists and commands; grouped results, ↑↓ / ↩ / esc,
// hover highlights, click runs. Same sizes, scores, limits and copy. Performance: the search
// index is built off the main actor once per library change (`PaletteModel.prepare`) and each
// search runs off it too, so typing only re-evaluates the palette (the main window reads just
// `AppUI.paletteOpen`); results are a lazy list of at most 38 rows.

/// Commands the palette hands back to the window to perform.
enum PaletteCommand: Sendable { case settings, equalizer, addMusic, miniPlayer, getInfo, newPlaylist, importPlaylist, goToCurrent, library }

/// One result row.
struct PaletteItem: Identifiable {
    enum Section: String, Sendable { case commands = "Commands", artists = "Artists", albums = "Albums", songs = "Songs" }
    enum Thumbnail { case symbol(String), cover(String?) }

    let id: String
    let section: Section
    let title: String
    let subtitle: String?
    var shortcut: String? = nil
    let thumbnail: Thumbnail
    let run: @MainActor () -> Void
}

/// A library hit from the index: plain values, made into rows (with actions) on the main actor.
enum PaletteHit: Sendable, Equatable {
    case artist(name: String, albums: Int, songs: Int, cover: String?)
    case album(key: String, title: String, artist: String, year: Int?, cover: String?)
    case song(id: UUID, title: String, artist: String, album: String, duration: Double, cover: String?, albumKey: String)
}

/// Normalised search keys, built once per library revision off the main actor (meimei `PaletteIndex`).
struct PaletteIndex: Sendable {
    struct Artist: Sendable { let name: String; let key: String; let songs: Int; let albums: Int; let cover: String? }
    struct Album: Sendable { let album: MusicAlbum; let title: String; let artist: String }
    struct Song: Sendable { let track: MusicTrack; let title: String; let artist: String; let album: String }

    let artists: [Artist]
    let albums: [Album]
    let songs: [Song]

    init(tracks: [MusicTrack], albums: [MusicAlbum]) {
        var byArtist: [String: (name: String, songs: Int, albums: Set<String>, cover: String?)] = [:]
        var songs: [Song] = []
        songs.reserveCapacity(tracks.count)
        for t in tracks {
            let key = Self.normalize(t.artist)
            songs.append(Song(track: t, title: Self.normalize(t.title), artist: key, album: Self.normalize(t.album)))
            guard !key.isEmpty else { continue }
            var entry = byArtist[key] ?? (t.artist, 0, [], nil)
            entry.songs += 1
            entry.albums.insert(t.albumKey)
            if entry.cover == nil { entry.cover = t.coverKey }
            byArtist[key] = entry
        }
        artists = byArtist.map { Artist(name: $0.value.name, key: $0.key, songs: $0.value.songs, albums: $0.value.albums.count, cover: $0.value.cover) }
            .sorted { $0.key < $1.key }
        self.albums = albums.map { Album(album: $0, title: Self.normalize($0.title), artist: Self.normalize($0.artist)) }
        self.songs = songs
    }

    static func normalize(_ s: String) -> String { Collation.fold(s) }

    /// 100 exact, 88 prefix, 74 word prefix, 48 substring, 0 no match.
    static func score(_ haystack: String, _ needle: String) -> Int {
        guard !needle.isEmpty, !haystack.isEmpty else { return 0 }
        if haystack == needle { return 100 }
        if haystack.hasPrefix(needle) { return 88 }
        if haystack.contains(" " + needle) { return 74 }
        if haystack.contains(needle) { return 48 }
        return 0
    }

    /// The library hits for a normalised query, best kind first (artists win ties).
    func search(_ q: String) -> [PaletteHit] {
        guard !q.isEmpty else { return [] }
        let artistHits = artists.map { ($0, Self.score($0.key, q)) }.filter { $0.1 > 0 }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.songs > $1.0.songs }.prefix(5)
        let albumHits = albums.map { ($0, max(Self.score($0.title, q), Self.score($0.artist, q) / 2)) }.filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }.prefix(8)
        let songHits = songs.map { ($0, max(Self.score($0.title, q), Self.score($0.artist, q) / 2, Self.score($0.album, q) / 2)) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(12)
        let groups: [(score: Int, hits: [PaletteHit])] = [
            ((artistHits.first?.1 ?? 0) + 1, artistHits.map { a, _ in .artist(name: a.name, albums: a.albums, songs: a.songs, cover: a.cover) }),
            (albumHits.first?.1 ?? 0, albumHits.map { a, _ in
                .album(key: a.album.key, title: a.album.title, artist: a.album.artist, year: a.album.year, cover: a.album.coverKey) }),
            (songHits.first?.1 ?? 0, songHits.map { s, _ in
                let t = s.track
                return .song(id: t.id, title: t.title, artist: t.artist, album: t.album, duration: t.duration, cover: t.coverKey, albumKey: t.albumKey) }),
        ]
        // Stable: equal scores keep artists, albums, songs order.
        return groups.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
            .flatMap(\.element.hits)
    }
}

/// The palette's state: query, hits, highlight, and the cached index.
@MainActor
@Observable
final class PaletteModel {
    var query = "" {
        didSet { if query != oldValue { search() } }
    }
    var highlight = 0
    private(set) var hits: [PaletteHit] = []
    /// Bumped when a background search lands (tests wait on it).
    private(set) var generation = 0

    @ObservationIgnored private var index: PaletteIndex?
    @ObservationIgnored private var indexRevision = -1
    @ObservationIgnored private var indexLibrary: ObjectIdentifier?
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var searching: Task<Void, Never>?
    /// Headless screens and tests: build and search on the caller, so a frame is complete.
    @ObservationIgnored var synchronous = false

    /// Builds the index for this library revision (off the main actor) unless it is current.
    func prepare(_ library: MusicLibrary) {
        let revision = library.tracksRevision
        guard revision != indexRevision || indexLibrary != ObjectIdentifier(library) else { return }
        indexRevision = revision
        indexLibrary = ObjectIdentifier(library)
        let tracks = library.tracks, albums = library.albums
        if synchronous {
            index = PaletteIndex(tracks: tracks, albums: albums)
            search()
            return
        }
        building?.cancel()
        building = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { PaletteIndex(tracks: tracks, albums: albums) }.value
            guard let self, !Task.isCancelled, self.indexRevision == revision else { return }
            self.index = built
            self.search()
        }
    }

    /// Opens fresh: empty query, first row lit.
    func reset() {
        query = ""
        highlight = 0
        hits = []
    }

    private func search() {
        let q = PaletteIndex.normalize(query.trimmingSpaces)
        highlight = 0
        guard let index, !q.isEmpty else { hits = []; generation += 1; return }
        if synchronous {
            hits = index.search(q)
            generation += 1
            return
        }
        searching?.cancel()
        let typed = query
        searching = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { index.search(q) }.value
            guard let self, !Task.isCancelled, self.query == typed else { return }
            self.hits = found
            self.highlight = 0
            self.generation += 1
        }
    }
}

/// The palette's column of field, results and footer, cut to the theme's corners.
private struct PaletteCard<Content: View>: View {
    let radius: Double
    @ViewBuilder let content: Content

    var body: some View {
        let rows = VStack(spacing: 0) { content }.frame(width: CommandPaletteView.width)
        if radius > 0 { rows.clipShape(RoundedRectangle(cornerRadius: radius)) } else { rows.clipped() }
    }
}

/// Spotlight-style search over songs, albums, artists and commands.
struct CommandPaletteView: View {
    let player: Player
    let browser: Browser
    let ui: AppUI
    let fonts: UIFonts
    var onCommand: @MainActor (PaletteCommand) -> Void
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    static let width = 580.0

    var body: some View {
        let model = ui.palette
        let results = Self.items(model, player: player, browser: browser, onCommand: onCommand)
        let r = theme.radii.medium
        ZStack(alignment: .top) {
            // The window recedes behind the palette.
            theme.colors.shade(0.35)
                .onTapGesture { ui.paletteOpen = false }
                .accessibilityIdentifier("palette-scrim")
            PaletteCard(radius: r) {
                PaletteSearchField(model: model)
                PaletteResults(results: results, model: model, library: player.library, fonts: fonts) { run(results, $0) }
                PaletteFooter(count: results.count)
            }
            // meimei `PaletteSurface`: frosted glass over the window (a blur under the window's
            // tint at 42 %, 80 % in a light window, whose dark rows would show through).
            .background(FloatingGlass(blur: 18, tint: skin.glassTint.opacity(skin.isLight ? 0.8 : 0.42), radius: r))
            .overlay(theme.colors.lift(0.07).frame(height: 1).padding(horizontal: max(1, r)).frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false))
            .ring(theme.colors.lift(0.14), width: 1, radius: r)
            .shadow(color: theme.colors.shade(0.6), radius: 40, y: 18)
            .element(.commandPalette)
            .padding(EdgeInsets(top: 72, leading: 0, bottom: 0, trailing: 0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: 0, initial: true) { _, _ in
            model.reset()
            model.prepare(player.library)
        }
        .interceptKeyPress(keys: [.upArrow, .downArrow, .return, .escape]) { press in
            switch press.key {
            case .upArrow: move(-1, count: results.count)
            case .downArrow: move(1, count: results.count)
            case .return: run(results, model.highlight)
            default: ui.paletteOpen = false
            }
            return .handled
        }
    }

    private func move(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        ui.palette.highlight = min(count - 1, max(0, ui.palette.highlight + delta))
    }

    private func run(_ results: [PaletteItem], _ offset: Int) {
        guard results.indices.contains(offset) else { return }
        ui.paletteOpen = false
        results[offset].run()
    }

    /// The rows for the model's hits: library hits, then the commands that match (all of them
    /// when the query is empty).
    static func items(_ model: PaletteModel, player: Player, browser: Browser, onCommand: @escaping @MainActor (PaletteCommand) -> Void) -> [PaletteItem] {
        let q = PaletteIndex.normalize(model.query.trimmingSpaces)
        let commands = Self.commands(player: player, onCommand: onCommand)
        guard !q.isEmpty else { return commands }
        let library = player.library
        let rows: [PaletteItem] = model.hits.map { hit in
            switch hit {
            case let .artist(name, albums, songs, cover):
                return PaletteItem(id: "artist:" + Collation.fold(name), section: .artists, title: name,
                                   subtitle: "Artist · \(albums) albums · \(songs) songs", thumbnail: .cover(cover)) {
                    let tracks = library.tracks.filter { $0.artist == name }
                    if let first = tracks.first { player.play(first, in: tracks) }
                }
            case let .album(key, title, artist, year, cover):
                return PaletteItem(id: "album:" + key, section: .albums, title: title,
                                   subtitle: "Album · \(artist)" + (year.map { " · \($0)" } ?? ""), thumbnail: .cover(cover)) {
                    browser.section = .album(key)
                }
            case let .song(id, title, artist, album, duration, cover, albumKey):
                return PaletteItem(id: "song:\(id)", section: .songs, title: title,
                                   subtitle: "\(artist) · \(album) · \(Format.clock(Int(duration)))", thumbnail: .cover(cover)) {
                    guard let track = library.track(id: id) else { return }
                    player.play(track, in: library.tracks(inAlbum: albumKey))
                }
            }
        }
        return rows + commands.filter { PaletteIndex.score(PaletteIndex.normalize($0.title), q) > 0 }
    }

    static func commands(player: Player, onCommand: @escaping @MainActor (PaletteCommand) -> Void) -> [PaletteItem] {
        func item(_ id: String, _ icon: String, _ title: String, _ shortcut: String? = nil, _ run: @escaping @MainActor () -> Void) -> PaletteItem {
            PaletteItem(id: "cmd:" + id, section: .commands, title: title, subtitle: nil, shortcut: shortcut, thumbnail: .symbol(icon), run: run)
        }
        let playing = player.isPlaying
        let liked = player.current?.liked ?? false
        let repeatNext: Player.Repeat = switch player.repeatMode { case .off: .all; case .all: .one; case .one: .off }
        // Liking needs a playing song.
        let like = player.current == nil ? [] : [
            item("like", liked ? "heart.fill" : "heart", liked ? "Unlike Playing Song" : "Like Playing Song", "⌥⌘L") { player.toggleLike() },
        ]
        return [
            item("play", playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play", "Space") { player.toggle() },
            item("next", "forward.fill", "Next Track", "⌘→") { player.next() },
            item("previous", "backward.fill", "Previous Track", "⌘←") { player.previous() },
            item("shuffle", "shuffle", player.shuffle ? "Turn Shuffle Off" : "Turn Shuffle On", "⌥⌘S") { player.toggleShuffle() },
            item("repeat", "repeat", "Repeat: \(String(describing: repeatNext).capitalizedFirst)", "⌥⌘R") { player.cycleRepeat() },
            item("sleep", "moon.zzz", player.sleep.isOn ? "Turn Sleep Timer Off" : "Sleep Timer: \(player.sleep.usual) Minutes") {
                if player.sleep.isOn { player.sleep.turnOff() } else { player.sleep.set(.minutes(player.sleep.usual)) }
            },
            item("sleep-song", "moon.zzz", "Stop After This Song") { player.sleep.set(.song) },
        ] + like + [
            item("current", "scope", "Go to Current Song", "⌘L") { onCommand(.goToCurrent) },
            item("info", "info.circle", "Get Info for Selection") { onCommand(.getInfo) },
            item("playlist", "music.note.list", "New Playlist…", "⌘N") { onCommand(.newPlaylist) },
            item("add", "folder.badge.plus", "Add Music…", "⌘O") { onCommand(.addMusic) },
            item("import-playlist", "arrow.down.forward", "Import Playlist…") { onCommand(.importPlaylist) },
            item("eq", "slider.vertical.3", "Equalizer", "⌥⌘E") { onCommand(.equalizer) },
            item("mini", "pip", "Mini Player", "⇧⌘M") { onCommand(.miniPlayer) },
            item("library", "music.note.house", "Library: folders and scanning", "⇧⌘L") { onCommand(.library) },
            item("settings", "gearshape", "Settings", "⌘,") { onCommand(.settings) },
        ]
    }
}

/// The search field: reads only the query, so typing re-evaluates it and the results.
private struct PaletteSearchField: View {
    let model: PaletteModel
    @FocusState private var focused: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 10) {
            Text(Glyph.search).font(SettingsType.icon(13)).foregroundStyle(skin.accent)
            TextField("Songs, albums, artists, commands", text: Binding(get: { model.query }, set: { model.query = $0 }))
                .styledFont(SettingsType.font(14))
                .foregroundStyle(skin.textPrimary)
                .focused($focused)
                .onChange(of: 0, initial: true) { _, _ in focused = true }
                .accessibilityIdentifier("palette-field")
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Text(Glyph.role("xmark.circle.fill")).font(SettingsType.icon(12)).foregroundStyle(skin.textTertiary)
                }
                .accessibilityIdentifier("palette-clear")
                .help("Clear")
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .background(skin.textPrimary.opacity(0.05))
    }
}

private struct PaletteFooter: View {
    let count: Int
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            hint("↑↓", "move")
            hint("↩", "open")
            hint("esc", "close")
            Spacer()
            Text("\(count) results").styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
                .accessibilityIdentifier("palette-count")
        }
        .padding(EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14))
        .background(skin.textPrimary.opacity(0.04))
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).styledFont(SettingsType.font(9.5, bold: true)).foregroundStyle(skin.textSecondary)
                .padding(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                .box(theme.colors.lift(0.08), radius: min(4, theme.radii.small))
            Text(label).styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
        }
    }
}

/// The grouped, lazily built list; the lit row follows ↑↓ and the pointer.
private struct PaletteResults: View {
    let results: [PaletteItem]
    let model: PaletteModel
    let library: MusicLibrary
    let fonts: UIFonts
    let run: @MainActor (Int) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        let lit = model.highlight
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { offset, item in
                        if offset == 0 || results[offset - 1].section != item.section {
                            Text(item.section.rawValue).styledFont(SettingsType.font(9, bold: true)).foregroundStyle(skin.textTertiary)
                                .padding(EdgeInsets(top: offset == 0 ? 6 : 12, leading: 14, bottom: 3, trailing: 14))
                        }
                        PaletteRow(item: item, lit: offset == lit, library: library, fonts: fonts)
                            .id(item.id)
                            .onTapGesture { run(offset) }
                            .onHover { if $0 { model.highlight = offset } }
                            .accessibilityIdentifier("palette-\(item.id)")
                            .polymerContextMenu { [.action("Open") { run(offset) }] }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
                .element(.paletteRows)
            }
            .onChange(of: lit) { _, value in
                guard results.indices.contains(value) else { return }
                proxy.scrollTo(results[value].id)
            }
        }
        .frame(height: results.isEmpty ? 90 : min(400, Double(results.count) * 40 + 40))
        .overlay(Group {
            if results.isEmpty {
                Text("No matches for \u{201C}\(model.query)\u{201D}").styledFont(SettingsType.font(12)).foregroundStyle(skin.textTertiary)
            }
        })
    }
}

private struct PaletteRow: View {
    let item: PaletteItem
    let lit: Bool
    let library: MusicLibrary
    let fonts: UIFonts
    @Environment(\.skin) private var skin
    @Environment(\.textLook) private var look

    var body: some View {
        HStack(spacing: 10) {
            switch item.thumbnail {
            case .symbol(let name):
                Text(Glyph.role(name)).font(SettingsType.icon(11)).foregroundStyle(lit ? skin.accent : skin.textSecondary)
                    .frame(width: 26, height: 26)
                    .box(skin.bgVoid.opacity(0.6))
            case .cover(let key):
                CoverView(library: library, key: key, size: 26, type: PanelType(fonts: fonts))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).styledFont(SettingsType.font(12.5, bold: lit)).foregroundStyle(skin.textPrimary).lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let shortcut = item.shortcut {
                SettingsType.keys(shortcut, look.font(SettingsType.font(10))).foregroundStyle(skin.textTertiary)
            }
        }
        .padding(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10))
        .box(lit ? skin.selection.opacity(0.55) : Color.clear)
        .padding(horizontal: 4)
        .contentShape(Rectangle())
    }
}
