// The Soulseek values the app works with, from meimei macOS/Soulseek/SlskWire.swift and
// SlskClient.swift, without the wire codec, sockets or zlib (phase 2): files, folders, search
// replies, transfer states and updates, what we share, the route, and the engine's events.
// Paths on the network use backslashes; local paths are plain strings (no URL type here).
import Polymer

struct SlskFile: Hashable, Sendable {
    var path: String { didSet { derive() } }
    var size: UInt64
    var ext: String { didSet { derive() } }
    var bitrate: Int?
    var duration: Int?
    var vbr: Bool = false
    var sampleRate: Int?
    var bitDepth: Int?

    /// Worked out once from the path: search filters and result lists ask
    /// for these for every file, many times over.
    private(set) var name = ""
    private(set) var lowerName = ""
    /// The format from the extension, normalized ("aif" is "aiff"); see `kind`.
    private(set) var baseKind = ""
    /// A music format (`SlskFile.audioKinds`).
    private(set) var isAudio = false
    /// Lossless by extension alone; m4a/mp4 also need a bit depth (ALAC).
    private(set) var losslessKind = false
    /// m4a/mp4: ALAC with a bit depth, AAC without.
    private(set) var isMPEG4 = false

    init(path: String, size: UInt64, ext: String, bitrate: Int? = nil, duration: Int? = nil, vbr: Bool = false,
         sampleRate: Int? = nil, bitDepth: Int? = nil) {
        self.path = path
        self.size = size
        self.ext = ext
        self.bitrate = bitrate
        self.duration = duration
        self.vbr = vbr
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        derive()
    }

    private mutating func derive() {
        name = path.lastIndex(of: "\\").map { String(path[path.index(after: $0)...]) } ?? path
        lowerName = name.lowercased()
        var e = ext.lowercased()
        if e.hasPrefix(".") { e.removeFirst() }
        if e.isEmpty, let dot = lowerName.lastIndex(of: ".") { e = String(lowerName[lowerName.index(after: dot)...]) }
        switch e {
        case "aif": baseKind = "aiff"
        case "oga": baseKind = "ogg"
        default: baseKind = e
        }
        isMPEG4 = baseKind == "m4a" || baseKind == "mp4"
        isAudio = isMPEG4 || Self.audioKinds.contains(baseKind)
        losslessKind = SearchFilters.lossless.contains(baseKind)
    }

    var folder: String {
        guard let i = path.lastIndex(of: "\\") else { return "" }
        return String(path[..<i])
    }
}

struct SlskFolder: Sendable {
    var path: String
    var files: [SlskFile]
}

struct SlskSearchReply: Sendable {
    var username: String
    var token: UInt32
    var files: [SlskFile]
    var freeSlot: Bool
    var speed: Int
    var queue: Int
}

enum SlskTransferState: Equatable, Sendable {
    case queued
    case requesting
    case remoteQueued(place: Int)
    case connecting
    case downloading
    /// The file's local path.
    case done(String)
    case failed(String)

    var isFinished: Bool {
        switch self { case .done, .failed: return true; default: return false }
    }
    var isWaitingOnPeer: Bool {
        switch self { case .requesting, .remoteQueued, .queued: return true; default: return false }
    }
}

struct SlskTransferUpdate: Sendable {
    var id: UUID
    var state: SlskTransferState
    var bytes: UInt64
    var size: UInt64
    var denial: String?
    var user: String? = nil
    var path: String? = nil
}

/// What we share: the folders and each file's real location. Built off the main actor;
/// immutable once made.
final class SlskShareIndex: Sendable {
    static let empty = SlskShareIndex(folders: [], locations: [:])

    let folders: [SlskFolder]
    let fileCount: Int
    private let locations: [String: (path: String, size: UInt64)]

    init(folders: [SlskFolder], locations: [String: (path: String, size: UInt64)]) {
        self.folders = folders
        self.locations = locations
        fileCount = folders.reduce(0) { $0 + $1.files.count }
    }

    func lookup(_ path: String) -> (path: String, size: UInt64)? { locations[path] }

    /// Walks `roots` for files (hidden ones skipped); virtual paths start at each root's name.
    static func build(_ roots: [String], files fs: any FileSystem) -> SlskShareIndex {
        var folders: [String: [SlskFile]] = [:]
        var locations: [String: (path: String, size: UInt64)] = [:]
        func walk(_ dir: String, _ relative: [String], _ rootName: String) {
            guard let names = try? fs.list(dir) else { return }
            for name in names where !name.hasPrefix(".") {
                let path = Path.join(dir, name)
                guard let info = try? fs.info(path) else { continue }
                if info.isDirectory { walk(path, relative + [name], rootName); continue }
                let virtual = ([rootName] + relative + [name]).joined(separator: "\\")
                let folder = ([rootName] + relative).joined(separator: "\\")
                let ext = name.lastIndex(of: ".").map { String(name[name.index(after: $0)...]).lowercased() } ?? ""
                folders[folder, default: []].append(SlskFile(path: virtual, size: UInt64(info.size), ext: ext))
                locations[virtual] = (path, UInt64(info.size))
            }
        }
        for root in roots { walk(root, [], Path.fileName(root)) }
        let list = folders.keys.sorted().map { SlskFolder(path: $0, files: folders[$0]!.sorted { $0.path < $1.path }) }
        return SlskShareIndex(folders: list, locations: locations)
    }
}

/// Peers' refusal reasons, in plain words.
enum SlskReasons {
    static let requiresSharing = "Declined: this user only uploads to peers who share files."

    static func plain(_ reason: String) -> String {
        let r = reason.lowercased()
        if r.contains("banned") { return "Declined: you are banned by this user." }
        if r.contains("not shared") { return "Declined: the file is no longer shared." }
        if r.contains("too many files") || r.contains("too many megabytes") { return "Declined: per-user queue limit reached." }
        if r.contains("share") || r.contains("leech") { return SlskReasons.requiresSharing }
        if r.contains("pending shutdown") { return "Declined: the user is going offline." }
        if r.contains("file read error") { return "Remote file read error." }
        if r.contains("queued") { return "Queued by the remote user." }
        return reason.isEmpty ? "Declined by the remote user." : "Declined: \(reason)"
    }
}

/// How connections leave this machine (meimei SlskRoute): directly, through a SOCKS5 proxy, or
/// through Raven Tunnel. Only settings here; the connections themselves are phase 2.
struct SlskRoute: Sendable, Equatable {
    /// `tunnel` is Raven Tunnel: SOCKS5 to the WireGuard tunnel's loopback endpoint.
    enum Mode: String, Codable, Sendable, CaseIterable { case direct, socks5, tunnel }

    var mode: Mode = .direct
    var proxyHost = ""
    var proxyPort: UInt16 = 1080
    var proxyUser = ""
    var proxyPassword = ""
    /// IPv4 resolvers the user typed (preferred first). Empty: the system resolver.
    var dnsServers: [String] = []
    /// Listen for peers dialing in. Never through a SOCKS proxy.
    var acceptIncoming = true

    var viaProxy: Bool { mode == .socks5 || mode == .tunnel }
    var listens: Bool { acceptIncoming && !viaProxy }

    /// A dotted IPv4 address: four numbers 0–255, nothing else.
    static func isIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy(\.isASCII) && p.allSatisfy(\.isNumber) && (Int(p) ?? 256) <= 255
        }
    }
}

/// What the store signs in with. The password goes to the network and is never stored.
struct SlskCredentials: Sendable {
    var host = "server.slsknet.org"
    var port: UInt16 = 2242
    var username: String
    var password: String
    var listenPort: UInt16 = 2234
    var route = SlskRoute()
}

/// What the network tells the store (meimei SlskClient.Event).
enum SlskEvent: Sendable {
    case loggedIn(greeting: String, seenAs: String?)
    case loginFailed(reason: String)
    case disconnected(reason: String?)
    case listening(port: UInt16?)
    case searchReply(SlskSearchReply)
    case download(SlskTransferUpdate)
    case upload(SlskTransferUpdate)
    case browse(user: String, folders: [SlskFolder]?)
    /// A user's file list arriving: bytes so far of the whole (compressed).
    case browseProgress(user: String, received: Int, total: Int)
    /// Another user asked for our share list or our user info.
    case sharesRequested(user: String)
    case infoRequested(user: String)
    case message(user: String, text: String, sent: Date)
    /// Open peer connections, reported when the number changes.
    case connections(Int)
    /// A line for the log: what the engine is doing with peers ("peer", "alice  connected directly").
    case trace(String, String)
}
