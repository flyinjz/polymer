// Ported from meimei macOS/Views/Library/MetadataPage.swift: Library → Metadata. Albums (album-by-album
// editing: shared fields, cover from a file or removed, Case / Clean Up / Numbers / Artist tools, the
// track table, Save with "Write tags"), Artist Names (merge spellings), Clean Up (rules, preview,
// apply), Lyrics (coverage of local lyrics, saving settings) and Sources & Saving. Online lookups
// (cover search, album match, lyrics search) are phase 2: their controls show disabled with meimei's
// strings. Saves go through `MetadataSaver` (tags written off the main actor, progress, Stop).
// Album rows and their issues are worked out off the main actor; the lists are virtualised.
import Polymer

enum MetadataMode: String, CaseIterable, Identifiable, Sendable {
    case albums, artists, cleanup, lyrics, sources
    var id: String { rawValue }
    var label: String {
        switch self {
        case .albums: "Albums"
        case .artists: "Artist Names"
        case .cleanup: "Clean Up"
        case .lyrics: "Lyrics"
        case .sources: "Sources & Saving"
        }
    }
}

struct MetadataPage: View {
    let manager: LibraryManager
    var settings: AppSettings?
    @State private var mode: MetadataMode = .albums

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ManagerHeader(title: "Metadata")
            SettingsSegmented(options: MetadataMode.allCases, selection: $mode, label: \.label, id: "library-metadata-mode")
            SaveStatus(saver: manager.saver)
            switch mode {
            case .albums: AlbumsMode(manager: manager, settings: settings)
            case .artists: ScrollView { ArtistNamesMode(manager: manager, settings: settings).padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4)) }.clipped()
            case .cleanup: CleanupMode(manager: manager, settings: settings)
            case .lyrics: ScrollView { LyricsMode(manager: manager, settings: settings).padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4)) }.clipped()
            case .sources: ScrollView { SourcesMode(manager: manager, settings: settings).padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4)) }.clipped()
            }
        }
        .onChange(of: manager.request, initial: true) { _, r in
            if let m = r?.metadataMode.flatMap(MetadataMode.init(rawValue:)) { mode = m } else if r?.albumKey != nil { mode = .albums }
        }
    }
}

/// Settings the metadata modes share: the app's when there is one, else the manager's own switch.
@MainActor
private func writeTags(_ manager: LibraryManager, _ settings: AppSettings?) -> Bool { settings?.data.writeTagsToFiles ?? manager.writeTagsToFiles }

@MainActor
private func writeTagsBinding(_ manager: LibraryManager, _ settings: AppSettings?) -> Binding<Bool> {
    if let settings { return settings.binding(\.writeTagsToFiles) }
    return Binding(get: { manager.writeTagsToFiles }, set: { manager.writeTagsToFiles = $0 })
}

@MainActor
private func cleanupRules(_ settings: AppSettings?) -> CleanupRules { settings?.data.cleanupRules ?? CleanupRules() }

/// Writing progress and the last save's outcome, shared by every mode.
private struct SaveStatus: View {
    let saver: MetadataSaver
    @State private var showFailures = false
    @Environment(\.skin) private var skin

    var body: some View {
        if let p = saver.progress {
            HStack(spacing: 10) {
                Text("Writing tags \(p.done) of \(p.total)…").styledFont(SettingsType.font(11))
                ManagerProgress(fraction: p.total > 0 ? Double(p.done) / Double(p.total) : nil)
                PillButton(title: "Stop", compact: true, id: "library-metadata-stop") { saver.cancel() }
            }
            .accessibilityIdentifier("library-metadata-progress")
        } else if let message = saver.lastMessage {
            HStack(spacing: 8) {
                Text(message).styledFont(SettingsType.font(11)).foregroundStyle(saver.failures.isEmpty ? skin.textSecondary : skin.accent)
                    .accessibilityIdentifier("library-metadata-message")
                if !saver.failures.isEmpty {
                    PillButton(title: showFailures ? "Hide" : "Show failures", compact: true, id: "library-metadata-failures") { showFailures.toggle() }
                }
            }
            if showFailures {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(saver.failures) { f in ManagerNote(text: "\(f.title): \(f.reason)").lineLimit(2) }
                }
            }
        }
    }
}

// MARK: - Albums

struct AlbumRowModel: Identifiable, Hashable, Sendable {
    var id: String { key }
    var key: String
    var title: String
    var artist: String
    var cover: String?
    var issues: AlbumIssues
}

private struct AlbumsMode: View {
    let manager: LibraryManager
    var settings: AppSettings?
    @State private var query = ""
    @State private var attentionOnly = false
    @State private var rows: [AlbumRowModel] = []
    @State private var selected: String?
    @Environment(\.skin) private var skin

    var body: some View {
        let library = manager.library
        let visible = Self.visible(rows, query: query, attentionOnly: attentionOnly)
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 8) {
                DialogTextField(placeholder: "Find an album or artist", text: $query).accessibilityIdentifier("library-albums-find")
                HStack {
                    PillButton(title: attentionOnly ? "Needs attention (\(visible.count))" : "All albums (\(visible.count))",
                               isActive: attentionOnly, compact: true, id: "library-albums-attention") { attentionOnly.toggle() }
                        .help("Show only albums with no cover, odd formatting, mixed or misspelled artists, or missing numbers")
                    Spacer()
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { row in
                            AlbumListRow(library: library, row: row, selected: row.key == selected) { selected = row.key }
                        }
                    }
                }
                .clipped()
                .border(skin.textPrimary.opacity(0.12), width: 1)
            }
            .frame(width: 230)
            Group {
                if let selected, !library.tracks(inAlbum: selected).isEmpty {
                    AlbumEditor(manager: manager, settings: settings, albumKey: selected) { self.selected = $0 }
                } else {
                    ManagerNote(text: rows.isEmpty ? "No albums yet." : "Pick an album to edit its details and cover.", size: 11.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: RebuildKey(tracks: library.tracksRevision, rules: cleanupRules(settings)), initial: true) { _, _ in rebuild() }
        .onChange(of: manager.request, initial: true) { _, r in
            guard let key = r?.albumKey, !library.tracks(inAlbum: key).isEmpty else { return }
            query = ""
            attentionOnly = false
            selected = key
        }
    }

    private struct RebuildKey: Equatable { var tracks: Int; var rules: CleanupRules }

    static func visible(_ rows: [AlbumRowModel], query: String, attentionOnly: Bool) -> [AlbumRowModel] {
        let q = Collation.fold(query.trimmingSpaces)
        return rows.filter { row in
            (!attentionOnly || !row.issues.isEmpty)
                && (q.isEmpty || Collation.fold(row.title).contains(q) || Collation.fold(row.artist).contains(q))
        }
    }

    /// Album rows with their issues, worked out off the main actor.
    nonisolated static func rows(_ albums: [(MusicAlbum, [MusicTrack])], all: [MusicTrack], rules: CleanupRules) -> [AlbumRowModel] {
        let keys = Set(ArtistSpellings.find(in: all).map(\.key))
        return albums.map { a, tracks in
            AlbumRowModel(key: a.key, title: a.title, artist: a.artist, cover: a.coverKey,
                          issues: AlbumIssues.of(tracks, rules: rules, spellingKeys: keys))
        }
    }

    private func rebuild() {
        let library = manager.library
        let albums = library.albums.map { ($0, library.tracks(inAlbum: $0.key)) }
        let all = library.tracks, rules = cleanupRules(settings)
        // A small library is worked out at once (the first frame already shows it); a large one off the main actor.
        if all.count <= 2000 {
            rows = Self.rows(albums, all: all, rules: rules)
            if selected == nil { selected = rows.first(where: { !$0.issues.isEmpty })?.key ?? rows.first?.key }
            return
        }
        Task {
            rows = await Task.detached { Self.rows(albums, all: all, rules: rules) }.value
            if selected == nil { selected = rows.first(where: { !$0.issues.isEmpty })?.key ?? rows.first?.key }
        }
    }
}

private struct AlbumListRow: View {
    let library: MusicLibrary
    let row: AlbumRowModel
    let selected: Bool
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ManagerCover(library: library, key: row.cover, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).styledFont(SettingsType.font(11.5, bold: selected)).lineLimit(1)
                    Text(row.artist).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textSecondary).lineLimit(1)
                    if !row.issues.isEmpty {
                        Text(row.issues.labels.prefix(2).map { "[\($0)]" }.joined(separator: " "))
                            .styledFont(SettingsType.font(9.5)).foregroundStyle(skin.accent).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(selected ? skin.selection.opacity(0.6) : hovering ? skin.hover : Color.clear)
            .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }
        .accessibilityIdentifier("library-album-row")
        .polymerContextMenu { [.action("Edit Album") { action() }] }
    }
}

// MARK: - Album editor

private struct AlbumEditor: View {
    let manager: LibraryManager
    var settings: AppSettings?
    let albumKey: String
    /// The album's key after a save that renamed it, so the list follows.
    var onRenamed: @MainActor (String) -> Void
    @State private var original: [MusicTrack] = []
    @State private var draft: [MusicTrack] = []
    @State private var newCover: [UInt8]?
    @State private var removeCover = false
    @State private var note: String?
    @Environment(\.skin) private var skin

    private var changeCount: Int { zip(original, draft).filter { $0 != $1 }.count + (newCover != nil || removeCover ? 1 : 0) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 20) {
                        coverPanel
                        albumFields
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        toolbar
                        onlineBar
                    }
                    trackTable
                }
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 16, trailing: 4))
            }
            .clipped()
            saveBar
        }
        .element(.metadataEditor)
        .onChange(of: albumKey, initial: true) { _, _ in load() }
    }

    private func load() {
        original = manager.library.tracks(inAlbum: albumKey).sorted(by: MusicTrack.albumOrder)
        draft = original
        newCover = nil
        removeCover = false
    }

    // MARK: Cover

    private var coverPanel: some View {
        let hasCover = draft.first?.coverKey != nil || newCover != nil
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if let newCover, let image = try? RenderImage.decodeImage(newCover) {
                    Image(RenderImage(image.thumbnail(maxPixel: 336))).resizable()
                } else if removeCover {
                    skin.textPrimary.opacity(0.04)
                    Text(Glyph.role("photo")).font(SettingsType.icon(26)).foregroundStyle(skin.textTertiary)
                } else {
                    ManagerCover(library: manager.library, key: draft.first?.coverKey, size: 168)
                }
            }
            .frame(width: 168, height: 168)
            .clipped()
            .border(newCover != nil ? skin.accent : skin.textPrimary.opacity(0.14), width: 1)
            .help("Drop an image to replace the cover")
            ManagerNote(text: coverCaption, accent: newCover != nil || removeCover)
            ManagerSegmentBar(items: [
                .init(glyph: "folder.badge.plus", help: "Choose an image file…", id: "library-cover-choose", action: chooseCover),
                .init(glyph: "magnifyingglass", enabled: false, help: "Search for covers online…", id: "library-cover-search", action: {}),
                .init(glyph: "doc.on.doc", help: "Paste an image", id: "library-cover-paste", action: pasteCover),
                .init(glyph: "trash", enabled: hasCover, help: "Remove the cover", id: "library-cover-remove", action: { newCover = nil; removeCover = true }),
            ])
            .frame(width: 168)
        }
        .frame(width: 168)
    }

    private var coverCaption: String {
        if let newCover { return "New cover · " + Self.pixelSize(newCover) }
        if removeCover { return "Cover will be removed" }
        guard let key = draft.first?.coverKey, let bytes = manager.library.artwork.load(key) else { return "No cover" }
        return Self.pixelSize(bytes)
    }

    static func pixelSize(_ bytes: [UInt8]) -> String {
        guard let image = try? RenderImage.decodeImage(bytes) else { return "image" }
        return "\(image.width) × \(image.height)"
    }

    private func setCover(_ bytes: [UInt8]) {
        guard (try? RenderImage.decodeImage(bytes)) != nil else { note = "That image couldn't be read."; return }
        newCover = bytes
        removeCover = false
        note = nil
    }

    private func chooseCover() {
        let files = manager.library.files
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Choose a cover for “\(AlbumEdits.shared(\.album, draft))”.",
                                                         filters: [FileTypeFilter("Images", extensions: ["jpg", "jpeg", "png"])])) { paths in
            if let path = paths.first, let bytes = try? files.read(path) { setCover(bytes) }
        }
    }

    private func pasteCover() {
        // The clipboard holds text: an image file's path pastes its picture.
        if let path = Platform.clipboard.getString()?.trimmingSpaces, path.hasPrefix("/"), let bytes = try? manager.library.files.read(path) {
            setCover(bytes)
        } else {
            note = "There's no image on the clipboard."
        }
    }

    // MARK: Album fields

    /// A field that's the same on every track; editing it sets them all. Mixed values show empty
    /// with a "Multiple values" placeholder.
    private func shared(_ key: WritableKeyPath<MusicTrack, String>) -> Binding<String> {
        Binding(get: { AlbumEdits.shared(key, draft) }, set: { AlbumEdits.set(key, $0, in: &draft) })
    }

    private var year: Binding<String> {
        Binding(get: { Set(draft.map(\.year)).count == 1 ? draft.first?.year.map(String.init) ?? "" : "" },
                set: { v in let y = AlbumEdits.year(v); for i in draft.indices { draft[i].year = y } })
    }

    private var albumFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            ManagerField(title: "Album", text: shared(\.album), placeholder: AlbumEdits.mixed(\.album, draft) ? "Multiple values" : "",
                         id: "library-album-title")
            VStack(alignment: .leading, spacing: 6) {
                ManagerField(title: "Album Artist", text: shared(\.albumArtist),
                             placeholder: AlbumEdits.mixed(\.albumArtist, draft) ? "Multiple values" : "", id: "library-album-artist")
                SpellingHint(library: manager.library, name: AlbumEdits.shared(\.albumArtist, draft)) { AlbumEdits.set(\.albumArtist, $0, in: &draft) }
            }
            HStack(alignment: .bottom, spacing: 12) {
                ManagerField(title: "Year", text: year, placeholder: Set(draft.map(\.year)).count > 1 ? "Multiple" : "", id: "library-album-year")
                    .frame(width: 96)
                ManagerField(title: "Genre", text: shared(\.genre), placeholder: AlbumEdits.mixed(\.genre, draft) ? "Multiple values" : "",
                             id: "library-album-genre", suggestions: manager.library.genres.prefix(40).map(\.name))
            }
            ManagerNote(text: summary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: String {
        let discs = Set(draft.map { $0.discNumber ?? 1 }).count
        let formats = Set(draft.map(\.format)).sorted().joined(separator: ", ")
        let length = OverviewDuration.long(draft.reduce(0) { $0 + $1.duration })
        return [LibraryFormat.count(draft.count, "track"), discs > 1 ? "\(discs) discs" : nil, length, formats]
            .compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Toolbar

    private var toolbar: some View {
        let rules = cleanupRules(settings)
        return HStack(spacing: 0) {
            ManagerToolbarMenu(title: "Case", entries: [
                .action("Title Case") { AlbumEdits.caseTitles(&draft, .title) },
                .action("Sentence case") { AlbumEdits.caseTitles(&draft, .sentence) },
            ], id: "library-album-case")
            ManagerToolbarDivider()
            ManagerToolbarAction(title: "Clean Up", help: "Apply the rules from Clean Up to this album", id: "library-album-cleanup") {
                AlbumEdits.cleanUp(&draft, rules)
            }
            ManagerToolbarDivider()
            ManagerToolbarMenu(title: "Numbers", entries: [
                .action("Number Tracks in Order") { AlbumEdits.renumber(&draft) },
                .action("Set Every Track to Disc 1") { for i in draft.indices { draft[i].discNumber = 1 }; AlbumEdits.renumber(&draft) },
                .action("Clear Track Numbers") { for i in draft.indices { draft[i].trackNumber = nil } },
            ], id: "library-album-numbers")
            ManagerToolbarDivider()
            ManagerToolbarMenu(title: "Artist", entries: [
                .action("Use Album Artist for Every Track") {
                    let a = AlbumEdits.shared(\.albumArtist, draft)
                    if !a.isEmpty { AlbumEdits.set(\.artist, a, in: &draft) }
                },
                .action("Use First Track's Artist as Album Artist") {
                    if let a = draft.first?.artist, !a.isEmpty { AlbumEdits.set(\.albumArtist, a, in: &draft) }
                },
            ], id: "library-album-artist-menu")
            ManagerToolbarDivider()
            Spacer(minLength: 0)
        }
        .frame(height: 32)
        .background(skin.textPrimary.opacity(0.03))
        .border(skin.textPrimary.opacity(0.12), width: 1)
    }

    /// Online lookups on their own bar (meimei's narrow layout); phase 2, so disabled.
    private var onlineBar: some View {
        HStack(spacing: 0) {
            ManagerToolbarAction(title: "Lyrics", enabled: false, help: "Find lyrics for every track", id: "library-album-lyrics") {}
            ManagerToolbarDivider()
            ManagerToolbarAction(title: "Look Up…", enabled: false, help: "Compare with album details online", id: "library-album-lookup") {}
            ManagerToolbarDivider()
            Spacer(minLength: 0)
        }
        .frame(height: 32)
        .background(skin.textPrimary.opacity(0.03))
        .border(skin.textPrimary.opacity(0.12), width: 1)
    }

    // MARK: Tracks

    private var trackTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ManagerColumnHeader(title: "Disc", width: 44, trailing: true)
                ManagerColumnHeader(title: "#", width: 44, trailing: true)
                ManagerColumnHeader(title: "Title")
                ManagerColumnHeader(title: "Artist")
                ManagerColumnHeader(title: "Time", width: 56, trailing: true)
            }
            .frame(height: 28)
            .background(skin.textPrimary.opacity(0.04))
            .overlay(VStack { Spacer(); skin.textPrimary.opacity(0.12).frame(height: 1) })
            ForEach(Array(draft.indices), id: \.self) { i in
                TrackEditRow(track: $draft[i], changed: i < original.count && draft[i] != original[i], striped: i % 2 == 1)
            }
        }
        .border(skin.textPrimary.opacity(0.12), width: 1)
    }

    // MARK: Save bar

    private var saveBar: some View {
        let saver = manager.saver
        return HStack(spacing: 12) {
            Text(changeCount == 0 ? "No changes" : "\(changeCount) change\(changeCount == 1 ? "" : "s")")
                .styledFont(SettingsType.font(11.5)).foregroundStyle(changeCount == 0 ? skin.textTertiary : skin.textPrimary)
                .accessibilityIdentifier("library-album-changes")
            if let note { ManagerNote(text: note, size: 11).lineLimit(1) }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                SettingsToggleSwitch(isOn: writeTagsBinding(manager, settings)).accessibilityIdentifier("library-album-write-tags")
                Text("Write tags").styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary).lineLimit(1).layoutPriority(1)
            }
            .help("Save changes into the audio files (FLAC, MP3, M4A/ALAC) as well as the library")
            DialogButton(title: "Revert", enabled: changeCount > 0, action: load).accessibilityIdentifier("library-album-revert")
            DialogButton(title: "Save", prominent: true, enabled: changeCount > 0 && !saver.isSaving, action: save)
                .accessibilityIdentifier("library-album-save")
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
        .frame(height: 48)
        .background(skin.bgVoid.opacity(0.92))
        .border(skin.textPrimary.opacity(0.12), width: 1)
        .polymerContextMenu { [.action("Revert", enabled: changeCount > 0) { load() },
                               .action("Save", enabled: changeCount > 0 && !saver.isSaving) { save() }] }
    }

    private func save() {
        let edited = draft, cover = newCover, remove = removeCover, write = writeTags(manager, settings)
        let newKey = edited.first?.albumKey, oldKey = albumKey, saver = manager.saver
        Task {
            await saver.save(edited, cover: cover, removeCover: remove, writeFiles: write)
            if let newKey, newKey != oldKey { onRenamed(newKey) } else { load() }
        }
    }
}

private struct TrackEditRow: View {
    @Binding var track: MusicTrack
    let changed: Bool
    let striped: Bool
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 0) {
            ManagerInlineField(text: Binding(get: { track.discNumber.map(String.init) ?? "" }, set: { track.discNumber = AlbumEdits.number($0) }),
                               trailing: true, inset: 6, id: "library-track-disc").frame(width: 44)
            ManagerInlineField(text: Binding(get: { track.trackNumber.map(String.init) ?? "" }, set: { track.trackNumber = AlbumEdits.number($0) }),
                               trailing: true, inset: 6, id: "library-track-number").frame(width: 44)
            ManagerInlineField(text: $track.title, id: "library-track-title")
            ManagerInlineField(text: $track.artist, id: "library-track-artist")
            Text(Format.clock(Int(track.duration))).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textTertiary)
                .frame(width: 56, alignment: .trailing)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 10))
        }
        .frame(height: 30)
        .background(striped ? skin.textPrimary.opacity(0.025) : Color.clear)
        .overlay(HStack { (changed ? skin.accent : Color.clear).frame(width: 2); Spacer() })
        .polymerContextMenu { [.action("Show in Finder") { Platform.workspace.reveal(track.path) }] }
    }
}

/// meimei LibraryHeaderView.longDuration.
enum OverviewDuration {
    static func long(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        let h = minutes / 60, m = minutes % 60
        if h >= 24 { return "\(h / 24) d \(h % 24) hr" }
        return h > 0 ? "\(h) hr \(m) min" : "\(m) min"
    }
}

/// Other spellings of a name found in the library, with buttons to use one.
private struct SpellingHint: View {
    let library: MusicLibrary
    let name: String
    var use: @MainActor (String) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        let key = ArtistSpellings.key(name)
        let variants = key.isEmpty ? [] : variantsFor(key)
        if variants.count > 1 {
            HStack(spacing: 8) {
                ManagerNote(text: "Other spellings:")
                ForEach(variants.filter { $0.name != name }, id: \.name) { v in
                    Button { use(v.name) } label: {
                        Text("\(v.name) (\(v.count))").styledFont(SettingsType.font(10.5)).foregroundStyle(skin.accent)
                    }
                    .help("Use this spelling for the album artist")
                }
            }
        }
    }

    private func variantsFor(_ key: String) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for t in library.tracks {
            for n in Set([t.artist, t.albumArtist]) where ArtistSpellings.key(n) == key { counts[n, default: 0] += 1 }
        }
        return counts.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }
}

// MARK: - Artist names

private struct ArtistNamesMode: View {
    let manager: LibraryManager
    var settings: AppSettings?
    @State private var groups: [ArtistSpellings] = []
    @State private var loaded = false
    @State private var chosen: [String: String] = [:]
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ManagerNote(text: "Artists with more than one spelling. Choose the spelling to keep.", size: 11, secondary: true)
            if groups.isEmpty {
                SettingsCard { ManagerNote(text: loaded ? "Every artist is written one way. Nothing to merge." : "Checking spellings…", size: 11.5) }
            } else {
                HStack {
                    Text("\(LibraryFormat.count(groups.count, "artist")) with more than one spelling").styledFont(SettingsType.font(11))
                    Spacer()
                    PillButton(title: "Merge All with Suggested Spellings", prominent: true, compact: true, enabled: !manager.saver.isSaving,
                               id: "library-artists-merge-all") { merge(groups) }
                }
                LazyVStack(spacing: 0) {
                    ForEach(groups) { group in
                        row(group)
                        SettingsRowDivider()
                    }
                }
                .border(skin.textPrimary.opacity(0.12), width: 1)
            }
        }
        .onChange(of: manager.library.tracksRevision, initial: true) { _, _ in
            let tracks = manager.library.tracks
            Task {
                groups = await Task.detached { ArtistSpellings.find(in: tracks) }.value
                loaded = true
            }
        }
    }

    private func row(_ group: ArtistSpellings) -> some View {
        let pick = chosen[group.key] ?? group.suggested
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(group.variants, id: \.name) { v in
                    PillButton(title: "\(v.name)  \(v.count)", isActive: v.name == pick, compact: true, id: "library-artists-variant") {
                        chosen[group.key] = v.name
                    }
                }
            }
            Spacer(minLength: 8)
            PillButton(title: "Merge into “\(pick)”", compact: true, enabled: !manager.saver.isSaving, id: "library-artists-merge") { merge([group]) }
        }
        .padding(10)
        .accessibilityIdentifier("library-artists-row")
        .polymerContextMenu { [.action("Merge into “\(pick)”", enabled: !manager.saver.isSaving) { merge([group]) }] }
    }

    private func merge(_ list: [ArtistSpellings]) {
        var rename: [String: String] = [:]
        for g in list {
            let target = chosen[g.key] ?? g.suggested
            for v in g.variants where v.name != target { rename[v.name] = target }
        }
        let edited = manager.library.tracks.compactMap { t -> MusicTrack? in
            var t = t
            var touched = false
            if let a = rename[t.artist] { t.artist = a; touched = true }
            if let a = rename[t.albumArtist] { t.albumArtist = a; touched = true }
            return touched ? t : nil
        }
        let saver = manager.saver, write = writeTags(manager, settings)
        Task { await saver.save(edited, writeFiles: write) }
    }
}

// MARK: - Clean up

private struct CleanupChange: Identifiable, Sendable {
    var id: UUID { track.id }
    var track: MusicTrack
    var updated: MusicTrack
}

private struct CleanupMode: View {
    let manager: LibraryManager
    var settings: AppSettings?
    @State private var titles = true
    @State private var albums = true
    @State private var names = true
    @State private var changes: [CleanupChange] = []
    @State private var excluded: Set<UUID> = []
    @State private var previewed = false
    @State private var localRules = CleanupRules()
    @Environment(\.skin) private var skin

    var body: some View {
        let rules = settings.map { $0.binding(\.cleanupRules) } ?? $localRules
        HStack(alignment: .top, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    CleanupRulesEditor(rules: rules)
                    SettingsCard(title: "Apply to") {
                        SettingsToggleRow(title: "Track titles", isOn: $titles, id: "library-cleanup-titles")
                        SettingsToggleRow(title: "Album titles", isOn: $albums, id: "library-cleanup-albums")
                        SettingsToggleRow(title: "Artist names", subtitle: "Spacing and quotes only.", isOn: $names, id: "library-cleanup-names")
                    }
                    PillButton(title: "Preview Changes", prominent: true, id: "library-cleanup-preview") { preview(rules.wrappedValue) }
                }
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4))
            }
            .clipped()
            .frame(width: 300)
            VStack(alignment: .leading, spacing: 8) {
                if !previewed {
                    ManagerNote(text: "No preview yet.", size: 11.5)
                } else if changes.isEmpty {
                    ManagerNote(text: "Everything already follows these rules.", size: 11.5)
                } else {
                    HStack {
                        Text("\(changes.count - excluded.count) of \(LibraryFormat.count(changes.count, "track")) will change").styledFont(SettingsType.font(11.5))
                        Spacer()
                        PillButton(title: "Apply", prominent: true, compact: true,
                                   enabled: !manager.saver.isSaving && excluded.count != changes.count, id: "library-cleanup-apply") { apply(rules.wrappedValue) }
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(changes) { change in changeRow(change) }
                        }
                    }
                    .clipped()
                    .border(skin.textPrimary.opacity(0.12), width: 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func changeRow(_ change: CleanupChange) -> some View {
        let on = !excluded.contains(change.id)
        return Button {
            if on { excluded.insert(change.id) } else { excluded.remove(change.id) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                (on ? skin.accent : Color.clear).frame(width: 10, height: 10)
                    .border(skin.textPrimary.opacity(0.4), width: 1)
                    .padding(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
                VStack(alignment: .leading, spacing: 2) {
                    diff(change.track.title, change.updated.title)
                    diff(change.track.album, change.updated.album)
                    diff(change.track.artist, change.updated.artist)
                    diff(change.track.albumArtist, change.updated.albumArtist)
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
            .opacity(on ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("library-cleanup-change")
        .polymerContextMenu { [.action(on ? "Leave Out" : "Include") { if on { excluded.insert(change.id) } else { excluded.remove(change.id) } }] }
    }

    @ViewBuilder
    private func diff(_ before: String, _ after: String) -> some View {
        if before != after {
            HStack(spacing: 6) {
                Text(before).foregroundStyle(skin.textTertiary).lineLimit(1)
                Text("→").foregroundStyle(skin.textTertiary)
                Text(after).foregroundStyle(skin.textPrimary).lineLimit(1)
            }
            .styledFont(SettingsType.font(11))
        }
    }

    private func preview(_ rules: CleanupRules) {
        changes = Self.changes(manager.library.tracks, rules, titles: titles, albums: albums, names: names)
        excluded = []
        previewed = true
    }

    static func changes(_ tracks: [MusicTrack], _ rules: CleanupRules, titles: Bool, albums: Bool, names: Bool) -> [CleanupChange] {
        tracks.compactMap { t in
            var u = t
            if titles { u.title = MetadataCleanup.title(t.title, rules) }
            if albums { u.album = MetadataCleanup.title(t.album, rules) }
            if names {
                u.artist = MetadataCleanup.name(t.artist, rules)
                u.albumArtist = MetadataCleanup.name(t.albumArtist, rules)
            }
            return u == t ? nil : CleanupChange(track: t, updated: u)
        }
    }

    private func apply(_ rules: CleanupRules) {
        let edited = changes.filter { !excluded.contains($0.id) }.map(\.updated)
        let saver = manager.saver, write = writeTags(manager, settings)
        Task {
            await saver.save(edited, writeFiles: write)
            preview(rules)
        }
    }
}

/// The cleanup rules, also used by the album editor's Clean Up tool.
struct CleanupRulesEditor: View {
    @Binding var rules: CleanupRules

    var body: some View {
        SettingsCard(title: "Rules") {
            Text("Capitalization").styledFont(SettingsType.font(12)).padding(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
            SettingsSegmented(options: ["title", "sentence", "keep"],
                              selection: Binding(get: { rules.caseStyle?.rawValue ?? "keep" }, set: { rules.caseStyle = CaseStyle(rawValue: $0) }),
                              label: { $0 == "title" ? "Title Case" : $0 == "sentence" ? "Sentence" : "Keep" }, id: "library-cleanup-case")
            Text("Featured artists").styledFont(SettingsType.font(12)).padding(EdgeInsets(top: 6, leading: 0, bottom: 2, trailing: 0))
            SettingsSegmented(options: FeatStyle.allCases, selection: $rules.feat, label: \.label, id: "library-cleanup-feat")
            SettingsRowDivider()
            SettingsToggleRow(title: "Tidy spacing", subtitle: "Trims and collapses spaces.", isOn: $rules.tidySpaces, id: "library-cleanup-tidy")
            SettingsToggleRow(title: "Straight quotes", subtitle: "’ “ ” → ' \"", isOn: $rules.straightQuotes, id: "library-cleanup-quotes")
            SettingsToggleRow(title: "Remove edition tags", subtitle: "(Remastered 2011), [Explicit], (Deluxe Edition)…", isOn: $rules.removeEditionTags,
                              id: "library-cleanup-editions")
        }
    }
}

// MARK: - Sources & saving

extension OnlineSource {
    var detail: String {
        switch self {
        case .appleMusic: "iTunes Search. Large covers (up to 3000 px), tracklists, genres."
        case .musicBrainz: "The open music encyclopedia, with the Cover Art Archive. Exact editions and originals."
        case .deezer: "Deezer's catalog. Covers up to 1000 px, tracklists."
        }
    }

    var hosts: String {
        switch self {
        case .appleMusic: "itunes.apple.com, is*-ssl.mzstatic.com"
        case .musicBrainz: "musicbrainz.org, coverartarchive.org"
        case .deezer: "api.deezer.com, cdn-images.dzcdn.net"
        }
    }
}

extension LyricsSource {
    var detail: String { self == .lrclib ? "Community lyrics database, including synced lyrics." : "Plain lyrics (no timing)." }
}

/// The phase 2 note under online controls: lookups need networking, which i2s doesn't do yet.
private let onlineLater = "Online lookups come in a later version; nothing leaves this Mac."

private struct SourcesMode: View {
    let manager: LibraryManager
    var settings: AppSettings?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard(title: "Online lookups") {
                SettingsToggleRow(title: "Allow online lookups", isOn: .constant(false), id: "library-sources-online").disabled(true).opacity(0.5)
                SettingsNote(text: "Requests go directly from this Mac to the sources below and include only the names you search for.")
                SettingsNote(text: onlineLater)
            }
            SettingsCard(title: "Sources, in order") {
                ForEach(OnlineSource.allCases) { source in
                    let index = (settings?.data.metadataSources ?? OnlineSource.allCases).firstIndex(of: source)
                    HStack(alignment: .top, spacing: 10) {
                        SettingsToggleSwitch(isOn: .constant(index != nil))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.label + (index.map { "  [\($0 + 1)]" } ?? "")).styledFont(SettingsType.font(12))
                            ManagerNote(text: source.detail, secondary: true)
                            ManagerNote(text: "contacts " + source.hosts, size: 10)
                        }
                        Spacer()
                    }
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .accessibilityIdentifier("library-source-\(source.rawValue)")
                }
            }
            .disabled(true)
            .opacity(0.5)
            SettingsCard(title: "Saving") {
                SettingsToggleRow(title: "Write changes into the files", subtitle: "FLAC, MP3, and M4A/ALAC files.",
                                  isOn: writeTagsBinding(manager, settings), id: "library-write-tags",
                                  reset: settings.map { s in { s.reset(\.writeTagsToFiles) } })
            }
        }
    }
}

// MARK: - Lyrics

private struct LyricsMode: View {
    let manager: LibraryManager
    var settings: AppSettings?
    @State private var coverage: (have: Int, synced: Int, checked: Int)?
    @Environment(\.skin) private var skin

    var body: some View {
        let tracks = manager.library.tracks
        let missing = coverage.map { $0.checked - $0.have } ?? 0
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard(title: "Coverage") {
                HStack(alignment: .bottom, spacing: 14) {
                    stat("\(coverage?.have ?? 0)", "with lyrics")
                    stat("\(coverage?.synced ?? 0)", "synced")
                    stat("\(missing)", "without", accent: missing > 0)
                    stat("\(tracks.count - (coverage?.checked ?? 0))", "not checked")
                    Spacer()
                    PillButton(title: "Check Again", compact: true, id: "library-lyrics-check") { check() }
                }
            }
            SettingsCard(title: "Find") {
                HStack(spacing: 10) {
                    PillButton(title: "Find Missing Lyrics", prominent: true, enabled: false, id: "library-lyrics-find") {}
                    ManagerNote(text: "\(missing + tracks.count - (coverage?.checked ?? 0)) tracks without lyrics.")
                }
                ManagerNote(text: "Online lookups are off (Sources & Saving).", accent: true)
            }
            if let settings {
                SettingsCard(title: "Saving") {
                    Text("Keep found lyrics as").styledFont(SettingsType.font(12)).padding(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
                    SettingsSegmented(options: LyricsSaveMode.allCases, selection: settings.binding(\.lyricsSaveMode), label: \.label,
                                      id: "library-lyrics-save-mode", reset: { settings.reset(\.lyricsSaveMode) })
                    SettingsRowDivider()
                    SettingsToggleRow(title: "Synced lyrics only", subtitle: "Plain lyrics are skipped.", isOn: settings.binding(\.lyricsSyncedOnly),
                                      id: "library-lyrics-synced-only", reset: { settings.reset(\.lyricsSyncedOnly) })
                    SettingsToggleRow(title: "Replace lyrics tracks already have", isOn: settings.binding(\.lyricsReplaceExisting),
                                      id: "library-lyrics-replace", reset: { settings.reset(\.lyricsReplaceExisting) })
                }
            }
            SettingsCard(title: "Sources, in order") {
                ForEach(LyricsSource.allCases) { source in
                    let index = (settings?.data.lyricsSources ?? LyricsSource.allCases).firstIndex(of: source)
                    HStack(alignment: .top, spacing: 10) {
                        SettingsToggleSwitch(isOn: .constant(index != nil))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.label + (index.map { "  [\($0 + 1)]" } ?? "")).styledFont(SettingsType.font(12))
                            ManagerNote(text: source.detail, secondary: true)
                        }
                        Spacer()
                    }
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                SettingsNote(text: onlineLater, top: 4)
            }
            .disabled(true)
        }
        .onChange(of: manager.library.tracksRevision, initial: true) { _, _ in check() }
    }

    private func stat(_ value: String, _ label: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).styledFont(SettingsType.font(16, bold: true)).foregroundStyle(accent ? skin.accent : skin.textPrimary)
            Text(label).styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
        }
        .accessibilityIdentifier("library-lyrics-" + settingsSlug(label))
    }

    /// Which tracks have lyrics: a `.lrc` beside the file, or lyrics in its tags (read off the main actor).
    private func check() {
        let paths = manager.library.tracks.map { ($0.path, LyricsStore.lrcPath(for: $0.path)) }, files = manager.library.files
        Task {
            coverage = await Task.detached { () -> (Int, Int, Int) in
                var have = 0, synced = 0
                for (path, lrc) in paths {
                    let raw = files.exists(lrc) ? (try? files.read(lrc)).map(Lyrics.decode) : LyricsStore.embedded(path, files: files)
                    guard let raw, !raw.trimmingSpaces.isEmpty else { continue }
                    have += 1
                    if Lyrics.read(raw).synced { synced += 1 }
                }
                return (have, synced, paths.count)
            }.value
        }
    }
}

/// A cover from the library's store at `size` points (CoverView without the fixture art), or a plain square.
struct ManagerCover: View {
    let library: MusicLibrary
    let key: String?
    let size: Double
    @Environment(\.skin) private var skin
    @Environment(\.displayScale) private var scale

    var body: some View {
        _ = library.coverVersion
        return Group {
            if let image = library.cover(key, pixels: Int(size * max(scale, 1))) {
                Image(image).resizable().frame(width: size, height: size)
            } else {
                skin.textPrimary.opacity(0.06).frame(width: size, height: size)
            }
        }
    }
}
