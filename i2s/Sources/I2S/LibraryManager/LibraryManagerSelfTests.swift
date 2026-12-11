// Self-tests of wave 6 (library management): metadata cleanup tools (meimei
// CoreChecks.metadataTools), tag writing round trips on generated files, duplicates,
// library folders and multi-track edits. Everything runs in memory or on scratch
// bytes: no real library or folder is read or written.
import Polymer

enum LibraryManagerSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("metadata-tools", description: "Title case, feat. and edition cleanup, artist spellings (meimei metadataTools checks)") { tools() },
            AppSelfTest("tag-write", description: "Tags written to generated FLAC, MP3 and ALAC: read back, unknown frames kept, cover replaced, audio unchanged") { tagWrite() },
            AppSelfTest("library-folders", description: "Add, scan, pause, remove folders; missing files kept, relinked, removed; moves followed; skipped names") { folders() },
            AppSelfTest("duplicates-detect", description: "Duplicate songs found among live files; stale copies replaced; review keeps the ticked copy") { duplicates() },
            AppSelfTest("edit-multiple", description: "An album edited at once: numbering, cleanup and cover saved to the library and every file") { editMultiple() },
        ] + LibraryManagerScreens.selfTests(fonts: fonts)
    }

    typealias Problems = MusicSelfTests.Problems

    static func tools() -> [String] {
        var p = Problems()
        let cases: [(String, CaseStyle, String)] = [
            ("the dark side of the moon", .title, "The Dark Side of the Moon"),
            ("HELLO FROM THE OTHER SIDE", .title, "Hello From the Other Side"),
            ("dj shadow - midnight in a perfect world", .title, "DJ Shadow - Midnight in a Perfect World"),
            ("my iPhone song", .title, "My iPhone Song"),
            ("track (remix)", .title, "Track (Remix)"),
            ("rock 'n' roll is here to stay", .title, "Rock 'n' Roll Is Here to Stay"),
            ("songs of the year 2023", .title, "Songs of the Year 2023"),
            ("rocky ii theme", .title, "Rocky II Theme"),
            ("self-titled love", .title, "Self-Titled Love"),
            ("what is it for", .title, "What Is It For"),
            ("Hello World (Remix)", .sentence, "Hello world (Remix)"),
            ("I KNOW WHAT I'M DOING", .sentence, "I know what I'm doing"),
        ]
        for (input, style, expected) in cases {
            let got = TitleCaser.apply(input, style: style)
            p.expect(got == expected, "\(style.label): \"\(input)\" → \"\(got)\"")
        }
        var rules = CleanupRules()
        p.expect(MetadataCleanup.title("Song  ft Drake", rules) == "Song (feat. Drake)", "feat. tidied: \(MetadataCleanup.title("Song  ft Drake", rules))")
        p.expect(MetadataCleanup.title("Song [Featuring The Weeknd]", rules) == "Song (feat. The Weeknd)",
                 "featuring in brackets: \(MetadataCleanup.title("Song [Featuring The Weeknd]", rules))")
        rules.removeEditionTags = true
        p.expect(MetadataCleanup.title("Heroes (2017 Remaster)", rules) == "Heroes", "edition tags removed: \(MetadataCleanup.title("Heroes (2017 Remaster)", rules))")
        p.expect(MetadataCleanup.title("Heroes (Live)", rules) == "Heroes (Live)", "other brackets kept")
        p.expect(MetadataCleanup.removingEditionTags("Song [Deluxe Edition] (Explicit)") == "Song", "two edition tags")
        p.expect(MetadataCleanup.featuring("Song feat. A", .inline) == "Song feat. A", "inline feat")
        p.expect(MetadataCleanup.featuring("Soft Cell", .parentheses) == "Soft Cell", "ft inside a word is not feat")

        func track(_ artist: String) -> MusicTrack { ScratchTracks.track(title: "t", artist: artist, album: "A") }
        let spellings = ArtistSpellings.find(in: [track("Beyoncé"), track("Beyoncé"), track("Beyonce"), track("BEYONCÉ"),
                                                  track("The Weeknd"), track("Weeknd"), track("Jay-Z"), track("Jay Z"), track("Drake")])
        p.expect(spellings.count == 3, "artist spellings grouped: \(spellings.map { $0.variants.map(\.name) })")
        p.expect(spellings.first { $0.key == "beyonce" }?.suggested == "Beyoncé", "the common spelling is suggested")
        return p.list
    }
}

extension LibraryManagerSelfTests {
    static let root = MusicSelfTests.root

    /// A library on generated files: FLAC (unknown comments), MP3 (TXXX), ALAC and WAV in one album.
    @MainActor static func taggedLibrary() -> (MusicLibrary, InMemoryFileSystem) {
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        let art = MusicSelfTests.png(90)
        MusicSelfTests.put(fs, "Band/Album/01.flac", MusicSelfTests.flac(0.6, comments: [("TITLE", "one"), ("ARTIST", "Band"), ("ALBUM", "album"),
            ("ALBUMARTIST", "Band"), ("TRACKNUMBER", "5"), ("ENCODER", "kept encoder"), ("REPLAYGAIN_TRACK_GAIN", "-3.00 dB")], art: art))
        let mp3 = MusicSelfTests.mp3(frames: 40, tags: [("TIT2", "two"), ("TPE1", "Band"), ("TALB", "album"), ("TPE2", "Band"), ("TRCK", "9")], art: art)
        // A TXXX frame the writer must carry over.
        let txxx = AudioMetadataParser.makeID3v24(frames: [("TXXX", AudioMetadataParser.makeID3TXXXBody(description: "MOOD", value: "Calm"))])
        MusicSelfTests.put(fs, "Band/Album/02.mp3", mergeID3(mp3, txxx))
        let alac = (try? ALACEncoder.encodeM4A(samples: MusicSelfTests.tone(0.6, hz: 550), sampleRate: Double(MusicSelfTests.rate), channelCount: 2)) ?? []
        MusicSelfTests.put(fs, "Band/Album/03.m4a", (try? TagWriter.write(TagFields(title: "three", artist: "Band", album: "album",
                                                                                     albumArtist: "Band", trackNumber: 1), artwork: nil, to: alac)) ?? alac)
        MusicSelfTests.put(fs, "Band/Album/04.wav", MusicSelfTests.wav(0.6, info: [("INAM", "four"), ("IART", "Band"), ("IPRD", "album")]))
        lib.rescanNow()
        return (lib, fs)
    }

    /// `mp3` with the frames of the ID3 tag `extra` added to its own tag.
    static func mergeID3(_ mp3: [UInt8], _ extra: [UInt8]) -> [UInt8] {
        func body(_ b: [UInt8]) -> (frames: ArraySlice<UInt8>, end: Int) {
            let size = Int(b[6]) << 21 | Int(b[7]) << 14 | Int(b[8]) << 7 | Int(b[9])
            var end = 10
            while end + 10 <= 10 + size, b[end] != 0 { end += 10 + (Int(b[end + 4]) << 21 | Int(b[end + 5]) << 14 | Int(b[end + 6]) << 7 | Int(b[end + 7])) }
            return (b[10..<end], 10 + size)
        }
        let a = body(mp3), x = body(extra)
        let frames = Array(a.frames) + Array(x.frames)
        let n = frames.count
        return [0x49, 0x44, 0x33, 4, 0, 0, UInt8(n >> 21 & 0x7F), UInt8(n >> 14 & 0x7F), UInt8(n >> 7 & 0x7F), UInt8(n & 0x7F)] + frames + mp3[a.end...]
    }

    static func decoded(_ fs: InMemoryFileSystem, _ path: String) -> [Double]? {
        guard let bytes = try? fs.read(path) else { return nil }
        return try? AudioTrackSource.decode(fromBytes: bytes).samples
    }

    @MainActor static func tagWrite() -> [String] {
        var p = Problems()
        let (lib, fs) = taggedLibrary()
        p.expect(lib.tracks.count == 4, "fixtures: \(lib.tracks.map { Path.fileName($0.path) })")
        let before = Dictionary(uniqueKeysWithValues: lib.tracks.map { ($0.path, decoded(fs, $0.path)) })
        let ids = Set(lib.tracks.map(\.id))
        let cover = MusicSelfTests.png(30)
        let saver = MetadataSaver(library: lib)
        let edited = lib.tracks.map { t -> MusicTrack in
            var t = t
            t.title = "Edited " + Path.stem(t.path); t.artist = "New Artist"; t.composer = "Writer"; t.year = 2001; t.genre = "Jazz"
            return t
        }
        saver.saveNow(edited, cover: cover, writeFiles: true)
        p.expect(saver.failures.isEmpty, "failures: \(saver.failures.map(\.reason))")
        p.expect(saver.progress == nil, "progress left running")
        p.expect(saver.lastMessage == "Saved 4 tracks · tags written to 3 files · 1 library-only (format can't be tagged).", "message: \(saver.lastMessage ?? "")")
        for t in lib.tracks where t.format != "WAV" {
            let name = Path.fileName(t.path)
            guard let bytes = try? fs.read(t.path) else { p.expect(false, "\(name) unreadable"); continue }
            let m = AudioMetadataParser.parse(bytes)
            p.expect(m.title == "Edited " + Path.stem(t.path) && m.artist == "New Artist" && m.year == 2001 && m.genre == "Jazz",
                     "\(name): read back \(m.title ?? "-") / \(m.artist ?? "-") / \(m.year ?? 0) / \(m.genre ?? "-")")
            p.expect(m.extraTags["COMPOSER"] == "Writer", "\(name): composer \(m.extraTags["COMPOSER"] ?? "-")")
            p.expect(m.artwork == cover, "\(name): cover not replaced")
            p.expect(decoded(fs, t.path) == before[t.path] ?? nil, "\(name): audio changed or unplayable after writing")
            p.expect(!MusicSelfTests.readAll(lib.source(for: t), chunk: 4096).isEmpty, "\(name): the player's source reads nothing")
            if name == "01.flac" {
                p.expect(m.extraTags["ENCODER"] == "kept encoder" && m.replayGainTrackDB == -3, "flac: unknown comments lost")
            }
            if name == "02.mp3" { p.expect(m.extraTags["MOOD"] == "Calm", "mp3: TXXX lost (\(m.extraTags))") }
        }
        // A rescan reads nothing again and keeps every edit and id.
        lib.rescanNow()
        p.expect(Set(lib.tracks.map(\.id)) == ids, "ids changed by the rescan")
        p.expect(lib.lastScan?.updated == 0, "rescan read \(lib.lastScan?.updated ?? -1) files again")
        p.expect(lib.tracks.allSatisfy { $0.title.hasPrefix("Edited ") && $0.composer == "Writer" }, "edits lost: \(lib.tracks.map(\.title))")
        // Library only: files stay as they are.
        let flac = lib.tracks.first { $0.format == "FLAC" }!
        let bytes = try? fs.read(flac.path)
        var t = flac
        t.title = "Library Only"
        saver.saveNow([t], writeFiles: false)
        p.expect((try? fs.read(flac.path)) == bytes && lib.track(id: t.id)?.title == "Library Only", "library-only save touched the file")
        return p.list
    }

    @MainActor static func folders() -> [String] {
        var p = Problems()
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        AppSelfTests.put(fs, folder: root, seconds: 0.3)
        AppSelfTests.put(fs, folder: "/scratch/Other", seconds: 0.3)
        let data = "/scratch/Data/i2s-polymer"
        let manager = LibraryManager(library: lib, dataFolder: data)
        let f = manager.folders
        lib.rescanNow()
        p.expect(lib.tracks.count == 4, "no folders: the music folder alone (\(lib.tracks.count))")
        p.expect(f.suggestedFolders() == ["\(root)/Band"], "suggested: \(f.suggestedFolders())")
        f.addFolders([root])
        f.addFolders(["/scratch/Other", root + "/Band"])
        p.expect(f.folders.map(\.path) == [root, "/scratch/Other"], "folders: \(f.folders.map(\.path))")
        f.scanImmediately()
        p.expect(lib.tracks.count == 8, "both folders scanned: \(lib.tracks.count)")
        p.expect(f.lastReport?.added == 4 && f.lastReport?.foldersScanned == 2, "report: \(String(describing: f.lastReport))")
        // Pause one: its tracks stay, scans pass it over.
        let other = f.folders[1]
        f.setIncluded(other.id, false)
        try? fs.remove("/scratch/Other/Band/First/1.wav")
        f.scanImmediately()
        p.expect(lib.tracks.count == 8 && f.missingIDs.isEmpty, "paused folder was scanned (\(lib.tracks.count), \(f.missingIDs.count) missing)")
        f.setIncluded(other.id, true)
        f.scanImmediately(only: [other.path])
        p.expect(lib.tracks.count == 8 && f.missingIDs.count == 1, "missing kept and listed: \(lib.tracks.count) tracks, \(f.missingIDs.count) missing")
        // Locate: the file and its missing neighbour in the same folder are relinked.
        try? fs.remove("/scratch/Other/Band/First/2.wav")
        f.scanImmediately()
        p.expect(f.missingIDs.count == 2, "two missing: \(f.missingIDs.count)")
        AppSelfTests.put(fs, folder: "/scratch/Moved", seconds: 0.3)
        if let first = f.missingTracks.first {
            let n = f.locate(first.id, at: "/scratch/Moved/Band/First/" + Path.fileName(first.path))
            p.expect(n == 2 && f.missingIDs.isEmpty, "located \(n), \(f.missingIDs.count) still missing")
            p.expect(lib.track(id: first.id)?.path.hasPrefix("/scratch/Moved/") == true, "relinked path: \(lib.track(id: first.id)?.path ?? "-")")
        }
        // Remove missing.
        try? fs.remove("/scratch/Other/Band/Second/3.wav")
        f.scanImmediately()
        f.removeMissing(f.missingIDs)
        p.expect(lib.tracks.count == 7 && f.missingIDs.isEmpty, "remove missing: \(lib.tracks.count) tracks")
        // A moved file keeps its track (plays, likes).
        let moving = lib.tracks.first { $0.path == root + "/Band/First/1.wav" }!
        lib.setLiked([moving.id], true)
        try? fs.createDirectory(root + "/Elsewhere")
        try? fs.move(moving.path, to: root + "/Elsewhere/1.wav")
        f.scanImmediately()
        p.expect(lib.track(id: moving.id)?.path == root + "/Elsewhere/1.wav" && lib.track(id: moving.id)?.liked == true,
                 "move not followed: \(lib.track(id: moving.id)?.path ?? "gone")")
        p.expect(f.lastReport?.relinked == 1, "relinked \(f.lastReport?.relinked ?? -1)")
        // Skip folders named, and the Remove policy.
        MusicSelfTests.put(fs, "Stems/x.wav", MusicSelfTests.wav(0.3, info: [("INAM", "stem")]))
        f.options.ignoredFolderNames = ["stems"]
        f.scanImmediately()
        p.expect(!lib.tracks.contains { $0.title == "stem" }, "skipped folder name scanned")
        f.options.missingPolicy = .remove
        try? fs.remove(root + "/Band/Second/4.wav")
        f.scanImmediately()
        p.expect(lib.tracks.count == 6 && f.missingIDs.isEmpty, "remove policy: \(lib.tracks.count) tracks, \(f.missingIDs.count) missing")
        // Saved and read back.
        let again = LibraryFolders(library: lib, folder: data)
        p.expect(again.folders.map(\.path) == f.folders.map(\.path) && again.options.missingPolicy == .remove
                 && again.options.ignoredFolderNames == ["stems"], "library-folders.json round trip")
        // Remove a folder with its tracks: files stay on disk.
        f.removeFolder(other.id, removingTracks: true)
        p.expect(!lib.tracks.contains { $0.path.hasPrefix("/scratch/Other/") } && fs.exists("/scratch/Other/Band/First"), "remove folder")
        p.expect(f.folders.count == 1, "folders after remove: \(f.folders.count)")
        return p.list
    }

    @MainActor static func duplicates() -> [String] {
        var p = Problems()
        let (lib, fs, _, _) = MusicSelfTests.makeLibrary()
        let song = MusicSelfTests.wav(0.5, info: [("INAM", "Same Song"), ("IART", "Band"), ("IPRD", "One")])
        MusicSelfTests.put(fs, "A/1.wav", song)
        MusicSelfTests.put(fs, "B/1.wav", MusicSelfTests.wav(0.5, info: [("INAM", "same song!"), ("IART", "BAND"), ("IPRD", "One (Copy)")]))
        MusicSelfTests.put(fs, "C/1.wav", song)
        MusicSelfTests.put(fs, "D/other.wav", MusicSelfTests.wav(0.5, info: [("INAM", "Other"), ("IART", "Band")]))
        lib.rescanNow()
        let manager = LibraryManager(library: lib, dataFolder: nil)
        // A stale copy (file gone) in a playlist, with plays: the live copy takes over.
        guard let stale = lib.tracks.first(where: { $0.path.hasSuffix("/C/1.wav") }) else { return ["fixtures"] }
        lib.recordPlay(stale.id); lib.recordPlay(stale.id)
        let list = lib.newPlaylist(named: "Mix", with: [stale.id])
        try? fs.remove(stale.path)
        manager.detectDuplicatesNow()
        p.expect(lib.track(id: stale.id) == nil, "stale copy still in the library")
        let inList = lib.tracks(inPlaylist: list)
        p.expect(inList.count == 1 && inList[0].plays == 2, "playlist and plays not taken over: \(inList.map { ($0.path, $0.plays) })")
        p.expect(manager.pendingDuplicates.count == 1 && manager.pendingDuplicates.first?.tracks.count == 2,
                 "groups: \(manager.pendingDuplicates.map { ($0.title, $0.tracks.count) })")
        p.expect(manager.showingDuplicates, "review not shown")
        guard let keep = manager.pendingDuplicates.first?.tracks.first else { return p.list }
        manager.resolveDuplicates(keeping: [keep.id])
        p.expect(lib.tracks.count == 2 && lib.track(id: keep.id) != nil, "after review: \(lib.tracks.map(\.path))")
        p.expect(fs.exists(root + "/A/1.wav") && fs.exists(root + "/B/1.wav"), "a file was deleted")
        manager.detectDuplicatesNow()
        p.expect(manager.pendingDuplicates.isEmpty && !manager.showingDuplicates, "resolved groups came back")
        return p.list
    }

    @MainActor static func editMultiple() -> [String] {
        var p = Problems()
        let (lib, fs) = taggedLibrary()
        let key = lib.tracks[0].albumKey
        var draft = lib.tracks(inAlbum: key).sorted(by: MusicTrack.albumOrder)
        p.expect(draft.count == 4, "album tracks: \(draft.count)")
        AlbumEdits.set(\.album, "the album (2011 remaster)", in: &draft)
        p.expect(AlbumEdits.mixed(\.albumArtist, draft), "album artist differs on the WAV")
        AlbumEdits.set(\.albumArtist, "Band", in: &draft)
        AlbumEdits.renumber(&draft)
        var rules = CleanupRules()
        rules.removeEditionTags = true
        AlbumEdits.cleanUp(&draft, rules)
        p.expect(draft.map(\.trackNumber) == [1, 2, 3, 4], "numbers: \(draft.map(\.trackNumber))")
        p.expect(Set(draft.map(\.album)) == ["The Album"], "album: \(Set(draft.map(\.album)))")
        p.expect(AlbumEdits.shared(\.albumArtist, draft) == "Band" && AlbumEdits.shared(\.title, draft) == "", "shared values")
        let saver = MetadataSaver(library: lib)
        saver.saveNow(draft, writeFiles: true)
        p.expect(saver.failures.isEmpty && saver.progress == nil, "failures: \(saver.failures.map(\.reason))")
        for t in lib.tracks where t.format != "WAV" {
            let m = AudioMetadataParser.parse((try? fs.read(t.path)) ?? [])
            p.expect(m.album == "The Album" && m.trackNumber == draft.first { $0.id == t.id }?.trackNumber,
                     "\(Path.fileName(t.path)): \(m.album ?? "-") #\(m.trackNumber ?? 0)")
        }
        p.expect(lib.albums.count == 1 && lib.albums[0].title == "The Album", "albums: \(lib.albums.map(\.title))")
        return p.list
    }
}

/// Tracks built in memory for checks (no file behind them).
enum ScratchTracks {
    static func track(title: String, artist: String, album: String, albumArtist: String = "", path: String? = nil,
                      trackNumber: Int? = nil, discNumber: Int? = nil, year: Int? = nil, genre: String = "",
                      duration: Double = 200, format: String = "FLAC") -> MusicTrack {
        MusicTrack(id: UUID(), path: path ?? "/scratch/x/\(UUID().uuidString).flac", title: title, artist: artist, album: album,
                   albumArtist: albumArtist, trackNumber: trackNumber, discNumber: discNumber, year: year, genre: genre,
                   duration: duration, format: format, bitDepth: 16, sampleRate: 44_100, channels: 2, frames: Int(duration * 44_100),
                   size: 1000, modified: 0, added: Date(timeIntervalSince1970: 0), plays: 0, lastPlayed: nil, liked: false, coverKey: nil)
    }
}
