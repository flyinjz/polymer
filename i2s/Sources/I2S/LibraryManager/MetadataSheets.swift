// The main window's metadata sheets: Get Info (meimei MetadataEditorView: tags, cover, lyrics,
// "Also write tags to the file") and the duplicate review (meimei DuplicateReviewView). One sheet
// modifier for both (`.metadataSheets(manager:settings:)` on the window root). Find Online for covers
// and lyrics is phase 2: shown disabled with meimei's words. meimei's CoverSearchSheet and
// AlbumMatchSheet (MetadataSheets.swift) are online only and come with phase 2.
import Polymer

/// What Get Info edits, kept while the sheet is up so its Save button can read it.
@MainActor
@Observable
final class GetInfoDraft {
    let trackID: UUID
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var genre: String
    var composer: String
    var year: String
    var trackNumber: String
    var discNumber: String
    var lyrics: String
    let originalLyrics: String
    var newArtwork: [UInt8]?
    var status = ""
    /// An online lookup is under way.
    var searching = false
    var writeToFile: Bool

    init(track: MusicTrack, files: any FileSystem) {
        trackID = track.id
        title = track.title
        artist = track.artist
        album = track.album
        albumArtist = track.albumArtist
        genre = track.genre
        composer = track.composer ?? ""
        year = track.year.map(String.init) ?? ""
        trackNumber = track.trackNumber.map(String.init) ?? ""
        discNumber = track.discNumber.map(String.init) ?? ""
        let lrc = LyricsStore.lrcPath(for: track.path)
        originalLyrics = (try? files.read(lrc)).map(Lyrics.decode) ?? ""
        lyrics = originalLyrics
        writeToFile = MetadataSaver.canWrite(track)
    }

    /// `base` with the fields as typed (meimei MetadataEditorView.edited).
    func edited(_ base: MusicTrack) -> MusicTrack {
        var t = base
        func clean(_ s: String) -> String { s.trimmingSpaces }
        t.title = clean(title).isEmpty ? base.title : clean(title)
        t.artist = clean(artist)
        t.album = clean(album)
        t.albumArtist = clean(albumArtist).isEmpty ? t.artist : clean(albumArtist)
        t.genre = clean(genre).isEmpty ? "Unknown" : clean(genre)
        t.composer = clean(composer)
        t.year = Int(clean(year))
        t.trackNumber = Int(clean(trackNumber))
        t.discNumber = Int(clean(discNumber))
        return t
    }
}

extension LibraryManager {
    /// Get Info's Save: the library at once, the album's cover when replaced, lyrics beside the
    /// file (`.lrc`), then the file's tags off the main actor when asked.
    func saveInfo(_ draft: GetInfoDraft) {
        guard let original = library.track(id: draft.trackID) else { return }
        let updated = draft.edited(original)
        var others: [MusicTrack] = []
        if draft.newArtwork != nil {
            // The new cover applies to every track on this album.
            others = library.tracks(inAlbum: original.albumKey).filter { $0.id != original.id }
        }
        if draft.lyrics != draft.originalLyrics {
            let lrc = LyricsStore.lrcPath(for: updated.path)
            if draft.lyrics.isEmpty { try? library.files.remove(lrc) } else { try? library.files.writeAtomically(Array(draft.lyrics.utf8), to: lrc) }
        }
        let write = draft.writeToFile && MetadataSaver.canWrite(updated)
        let saver = saver, cover = draft.newArtwork
        Task {
            await saver.save([updated], cover: cover, writeFiles: write)
            if !others.isEmpty { await saver.save(others, cover: cover, writeFiles: false) }
        }
    }
}

extension View {
    /// Get Info and the duplicate review over this view; apply to the window's root.
    func metadataSheets(manager: LibraryManager?, settings: AppSettings? = nil) -> some View {
        MetadataSheetHost(manager: manager, settings: settings, content: self)
    }
}

private struct MetadataSheetHost<Content: View>: View {
    let manager: LibraryManager?
    let settings: AppSettings?
    let content: Content

    var body: some View {
        if let manager {
            let info = manager.getInfo
            let duplicates = manager.showingDuplicates && !manager.pendingDuplicates.isEmpty
            let infoShown = Binding(get: { manager.getInfo != nil }, set: { if !$0 { manager.getInfo = nil } })
            let dupShown = Binding(get: { manager.showingDuplicates && !manager.pendingDuplicates.isEmpty },
                                   set: { if !$0 { manager.showingDuplicates = false } })
            let track = info.flatMap { manager.library.track(id: $0.trackID) }
            let groups = manager.pendingDuplicates.count
            let copies = manager.pendingDuplicates.reduce(0) { $0 + $1.tracks.count }
            content
                .polymerSheet(isPresented: infoShown, title: track?.title ?? "Get Info",
                              subtitle: track.map { "\($0.format) · \($0.qualitySummary) · \(Format.clock(Int($0.duration))) · \($0.plays) plays" },
                              width: 660, status: info?.status.isEmpty == false ? info?.status : nil, buttons: [
                                SheetButton("Cancel", role: .cancel),
                                SheetButton("Save", role: .primary) { if let info { manager.saveInfo(info) } },
                              ]) {
                    if let info, let track { GetInfoForm(manager: manager, draft: info, track: track, settings: settings).element(.getInfoSheet) }
                }
                .polymerSheet(isPresented: dupShown, title: "The same music is in your library more than once",
                              subtitle: "\(groups) song\(groups == 1 ? "" : "s") or album\(groups == 1 ? "" : "s") with extra copies · \(copies) files in all",
                              width: 620, buttons: [
                                SheetButton("Keep Every Copy") { manager.dismissDuplicatesKeepingAll() },
                                SheetButton("Ask Later", role: .cancel) { manager.deferDuplicates() },
                                SheetButton("Keep Ticked, Remove Rest", role: .primary, isEnabled: !manager.duplicateKeep.isEmpty) {
                                    manager.resolveDuplicates(keeping: manager.duplicateKeep)
                                },
                              ]) {
                    if duplicates { DuplicateReviewView(manager: manager).element(.duplicatesSheet) }
                }
                .font(DialogType.font(12.5))
        } else {
            content
        }
    }
}

// MARK: - Get Info

private struct GetInfoForm: View {
    let manager: LibraryManager
    @Bindable var draft: GetInfoDraft
    let track: MusicTrack
    let settings: AppSettings?
    @Environment(\.skin) private var skin

    var body: some View {
        let canWrite = MetadataSaver.canWrite(track)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 20) {
                artworkColumn
                fieldsColumn
            }
            Hairline(color: skin.hairline)
            HStack(spacing: 10) {
                SettingsToggleSwitch(isOn: canWrite ? $draft.writeToFile : .constant(false))
                    .opacity(canWrite ? 1 : 0.4)
                    .accessibilityIdentifier("info-write-tags")
                Text(canWrite ? "Also write tags to the file" : "Tags for this format are saved to the library only")
                    .styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
                Spacer()
            }
        }
    }

    private var online: Bool { settings?.data.onlineLookups ?? true }

    private func findCover() {
        let draft = draft, track = track
        draft.searching = true
        Task {
            let bytes = await OnlineLookup.fetchCover(artist: track.displayArtist, album: track.album, title: track.title)
            draft.searching = false
            if let bytes { draft.newArtwork = bytes }
            draft.status = bytes == nil ? "No cover found online" : ""
        }
    }

    private func findLyrics() {
        let draft = draft, track = track
        draft.searching = true
        Task {
            let found = await OnlineLookup.fetchLyrics(title: track.title, artist: track.artist, album: track.album, duration: track.duration)
            draft.searching = false
            if let found { draft.lyrics = found.text }
            draft.status = found == nil ? "No lyrics found online" : ""
        }
    }

    private var artworkColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                if let bytes = draft.newArtwork, let image = try? RenderImage.decodeImage(bytes) {
                    Image(RenderImage(image.thumbnail(maxPixel: 380))).resizable()
                } else {
                    ManagerCover(library: manager.library, key: track.coverKey, size: 190)
                }
            }
            .frame(width: 190, height: 190)
            .clipped()
            .ring(skin.hairline, width: 1)
            .help("Drop an image to replace the cover")
            HStack(spacing: 6) {
                PillButton(title: "Choose…", glyph: "photo", compact: true, id: "info-cover-choose") { pickArtwork() }
                PillButton(title: "Find Online", glyph: "magnifyingglass", compact: true, enabled: online && !draft.searching, id: "info-cover-online") { findCover() }
                    .help(online ? "Looks in the iTunes Store" : "Online lookups are off in Settings, General")
            }
            if draft.newArtwork != nil { ManagerNote(text: "The new cover applies to every track on this album.", size: 10) }
            Text(track.path).styledFont(SettingsType.font(9.5)).foregroundStyle(skin.textTertiary).lineLimit(3).truncationMode(.middle)
                .help("Right-click to show in Finder")
                .polymerContextMenu { [.action("Show in Finder") { Platform.workspace.reveal(track.path) },
                                       .action("Copy Path") { Platform.clipboard.setString(track.path) }] }
        }
        .frame(width: 190)
    }

    private var fieldsColumn: some View {
        VStack(spacing: 8) {
            field("Title", $draft.title, "title")
            HStack(spacing: 8) {
                field("Artist", $draft.artist, "artist")
                field("Album Artist", $draft.albumArtist, "album-artist")
            }
            field("Album", $draft.album, "album")
            HStack(spacing: 8) {
                field("Genre", $draft.genre, "genre")
                field("Composer", $draft.composer, "composer")
            }
            HStack(spacing: 8) {
                field("Year", $draft.year, "year").frame(width: 80)
                field("Track", $draft.trackNumber, "track").frame(width: 64)
                field("Disc", $draft.discNumber, "disc").frame(width: 64)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    label("Lyrics")
                    Spacer()
                    Button { findLyrics() } label: {
                        Text(draft.searching ? "Searching…" : "Find Online").styledFont(SettingsType.font(10.5, bold: true)).foregroundStyle(skin.accent)
                    }
                        .disabled(!online || draft.searching)
                        .opacity(online && !draft.searching ? 1 : 0.4)
                        .help(online ? "Looks on LRCLIB and lyrics.ovh" : "Online lookups are off in Settings, General")
                        .accessibilityIdentifier("info-lyrics-online")
                }
                TextEditor(text: $draft.lyrics)
                    .styledFont(SettingsType.font(11))
                    .foregroundStyle(skin.textPrimary)
                    .padding(6)
                    .frame(height: 120)
                    .box(skin.textPrimary.opacity(0.04), line: skin.hairline)
                    .accessibilityIdentifier("info-lyrics")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(_ text: String) -> some View {
        Text(text).styledFont(SettingsType.font(9, bold: true)).foregroundStyle(skin.textTertiary)
    }

    private func field(_ name: String, _ text: Binding<String>, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            label(name)
            DialogTextField(text: text).accessibilityIdentifier("info-" + id)
        }
        .polymerContextMenu { [.action("Clear", enabled: !text.wrappedValue.isEmpty) { text.wrappedValue = "" }] }
    }

    private func pickArtwork() {
        let files = manager.library.files, draft = draft
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Choose a cover", filters: [FileTypeFilter("Images", extensions: ["jpg", "jpeg", "png"])])) { paths in
            guard let path = paths.first, let bytes = try? files.read(path) else { return }
            if (try? RenderImage.decodeImage(bytes)) != nil { draft.newArtwork = bytes; draft.status = "" } else { draft.status = "That image couldn't be read." }
        }
    }
}

// MARK: - Duplicates

private struct DuplicateReviewView: View {
    let manager: LibraryManager
    @Environment(\.skin) private var skin

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tick the copies to keep. The rest leave the library; no files are deleted.")
                    .styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(manager.pendingDuplicates) { group in groupCard(group) }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4))
        }
        .clipped()
        .frame(height: 400)
    }

    private func groupCard(_ group: DuplicateGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(group.kind == .albums ? "Album" : "Track").styledFont(SettingsType.font(9, bold: true)).foregroundStyle(skin.textTertiary)
                Text(group.title).styledFont(SettingsType.font(12.5, bold: true)).foregroundStyle(skin.textPrimary).lineLimit(1)
                Spacer()
                Text(group.subtitle).styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
            }
            .padding(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12))
            .background(skin.textPrimary.opacity(0.03))
            ForEach(Array(group.tracks.enumerated()), id: \.element.id) { index, track in
                if index > 0 { Hairline(color: skin.hairline) }
                row(track, in: group)
            }
        }
        .clipped()
        .ring(skin.hairline, width: 1)
        .accessibilityIdentifier("duplicates-group")
    }

    private func row(_ track: MusicTrack, in group: DuplicateGroup) -> some View {
        let selected = manager.duplicateKeep.contains(track.id)
        return Button { toggle(track.id, in: group) } label: {
            HStack(spacing: 10) {
                Text(Glyph.role(selected ? "checkmark.circle.fill" : "circle")).font(SettingsType.icon(14))
                    .foregroundStyle(selected ? skin.accent : skin.textTertiary)
                ManagerCover(library: manager.library, key: track.coverKey, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).styledFont(SettingsType.font(12.5)).foregroundStyle(skin.textPrimary).lineLimit(1)
                    Text("\(Path.fileName(Path.parent(track.path)))/\(Path.fileName(track.path))").styledFont(SettingsType.font(10.5))
                        .foregroundStyle(skin.textTertiary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(track.format).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textSecondary)
                    Text(Format.clock(Int(track.duration))).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
                }
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            .box(selected ? skin.hover.opacity(0.55) : Color.clear)
            .padding(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("duplicates-row")
        .polymerContextMenu { [.action(selected ? "Don't Keep" : "Keep") { toggle(track.id, in: group) },
                               .action("Show in Finder") { Platform.workspace.reveal(track.path) }] }
    }

    /// A group always keeps at least one ticked copy.
    private func toggle(_ id: UUID, in group: DuplicateGroup) {
        if manager.duplicateKeep.contains(id) {
            if group.tracks.contains(where: { $0.id != id && manager.duplicateKeep.contains($0.id) }) { manager.duplicateKeep.remove(id) }
        } else {
            manager.duplicateKeep.insert(id)
        }
    }
}
