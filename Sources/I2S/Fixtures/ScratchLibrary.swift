import Polymer

// Deterministic scratch library for headless renders and checks. No files, no randomness.
// `tracks(artists:albumsPerArtist:tracksPerAlbum:)`: "Artist N", "Record N-M", "Echo N M K".
// `library()`: the 400-song library of the reference images: "Artist N", "Record N-M",
// "Echo K N" (track K of artist N), with genres, years, formats, plays and covers.

struct FixtureTrack: Equatable {
    let artist: String
    let album: String
    let title: String
    let number: Int
    /// Length shown in lists, in seconds (the audio itself is `ScratchLibrary.trackSeconds`).
    var seconds = 180
    var genre = "Ambient"
    var year = 1960
    var format = "FLAC"
    var bitDepth = 16
    var sampleRate = 44_100
    var plays = 0
    var liked = false
    var addedDaysAgo = 365
    /// Index of the album's generated cover (`CoverArt`), "REC n".
    var cover = 0
}

enum ScratchLibrary {
    static func tracks(artists: Int, albumsPerArtist: Int, tracksPerAlbum: Int) -> [FixtureTrack] {
        var out: [FixtureTrack] = []
        out.reserveCapacity(artists * albumsPerArtist * tracksPerAlbum)
        for n in 1...max(artists, 1) where artists > 0 {
            for m in 1...max(albumsPerArtist, 1) where albumsPerArtist > 0 {
                for k in 1...max(tracksPerAlbum, 1) where tracksPerAlbum > 0 {
                    out.append(FixtureTrack(artist: "Artist \(n)", album: "Record \(n)-\(m)", title: "Echo \(n) \(m) \(k)", number: k))
                }
            }
        }
        return out
    }

    static let genres = ["Folk", "Electronic", "Ambient", "Jazz", "Rock", "Pop", "Hip-Hop"]

    /// 400 songs on 53 albums by 37 artists; 75 liked, 5 never played. Same every run.
    static func library(songs: Int = 400) -> [FixtureTrack] {
        var out: [FixtureTrack] = []
        out.reserveCapacity(songs)
        var album = 0, artist = 0
        while out.count < songs {
            let albums = artist % 7 == 0 || artist % 7 == 2 || artist % 7 == 4 ? 2 : 1
            for m in 0..<albums where out.count < songs {
                let count = album < 3 ? [7, 6, 9][album] : 5 + (album * 5 + 2) % 6
                for k in 0..<min(count, songs - out.count) {
                    let i = out.count
                    let feat = k == 1 && album % 9 == 0 || k == 5 && album % 9 == 1 || k == 6 && album % 11 == 2
                    out.append(FixtureTrack(
                        artist: feat ? "Artist \(artist) feat. Artist \((artist + 5) % 37)" : "Artist \(artist)",
                        album: "Record \(artist)-\(m)", title: "Echo \(k) \(artist)", number: k + 1,
                        seconds: 180 + 7 * k,
                        genre: genres[(i * 5 + album * 3 + k * k) % genres.count],
                        year: 1960 + album % 60,
                        plays: i % 80 == 79 ? 0 : 2 + (i * 7) % 9,
                        liked: i % 16 == 3 || i % 16 == 8 || i % 16 == 13,
                        cover: album))
                }
                album += 1
            }
            artist += 1
        }
        return out
    }
}

extension ScratchLibrary {
    /// Seconds of audio per fixture track when no length is given (short, for checks).
    static let trackSeconds = 24.0

    /// Pitch of track `index`: a pentatonic ladder from A3, so neighbours sound different.
    static func frequency(index: Int) -> Double {
        let steps = [0, 2, 4, 7, 9]
        let semitones = steps[index % 5] + 12 * (index / 5 % 3)
        return 220 * Math.exp(Double(semitones) * 0.057762265046662105)   // 2^(n/12)
    }

    /// Stereo interleaved samples for `frameCount` frames from `start`: a soft sine with a short
    /// fade at both ends, slightly different phase per ear so the stereo field is not mono.
    /// `seconds` is the track's length (`FixtureTrack.seconds` for real-length playback); samples
    /// are made only for the chunk asked for, so a 3-minute track costs no more up front than a short one.
    static func tone(index: Int, start: Int, frameCount: Int, sampleRate: Double, seconds: Double = trackSeconds) -> [Double] {
        let f = frequency(index: index)
        let total = Int(seconds * sampleRate), fade = Int(0.02 * sampleRate)
        var out = [Double](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let n = start + i
            let t = Double(n) / sampleRate
            let env = max(0, min(1, Double(min(n, total - n)) / Double(fade)))
            let a = 0.18 * env
            out[2 * i] = a * Math.sin(2 * Double.pi * f * t)
            out[2 * i + 1] = a * Math.sin(2 * Double.pi * f * 1.002 * t)
        }
        return out
    }
}

extension ScratchLibrary {
    /// Fixture songs as library tracks with the generated covers ("rec:n") and no files. For
    /// `--screen` captures and perf checks only: the live app shows the user's own music.
    static func musicTracks(_ fixtures: [FixtureTrack]) -> [MusicTrack] {
        let now = MusicLibrary.now().timeIntervalSinceReferenceDate
        return fixtures.enumerated().map { n, f in
            var bytes = [UInt8](repeating: 0, count: 16)
            bytes[14] = UInt8(n >> 8 & 0xFF); bytes[15] = UInt8(n & 0xFF)
            let base = f.artist.split(separator: " feat. ").first.map(String.init) ?? f.artist
            return MusicTrack(id: UUID(bytes: bytes), path: "/fixtures/Music/\(n).flac", title: f.title, artist: f.artist,
                              album: f.album, albumArtist: base, trackNumber: f.number, discNumber: 1, year: f.year,
                              genre: f.genre, duration: Double(f.seconds), format: f.format, bitDepth: f.bitDepth,
                              sampleRate: f.sampleRate, channels: 2, frames: f.seconds * f.sampleRate, size: 0, modified: 0,
                              added: Date(timeIntervalSinceReferenceDate: now - Double(f.addedDaysAgo) * 86_400),
                              plays: f.plays, lastPlayed: nil, liked: f.liked, coverKey: "rec:\(f.cover)")
        }
    }

    /// A library of `fixtures` held in memory: it never reads or writes a real folder.
    @MainActor static func musicLibrary(_ fixtures: [FixtureTrack]) -> MusicLibrary {
        let lib = MusicLibrary(dataFolder: "/fixtures/Data", musicFolder: "/fixtures/Music",
                               files: InMemoryFileSystem(), watcher: HeadlessFileWatcher())
        lib.preview(tracks: musicTracks(fixtures))
        return lib
    }
}
