// What we share: the library's files under names others see, a list for whoever browses us, and the
// words of every name for whoever searches. Made off the main actor; never changes once made.
import Polymer

struct SlskShares: Sendable {
    struct Entry: Sendable { let local: String; let size: UInt64; let file: SlskFile }

    static let none = SlskShares([], roots: [])

    let folders: [SlskFolder]
    /// The whole list as the message that carries it.
    let list: [UInt8]
    private let entries: [Entry]
    private let byPath: [String: Int]
    /// Which entries have a word, in order.
    private let byWord: [String: [Int32]]

    var count: Int { entries.count }

    /// `tracks`: songs of the library; others see "Music\folder\file", from the library folder in `roots` that holds it. A song
    /// outside them all, or in a hidden folder, is left out: where it lies would say more than its name (a user's, a disk's).
    init(_ tracks: [MusicTrack], roots: [String]) {
        // The deepest first, for one folder inside another; several get their own name in front.
        let roots = Set(roots).sorted { $0.utf8.count > $1.utf8.count }.map { ($0 + "/", roots.count > 1 ? Path.fileName($0) + "\\" : "") }
        var entries: [Entry] = [], byPath: [String: Int] = [:], byWord: [String: [Int32]] = [:], folders: [String: [SlskFile]] = [:]
        for t in tracks {
            guard let (root, front) = roots.first(where: { t.path.hasPrefix($0.0) }) else { continue }
            let parts = t.path.utf8.dropFirst(root.utf8.count).split(separator: 0x2F).map { String(Substring($0)) }
            let name = "Music\\" + front + parts.joined(separator: "\\")
            guard byPath[name] == nil, !parts.contains(where: { $0.utf8.first == 0x2E }) else { continue }
            let file = SlskFile(path: SlskPath(name), size: UInt64(max(0, t.size)),
                                bitrate: t.isLossless || t.duration <= 0 ? nil : Int((Double(t.size) * 8 / t.duration / 1000).rounded()),
                                seconds: Int(t.duration), sampleRate: t.isLossless ? t.sampleRate : nil, bitDepth: t.isLossless ? t.bitDepth : nil)
            byPath[name] = entries.count
            for w in Set(Self.words(name)) { byWord[w, default: []].append(Int32(entries.count)) }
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
        var lists: [[Int32]] = [], not: [[Int32]] = []
        for part in query.lowercased().split(separator: " ") {
            let minus = part.hasPrefix("-")
            for w in Self.words(part) {
                if let l = byWord[w] { if minus { not.append(l) } else { lists.append(l) } } else if !minus { return [] }
            }
        }
        // The rarest word leads; the others are looked up, not walked through.
        lists.sort { $0.count < $1.count }
        guard let rarest = lists.first else { return [] }
        func has(_ l: [Int32], _ v: Int32) -> Bool {
            var low = 0, high = l.count
            while low < high { let mid = (low + high) / 2; if l[mid] < v { low = mid + 1 } else { high = mid } }
            return low < l.count && l[low] == v
        }
        var out: [SlskFile] = []
        for i in rarest where lists.dropFirst().allSatisfy({ has($0, i) }) && !not.contains(where: { has($0, i) }) {
            let f = entries[Int(i)].file
            if !phrases.isEmpty { let name = f.path.text.lowercased(); if phrases.contains(where: { name.contains($0) }) { continue } }
            out.append(f)
            if out.count == limit { break }
        }
        return out
    }

    static func words(_ s: some StringProtocol) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
