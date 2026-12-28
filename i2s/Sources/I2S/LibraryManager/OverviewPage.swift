// The Library window's first page: the music itself, then the files. What came in lately, what is
// played most, what has gone quiet, the genres and decades, and at the end the state of the files.
// Covers and songs play from here; names and numbers open their page in the main window.
import Polymer

/// What the overview shows, worked out once per change of the library.
@MainActor
final class OverviewModel {
    struct Share: Equatable { var name: String, count: Int }
    /// Which songs the second list holds.
    enum Quiet { case forgotten, unplayed }

    let newest: [LibraryPagesModel.Album]
    let most: [MusicTrack]
    let quiet: [MusicTrack]
    let quietKind: Quiet
    let genres: [Share]
    /// From the first decade to the last, the empty ones between them too.
    let decades: [Share]
    let formats: [Share]
    let lossless: Int, hiRes: Int, albumless: Int, genreless: Int, coverless: Int

    private static var cache: (library: ObjectIdentifier, revision: Int, day: Int, model: OverviewModel)?

    static func of(_ library: MusicLibrary, now: Date = MusicLibrary.now()) -> OverviewModel {
        let id = ObjectIdentifier(library), day = Int(now.timeIntervalSince1970 / 86_400)
        if let c = cache, c.library == id, c.revision == library.revision, c.day == day { return c.model }
        let m = OverviewModel(library, now: now)
        cache = (id, library.revision, day, m)
        return m
    }

    init(_ library: MusicLibrary, now: Date) {
        let tracks = library.tracks
        newest = Array(LibraryPagesModel.of(library).sorted(.added).prefix(12))
        var genres: [String: Int] = [:], decades: [Int: Int] = [:], formats: [String: Int] = [:]
        var lossless = 0, hiRes = 0, albumless = 0, genreless = 0
        for t in tracks {
            if t.genre.isEmpty || t.genre == "Unknown" { genreless += 1 } else { genres[t.genre, default: 0] += 1 }
            if let y = t.year, y > 1000 { decades[y / 10 * 10, default: 0] += 1 }
            formats[t.format.isEmpty ? "Other" : t.format, default: 0] += 1
            if t.isLossless { lossless += 1 }
            if t.isLossless && (t.bitDepth > 16 || t.sampleRate > 48_000) { hiRes += 1 }
            if t.album.isEmpty { albumless += 1 }
        }
        func ranked(_ d: [String: Int]) -> [Share] {
            d.map { Share(name: $0.key, count: $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        }
        self.genres = Array(ranked(genres).prefix(6))
        self.formats = ranked(formats)
        self.lossless = lossless; self.hiRes = hiRes; self.albumless = albumless; self.genreless = genreless
        coverless = library.albums.reduce(0) { $0 + ($1.coverKey == nil ? 1 : 0) }
        if let first = decades.keys.min(), let last = decades.keys.max() {
            // A stray year (a wrong tag) must not stretch the chart: the last twelve decades at most.
            self.decades = stride(from: max(first, last - 110), through: last, by: 10).map { Share(name: "\($0)s", count: decades[$0] ?? 0) }
        } else {
            self.decades = []
        }
        most = Array(LibraryRules.base(for: .mostPlayed, tracks: tracks, now: now, playlist: { _ in nil }, contents: { _ in [] }, album: { _ in [] }).prefix(5))
        // Songs that were loved and then left: liked or played often, not heard for two months, the longest first.
        let shown = Set(most.map(\.id)), cutoff = now.addingTimeInterval(-60 * 86_400)
        let forgotten = tracks.filter { t in
            guard let last = t.lastPlayed, last < cutoff, !shown.contains(t.id) else { return false }
            return t.liked || t.plays >= 3
        }.sorted { $0.lastPlayed! != $1.lastPlayed! ? $0.lastPlayed! < $1.lastPlayed! : $0.path < $1.path }
        if forgotten.count >= 3 {
            quiet = Array(forgotten.prefix(5)); quietKind = .forgotten
        } else {
            // One song an album, so the list is five things to try rather than one record.
            var albums = Set<String>(), list: [MusicTrack] = []
            for t in MusicSort.added.sorted(tracks.filter { $0.plays == 0 }, ascending: false) where list.count < 5 {
                if albums.insert(t.albumKey).inserted { list.append(t) }
            }
            quiet = list
            quietKind = .unplayed
        }
    }
}

struct OverviewPage: View {
    let manager: LibraryManager
    let player: Player
    let browser: Browser
    let type: PanelType
    var show: (LibraryManagerSection) -> Void
    @Environment(\.skin) private var skin
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let library = manager.library
        if library.tracks.isEmpty {
            ManagerHeader(title: "Your music", subtitle: "Nothing here yet. Point i2s at a folder and it does the rest.")
            FirstFoldersCard(folders: manager.folders)
        } else {
            let m = OverviewModel.of(library)
            header(library)
            shelf(m)
            HStack(alignment: .top, spacing: 28) {
                songs("On repeat", m.most, empty: "Play a few songs and your favorites collect here.", id: "most", all: .mostPlayed) { "\($0.plays) play\($0.plays == 1 ? "" : "s")" }
                songs(m.quietKind == .forgotten ? "Been a while" : "Not played yet", m.quiet, empty: "You have heard everything. Impressive.", id: "quiet", all: nil) { t in
                    t.lastPlayed.map { LibraryFormat.ago($0) } ?? Format.clock(Int(t.duration))
                }
            }
            if !m.genres.isEmpty || m.decades.count > 1 {
                HStack(alignment: .top, spacing: 28) {
                    if !m.genres.isEmpty { genres(m.genres) }
                    if m.decades.count > 1 { decades(m.decades) }
                }
            }
            if manager.folders.folders.isEmpty { FirstFoldersCard(folders: manager.folders) }
            FilesSummary(manager: manager, model: m, show: show)
        }
    }

    /// Shows a section in the main window.
    private func go(_ section: LibrarySection) {
        browser.open(section)
        openWindow(id: "main")
    }

    // MARK: The top

    private func header(_ library: MusicLibrary) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 8) {
                ManagerHeader(title: "Your music", subtitle: "Press play and it lasts \(Self.longDuration(library.totalDuration)).")
                PillButton(title: "Shuffle All", glyph: "shuffle", prominent: true, id: "overview-shuffle") { player.playShuffled(library.tracks) }
            }
            HStack(spacing: 8) {
                stat("tracks", "Song", library.tracks.count, .all)
                stat("albums", "Album", library.albums.count, .albums)
                stat("artists", "Artist", library.artists.count, .artists)
                stat("liked", "Liked", library.likedCount, .liked)
            }
        }
    }

    private func stat(_ id: String, _ label: String, _ value: Int, _ section: LibrarySection) -> some View {
        HoverButton(id: "library-stat-" + id, help: "Show \(section.title)", action: { go(section) }) { hovering in
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.grouped(value)).styledFont(SettingsType.font(24, bold: true)).foregroundStyle(hovering ? skin.accent : skin.textPrimary).lineLimit(1)
                Text(value == 1 || label == "Liked" ? label : label + "s").styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: New albums

    private func shelf(_ m: OverviewModel) -> some View {
        let size = 112.0, library = manager.library
        return VStack(alignment: .leading, spacing: 10) {
            heading("Fresh in", all: .recentlyAdded, id: "new")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(m.newest) { a in
                        VStack(alignment: .leading, spacing: 3) {
                            PageCover(library: library, album: a.id, key: a.group.coverKey, size: size, type: type,
                                      onOpen: { go(.album(a.id)) }, onPlay: { if let f = a.tracks.first { player.play(f, in: a.tracks) } })
                                .padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                            Text(a.group.title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1)
                            Text(a.group.artist).styledFont(SettingsType.font(11)).foregroundStyle(skin.textSecondary).lineLimit(1)
                        }
                        .frame(width: size, alignment: .leading)
                        .polymerContextMenu { AppActions(player: player, browser: browser).albumMenu(a.id) }
                    }
                }
            }
        }
    }

    // MARK: Lists of songs

    private func songs(_ title: String, _ list: [MusicTrack], empty: String, id: String, all: LibrarySection?,
                       detail: @escaping (MusicTrack) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            heading(title, all: list.isEmpty ? nil : all, id: id)
            if list.isEmpty {
                Text(empty).styledFont(SettingsType.font(12)).foregroundStyle(skin.textTertiary)
            }
            ForEach(list) { t in
                HoverButton(id: "overview-\(id)-song", help: "Play \(t.title)", action: { player.play(t, in: list) }) { hovering in
                    HStack(spacing: 10) {
                        CoverView(library: manager.library, key: t.coverKey, size: 34, type: type).frame(width: 34, height: 34)
                            .overlay(Group {
                                if hovering {
                                    ZStack {
                                        Color(white: 0, opacity: 0.5)
                                        Text(PanelGlyph.play).font(type.icon(12)).foregroundStyle(.white)
                                    }
                                }
                            })
                            .clipped()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).styledFont(SettingsType.font(12)).foregroundStyle(player.current?.id == t.id ? skin.accent : skin.textPrimary).lineLimit(1)
                            Text(t.displayArtist).styledFont(SettingsType.font(11)).foregroundStyle(skin.textSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(detail(t)).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary).lineLimit(1).layoutPriority(1)
                    }
                    .padding(vertical: 4)
                }
                .polymerContextMenu { AppActions(player: player, browser: browser).trackMenu([t.id], within: list) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Genres and decades

    private func genres(_ list: [OverviewModel.Share]) -> some View {
        let top = Double(list.first?.count ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            heading("Genres", all: nil, id: "genres")
            ForEach(0..<list.count) { i in
                let g = list[i]
                HoverButton(id: "overview-genre-\(i)", help: "Show \(g.name)", action: { go(.genre(g.name)) }) { hovering in
                    HStack(spacing: 10) {
                        Text(g.name).styledFont(SettingsType.font(12)).foregroundStyle(hovering ? skin.accent : skin.textPrimary).lineLimit(1)
                            .frame(width: 92, alignment: .leading)
                        GeometryReader { geo in
                            (hovering || i == 0 ? skin.accent : skin.textPrimary.opacity(0.32))
                                .frame(width: max(3, geo.size.width * Double(g.count) / top), height: 6)
                                .frame(maxHeight: .infinity)
                        }
                        Text(Format.grouped(g.count)).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary).frame(width: 44, alignment: .trailing)
                    }
                    .frame(height: 22)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func decades(_ list: [OverviewModel.Share]) -> some View {
        let top = Double(max(1, list.map(\.count).max() ?? 1)), best = list.firstIndex { Double($0.count) == top }
        return VStack(alignment: .leading, spacing: 6) {
            heading("Decades", all: nil, id: "decades")
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<list.count) { i in
                    VStack(spacing: 6) {
                        (i == best ? skin.accent : skin.textPrimary.opacity(list[i].count == 0 ? 0.08 : 0.32))
                            .frame(height: max(2, 108 * Double(list[i].count) / top))
                        Text("’" + list[i].name.dropFirst(2)).styledFont(SettingsType.font(10.5)).foregroundStyle(i == best ? skin.textPrimary : skin.textTertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .help("\(list[i].name): \(LibraryFormat.count(list[i].count, "song"))")
                }
            }
            .frame(height: 132, alignment: .bottom)
            .accessibilityIdentifier("overview-decades")
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func heading(_ title: String, all: LibrarySection?, id: String) -> some View {
        HStack(spacing: 8) {
            Text(title).styledFont(SettingsType.font(14, bold: true)).foregroundStyle(skin.textPrimary)
            Spacer(minLength: 8)
            if let all {
                HoverButton(id: "overview-all-" + id, help: "Show \(all.title)", action: { go(all) }) { hovering in
                    Text("Show all").styledFont(SettingsType.font(11.5)).foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
                }
            }
        }
        .frame(height: 20)
    }

    /// "3 hours and 12 minutes", "4 days and 6 hours".
    static func longDuration(_ seconds: Double) -> String {
        func n(_ v: Int, _ unit: String) -> String? { v == 0 ? nil : LibraryFormat.count(v, unit) }
        let minutes = max(1, Int(seconds / 60)), h = minutes / 60
        let parts = h >= 24 ? [n(h / 24, "day"), n(h % 24, "hour")] : [n(h, "hour"), n(minutes % 60, "minute")]
        return parts.compactMap { $0 }.joined(separator: " and ")
    }
}

/// A plain button whose label knows when the pointer is over it.
private struct HoverButton<Label: View>: View {
    let id: String
    let help: String
    let action: @MainActor () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) { label(hovering).contentShape(Rectangle()) }
            .onHover { hovering = $0 }
            .help(help)
            .accessibilityIdentifier(id)
    }
}

/// The files behind the music: size, quality and formats in a glance, the last scan, and what needs a hand.
private struct FilesSummary: View {
    let manager: LibraryManager
    let model: OverviewModel
    var show: (LibraryManagerSection) -> Void
    @Environment(\.skin) private var skin

    private struct Item: Identifiable { var id: String, text: String, section: LibraryManagerSection }

    var body: some View {
        let items = items
        VStack(alignment: .leading, spacing: 10) {
            Text("The files").styledFont(SettingsType.font(14, bold: true)).foregroundStyle(skin.textPrimary)
            VStack(alignment: .leading, spacing: 12) {
                Text(summary).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary).accessibilityIdentifier("library-totals")
                formats
                if !items.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            Hairline(color: skin.hairline, inset: 0)
                            HoverButton(id: "library-attention-" + item.id, help: "Open \(item.section.title)", action: { show(item.section) }) { hovering in
                                HStack {
                                    Text(item.text).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                                    Spacer()
                                    Text(item.id == "missing" || item.id == "unreadable" ? "Take a look" : "Fix")
                                        .styledFont(SettingsType.font(11.5)).foregroundStyle(hovering ? skin.textPrimary : skin.accent)
                                    Text(Glyph.role("chevron.right")).font(SettingsType.icon(10)).foregroundStyle(hovering ? skin.textPrimary : skin.textTertiary)
                                }
                                .frame(height: 34)
                            }
                        }
                    }
                }
                Text(scan).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary).accessibilityIdentifier("library-last-scan")
            }
        }
        .accessibilityIdentifier("library-attention")
    }

    /// "84.2 GB in 2 folders. 96% lossless, 41 songs in hi-res."
    private var summary: String {
        let folders = manager.folders, total = manager.library.tracks.count
        var size = folders.libraryBytes > 0 ? LibraryFormat.bytes(folders.libraryBytes) : LibraryFormat.count(total, "file")
        if !folders.folders.isEmpty { size += " in " + LibraryFormat.count(folders.folders.count, "folder") }
        let lossless = model.lossless == total ? "All lossless" : model.lossless == 0 ? "" : "\(max(1, min(99, model.lossless * 100 / max(1, total))))% lossless"
        let hiRes = model.hiRes == 0 ? "" : "\(LibraryFormat.count(model.hiRes, "song")) in hi-res"
        let quality = [lossless, hiRes].filter { !$0.isEmpty }.joined(separator: ", ")
        return size + "." + (quality.isEmpty ? "" : " " + quality + ".")
    }

    private var scan: String {
        guard let r = manager.folders.lastReport else { return "Not scanned yet." }
        return "Scanned \(LibraryFormat.ago(r.finished)). " + Self.changes(r) + "."
    }

    /// "3 added, 1 missing", or that nothing changed.
    private static func changes(_ r: ScanReport) -> String {
        let parts = [(r.added, "added"), (r.refreshed, "read again"), (r.relinked, "moved"), (r.missing, "missing"), (r.removed, "removed"),
                     (r.offline, r.offline == 1 ? "folder offline" : "folders offline")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "Nothing changed" : parts.joined(separator: ", ")
    }

    private var formats: some View {
        let list = model.formats, total = Double(max(1, manager.library.tracks.count))
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(0..<list.count) { i in
                        tint(i).frame(width: max(3, (geo.size.width - Double(2 * (list.count - 1))) * Double(list[i].count) / total))
                    }
                }
            }
            .frame(height: 6)
            HStack(spacing: 18) {
                ForEach(0..<list.count) { i in
                    HStack(spacing: 6) {
                        tint(i).frame(width: 7, height: 7)
                        Text(list[i].name).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textPrimary)
                        Text(Format.grouped(list[i].count)).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textTertiary)
                    }
                    .accessibilityIdentifier("library-format-\(list[i].name.lowercased())")
                }
            }
        }
    }

    /// The accent for the most used, quieter with each after it.
    private func tint(_ i: Int) -> Color { i == 0 ? skin.accent : skin.textPrimary.opacity([0.5, 0.34, 0.24, 0.17][min(i - 1, 3)]) }

    private var items: [Item] {
        let missing = manager.folders.missingIDs.count, unreadable = manager.library.lastScan?.unreadable.count ?? 0
        return [
            missing > 0 ? Item(id: "missing", text: "\(LibraryFormat.count(missing, "file")) can’t be found", section: .missing) : nil,
            unreadable > 0 ? Item(id: "unreadable", text: "\(LibraryFormat.count(unreadable, "file")) can’t be read", section: .missing) : nil,
            model.coverless > 0 ? Item(id: "covers", text: "\(LibraryFormat.count(model.coverless, "album")) without a cover", section: .metadata) : nil,
            model.albumless > 0 ? Item(id: "albums", text: "\(LibraryFormat.count(model.albumless, "song")) without an album", section: .metadata) : nil,
            model.genreless > 0 ? Item(id: "genres", text: "\(LibraryFormat.count(model.genreless, "song")) without a genre", section: .metadata) : nil,
        ].compactMap { $0 }
    }
}
