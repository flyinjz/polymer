// Ported from meimei macOS/Models/MetadataSaver.swift: saves metadata edits to the library at
// once, then, if asked, each changed file's tags (Polymer `TagWriter`: FLAC, MP3, M4A/ALAC)
// off the main actor, one file at a time, with progress, a Stop between files, and the files
// that couldn't be written. Covers are kept as given (JPEG or PNG): Polymer has no JPEG encoder,
// meimei re-encoded to JPEG. Only ever writes the files of the tracks it is given.
import Polymer

@MainActor
@Observable
final class MetadataSaver {
    struct Failure: Identifiable, Hashable, Sendable {
        var id: UUID
        var title: String
        var reason: String
    }

    private(set) var progress: (done: Int, total: Int)?
    private(set) var failures: [Failure] = []
    private(set) var lastMessage: String?

    var isSaving: Bool { progress != nil }

    @ObservationIgnored let library: MusicLibrary
    @ObservationIgnored private var cancelled = false

    init(library: MusicLibrary) { self.library = library }

    func cancel() { cancelled = true }

    static func canWrite(_ track: MusicTrack) -> Bool { TagWriter.canWrite(extension: MusicScanner.fileExtension(track.path)) }

    static func fields(_ t: MusicTrack, lyrics: String? = nil) -> TagFields {
        TagFields(title: t.title, artist: t.artist, album: t.album, albumArtist: t.albumArtist, genre: t.genre,
                  composer: t.composer ?? "", year: t.year, trackNumber: t.trackNumber, discNumber: t.discNumber, lyrics: lyrics)
    }

    /// Writes `fields` (and `artwork` when given) into the file at `path`, atomically. Never called on the main actor.
    nonisolated static func write(_ fields: TagFields, artwork: [UInt8]?, to path: String, files: any FileSystem) throws -> FileInfo {
        let bytes = try files.read(path)
        let out = try TagWriter.write(fields, artwork: artwork, to: bytes)
        try files.writeAtomically(out, to: path)
        return try files.info(path)
    }

    /// Saves `edited` (only tracks that differ from the library are touched). `cover` replaces the
    /// cover of every edited track; `removeCover` clears it in the library (files keep theirs).
    /// Tag writing runs off the main actor, one file at a time.
    func save(_ edited: [MusicTrack], cover: [UInt8]? = nil, removeCover: Bool = false, lyrics: String? = nil, writeFiles: Bool) async {
        guard let job = begin(edited, cover: cover, removeCover: removeCover, writeFiles: writeFiles, force: lyrics != nil) else { return }
        let files = library.files
        for track in job.writable {
            if cancelled { break }
            let fields = Self.fields(track, lyrics: lyrics), path = track.path
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<FileInfo, any Error> in
                Result { try Self.write(fields, artwork: cover, to: path, files: files) }
            }.value
            step(track, outcome, job)
        }
        finish(job)
    }

    /// `save` with the files written on the calling actor (checks, headless runs).
    func saveNow(_ edited: [MusicTrack], cover: [UInt8]? = nil, removeCover: Bool = false, writeFiles: Bool) {
        guard let job = begin(edited, cover: cover, removeCover: removeCover, writeFiles: writeFiles) else { return }
        for track in job.writable where !cancelled {
            step(track, Result { try Self.write(Self.fields(track), artwork: cover, to: track.path, files: library.files) }, job)
        }
        finish(job)
    }

    private final class Job {
        let changed: Int
        let writable: [MusicTrack]
        var written: [MusicTrack] = []
        init(changed: Int, writable: [MusicTrack]) { self.changed = changed; self.writable = writable }
    }

    private func begin(_ edited: [MusicTrack], cover: [UInt8]?, removeCover: Bool, writeFiles: Bool, force: Bool = false) -> Job? {
        var updated = edited
        if let cover, let key = library.artwork.store(cover) {
            for i in updated.indices { updated[i].coverKey = key }
        } else if removeCover {
            for i in updated.indices { updated[i].coverKey = nil }
        }
        // New lyrics for the files count as a change even when the library's fields didn't change.
        let changed = force && writeFiles ? updated : updated.filter { library.track(id: $0.id) != $0 }
        guard !changed.isEmpty else {
            lastMessage = "Nothing to save."
            return nil
        }
        library.replaceTracks(changed)
        failures = []
        guard writeFiles else {
            lastMessage = "Saved \(LibraryFormat.count(changed.count, "track")) to the library."
            return nil
        }
        let writable = changed.filter(Self.canWrite)
        cancelled = false
        progress = (0, writable.count)
        return Job(changed: changed.count, writable: writable)
    }

    private func step(_ track: MusicTrack, _ outcome: Result<FileInfo, any Error>, _ job: Job) {
        switch outcome {
        case .success(let info):
            var t = track
            t.size = info.size
            t.modified = info.modified
            job.written.append(t)
        case .failure(let error):
            failures.append(Failure(id: track.id, title: track.title, reason: "\(error)"))
        }
        progress = (job.written.count + failures.count, job.writable.count)
    }

    private func finish(_ job: Job) {
        // The files' new size and date, so the next scan doesn't read them again.
        library.replaceTracks(job.written.compactMap { w in
            library.track(id: w.id).map { var t = $0; t.size = w.size; t.modified = w.modified; return t }
        })
        progress = nil
        let skipped = job.changed - job.writable.count
        var parts = ["Saved \(LibraryFormat.count(job.changed, "track"))", "tags written to \(LibraryFormat.count(job.written.count, "file"))"]
        if skipped > 0 { parts.append("\(skipped) library-only (format can't be tagged)") }
        if !failures.isEmpty { parts.append("\(failures.count) failed") }
        if cancelled { parts.append("stopped early") }
        lastMessage = parts.joined(separator: " · ") + "."
    }
}

/// meimei LibraryFormat: counts, sizes and "ago" in the Library window's words.
enum LibraryFormat {
    static func bytes(_ n: Int) -> String { n == 0 ? "—" : Format.bytes(Int64(n)) }

    static func ago(_ date: Date?, now: Date = MusicLibrary.now()) -> String {
        guard let date else { return "never" }
        let s = now.timeIntervalSince1970 - date.timeIntervalSince1970
        if s < 60 { return "just now" }
        let (n, unit): (Int, String) = s < 3600 ? (Int(s / 60), "min.") : s < 86_400 ? (Int(s / 3600), "hr.")
            : s < 7 * 86_400 ? (Int(s / 86_400), Int(s / 86_400) == 1 ? "day" : "days") : (Int(s / (7 * 86_400)), "wk.")
        return "\(n) \(unit) ago"
    }

    static func count(_ n: Int, _ noun: String) -> String { n == 1 ? "1 \(noun)" : "\(n) \(noun)s" }
}
