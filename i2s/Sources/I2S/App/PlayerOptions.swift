import Polymer

/// The playback settings the player acts on. The defaults add nothing to the sound: a player made
/// without settings (checks, screens) plays the files as they are.
struct PlayerOptions: Equatable {
    /// Seconds one song fades into the next.
    var crossfade = 0.0
    var shape = CrossfadeShape.smooth
    var fadesAlbums = false
    /// Seconds a pause fades out and playing fades in.
    var pauseFade = 0.0
    var leveling = VolumeLeveling.off
    /// Decibels added to the levelled songs.
    var boost = 0.0
    /// Similar songs follow the queue's last.
    var keepsPlaying = false
    var blend = HeadphoneBlend.off
    /// The output device's name; empty is the system's.
    var device = ""
    var notifies = false
    var shuffleBy = ShuffleBy.songs
    /// Previous restarts a song that has played for three seconds.
    var previousRestarts = true
    /// Seconds the skip commands jump.
    var skip = 10.0
    var countPlay = CountPlay.start
    /// Pause when the output device goes away.
    var pausesOnLoss = false
    /// Each file at its own rate, untouched, with the device to itself (off in checks and screens,
    /// which play through a fixed-rate engine).
    var bitPerfect = false
    /// Bit-perfect with the device to itself.
    var exclusive = false

    static let crossfadeLimit = 12.0

    init() {}

    init(_ d: AppSettingsData) {
        crossfade = min(max(0, d.crossfadeSeconds), Self.crossfadeLimit)
        shape = d.crossfadeShape
        fadesAlbums = d.crossfadeAlbums
        pauseFade = d.softPause ? 0.25 : 0
        leveling = d.volumeLeveling
        boost = min(max(-12, d.levelingBoost), 12)
        keepsPlaying = d.queueEnd == .similar
        blend = d.headphoneBlend
        device = d.outputDevice
        notifies = d.notifyOnSongChange
        shuffleBy = d.shuffleBy
        previousRestarts = d.previousRestarts
        skip = min(max(1, d.skipSeconds), 120)
        countPlay = d.countPlay
        pausesOnLoss = d.pauseOnDisconnect
        bitPerfect = d.bitPerfect
        exclusive = d.bitPerfect && d.exclusiveOutput
    }
}

extension VolumeLeveling {
    /// The gain in dB and the peak for `track`: the wanted tag, else the other one; nil without tags.
    func gain(of track: MusicTrack) -> (gain: Double, peak: Double?)? {
        let song = track.songGain.map { ($0, track.songPeak) }, album = track.albumGain.map { ($0, track.albumPeak) }
        return switch self { case .off: nil; case .song: song ?? album; case .album: album ?? song }
    }
}

/// What the player needs to know about two songs.
enum SongRules {
    /// Whether `next` carries on the recording `last` ends with: the following track of one album.
    static func runsOn(_ next: MusicTrack, from last: MusicTrack) -> Bool {
        guard let a = last.trackNumber, let b = next.trackNumber, !next.album.isEmpty,
              next.album == last.album, next.displayArtist == last.displayArtist else { return false }
        let discA = last.discNumber ?? 1, discB = next.discNumber ?? 1
        return discA == discB ? b == a + 1 : discB == discA + 1 && b == 1
    }

    /// The order `queue` plays in, shuffled, with `first` leading. By albums: each album whole and in its
    /// own order, `first`'s album from there on, and what came before `first` on it last of all.
    static func shuffled(_ queue: [MusicTrack], first: Int, by: ShuffleBy) -> [Int] {
        guard by == .albums, queue.indices.contains(first) else {
            var rest = queue.indices.filter { $0 != first }
            rest.shuffle()
            return [first] + rest
        }
        var albums: [String: [Int]] = [:], keys: [String] = []
        for (i, t) in queue.enumerated() {
            let key = t.album.isEmpty ? t.id.uuidString : t.albumKey
            if albums[key] == nil { keys.append(key) }
            albums[key, default: []].append(i)
        }
        for key in keys { albums[key]!.sort { queue[$0].id == queue[$1].id ? $0 < $1 : MusicTrack.albumOrder(queue[$0], queue[$1]) } }
        let own = keys.first { albums[$0]!.contains(first) }!
        let mine = albums[own]!, at = mine.firstIndex(of: first)!
        keys.removeAll { $0 == own }
        keys.shuffle()
        return Array(mine[at...]) + keys.flatMap { albums[$0]! } + Array(mine[..<at])
    }

    /// Songs that go with `song`: by genre, artist and years, some chance in the order, at most three
    /// an artist. Songs in `avoiding` come only when there are not enough others.
    static func similar(to song: MusicTrack, in tracks: [MusicTrack], avoiding: Set<UUID>, count: Int) -> [MusicTrack] {
        func pick(_ from: [MusicTrack], _ n: Int) -> [MusicTrack] {
            let scored = from.map { t -> (MusicTrack, Double) in
                var s = Double.random(in: 0..<1.5)
                if !song.genre.isEmpty, t.genre == song.genre { s += 3 }
                if t.displayArtist == song.displayArtist { s += 2 }
                if let a = song.year, let b = t.year { s += abs(a - b) <= 5 ? 1 : abs(a - b) <= 10 ? 0.5 : 0 }
                if t.liked { s += 0.5 }
                return (t, s)
            }
            var perArtist: [String: Int] = [:], out: [MusicTrack] = []
            for (t, _) in scored.sorted(by: { $0.1 > $1.1 }) where out.count < n {
                guard perArtist[t.displayArtist, default: 0] < 3 else { continue }
                perArtist[t.displayArtist, default: 0] += 1
                out.append(t)
            }
            return out
        }
        let others = tracks.filter { $0.id != song.id }
        var out = pick(others.filter { !avoiding.contains($0.id) }, count)
        if out.count < count {
            let have = Set(out.map(\.id))
            out += pick(others.filter { !have.contains($0.id) && avoiding.contains($0.id) }, count - out.count)
        }
        return out
    }
}
