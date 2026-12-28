// On-demand online lyrics (LRCLIB + lyrics.ovh) and album cover (iTunes Search API) lookup.
// Uses `Platform.http` (headless fake in tests; native TLS client on desktop) so it is 100%
// cross-platform and only runs on explicit user request.
import Polymer

enum OnlineLookup {
    /// Settings, General: whether anything may be looked up at all.
    @MainActor static var allowed = true

    struct LyricsResult: Sendable {
        let text: String
        let source: String
    }

    /// Percent-encodes a query component using pure Swift stdlib (RFC 3986 unreserved set).
    static func urlEncode(_ s: String) -> String {
        let hex: [Character] = ["0","1","2","3","4","5","6","7","8","9","A","B","C","D","E","F"]
        var out = ""
        for b in s.utf8 {
            let isUnreserved = (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39) || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E
            if isUnreserved {
                out.unicodeScalars.append(Unicode.Scalar(b))
            } else {
                out.append("%")
                out.append(hex[Int(b >> 4)])
                out.append(hex[Int(b & 0xF)])
            }
        }
        return out
    }

    /// Fetches synced (preferred) or plain lyrics from LRCLIB, falling back to lyrics.ovh.
    static func fetchLyrics(title: String, artist: String, album: String, duration: Double) async -> LyricsResult? {
        let t = title.trimmingSpaces, a = artist.trimmingSpaces, al = album.trimmingSpaces
        guard !t.isEmpty else { return nil }
        // 1. LRCLIB exact match
        var exactURL = "https://lrclib.net/api/get?track_name=\(urlEncode(t))&artist_name=\(urlEncode(a))"
        if !al.isEmpty { exactURL += "&album_name=\(urlEncode(al))" }
        if duration > 1 { exactURL += "&duration=\(Int(duration.rounded()))" }
        if let resp = try? await Platform.http.get(exactURL), resp.status == 200,
           let json = try? JSON.parse(resp.body),
           let found = pickLrcLib(json) {
            return found
        }
        // 2. LRCLIB search fallback
        let q = [a, t].filter { !$0.isEmpty }.joined(separator: " ")
        let searchURL = "https://lrclib.net/api/search?q=\(urlEncode(q))"
        if let resp = try? await Platform.http.get(searchURL), resp.status == 200,
           let json = try? JSON.parse(resp.body),
           let arr = json.array {
            // Prefer any result with synced lyrics.
            for item in arr {
                if let synced = item["syncedLyrics"]?.string?.trimmingSpaces, !synced.isEmpty {
                    return LyricsResult(text: synced, source: "LRCLIB")
                }
            }
            for item in arr {
                if let found = pickLrcLib(item) { return found }
            }
        }
        // 3. lyrics.ovh plain fallback
        if !a.isEmpty {
            let ovhURL = "https://api.lyrics.ovh/v1/\(urlEncode(a))/\(urlEncode(t))"
            if let resp = try? await Platform.http.get(ovhURL), resp.status == 200,
               let json = try? JSON.parse(resp.body),
               let plain = json["lyrics"]?.string?.trimmingSpaces, !plain.isEmpty {
                return LyricsResult(text: plain, source: "lyrics.ovh")
            }
        }
        return nil
    }

    private static func pickLrcLib(_ json: JSON) -> LyricsResult? {
        if let synced = json["syncedLyrics"]?.string?.trimmingSpaces, !synced.isEmpty {
            return LyricsResult(text: synced, source: "LRCLIB")
        }
        if let plain = json["plainLyrics"]?.string?.trimmingSpaces, !plain.isEmpty {
            return LyricsResult(text: plain, source: "LRCLIB")
        }
        return nil
    }

    /// Fetches high-res album artwork bytes from iTunes Search API.
    static func fetchCover(artist: String, album: String, title: String) async -> [UInt8]? {
        let term = [artist, album.isEmpty ? title : album].map(\.trimmingSpaces).filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return nil }
        let url = "https://itunes.apple.com/search?term=\(urlEncode(term))&entity=album&limit=5"
        guard let resp = try? await Platform.http.get(url), resp.status == 200,
              let json = try? JSON.parse(resp.body),
              let results = json["results"]?.array else { return nil }
        for item in results {
            guard let raw = item["artworkUrl100"]?.string else { continue }
            let hiRes = raw.replacing("100x100bb", with: "1000x1000bb")
            if let img = try? await Platform.http.get(hiRes), img.status == 200, !img.body.isEmpty {
                return img.body
            }
        }
        return nil
    }

    /// Fetches lyrics for `track`, applies them live to `store`, and caches `.lrc` beside the file.
    @MainActor
    static func searchLyrics(for track: MusicTrack, into store: LyricsStore) {
        let path = track.path, title = track.title, artist = track.artist, album = track.album, duration = track.duration
        guard allowed else { return }
        store.setSearch(.searching, for: path)
        Task { @MainActor in
            guard let result = await fetchLyrics(title: title, artist: artist, album: album, duration: duration) else {
                store.setSearch(.nothingFound, for: path)
                return
            }
            store.setSearch(.none, for: path)
            // The next song may be playing by now; the file is kept for this one all the same.
            if store.path == path { store.apply(result.text, label: result.source) }
            save(result, for: path, files: Platform.files)
        }
    }

    /// Keeps found lyrics as `<song>.lrc` beside the file. False when it can't be written.
    @discardableResult
    static func save(_ result: LyricsResult, for path: String, files: any FileSystem) -> Bool {
        (try? files.writeAtomically(Array(result.text.utf8), to: LyricsStore.lrcPath(for: path))) != nil
    }

    /// Fetches an online cover for `track` (and all tracks in its album) and saves it to the library.
    @MainActor
    static func searchCover(for track: MusicTrack, in library: MusicLibrary) {
        guard allowed else { return }
        let artist = track.artist, album = track.album, title = track.title, albumKey = track.albumKey, trackID = track.id
        Task { @MainActor in
            guard let bytes = await fetchCover(artist: artist, album: album, title: title) else { return }
            let key = library.artwork.store(bytes)
            var updated: [MusicTrack] = []
            for var t in library.tracks where t.id == trackID || (!album.isEmpty && t.albumKey == albumKey) {
                t.coverKey = key
                updated.append(t)
            }
            if !updated.isEmpty { library.replaceTracks(updated) }
        }
    }
}
