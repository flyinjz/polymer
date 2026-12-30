// What we share: the library's files under names others see, a list for whoever browses us, and the
// words of every name for whoever searches. Made off the main actor; never changes once made.
import Polymer

struct SlskShares: Sendable {
    struct Entry: Sendable { let local: String; let size: UInt64; let file: SlskFile }

    static let none = SlskShares([])

    let folders: [SlskFolder]
    /// The whole list as the message that carries it.
    let list: [UInt8]
    private let entries: [Entry]
    private let byPath: [String: Int]
    private let byWord: [String: [Int]]

    var count: Int { entries.count }

    /// `tracks`: songs of the library; others see "Music\folder\file", where `root` is taken off the front.
    init(_ tracks: [MusicTrack], root: String = "") {
        var entries: [Entry] = [], byPath: [String: Int] = [:], byWord: [String: [Int]] = [:], folders: [String: [SlskFile]] = [:]
        for t in tracks {
            let inside = !root.isEmpty && t.path.hasPrefix(root + "/") ? String(t.path.dropFirst(root.count + 1))
                : t.path.split(separator: "/").suffix(3).joined(separator: "/")
            let name = "Music\\" + inside.split(separator: "/").joined(separator: "\\")
            guard byPath[name] == nil else { continue }
            let file = SlskFile(path: SlskPath(name), size: UInt64(max(0, t.size)),
                                bitrate: t.isLossless || t.duration <= 0 ? nil : Int((Double(t.size) * 8 / t.duration / 1000).rounded()),
                                seconds: Int(t.duration), sampleRate: t.isLossless ? t.sampleRate : nil, bitDepth: t.isLossless ? t.bitDepth : nil)
            byPath[name] = entries.count
            for w in Set(Self.words(name)) { byWord[w, default: []].append(entries.count) }
            folders[file.path.folder, default: []].append(file)
            entries.append(Entry(local: t.path, size: file.size, file: file))
        }
        self.entries = entries; self.byPath = byPath; self.byWord = byWord
        self.folders = folders.keys.sorted().map { SlskFolder(path: SlskPath($0), files: folders[$0]!) }
        list = SlskPeer.shares(self.folders)
    }

    func find(_ path: String) -> Entry? { byPath[path].map { entries[$0] } }

    /// Files whose name has every word of `query` and none written with a minus; nothing for a phrase the server bars.
    func search(_ query: String, excluding phrases: [String], limit: Int = 100) -> [SlskFile] {
        var want: [String] = [], not: Set<Int> = []
        for part in query.lowercased().split(separator: " ") {
            if part.hasPrefix("-") { for w in Self.words(part.dropFirst()) { not.formUnion(byWord[w] ?? []) } } else { want += Self.words(part) }
        }
        guard !want.isEmpty else { return [] }
        let lists = want.map { byWord[$0] ?? [] }.sorted { $0.count < $1.count }
        guard var found = lists.first, !found.isEmpty else { return [] }
        for l in lists.dropFirst() { let s = Set(l); found.removeAll { !s.contains($0) } }
        return found.lazy.filter { !not.contains($0) }.map { entries[$0].file }
            .filter { f in !phrases.contains { f.path.text.lowercased().contains($0) } }.prefix(limit).map { $0 }
    }

    static func words(_ s: some StringProtocol) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
