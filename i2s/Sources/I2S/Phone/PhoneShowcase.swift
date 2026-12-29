import Polymer

/// The phone screens' sample library: twelve albums with flat geometric covers (the browser
/// prototype's), stored as real pictures so the screens show what a library with art looks like.
@MainActor
enum PhoneShowcase {
    struct Album {
        let title: String, artist: String, year: Int, genre: String
        let format: String, bits: Int, rate: Int
        let colors: [UInt32], pattern: String
        let songs: [String]
    }

    static let albums: [Album] = [
        Album(title: "Night Ferry", artist: "Orla Vance", year: 2021, genre: "Electronic", format: "FLAC", bits: 24, rate: 48_000,
              colors: [0x0F1D3A, 0xF0C34A, 0x3F6FD1], pattern: "arc",
              songs: ["Night Ferry", "Harbour", "Lanterns", "Crosscurrent", "Shoreline", "Undertow", "Port of Call", "First Light"]),
        Album(title: "Static Hours", artist: "North Arcade", year: 1997, genre: "Electronic", format: "FLAC", bits: 24, rate: 96_000,
              colors: [0x5A2A86, 0xB6EA5C], pattern: "sun",
              songs: ["Afterglow", "Late Bloom", "Kite", "Interlude", "Ember", "Ninth Floor", "Halfway", "Small Hours", "Satellite", "Outro"]),
        Album(title: "Paper Season", artist: "Marlow Fen", year: 2023, genre: "Dream Pop", format: "FLAC", bits: 24, rate: 96_000,
              colors: [0x4B3A2C, 0x6FE3E0, 0xE9DCC7], pattern: "stripes",
              songs: ["Paper Season", "Lilac", "Swimmer", "Featherweight", "Pale Fire", "Ondine", "Seaglass", "Afterimage"]),
        Album(title: "Low Gardens", artist: "Kestrel Unit", year: 2020, genre: "Folk", format: "ALAC", bits: 16, rate: 44_100,
              colors: [0x2C56A0, 0xEFD35A], pattern: "block",
              songs: ["Monument", "Undertow", "Lantern", "Paper Boats", "Cascade", "Daybreak", "Overpass"]),
        Album(title: "Silver Rooms", artist: "Field Notes", year: 2017, genre: "Jazz", format: "FLAC", bits: 24, rate: 192_000,
              colors: [0x11134F, 0xC8F25C], pattern: "thin",
              songs: ["Room Tone", "Blue Hour", "Second Line", "Velvet Static", "Brass Weather", "Five Rooms", "Last Call"]),
        Album(title: "Concrete Bloom", artist: "Tessellate", year: 2015, genre: "Techno", format: "WAV", bits: 24, rate: 96_000,
              colors: [0xD9D6CF, 0x16161A, 0xE2552D], pattern: "checker",
              songs: ["Concrete Bloom", "Rebar", "Tessellate", "Floodlight", "Substation", "Grid Lock", "Pressure"]),
        Album(title: "Silver Lines", artist: "Cinder Club", year: 2010, genre: "Indie Rock", format: "FLAC", bits: 24, rate: 96_000,
              colors: [0x24572D, 0xD257E8], pattern: "split",
              songs: ["Running Water", "Neon Dust", "Short Wave", "Fever Dream", "Highline", "Arcade Ghosts", "Monument", "Cascade"]),
        Album(title: "Glasshouse", artist: "Juniper Row", year: 2024, genre: "Soul", format: "FLAC", bits: 24, rate: 96_000,
              colors: [0xE8A23A, 0x7A1F2B, 0xF6E3C2], pattern: "rings",
              songs: ["Glasshouse", "Sunroom", "Honey", "Slow Burn", "Window Seat", "Golden Hour", "Stay"]),
        Album(title: "Slow Gardens", artist: "Field Notes", year: 2019, genre: "Ambient", format: "FLAC", bits: 24, rate: 48_000,
              colors: [0xB8403F, 0x5AA0E6], pattern: "low",
              songs: ["Moss", "Slow Gardens", "Fern Light", "Hours Like Water", "Mist Bank", "Lull"]),
        Album(title: "Hollow Maps", artist: "Hollow Pines", year: 2002, genre: "Hip-Hop", format: "FLAC", bits: 16, rate: 44_100,
              colors: [0x7F7C40, 0x8A63E0, 0xC7C08A], pattern: "bars",
              songs: ["Departure", "Turnstile", "Copper Wire", "Signal Fires", "Northbound", "Low Tide", "Glass Eye", "Lantern Street"]),
        Album(title: "Quiet Machines", artist: "North Arcade", year: 2004, genre: "Electronic", format: "MP3", bits: 0, rate: 44_100,
              colors: [0xE9E6DE, 0x2A2A2A, 0x3366FF], pattern: "dots",
              songs: ["Relay", "Quiet Machines", "Cold Start", "Idle Loop", "Carrier", "Night Shift"]),
        Album(title: "Harbour Lights", artist: "Marlow Fen", year: 2019, genre: "Dream Pop", format: "FLAC", bits: 24, rate: 96_000,
              colors: [0x1C3B3A, 0xF08A5D, 0x9FD3C7], pattern: "offset",
              songs: ["Harbour Lights", "Breakwater", "Salt", "Driftwood", "Lighthouse Keeper", "Tidal"]),
    ]

    static let lyrics = """
    [00:08.00]The ferry leaves at nine tonight
    [00:14.50]Lanterns low across the bay
    [00:21.00]I keep the harbour in my sight
    [00:27.50]Until the shoreline slips away
    [00:34.00]Count the lights along the pier
    [00:40.50]Every one a year gone by
    [00:47.00]Hold the rail and hold it near
    [00:53.50]Night ferry under open sky
    [01:00.00]And the water keeps the time
    [01:06.50]Folding over, line by line
    [01:13.00]Night ferry, carry me
    [01:19.50]Out past the harbour, out to sea
    """

    @MainActor private static var built: MusicLibrary?

    /// The library, its covers stored and decoded; built once per run.
    @MainActor static func library() -> MusicLibrary {
        if let built { return built }
        let lib = MusicLibrary(dataFolder: "/showcase/Data", musicFolder: "/showcase/Music",
                               files: InMemoryFileSystem(), watcher: HeadlessFileWatcher())
        let now = MusicLibrary.now().timeIntervalSinceReferenceDate
        var tracks: [MusicTrack] = []
        for (a, album) in albums.enumerated() {
            let key = lib.artwork.store(PNG.encode(cover(album, seed: a)))
            for (k, title) in album.songs.enumerated() {
                let n = tracks.count, seconds = 168 + (n * 37) % 140
                var bytes = [UInt8](repeating: 0, count: 16)
                bytes[13] = 0x50; bytes[14] = UInt8(n >> 8 & 0xFF); bytes[15] = UInt8(n & 0xFF)
                tracks.append(MusicTrack(
                    id: UUID(bytes: bytes), path: "/showcase/Music/\(album.artist)/\(album.title)/\(k + 1) \(title).flac",
                    title: title, artist: album.artist, album: album.title, albumArtist: album.artist, trackNumber: k + 1,
                    discNumber: 1, year: album.year, genre: album.genre, duration: Double(seconds), format: album.format,
                    bitDepth: album.bits, sampleRate: album.rate, channels: 2, frames: seconds * album.rate, size: 0, modified: 0,
                    added: Date(timeIntervalSinceReferenceDate: now - Double(album.year == 2024 ? 2 : 400 - a * 30) * 86_400),
                    plays: (n * 7) % 23, lastPlayed: nil, liked: n % 5 == 1, coverKey: key))
            }
        }
        lib.preview(tracks: tracks)
        // Decoded now, so a single headless frame has them.
        for album in lib.albums { for px in [96, 192, 384, 768] { _ = lib.coverNow(album.coverKey, pixels: px) } }
        built = lib
        return lib
    }

    /// A flat geometric cover at 384 px, a little grain over it. Each shape is painted only inside
    /// its own box, so a debug build on a slow Simulator draws all twelve in seconds.
    static func cover(_ album: Album, seed: Int) -> Bitmap {
        let n = 384, s = Double(n)
        func rgb(_ c: UInt32) -> (UInt8, UInt8, UInt8) { (UInt8(c >> 16 & 0xFF), UInt8(c >> 8 & 0xFF), UInt8(c & 0xFF)) }
        let back = rgb(album.colors[0]), fore = rgb(album.colors[1]), fore2 = rgb(album.colors.count > 2 ? album.colors[2] : album.colors[1])
        var b = Bitmap(width: n, height: n, fill: (back.0, back.1, back.2, 255))
        func paint(_ c: (UInt8, UInt8, UInt8), box: (Double, Double, Double, Double) = (0, 0, 1, 1), _ inside: (Double, Double) -> Bool) {
            func span(_ a: Double, _ b: Double) -> Range<Int> { max(0, Int((a * s).rounded(.down)) - 1)..<min(n, Int((b * s).rounded(.up)) + 1) }
            for y in span(box.1, box.3) {
                for x in span(box.0, box.2) {
                    var hits = 0
                    for sy in 0..<2 { for sx in 0..<2 where inside((Double(x) + 0.25 + Double(sx) * 0.5) / s, (Double(y) + 0.25 + Double(sy) * 0.5) / s) { hits += 1 } }
                    guard hits > 0 else { continue }
                    let t = Double(hits) / 4, o = (y * n + x) * 4
                    func mix(_ a: UInt8, _ v: UInt8) -> UInt8 { UInt8((Double(a) + (Double(v) - Double(a)) * t).rounded()) }
                    b.pixels[o] = mix(b.pixels[o], c.0); b.pixels[o + 1] = mix(b.pixels[o + 1], c.1); b.pixels[o + 2] = mix(b.pixels[o + 2], c.2)
                }
            }
        }
        func disc(_ c: (UInt8, UInt8, UInt8), _ cx: Double, _ cy: Double, _ r: Double) {
            paint(c, box: (cx - r, cy - r, cx + r, cy + r)) { x, y in (x - cx) * (x - cx) + (y - cy) * (y - cy) <= r * r }
        }
        var rand = UInt32(truncatingIfNeeded: seed &* 2654435761 &+ 12345)
        func next() -> Double { rand = rand &* 1664525 &+ 1013904223; return Double(rand >> 8) / Double(1 << 24) }
        switch album.pattern {
        case "sun": disc(fore, 0.5, 0.53, 0.22)
        case "block": paint(fore, box: (0.14, 0.4, 0.86, 0.74)) { x, y in x >= 0.14 && x <= 0.86 && y >= 0.4 && y <= 0.74 }
        case "stripes":
            for i in 0..<9 where i % 2 == 1 || i % 4 == 0 {
                let h = 1.0 / 9, top = Double(i) * h + h * 0.18
                paint(i % 2 == 1 ? fore : fore2, box: (0, top, 1, top + h * 0.64)) { _, y in y >= top && y <= top + h * 0.64 }
            }
        case "thin": paint(fore) { _, y in var t = 0.06; while t < 1 { if y >= t && y <= t + 0.026 { return true }; t += 0.085 }; return false }
        case "split": paint(fore) { x, y in y >= 0.38 + (1 - x) * 0.62 }
        case "low": paint(fore, box: (0.16, 0.7, 0.5, 0.82)) { x, y in x >= 0.16 && x <= 0.5 && y >= 0.7 && y <= 0.82 }
        case "rings":
            paint(fore) { x, y in
                let d = ((x - 0.5) * (x - 0.5) + (y - 0.62) * (y - 0.62)).squareRoot()
                guard d >= 0.06 - 0.017, d <= 0.72 else { return false }
                let k = ((d - 0.06) / 0.075).rounded()
                return abs(d - (0.06 + k * 0.075)) <= 0.017 && Int(k) % 2 == 0
            }
            paint(fore2) { x, y in
                let d = ((x - 0.5) * (x - 0.5) + (y - 0.62) * (y - 0.62)).squareRoot()
                guard d >= 0.06 - 0.017, d <= 0.72 else { return false }
                let k = ((d - 0.06) / 0.075).rounded()
                return abs(d - (0.06 + k * 0.075)) <= 0.017 && Int(k) % 2 == 1
            }
        case "dots":
            for i in 1...7 { for j in 1...7 { disc(i == 5 && j == 3 ? fore2 : fore, Double(i) / 8, Double(j) / 8, 0.18 / 8) } }
        case "arc":
            paint(fore2, box: (0, 0.64, 1, 1)) { _, y in y >= 0.64 }
            paint(fore, box: (0.26, 0.4, 0.74, 0.64)) { x, y in y <= 0.64 && (x - 0.5) * (x - 0.5) + (y - 0.64) * (y - 0.64) <= 0.24 * 0.24 }
            for i in 0..<5 { let top = 0.68 + Double(i) * 0.06, h = 0.008 + Double(i) * 0.004; paint(back, box: (0, top, 1, top + h)) { _, y in y >= top && y <= top + h } }
        case "bars":
            for i in 0..<11 {
                let w = 1.0 / 11, h = 0.18 + next() * 0.62, left = Double(i) * w + w * 0.14
                paint(i % 3 == 1 ? fore2 : fore, box: (left, 1 - h, left + w * 0.72, 1)) { x, y in x >= left && x <= left + w * 0.72 && y >= 1 - h }
            }
        case "checker":
            for i in 0..<6 { for j in 2..<6 where (i + j) % 2 == 1 {
                let c = i == 4 && j == 3 ? fore2 : fore, l = Double(i) / 6, t = Double(j) / 6
                paint(c, box: (l, t, l + 1.0 / 6, t + 1.0 / 6)) { x, y in x >= l && x <= l + 1.0 / 6 && y >= t && y <= t + 1.0 / 6 }
            } }
        case "offset":
            paint(fore, box: (0.16, 0.2, 0.62, 0.66)) { x, y in x >= 0.16 && x <= 0.62 && y >= 0.2 && y <= 0.66 }
            paint(fore2, box: (0.38, 0.38, 0.84, 0.84)) { x, y in x >= 0.38 && x <= 0.84 && y >= 0.38 && y <= 0.84 }
        default: break
        }
        for i in stride(from: 0, to: b.pixels.count, by: 4) {
            let g = Int((next() - 0.5) * 12)
            for c in 0..<3 { b.pixels[i + c] = UInt8(max(0, min(255, Int(b.pixels[i + c]) + g))) }
        }
        return b
    }
}
