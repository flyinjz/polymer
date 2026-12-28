import Polymer

/// Finds lyrics online for every song without them, one song at a time, when asked (Library,
/// Metadata, Lyrics). Each find is kept as a `.lrc` file beside its song; files that already have
/// one are never touched. Stops between songs.
@MainActor
@Observable
final class LyricsFinder {
    private(set) var progress: (done: Int, total: Int, found: Int)?
    /// What the last run did.
    private(set) var outcome: String?
    @ObservationIgnored private var stopped = false

    func stop() { stopped = true }

    enum Step: Sendable { case kept, nothing, unwritable }

    /// One song: looked up and kept, unless it has a `.lrc` already.
    nonisolated static func find(_ t: MusicTrack, syncedOnly: Bool, files: any FileSystem) async -> Step {
        guard !files.exists(LyricsStore.lrcPath(for: t.path)),
              let result = await OnlineLookup.fetchLyrics(title: t.title, artist: t.artist, album: t.album, duration: t.duration),
              !syncedOnly || Lyrics.read(result.text).synced else { return .nothing }
        return OnlineLookup.save(result, for: t.path, files: files) ? .kept : .unwritable
    }

    /// `syncedOnly`: plain lyrics are passed over. Returns the number kept.
    @discardableResult
    func run(_ tracks: [MusicTrack], syncedOnly: Bool, files: any FileSystem) async -> Int {
        guard progress == nil, OnlineLookup.allowed, !tracks.isEmpty else { return 0 }
        stopped = false
        outcome = nil
        var found = 0, unwritable = 0, done = 0
        progress = (0, tracks.count, 0)
        for t in tracks {
            if stopped || !OnlineLookup.allowed { break }
            switch await Task.detached(operation: { await Self.find(t, syncedOnly: syncedOnly, files: files) }).value {
            case .kept: found += 1
            case .unwritable: unwritable += 1
            case .nothing: break
            }
            done += 1
            progress = (done, tracks.count, found)
        }
        progress = nil
        outcome = "Found lyrics for \(found) of \(LibraryFormat.count(done, "song"))." + (stopped ? " Stopped." : "")
            + (unwritable > 0 ? " \(unwritable) couldn't be saved beside their songs." : "")
        return found
    }
}
