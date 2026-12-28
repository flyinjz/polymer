// Ported from meimei macOS/Views/Library/LibraryManagerView.swift: the Library window (`AppWindows.library`,
// the title bar's library icon, the palette's "Library: folders and scanning", ⇧⌘L): where the music
// lives and how i2s keeps up with it. Overview, Folders, Metadata, Missing, Options, Maintenance;
// the status block (last scan, Scan) under the section rail. Every row has an id (`library-…`) and a
// right-click menu; the rail and the page are Customize elements (#libraryNav, #libraryPage).
// Lists are virtualised (LazyVStack) so a library with thousands of missing files stays cheap.
import Polymer

enum LibraryManagerSection: String, CaseIterable, Identifiable, Sendable {
    case overview, folders, metadata, missing, scanning, maintenance
    var id: String { rawValue }
    var title: String { self == .scanning ? "Options" : rawValue.capitalizedFirst }
    var icon: String {
        switch self {
        case .overview: "chart.bar"
        case .folders: "folder"
        case .metadata: "music.note.list"
        case .missing: "info.circle"
        case .scanning: "gearshape"
        case .maintenance: "slider.horizontal.3"
        }
    }
}

struct LibraryManagerView: View {
    static let size = Size(width: 900, height: 640)
    static let minSize = Size(width: 820, height: 560)
    let manager: LibraryManager
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    var settings: AppSettings? = nil
    @State private var section: LibraryManagerSection
    @State private var pendingRemoval: LibraryFolder?
    @Environment(\.skin) private var skin

    init(manager: LibraryManager, player: Player, browser: Browser, fonts: UIFonts, settings: AppSettings? = nil, section: LibraryManagerSection = .overview) {
        self.manager = manager
        self.player = player
        self.browser = browser
        self.fonts = fonts
        self.settings = settings
        _section = State(initialValue: section)
    }

    var body: some View {
        let folders = manager.folders
        let removal = Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
        let target = pendingRemoval
        return HStack(spacing: Corners.inset) {
            sidebar
                .frame(width: 196)
                .frame(maxHeight: .infinity)
                .frostedPane(skin, tint: 0.08)
                .element(.libraryNav)
            Group {
                if section == .metadata {
                    // Its own lists and editor scroll independently.
                    MetadataPage(manager: manager, settings: settings)
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: section == .overview ? 30 : 22) { page }
                            .padding(24)
                            .frame(maxWidth: section == .overview ? 1000 : 720, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .clipped()
                }
            }
            .frostedPane(skin, tint: 0.14)
            .element(.libraryPage)
        }
        .padding(EdgeInsets(top: TitleBand.height, leading: Corners.inset, bottom: Corners.inset, trailing: Corners.inset))
        .overlay(VStack(spacing: 0) {
            WindowDragArea {
                HStack(spacing: 12) {
                    if settings?.data.systemWindowFrame != true { WindowSquares(closeOnly: true, prefix: "library") }
                    Text("Library").styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
                    Spacer()
                }
                .padding(EdgeInsets(top: 0, leading: TitleBand.controlsLeading, bottom: 0, trailing: 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0, opacity: 0.0001))
            }
            .frame(height: TitleBand.height)
            .accessibilityIdentifier("library-drag")
            Spacer()
        })
        .onChange(of: manager.request, initial: true) { _, r in
            if let r, let s = LibraryManagerSection(rawValue: r.section) { section = s }
        }
        .polymerSheet(isPresented: removal, title: "Remove “\(target?.name ?? "")” from your library folders?",
                      subtitle: "The files on disk are never touched.", width: 460, buttons: [
                        SheetButton("Cancel", role: .cancel),
                        SheetButton("Keep Tracks") { if let target { folders.removeFolder(target.id, removingTracks: false) } },
                        SheetButton("Remove Tracks Too", role: .primary) { if let target { folders.removeFolder(target.id, removingTracks: true) } },
                      ]) {
            Text("Its \(LibraryFormat.count(target.map(folders.trackCount(in:)) ?? 0, "track")) can stay in the library (they just won't be scanned), or leave with the folder.")
                .styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
        }
        .environment(\.appSettings, settings)
        .environment(\.libraryManager, manager)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(LibraryManagerSection.allCases) { s in
                SettingsNavRow(icon: s.icon, title: s.title, isSelected: section == s, trailingText: trailing(for: s),
                               trailingIsOn: s == .missing && !manager.folders.missingIDs.isEmpty, id: "library-nav-\(s.rawValue)") { section = s }
                    .polymerContextMenu { [.action("Show \(s.title)") { section = s }] }
            }
            Spacer()
            StatusBlock(folders: manager.folders)
        }
        .padding(10)
    }

    private func trailing(for s: LibraryManagerSection) -> String? {
        switch s {
        case .folders: manager.folders.folders.isEmpty ? nil : "\(manager.folders.folders.count)"
        case .missing: manager.folders.missingIDs.isEmpty ? nil : "\(manager.folders.missingIDs.count)"
        default: nil
        }
    }

    @ViewBuilder
    private var page: some View {
        switch section {
        case .overview: OverviewPage(manager: manager, player: player, browser: browser, type: PanelType(fonts: fonts)) { section = $0 }
        case .folders: FoldersPage(folders: manager.folders) { pendingRemoval = $0 }
        case .metadata: EmptyView()
        case .missing: MissingPage(folders: manager.folders)
        case .scanning: OptionsPage(manager: manager, settings: settings)
        case .maintenance: MaintenancePage(manager: manager)
        }
    }
}

/// Opens the folder dialog and adds what was chosen (meimei AddFolderPanel).
@MainActor
enum AddFolderPanel {
    static func run(_ folders: LibraryFolders) {
        Platform.fileDialogs.openFolder(FileDialogOptions(title: "Add to Library")) { path in
            if let path { folders.addFolders([path]) }
        }
    }
}

/// The scan at the bottom of the rail: what it is doing or when it last ran, and Scan.
private struct StatusBlock: View {
    let folders: LibraryFolders
    @Environment(\.skin) private var skin

    var body: some View {
        let busy = folders.isScanning || folders.refreshing != nil
        VStack(alignment: .leading, spacing: 8) {
            Text(statusText).styledFont(SettingsType.font(11)).foregroundStyle(busy ? skin.textPrimary : skin.textTertiary).lineLimit(2)
                .accessibilityIdentifier("library-status")
            if busy { ManagerProgress(fraction: folders.refreshing.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0 }) }
            PillButton(title: "Scan Now", glyph: "arrow.counterclockwise", compact: true, enabled: !busy, id: "library-scan") { folders.scan() }
                .help("Look for new, changed, moved and missing files in every library folder")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 6, trailing: 10))
        .polymerContextMenu { [.action("Scan Now", enabled: !busy) { folders.scan() }] }
    }

    private var statusText: String {
        if let r = folders.refreshing { return r.total > 0 ? "Reading tags, \(r.done) of \(r.total)" : "Reading tags…" }
        if folders.isScanning { return folders.phaseLabel }
        return folders.lastReport == nil ? "Not scanned yet" : "Scanned " + LibraryFormat.ago(folders.lastReport?.finished)
    }
}

/// For a library with no folders yet: add some, or adopt the ones its tracks already come from.
struct FirstFoldersCard: View {
    let folders: LibraryFolders

    var body: some View {
        let suggestions = folders.suggestedFolders()
        SettingsCard(title: "Library folders") {
            ManagerNote(text: "Add the folders that contain your music.", size: 11.5, secondary: true)
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            HStack(spacing: 8) {
                PillButton(title: "Add Folder…", glyph: "folder.badge.plus", prominent: true, id: "library-add-folder") { AddFolderPanel.run(folders) }
                if !suggestions.isEmpty {
                    PillButton(title: suggestions.count == 1 ? "Use the folder your library already uses" : "Use the \(suggestions.count) folders your library already uses", id: "library-use-folders") {
                        folders.addFolders(suggestions)
                    }
                    .help(suggestions.joined(separator: "\n"))
                }
            }
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
        }
    }
}

// MARK: - Folders

private struct FoldersPage: View {
    let folders: LibraryFolders
    var onRemove: (LibraryFolder) -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .center) {
            ManagerHeader(title: "Folders", subtitle: "Where your music lives on this computer.")
            if !folders.folders.isEmpty {
                PillButton(title: "Add Folder…", glyph: "folder.badge.plus", prominent: true, id: "library-add-folder") { AddFolderPanel.run(folders) }
            }
        }
        if folders.folders.isEmpty {
            FirstFoldersCard(folders: folders)
        } else {
            let counts = folders.folderCounts()
            SettingsCard {
                ForEach(folders.folders) { folder in
                    FolderRow(folder: folder, tracks: counts[folder.id] ?? 0, folders: folders) { onRemove(folder) }
                    if folder.id != folders.folders.last?.id { SettingsRowDivider() }
                }
            }
            let suggestions = folders.suggestedFolders()
            if !suggestions.isEmpty {
                let outside = folders.library.tracks.filter { t in !folders.folders.contains { $0.contains(t.path) } }.count
                SettingsCard(title: "Outside your folders") {
                    ManagerNote(text: "\(LibraryFormat.count(outside, "track")) are outside your library folders.", size: 11)
                    PillButton(title: "Add their \(LibraryFormat.count(suggestions.count, "folder"))", compact: true, id: "library-add-outside") {
                        folders.addFolders(suggestions)
                    }
                    .help(suggestions.joined(separator: "\n"))
                }
            }
        }
    }
}

private struct FolderRow: View {
    let folder: LibraryFolder
    let tracks: Int
    let folders: LibraryFolders
    var onRemove: () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        let offline = folders.offlineFolderIDs.contains(folder.id)
        let watching = folder.watched && folders.options.watchFolders
        let canScan = !folders.isScanning && !offline && folder.included
        HStack(spacing: 12) {
            Text(Glyph.role("folder")).font(SettingsType.icon(16)).foregroundStyle(offline ? skin.textTertiary : skin.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(folder.name).styledFont(SettingsType.font(12.5, bold: true)).lineLimit(1)
                    if offline { ManagerTag(text: "offline", accent: true, size: 10.5) }
                    if !folder.included { ManagerTag(text: "paused", size: 10.5) }
                }
                Text(folder.path).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1).truncationMode(.middle)
                ManagerNote(text: "\(LibraryFormat.count(tracks, "track")) · \(LibraryFormat.bytes(folders.bytes(in: folder))) · scanned \(LibraryFormat.ago(folder.lastScanned))",
                            secondary: true)
            }
            Spacer(minLength: 8)
            icon("dot.radiowaves.up.forward", folder.watched ? "Watching for changes (click to stop)" : "Not watched (click to watch for changes)",
                 "watch", active: watching) { folders.setWatched(folder.id, !folder.watched) }
            icon("arrow.counterclockwise", "Scan this folder", "scan", enabled: canScan) { folders.scan(only: [folder.path]) }
            Text(Glyph.role("ellipsis")).font(SettingsType.icon(13)).foregroundStyle(skin.textSecondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
                .popupMenu { PolymerMenuPanel(menu(offline: offline, canScan: canScan), width: 210) }
                .help("More")
                .accessibilityIdentifier("library-folder-\(folder.name)-more")
        }
        .padding(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0))
        .opacity(folder.included ? 1 : 0.7)
        .accessibilityIdentifier("library-folder-\(folder.name)")
        .polymerContextMenu { menu(offline: offline, canScan: canScan) }
    }

    private func menu(offline: Bool, canScan: Bool) -> [MenuEntry] {
        [
            .action("Scan This Folder", icon: "arrow.counterclockwise", enabled: canScan) { folders.scan(only: [folder.path]) },
            .action(folder.included ? "Pause" : "Resume", icon: folder.included ? "pause.fill" : "play.fill") { folders.setIncluded(folder.id, !folder.included) },
            .action("Watch for Changes", icon: "dot.radiowaves.up.forward", checked: folder.watched) { folders.setWatched(folder.id, !folder.watched) },
            AppActions.reveal(path: offline ? nil : folder.path),
            .divider,
            .action("Remove Folder…", icon: "trash", destructive: true) { onRemove() },
        ]
    }

    private func icon(_ glyph: String, _ help: String, _ id: String, active: Bool = false, enabled: Bool = true,
                      action: @escaping @MainActor () -> Void) -> some View {
        Button { if enabled { action() } } label: {
            Text(Glyph.role(glyph)).font(SettingsType.icon(12)).foregroundStyle(active ? skin.accent : skin.textSecondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityIdentifier("library-folder-\(folder.name)-\(id)")
    }
}

// MARK: - Missing

private struct MissingPage: View {
    let folders: LibraryFolders
    @State private var note: String?
    @Environment(\.skin) private var skin

    var body: some View {
        let missing = folders.missingTracks
        HStack(alignment: .center) {
            ManagerHeader(title: "Missing", subtitle: "Songs whose files moved or were deleted.")
            if !missing.isEmpty {
                PillButton(title: "Remove All from Library", glyph: "trash", id: "library-missing-remove-all") {
                    folders.removeMissing(Set(missing.map(\.id)))
                }
            }
        }
        if let note { ManagerNote(text: note, size: 11, accent: true) }
        if missing.isEmpty {
            SettingsCard {
                ManagerNote(text: folders.lastReport == nil ? "Nothing checked yet. Scan to find files that moved or were deleted."
                            : "Every track's file is where it should be.", size: 11.5)
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .accessibilityIdentifier("library-missing-none")
            }
        } else {
            ManagerNote(text: "Locating a file also relinks missing files from the same folder.", size: 11)
            SettingsCard { LazyVStack(spacing: 0) {
                ForEach(missing) { track in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).styledFont(SettingsType.font(12)).lineLimit(1)
                            ManagerNote(text: "\(track.artist) · \(track.album)", secondary: true).lineLimit(1)
                            Text(track.path).styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        PillButton(title: "Locate…", compact: true, id: "library-missing-locate") { locate(track) }
                        Button { folders.removeMissing([track.id]) } label: {
                            Text(Glyph.role("trash")).font(SettingsType.icon(11)).foregroundStyle(skin.textSecondary).frame(width: 22, height: 22)
                        }
                        .help("Remove from library")
                    }
                    .padding(EdgeInsets(top: 7, leading: 0, bottom: 7, trailing: 0))
                    .accessibilityIdentifier("library-missing-row")
                    .polymerContextMenu { [.action("Locate…") { locate(track) },
                                           .action("Remove from Library", destructive: true) { folders.removeMissing([track.id]) }] }
                    if track.id != missing.last?.id { SettingsRowDivider() }
                }
            } }
        }
        if let scan = folders.library.lastScan, !scan.unreadable.isEmpty || !scan.skipped.isEmpty {
            SettingsCard(title: "Unreadable") {
                if !scan.skipped.isEmpty {
                    ManagerNote(text: "Not playable yet: " + scan.skipped.sorted { $0.key < $1.key }.map { ".\($0.key) \($0.value)" }.joined(separator: ", "), size: 11)
                }
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(scan.unreadable, id: \.self) { path in
                        Text(path).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1).truncationMode(.middle)
                            .polymerContextMenu { [.action("Show in Finder") { Platform.workspace.reveal(path) }] }
                    }
                }
            }
            .accessibilityIdentifier("library-unreadable")
        }
    }

    private func locate(_ track: MusicTrack) {
        let folders = folders
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Where is “\(track.title)” now? (\(Path.fileName(track.path)))",
                                                         directory: Path.parent(track.path),
                                                         filters: [FileTypeFilter("Audio", extensions: ScanOptions.audioExtensions.sorted())])) { paths in
            guard let path = paths.first else { return }
            let n = folders.locate(track.id, at: path)
            note = n > 1 ? "Relinked \(n) tracks" : "Relinked"
        }
    }
}

// MARK: - Options

private struct OptionsPage: View {
    let manager: LibraryManager
    var settings: AppSettings?
    private var folders: LibraryFolders { manager.folders }
    @State private var newIgnored = ""
    @Environment(\.skin) private var skin

    var body: some View {
        let f = folders
        func bind<T>(_ key: WritableKeyPath<ScanOptions, T>) -> Binding<T> {
            Binding(get: { f.options[keyPath: key] }, set: { f.options[keyPath: key] = $0 })
        }
        func reset<T>(_ key: WritableKeyPath<ScanOptions, T>) -> @MainActor () -> Void { { f.options[keyPath: key] = ScanOptions()[keyPath: key] } }
        return VStack(alignment: .leading, spacing: 22) {
            ManagerHeader(title: "Options", subtitle: "How i2s keeps up with your files.")
            SettingsCard(title: "Scanning") {
                SettingsToggleRow(title: "Scan when i2s opens", isOn: bind(\.scanOnLaunch), id: "library-scan-on-launch", reset: reset(\.scanOnLaunch))
                SettingsRowDivider()
                SettingsToggleRow(title: "Watch folders for changes", isOn: bind(\.watchFolders), id: "library-watch", reset: reset(\.watchFolders))
            }
            SettingsCard(title: "Changes") {
                SettingsToggleRow(title: "Re-read files that changed", isOn: bind(\.refreshChangedFiles), id: "library-refresh-changed",
                                  reset: reset(\.refreshChangedFiles))
                SettingsRowDivider()
                SettingsToggleRow(title: "Follow moved files", subtitle: "Matches files by name and size.", isOn: bind(\.detectMoves),
                                  id: "library-detect-moves", reset: reset(\.detectMoves))
                SettingsRowDivider()
                Text("Missing files").styledFont(SettingsType.font(12)).padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                SettingsSegmented(options: MissingFilePolicy.allCases, selection: bind(\.missingPolicy), label: \.label, id: "library-missing-policy",
                                  reset: reset(\.missingPolicy))
                SettingsNote(text: "Folders on disconnected drives are skipped.", top: 4)
            }
            SettingsCard(title: "Edits") {
                SettingsToggleRow(title: "Write changes into the files", subtitle: "Tags and covers you edit are saved in FLAC, MP3, M4A and ALAC files too, not only in the library.",
                                  isOn: writeTagsBinding(manager, settings), id: "library-write-tags",
                                  reset: settings.map { s in { s.reset(\.writeTagsToFiles) } })
            }
            SettingsCard(title: "File types") {
                let all = ScanOptions.audioExtensions.sorted()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), alignment: .leading, spacing: 6) {
                    ForEach(all, id: \.self) { ext in
                        let on = f.options.formats.contains(ext)
                        PillButton(title: ext, isActive: on, compact: true, id: "library-format-\(ext)") {
                            if on { f.options.formats.remove(ext) } else { f.options.formats.insert(ext) }
                        }
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .settingsMenu(reset(\.formats))
            }
            SettingsCard(title: "Skip folders named") {
                if !f.options.ignoredFolderNames.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(f.options.ignoredFolderNames, id: \.self) { name in
                            HStack {
                                Text(name).styledFont(SettingsType.font(12))
                                Spacer()
                                Button { f.options.ignoredFolderNames.removeAll { $0 == name } } label: {
                                    Text(Glyph.role("window.close")).font(SettingsType.icon(10)).foregroundStyle(skin.textSecondary).frame(width: 20, height: 20)
                                }
                                .help("Stop skipping")
                            }
                            .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .polymerContextMenu { [.action("Stop Skipping") { f.options.ignoredFolderNames.removeAll { $0 == name } }] }
                        }
                    }
                }
                HStack(spacing: 6) {
                    DialogTextField(placeholder: "e.g. Samples, Stems, Voice Memos", text: $newIgnored)
                        .accessibilityIdentifier("library-skip-field")
                    DialogButton(title: "Add", enabled: !newIgnored.trimmingSpaces.isEmpty, action: addIgnored)
                        .accessibilityIdentifier("library-skip-add")
                }
                SettingsNote(text: "Matches folder names anywhere in a path, ignoring case.", top: 2)
            }
        }
    }

    private func addIgnored() {
        let name = newIgnored.trimmingSpaces
        guard !name.isEmpty, !folders.options.ignoredFolderNames.contains(where: { $0.lowercased() == name.lowercased() }) else { return }
        folders.options.ignoredFolderNames.append(name)
        newIgnored = ""
    }
}

// MARK: - Maintenance

private struct MaintenancePage: View {
    let manager: LibraryManager
    @State private var note: String?
    @State private var artworkBytes = 0
    @Environment(\.skin) private var skin

    var body: some View {
        let folders = manager.folders, library = manager.library
        ManagerHeader(title: "Maintenance", subtitle: "Reading tags again, duplicates, covers and backups.")
        SettingsCard(title: "Songs") {
            row("Read all tags again", "Reads every track's tags, artwork, and technical details from its file again. Plays, likes, and dates added stay.") {
                PillButton(title: folders.refreshing != nil ? "Reading…" : "Read", compact: true,
                           enabled: folders.refreshing == nil && !library.tracks.isEmpty, id: "library-maintenance-refresh") {
                    Task {
                        let n = await folders.refreshFromFiles(Set(library.tracks.map(\.id)))
                        note = "Read \(LibraryFormat.count(n, "track"))"
                    }
                }
            }
            SettingsRowDivider()
            row("Find duplicates", "Looks for the same song or album imported more than once. The review opens in the main window.") {
                PillButton(title: "Find", compact: true, id: "library-maintenance-duplicates") { manager.detectDuplicates() }
            }
        }
        SettingsCard(title: "Artwork") {
            row("Cover cache", artworkBytes == 0 ? "No covers stored yet." : "\(LibraryFormat.bytes(artworkBytes)) of covers extracted from your files.") {
                PillButton(title: "Remove Unused", compact: true, id: "library-maintenance-prune") {
                    let used = Set(library.tracks.compactMap(\.coverKey)), artwork = library.artwork
                    Task {
                        await Task.detached { artwork.prune(keeping: used) }.value
                        measure()
                    }
                    note = "Unused covers removed"
                }
            }
        }
        SettingsCard(title: "Library data") {
            row("Where it lives", library.dataFolder) {
                PillButton(title: "Show", compact: true, id: "library-maintenance-show") { Platform.workspace.reveal(library.dataFolder) }
            }
            SettingsRowDivider()
            row("Back up", "Saves a copy of the library (tracks, playlists, plays, likes) and its folder settings.") {
                PillButton(title: "Export…", compact: true, id: "library-maintenance-export") { exportBackup() }
            }
        }
        if let note { ManagerNote(text: note, size: 11, accent: true) }
        Color.clear.frame(height: 0).onChange(of: 0, initial: true) { _, _ in measure() }
    }

    private func row<Trailing: View>(_ title: String, _ detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).styledFont(SettingsType.font(12))
                ManagerNote(text: detail).lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        .accessibilityIdentifier("library-maintenance-" + settingsSlug(title))
        .polymerContextMenu { [.action("Copy “\(detail)”") { Platform.clipboard.setString(detail) }] }
    }

    private func measure() {
        let artwork = manager.library.artwork, files = manager.library.files
        Task {
            artworkBytes = await Task.detached {
                ((try? files.list(artwork.folder)) ?? []).reduce(0) { $0 + ((try? files.info(Path.join(artwork.folder, $1)))?.size ?? 0) }
            }.value
        }
    }

    private func exportBackup() {
        let library = manager.library
        let stamp = String(Date(timeIntervalSince1970: Platform.clock.wallTime).description.prefix(10))
        Platform.fileDialogs.saveFile(FileDialogOptions(title: "Choose where to save the backup folder.", suggestedName: "i2s Library \(stamp)")) { path in
            guard let path else { return }
            let files = library.files
            do {
                try files.createDirectory(path)
                for name in ["library.json", LibraryFolders.fileName] {
                    let source = Path.join(library.dataFolder, name)
                    guard files.exists(source) else { continue }
                    try files.copy(source, to: Path.join(path, name))
                }
                note = "Backed up to \(Path.fileName(path))"
            } catch {
                note = "Couldn't back up: \(error)"
            }
        }
    }
}
