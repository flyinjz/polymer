// Deterministic scratch library for headless renders and checks:
// "Artist N", "Record N-M", "Echo N M" (artist N, record M, track K). No files, no randomness.

struct FixtureTrack: Equatable {
    let artist: String
    let album: String
    let title: String
    let number: Int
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
}
