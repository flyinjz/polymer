import Polymer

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

extension ScratchLibrary {
    /// Seconds of audio per fixture track.
    static let trackSeconds = 24.0

    /// Pitch of track `index`: a pentatonic ladder from A3, so neighbours sound different.
    static func frequency(index: Int) -> Double {
        let steps = [0, 2, 4, 7, 9]
        let semitones = steps[index % 5] + 12 * (index / 5 % 3)
        return 220 * Math.exp(Double(semitones) * 0.057762265046662105)   // 2^(n/12)
    }

    /// Stereo interleaved samples for `frameCount` frames from `start`: a soft sine with a short
    /// fade at both ends, slightly different phase per ear so the stereo field is not mono.
    static func tone(index: Int, start: Int, frameCount: Int, sampleRate: Double) -> [Double] {
        let f = frequency(index: index)
        let total = Int(trackSeconds * sampleRate), fade = Int(0.02 * sampleRate)
        var out = [Double](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let n = start + i
            let t = Double(n) / sampleRate
            let env = min(1, Double(min(n, total - n)) / Double(fade))
            let a = 0.18 * env
            out[2 * i] = a * Math.sin(2 * Double.pi * f * t)
            out[2 * i + 1] = a * Math.sin(2 * Double.pi * f * 1.002 * t)
        }
        return out
    }
}
