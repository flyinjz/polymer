// Headless screens of the Library window and the metadata sheets (references in
// Tests/Reference: library-window-*, sheets-sheet-get-info, sheets-sheet-duplicates) and the
// self-test that drives the window: every section draws, folders are added from the dialog,
// Get Info and the duplicate review open over the main window. Fixture libraries only.
import Polymer

enum LibraryManagerScreens {
    @MainActor static func fixture() -> LibraryManager {
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        return LibraryManager(library: library, dataFolder: nil)
    }

    /// Four generated songs in two folders, one paused, after a scan that found a file gone.
    @MainActor static func scanned() -> LibraryManager {
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        AppSelfTests.put(fs, folder: "/fixtures/Music", seconds: 0.3)
        try? fs.createDirectory("/fixtures/Live recordings")
        let manager = LibraryManager(library: lib, dataFolder: nil)
        manager.folders.addFolders(["/fixtures/Music", "/fixtures/Live recordings"])
        manager.folders.scanImmediately()
        try? fs.remove("/fixtures/Music/Band/First/2.wav")
        manager.folders.scanImmediately()
        if let last = manager.folders.folders.last { manager.folders.setIncluded(last.id, false) }
        return manager
    }

    @MainActor static func window(_ manager: LibraryManager, fonts: UIFonts, section: LibraryManagerSection = .overview) -> some View {
        WindowRoot(customize: CustomizeStore(), fonts: fonts) { LibraryManagerView(manager: manager, section: section) }
    }

    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        for section in LibraryManagerSection.allCases where section != .metadata {
            screens.register(name: "library-window-library-\(section.rawValue)", description: "Library window on \(section.title)",
                             defaultSize: LibraryManagerView.size) { window(fixture(), fonts: fonts, section: section) }
        }
        for mode in MetadataMode.allCases {
            let name = mode == .artists ? "artists" : mode == .cleanup ? "cleanup" : mode.rawValue
            screens.register(name: "library-window-library-metadata-\(name)", description: "Library → Metadata → \(mode.label)",
                             defaultSize: LibraryManagerView.size) {
                let m = fixture()
                m.show("metadata", metadataMode: mode.rawValue)
                return window(m, fonts: fonts, section: .metadata)
            }
        }
        for section in [LibraryManagerSection.overview, .folders, .missing] {
            screens.register(name: "library-window-scanned-\(section.rawValue)", description: "Library window on \(section.title): two scanned folders, one file missing",
                             defaultSize: LibraryManagerView.size) { window(scanned(), fonts: fonts, section: section) }
        }
        screens.register(name: "sheets-sheet-get-info", description: "Get Info over the main window", defaultSize: Size(width: 1240, height: 780)) {
            mainWindow(fonts) { $0.showInfo($0.library.tracks.first?.id) }
        }
        screens.register(name: "sheets-sheet-duplicates", description: "The duplicate review over the main window",
                         defaultSize: Size(width: 1240, height: 780)) {
            mainWindow(fonts) { $0.detectDuplicatesNow(filesExist: true) }
        }
    }

    /// The main window over a fixture library with two copies of one song; `setup` opens a sheet.
    @MainActor static func mainWindow(_ fonts: UIFonts, _ setup: (LibraryManager) -> Void) -> MainWindow {
        var fixtures = ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6)
        if let first = fixtures.first { fixtures.append(first) }
        let library = ScratchLibrary.musicLibrary(fixtures)
        let manager = LibraryManager(library: library, dataFolder: nil)
        LibraryManager.shared = manager
        setup(manager)
        return MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts)
    }

    @MainActor static func selfTests(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("library-window", description: "Every Library window section draws with ids; Add Folder adds and scans; Get Info and duplicates open") {
            run(fonts)
        }]
    }

    @MainActor static func run(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        AppSelfTests.put(fs, folder: "/scratch/Other", seconds: 0.3)
        let manager = LibraryManager(library: lib, dataFolder: nil)
        let tree = SettingsSelfTests.tree(window(manager, fonts: fonts), LibraryManagerView.size)
        let marks: [(LibraryManagerSection, String)] = [(.overview, "library-stat-tracks"), (.folders, "settings-library-add-folder"),
            (.metadata, "settings-library-metadata-mode"), (.missing, "library-missing-none"), (.scanning, "settings-library-scan-on-launch"),
            (.maintenance, "settings-library-maintenance-refresh")]
        for (section, id) in marks {
            p.expect(tree.click(id: "library-nav-\(section.rawValue)"), "rail row \(section.rawValue) cannot be clicked")
            tree.update()
            p.expect(tree.point(ofID: id) != nil, "\(section.rawValue): \(id) not drawn")
        }
        p.expect(tree.point(ofID: "library-close") != nil && tree.point(ofID: "library-status") != nil, "no close square or status")
        // Add Folder… asks for a folder and adds it.
        guard let dialogs = Platform.fileDialogs as? HeadlessFileDialogs else { return p.list + ["file dialogs are not headless"] }
        _ = tree.click(id: "library-nav-folders")
        tree.update()
        dialogs.respond(with: ["/scratch/Other"])
        p.expect(tree.click(id: "settings-library-add-folder"), "Add Folder… cannot be clicked")
        p.expect(manager.folders.folders.map(\.path) == ["/scratch/Other"], "folders: \(manager.folders.folders.map(\.path))")
        manager.folders.scanImmediately()
        tree.update()
        p.expect(lib.tracks.count == 4 && tree.point(ofID: "library-folder-Other") != nil, "folder row or scan: \(lib.tracks.count) tracks")
        // Scanning options edit the store.
        _ = tree.click(id: "library-nav-scanning")
        tree.update()
        p.expect(tree.click(id: "settings-library-detect-moves"), "Follow moved files cannot be clicked")
        p.expect(!manager.folders.options.detectMoves && !lib.detectMoves, "the switch did not reach the scans")
        // Metadata: the album list is built off the main actor; the editor's Save is there.
        _ = tree.click(id: "library-nav-metadata")
        tree.update()
        p.expect(tree.point(ofID: "settings-library-metadata-mode-0") != nil, "metadata modes not drawn")
        // Get Info and the duplicate review open over the main window.
        let info = SettingsSelfTests.tree(mainWindow(fonts) { $0.showInfo($0.library.tracks.first?.id) }, Size(width: 1240, height: 780))
        p.expect(info.point(ofID: "info-title") != nil && info.point(ofID: "info-lyrics") != nil, "Get Info not drawn")
        let dup = SettingsSelfTests.tree(mainWindow(fonts) { $0.detectDuplicatesNow(filesExist: true) }, Size(width: 1240, height: 780))
        p.expect(dup.point(ofID: "duplicates-row") != nil, "duplicate review not drawn")
        LibraryManager.shared = nil
        return p.list
    }
}
