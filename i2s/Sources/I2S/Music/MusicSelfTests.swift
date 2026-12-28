// Self-tests of the music library (`I2S --self-test music-*`). Everything runs on
// an in-memory file system with generated files (WAV, AIFF, FLAC, MP3, ALAC, AAC,
// garbage): no real folder is ever read or written.
import Polymer

enum MusicSelfTests {
    @MainActor static let all: [AppSelfTest] = [
        AppSelfTest("music-scan", description: "Scanning finds the playable files, skips and counts the rest") { scan() },
        AppSelfTest("music-tags", description: "Tags, stream facts and covers read from WAV, FLAC, MP3, ALAC and AIFF") { tags() },
        AppSelfTest("music-sort", description: "Library order, albums, artists and column sorts follow Collation") { sorting() },
        AppSelfTest("music-persist", description: "library.json round trip; a broken file is kept aside") { persistence() },
        AppSelfTest("music-rescan", description: "Rescans and watch changes add, update and remove files") { rescan() },
        AppSelfTest("music-decode", description: "File sources decode exactly in blocks, seek, and play through the engine") { decode() },
        AppSelfTest("music-broken", description: "Cut-off, corrupt and garbage files never crash a scan or a source") { broken() },
    ]

    // MARK: Fixtures

    static let root = "/scratch/Music"
    static let rate = 44_100

    @MainActor static func makeLibrary() -> (MusicLibrary, InMemoryFileSystem, HeadlessFileWatcher, ManualClock) {
        let clock = ManualClock()
        let fs = InMemoryFileSystem(clock: clock)
        try? fs.createDirectory(root)
        let watcher = HeadlessFileWatcher()
        return (MusicLibrary(dataFolder: "/scratch/Data/i2s-polymer", musicFolder: root, files: fs, watcher: watcher), fs, watcher, clock)
    }

    static func put(_ fs: InMemoryFileSystem, _ relative: String, _ bytes: [UInt8]) {
        let path = Path.join(root, relative)
        try? fs.createDirectory(Path.parent(path))
        try? fs.write(bytes, to: path)
    }

    /// Interleaved stereo tone, different per channel, `seconds` long.
    static func tone(_ seconds: Double, channels: Int = 2, hz: Double = 440) -> [Double] {
        let frames = Int(seconds * Double(rate))
        var out = [Double](repeating: 0, count: frames * channels)
        for f in 0..<frames {
            for c in 0..<channels {
                out[f * channels + c] = 0.5 * Math.sin(2 * Double.pi * hz * Double(c + 1) * Double(f) / Double(rate))
            }
        }
        return out
    }

    static func wav(_ seconds: Double, info: [(String, String)]) -> [UInt8] {
        var b = WAVEncoder.encodePCM16(samples: tone(seconds), sampleRate: rate, channels: 2)
        guard !info.isEmpty else { return b }
        var list = Array("INFO".utf8)
        for (k, v) in info {
            var s = Array(v.utf8) + [0]
            if s.count & 1 == 1 { s.append(0) }
            list += Array(k.utf8) + ByteIO.le32(UInt32(Array(v.utf8).count + 1)) + s
        }
        b += Array("LIST".utf8) + ByteIO.le32(UInt32(list.count)) + list              // tags after the sound
        b.replaceSubrange(4..<8, with: ByteIO.le32(UInt32(b.count - 8)))
        return b
    }

    static func flac(_ seconds: Double, comments: [(String, String)], art: [UInt8]?) -> [UInt8] {
        guard let enc = try? FLACEncoder.encode(samples: tone(seconds, hz: 330), sampleRate: rate, channels: 2) else { return [] }
        var pos = 4
        while pos + 4 <= enc.count {
            let last = enc[pos] & 0x80 != 0
            pos += 4 + ByteIO.u24be(enc, pos + 1)
            if last { break }
        }
        let info = Array(enc[8..<42])
        let meta = AudioMetadataParser.makeFLACMetadata(sampleRate: rate, comments: comments, artwork: art)
        let rest = Array(meta[42...])
        return Array("fLaC".utf8) + [rest.isEmpty ? 0x80 : 0, 0, 0, 34] + info + rest + Array(enc[pos...])
    }

    static func mp3(frames: Int, tags: [(String, String)], art: [UInt8]?) -> [UInt8] {
        let stream = MP3TestFrameBuilder.buildStream(.init(frameCount: frames, includeID3v2: false, includeID3v1: false))
        var id3 = tags.map { (id: $0.0, body: AudioMetadataParser.makeID3TextBody($0.1)) }
        if let art { id3.append((id: "APIC", body: AudioMetadataParser.makeID3APICBody(imageData: art))) }
        return AudioMetadataParser.makeID3v24(frames: id3, trailingAudio: stream)
    }

    static func png(_ shade: UInt8) -> [UInt8] { PNG.encode(Bitmap(width: 300, height: 200, fill: (shade, 40, 90, 255))) }

    /// The standard scratch folder: five playable files and the things a scan must pass over.
    static func populate(_ fs: InMemoryFileSystem) {
        let art = png(200)
        put(fs, "Alpha/Record One/01 Song.wav", wav(1.5, info: [("INAM", "Último"), ("IART", "Alpha"), ("IPRD", "Record One"),
                                                                ("ITRK", "1"), ("ICRD", "2001"), ("IGNR", "Jazz")]))
        put(fs, "Alpha/Record One/02 Song.flac", flac(1.5, comments: [("TITLE", "Beta Song"), ("ARTIST", "Alpha"), ("ALBUM", "record one"),
                                                                     ("ALBUMARTIST", "Alpha"), ("TRACKNUMBER", "2"), ("DISCNUMBER", "1"),
                                                                     ("DATE", "2001"), ("GENRE", "Jazz")], art: art))
        put(fs, "Beta/03.mp3", mp3(frames: 60, tags: [("TIT2", "Gamma"), ("TPE1", "Beta"), ("TALB", "Second"), ("TPE2", "Beta"),
                                                      ("TRCK", "3/9"), ("TPOS", "2/2"), ("TDRC", "1999"), ("TCON", "Rock")], art: art))
        put(fs, "Beta/04 Lossless.m4a", (try? ALACEncoder.encodeM4A(samples: tone(1.5, hz: 550), sampleRate: Double(rate), channelCount: 2)) ?? [])
        put(fs, "Beta/05.aiff", AIFFEncoder.encodePCM16(samples: tone(1.0, hz: 220), sampleRate: Double(rate), channels: 2))
        put(fs, "Beta/aac.m4a", AudioMetadataParser.makeM4AMetadata(isALAC: false, title: "AAC song"))
        put(fs, "Beta/x.ogg", Array("OggS not really".utf8))
        put(fs, "Beta/broken.flac", (0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 7919 &+ 13) })
        put(fs, "Beta/empty.mp3", [])
        put(fs, "Beta/cover.jpg", [0xFF, 0xD8, 0xFF, 0x00])
        put(fs, "Beta/._03.mp3", [0, 5, 22, 7])
        put(fs, ".hidden/x.wav", wav(0.2, info: []))
    }

    struct Problems {
        var list: [String] = []
        mutating func expect(_ ok: Bool, _ message: @autoclosure () -> String) { if !ok { list.append(message()) } }
    }

    @MainActor static func track(_ lib: MusicLibrary, _ name: String) -> MusicTrack? { lib.tracks.first { Path.fileName($0.path) == name } }

    // MARK: Tests

    @MainActor static func scan() -> [String] {
        var p = Problems()
        let (lib, fs, _, _) = makeLibrary()
        populate(fs)
        lib.rescanNow()
        let names = Set(lib.tracks.map { Path.fileName($0.path) })
        p.expect(names == ["01 Song.wav", "02 Song.flac", "03.mp3", "04 Lossless.m4a", "05.aiff"], "tracks found: \(names.sorted())")
        p.expect(lib.skipped == ["aac": 1, "ogg": 1], "skipped: \(lib.skipped)")
        p.expect(Set(lib.lastScan?.unreadable.map(Path.fileName) ?? []) == ["broken.flac", "empty.mp3"], "unreadable: \(lib.lastScan?.unreadable ?? [])")
        p.expect(lib.lastScan?.added == 5 && lib.lastScan?.removed == 0, "added \(lib.lastScan?.added ?? -1), removed \(lib.lastScan?.removed ?? -1)")
        p.expect(Set(lib.tracks.map(\.id)).count == 5, "track ids are not unique")
        p.expect(MusicLibrary.musicFolder(arguments: ["I2S", "--music", "/m"]) == "/m", "--music is not read")
        p.expect(MusicLibrary.defaultDataFolder().hasSuffix("/i2s-polymer"), "data folder \(MusicLibrary.defaultDataFolder())")
        return p.list
    }

    @MainActor static func tags() -> [String] {
        var p = Problems()
        let (lib, fs, _, _) = makeLibrary()
        populate(fs)
        lib.rescanNow()
        guard let w = track(lib, "01 Song.wav"), let f = track(lib, "02 Song.flac"), let m = track(lib, "03.mp3"),
              let a = track(lib, "04 Lossless.m4a"), let i = track(lib, "05.aiff") else { return ["a fixture track is missing"] }
        p.expect(w.title == "Último" && w.artist == "Alpha" && w.album == "Record One" && w.trackNumber == 1 && w.year == 2001 && w.genre == "Jazz",
                 "WAV tags: \(w)")
        p.expect(w.format == "WAV" && w.bitDepth == 16 && w.sampleRate == rate && w.channels == 2 && w.frames == 66150, "WAV stream: \(w)")
        p.expect(f.title == "Beta Song" && f.albumArtist == "Alpha" && f.trackNumber == 2 && f.discNumber == 1 && f.year == 2001
                 && f.format == "FLAC" && f.frames == 66150 && abs(f.duration - 1.5) < 0.001, "FLAC: \(f)")
        p.expect(m.title == "Gamma" && m.artist == "Beta" && m.album == "Second" && m.trackNumber == 3 && m.discNumber == 2
                 && m.year == 1999 && m.genre == "Rock" && m.format == "MP3" && m.bitDepth == 0, "MP3: \(m)")
        p.expect(abs(m.duration - 60 * 1152 / Double(rate)) < 0.05, "MP3 duration \(m.duration)")
        p.expect(a.title == "04 Lossless" && a.format == "ALAC" && a.frames == 66150 && a.displayArtist == "Unknown Artist", "ALAC: \(a)")
        p.expect(i.format == "AIFF" && i.frames == 44100 && i.title == "05", "AIFF: \(i)")
        p.expect(f.coverKey != nil && f.coverKey == m.coverKey && w.coverKey == nil, "covers: \(String(describing: f.coverKey)) \(String(describing: m.coverKey))")
        p.expect(w.qualitySummary == "44.1 kHz · 16-bit" && m.qualitySummary == "44.1 kHz", "quality \(w.qualitySummary) / \(m.qualitySummary)")
        if let key = f.coverKey {
            p.expect(fs.exists(lib.artwork.path(key)), "cover not stored")
            let image = lib.coverNow(key, pixels: 100)
            p.expect(image?.width == 128 && image?.height == 85, "cover thumbnail \(image?.width ?? 0)x\(image?.height ?? 0)")
            p.expect(lib.coverNow(key, pixels: 120) === image, "cover thumbnail not cached")
            p.expect(lib.cover(key, pixels: 128) === image, "cover() misses the cache")
        }
        let album = lib.albums.first { $0.title == "Record One" }
        p.expect(album?.trackIDs == [w.id, f.id] && album?.coverKey == f.coverKey && album?.year == 2001,
                 "\"Record One\" and \"record one\" by Alpha are one album: \(lib.albums.map(\.title))")
        return p.list
    }

    static func make(_ title: String, artist: String = "", album: String = "", disc: Int? = nil, number: Int? = nil,
                     year: Int? = nil, n: Int = 0) -> MusicTrack {
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[15] = UInt8(n)
        return MusicTrack(id: UUID(bytes: bytes), path: "/m/\(n)", title: title, artist: artist, album: album, albumArtist: "",
                          trackNumber: number, discNumber: disc, year: year, genre: "", duration: Double(n), format: "FLAC",
                          bitDepth: 16, sampleRate: 44100, channels: 2, frames: 0, size: 0, modified: 0,
                          added: Date(timeIntervalSinceReferenceDate: Double(n)), plays: 0, lastPlayed: nil, liked: false, coverKey: nil)
    }

    @MainActor static func sorting() -> [String] {
        var p = Problems()
        let tracks = [
            make("b", artist: "beta", album: "One", n: 1),
            make("x", artist: "Émile", album: "Z", n: 2),
            make("track 10", artist: "Alpha", album: "Record", disc: 1, number: 10, n: 3),
            make("track 2", artist: "alpha", album: "record", disc: 1, number: 2, n: 4),
            make("disc 2", artist: "Alpha", album: "Record", disc: 2, number: 1, n: 5),
            make("e", artist: "", album: "", n: 6),
        ]
        let c = MusicLibraryContents.make(tracks)
        p.expect(c.tracks.map(\.title) == ["track 2", "track 10", "disc 2", "b", "x", "e"] || c.tracks.map(\.title) == ["track 2", "track 10", "disc 2", "b", "x", "e"],
                 "library order: \(c.tracks.map(\.title))")
        p.expect(c.artists.map(\.name) == ["Alpha", "beta", "Émile", "Unknown Artist"], "artists: \(c.artists.map(\.name))")
        p.expect(c.artists.first?.trackCount == 3 && c.artists.first?.albumCount == 1, "Alpha and alpha are one artist")
        p.expect(c.albums.map(\.title) == ["One", "Record", "Unknown Album", "Z"], "albums: \(c.albums.map(\.title))")
        let titles = MusicSort.title.sorted(tracks).map(\.title)
        p.expect(titles == ["b", "disc 2", "e", "track 2", "track 10", "x"], "title sort: \(titles)")
        p.expect(MusicSort.title.sorted(tracks, ascending: false).map(\.title) == titles.reversed(), "title sort descending")
        let years = MusicSort.year.sorted(tracks).map(\.title)
        p.expect(years == tracks.map(\.title), "equal years keep their order: \(years)")
        let album = MusicSort.album.sorted(tracks).map(\.title)
        p.expect(album == ["e", "b", "track 2", "track 10", "disc 2", "x"], "album sort: \(album)")
        p.expect(Collation.compare("é", "f") == .less && Collation.compare("2", "10") == .less, "Collation order changed")
        return p.list
    }

    @MainActor static func persistence() -> [String] {
        var p = Problems()
        let (lib, fs, watcher, _) = makeLibrary()
        populate(fs)
        lib.rescanNow()
        guard let f = track(lib, "02 Song.flac"), let m = track(lib, "03.mp3") else { return ["fixtures missing"] }
        lib.setLiked([f.id], true)
        lib.recordPlay(m.id, at: Date(timeIntervalSince1970: 1_700_000_000.25))
        lib.recordPlay(m.id)
        lib.saveNow()
        p.expect(lib.libraryFile == "/scratch/Data/i2s-polymer/library.json" && fs.exists(lib.libraryFile), "library.json not written at \(lib.libraryFile)")
        let again = MusicLibrary(dataFolder: lib.dataFolder, musicFolder: root, files: fs, watcher: watcher)
        again.load()
        p.expect(again.tracks == lib.tracks, "round trip differs")
        p.expect(again.likedCount == 1 && again.track(id: m.id)?.plays == 2, "likes/plays lost")
        p.expect(again.albums == lib.albums && again.artists == lib.artists && again.totalDuration == lib.totalDuration, "derived differ")
        // A save on the spot is never overwritten by one asked for before it, however the threads fall.
        for round in 0..<300 {
            let liked = round % 2 == 1
            lib.setLiked([m.id], !liked)
            lib.setLiked([m.id], liked)
            if round % 3 == 0 { lib.saveNow() } else { lib.finishSaving() }
            let back = MusicLibrary(dataFolder: lib.dataFolder, musicFolder: root, files: fs, watcher: watcher)
            back.load()
            guard back.track(id: m.id)?.liked == liked else { p.expect(false, "round \(round): an older save was written over the newest"); break }
        }
        try? fs.write(Array("{\"tracks\": [nope".utf8), to: lib.libraryFile)
        let broken = MusicLibrary(dataFolder: lib.dataFolder, musicFolder: root, files: fs, watcher: watcher)
        broken.load()
        p.expect(broken.loadError != nil && broken.tracks.isEmpty && fs.exists(lib.libraryFile + ".broken"), "a broken library.json is not set aside")
        return p.list
    }

    @MainActor static func rescan() -> [String] {
        var p = Problems()
        let (lib, fs, watcher, clock) = makeLibrary()
        populate(fs)
        lib.rescanNow()
        guard let w = track(lib, "01 Song.wav") else { return ["fixtures missing"] }
        lib.setLiked([w.id], true)
        put(fs, "Beta/06 New.wav", wav(0.5, info: []))
        lib.rescanNow()
        p.expect(lib.trackCount == 6 && lib.lastScan?.added == 1 && lib.lastScan?.unchanged == 5, "added file: \(String(describing: lib.lastScan))")
        clock.setWallTime(clock.wallTime + 100)
        put(fs, "Alpha/Record One/01 Song.wav", wav(1.5, info: [("INAM", "Renamed"), ("IART", "Alpha"), ("IPRD", "Record One")]))
        lib.rescanNow()
        let w2 = track(lib, "01 Song.wav")
        p.expect(lib.lastScan?.updated == 1 && w2?.title == "Renamed" && w2?.id == w.id && w2?.liked == true && w2?.added == w.added,
                 "changed file: \(String(describing: w2))")
        try? fs.remove(Path.join(root, "Beta/06 New.wav"))
        lib.rescanNow()
        p.expect(lib.trackCount == 5 && lib.lastScan?.removed == 1, "removed file: \(String(describing: lib.lastScan))")

        // Watch changes.
        do { try lib.startWatching() } catch { p.expect(false, "watch: \(error)") }
        p.expect(watcher.watchedPaths == [root], "watching \(watcher.watchedPaths)")
        put(fs, "Gamma/07.flac", flac(0.5, comments: [("TITLE", "Seven")], art: nil))
        lib.apply(changes: [FileChange(Path.join(root, "Gamma"), .created)])
        p.expect(lib.trackCount == 6 && track(lib, "07.flac")?.title == "Seven", "created folder: \(lib.trackCount) tracks")
        try? fs.remove(Path.join(root, "Beta"))
        lib.apply(changes: [FileChange(Path.join(root, "Beta"), .removed)])
        p.expect(lib.trackCount == 3 && lib.lastScan?.removed == 3, "removed folder: \(lib.trackCount) tracks, \(String(describing: lib.lastScan?.removed))")
        try? fs.remove(Path.join(root, "Gamma/07.flac"))
        lib.apply(changes: [FileChange(Path.join(root, "Gamma/07.flac"), .modified)])
        p.expect(lib.trackCount == 2, "a modified file that is gone is removed: \(lib.trackCount)")
        p.expect(watcher.inject([FileChange(Path.join(root, "x.wav"), .created)]) == 1, "the watch does not get changes")
        lib.stopWatching()
        p.expect(watcher.watchedPaths.isEmpty, "stopWatching leaves the watch")
        return p.list
    }

    static func readAll(_ s: AudioTrackSource, chunk: Int) -> [Double] {
        var out: [Double] = [], f = 0
        while true {
            let got = s.readFrames(startFrame: f, frameCount: chunk)
            if got.isEmpty { return out }
            out += got
            f += got.count / s.format.channelCount
        }
    }

    static func same(_ a: ArraySlice<Double>, _ b: ArraySlice<Double>) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 }
    }

    @MainActor static func decode() -> [String] {
        var p = Problems()
        let (lib, fs, _, _) = makeLibrary()
        populate(fs)
        lib.rescanNow()
        // Once as playback reads, once with a 4 kB scan window, so frame headers fall across its edges.
        for span in [FileWindow.span, 4096] {
        FileWindow.span = span
        defer { FileWindow.span = 1 << 20 }
        for t in lib.tracks {
            let name = Path.fileName(t.path) + (span == 4096 ? " (small window)" : "")
            guard let bytes = try? fs.read(t.path), let full = try? AudioTrackSource.decode(fromBytes: bytes).samples else {
                p.expect(false, "\(name): Polymer cannot decode the fixture"); continue
            }
            let ch = t.channels, frames = full.count / ch
            p.expect(t.isLossless ? t.frames == frames : t.frames >= frames, "\(name): \(t.frames) frames listed, \(frames) decoded")
            let source = lib.source(for: t)
            let all = readAll(source, chunk: 1000)
            p.expect(same(all[...], full[...]), "\(name): block decoding differs (\(all.count / ch) of \(frames) frames)")
            for start in [frames / 2 + 7, 3, frames - 5, 20_000, 16_384] where start < frames {
                let got = source.readFrames(startFrame: start, frameCount: 700)
                let want = full[start * ch..<min(full.count, (start + 700) * ch)]
                p.expect(got.count <= want.count && same(got, want[want.startIndex..<want.startIndex + got.count]) && !got.isEmpty,
                         "\(name): seek to \(start) gives \(got.count / ch) wrong frames")
            }
            p.expect(source.readFrames(startFrame: frames + 10, frameCount: 100).isEmpty, "\(name): frames past the end")
        }
        }
        // Through the engine: plays, seeks, and goes on to the next file.
        guard let f = track(lib, "02 Song.flac"), let m = track(lib, "03.mp3") else { return p.list + ["fixtures missing"] }
        let engine = GaplessPlaybackEngine(outputFormat: AudioFormat(sampleRate: Double(rate), channelCount: 2))
        engine.setQueue([lib.source(for: f), lib.source(for: m)])
        engine.play()
        var buffer = [Double](repeating: 0, count: 960 * 2)
        func render() -> Double {
            buffer.withUnsafeMutableBufferPointer { b in
                engine.pumpReadAhead()
                engine.renderOutput(into: AudioBufferView(samples: b, channelCount: 2, frameCapacity: 960), frameCount: 960)
            }
            return buffer.reduce(0) { max($0, abs($1)) }
        }
        var peak = 0.0
        for _ in 0..<20 { peak = max(peak, render()) }
        p.expect(peak > 0.2, "engine output is silent (peak \(peak))")
        engine.seek(toFrame: 60_000, trackIndex: 0)
        _ = render()
        let at = engine.snapshot()
        p.expect(at.trackIndex == 0 && abs(at.framePosition - 60_960) < 2000, "after seek: track \(at.trackIndex) frame \(at.framePosition)")
        for _ in 0..<20 { _ = render() }
        p.expect(engine.currentTrackIndex == 1, "no advance to the MP3: track \(engine.currentTrackIndex)")
        return p.list
    }

    @MainActor static func broken() -> [String] {
        var p = Problems()
        let (lib, fs, _, _) = makeLibrary()
        populate(fs)
        let names = ["Alpha/Record One/01 Song.wav", "Alpha/Record One/02 Song.flac", "Beta/03.mp3", "Beta/04 Lossless.m4a", "Beta/05.aiff"]
        for name in names {
            guard let bytes = try? fs.read(Path.join(root, name)) else { continue }
            put(fs, "Cut/half-" + Path.fileName(name), Array(bytes.prefix(bytes.count / 2)))
            put(fs, "Cut/head-" + Path.fileName(name), Array(bytes.prefix(40)))
            var corrupt = bytes
            for k in stride(from: bytes.count / 3, to: bytes.count / 3 + 400, by: 3) where k < corrupt.count { corrupt[k] ^= 0x5A }
            put(fs, "Cut/corrupt-" + Path.fileName(name), corrupt)
        }
        for ext in ["wav", "aiff", "flac", "m4a", "mp3"] {
            put(fs, "Garbage/noise.\(ext)", (0..<20_000).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) })
            put(fs, "Garbage/tiny.\(ext)", [0x52, 0x49])
        }
        lib.rescanNow()                                                   // must not crash
        p.expect(track(lib, "corrupt-02 Song.flac") != nil && track(lib, "half-03.mp3") != nil, "cut and corrupt files with good headers should still be listed")
        for t in lib.tracks {
            let all = readAll(lib.source(for: t), chunk: 4096)
            p.expect(all.count / t.channels <= t.frames, "\(Path.fileName(t.path)): \(all.count / t.channels) frames, more than \(t.frames)")
            if Path.fileName(t.path) == "corrupt-02 Song.flac" {
                p.expect(all.count / t.channels == t.frames, "a corrupt FLAC block should play as silence, got \(all.count / t.channels) of \(t.frames)")
            }
        }
        var missing = make("gone", n: 9)
        missing.path = "/scratch/Music/none.flac"; missing.frames = 1000
        p.expect(lib.source(for: missing).readFrames(startFrame: 0, frameCount: 100).isEmpty, "a missing file gives samples")
        p.expect(lib.trackCount >= 5, "good files lost among broken ones: \(lib.trackCount)")
        return p.list
    }
}
