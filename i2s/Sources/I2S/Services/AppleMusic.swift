// Apple Music through the Music app on this Mac (`Platform.systemMusic`): the library it syncs,
// subscription songs included, and its player. MusicKit would also bring the whole catalog and play
// without the Music app, but only in an app signed with a paid Apple developer membership.
import Polymer

enum AppleMusicLibrary {
    static let prefix = "applemusic:"

    static func read(_ music: any SystemMusic, folder: String) async throws(ServiceProblem) -> StreamingLibrary {
        let found: SystemMusicLibrary
        do { found = try await music.library() } catch { throw ServiceProblem(error) }
        return make(found, folder: folder)
    }

    static func make(_ found: SystemMusicLibrary, folder: String) -> StreamingLibrary {
        var out = StreamingLibrary(), ids: [String: UUID] = [:]
        for s in found.songs {
            // One cover for the album, asked from the first of its songs.
            let key = s.hasArtwork ? StreamingID.cover(prefix + (s.albumID.isEmpty || s.album.isEmpty ? s.id : s.albumID)) : nil
            if let key, out.covers[key] == nil { out.covers[key] = s.id }
            var t = MusicTrack.streamed(prefix + s.id, kind: .appleMusic, folder: folder, title: s.title, artist: s.artist, album: s.album,
                                        albumArtist: s.albumArtist, duration: s.duration, coverKey: key)
            t.genre = s.genre
            t.composer = s.composer.isEmpty ? nil : s.composer
            t.trackNumber = s.trackNumber; t.discNumber = s.discNumber; t.year = s.year
            if s.sampleRate > 0 { t.sampleRate = s.sampleRate }
            t.plays = s.plays
            t.lastPlayed = s.lastPlayed.map { Date(timeIntervalSince1970: $0) }
            t.added = Date(timeIntervalSince1970: s.added)
            ids[s.id] = t.id
            out.tracks.append(t)
        }
        out.playlists = found.playlists.map { p in
            MusicPlaylist(id: StreamingID.uuid(prefix + "playlist:" + p.id), name: p.name, trackIDs: p.songs.compactMap { ids[$0] })
        }
        return out
    }
}

/// The Music app as i2s's player. It takes one song at a time; i2s starts the next.
struct AppleMusicPlayer: RemotePlayer {
    let music: any SystemMusic
    var lookahead: Int { 1 }
    var pollSeconds: Double { 10 }      // Music says when it pauses or changes song; this only corrects the clock.

    func play(_ uris: [String], at seconds: Double) async throws(ServiceProblem) {
        guard let uri = uris.first, uri.hasPrefix(AppleMusicLibrary.prefix) else { return }
        try await tell(.play(id: String(uri.dropFirst(AppleMusicLibrary.prefix.count)), at: seconds))
    }
    func pause() async throws(ServiceProblem) { try await tell(.pause) }
    func resume() async throws(ServiceProblem) { try await tell(.resume) }
    func seek(to seconds: Double) async throws(ServiceProblem) { try await tell(.seek(seconds)) }
    func setVolume(_ volume: Double) async throws(ServiceProblem) { try await tell(.volume(volume)) }

    func state() async throws(ServiceProblem) -> RemoteState? {
        do {
            let s = try await music.state()
            return RemoteState(uri: s.id.map { AppleMusicLibrary.prefix + $0 }, position: s.position, isPlaying: s.isPlaying, volume: s.volume)
        } catch { throw ServiceProblem(error) }
    }

    private func tell(_ command: SystemMusicCommand) async throws(ServiceProblem) {
        do { try await music.perform(command) } catch { throw ServiceProblem(error) }
    }
}

extension ServiceProblem {
    init(_ e: SystemMusicError) { self.init(kind: e.needsPermission ? .notAllowed : .other, message: e.message) }
}
