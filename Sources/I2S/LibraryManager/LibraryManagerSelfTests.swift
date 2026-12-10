// Self-tests of wave 6 (library management): metadata cleanup tools (meimei
// CoreChecks.metadataTools), tag writing round trips on generated files, duplicates,
// library folders and multi-track edits. Everything runs in memory or on scratch
// bytes: no real library or folder is read or written.
import Polymer

enum LibraryManagerSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("metadata-tools", description: "Title case, feat. and edition cleanup, artist spellings (meimei metadataTools checks)") { tools() },
        ]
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
