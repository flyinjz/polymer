// The Soulseek engine as the store sees it. meimei's `SlskClient` (sockets, the wire codec,
// peers) is phase 2; its calls are this protocol's methods so the real client drops in behind
// it. Until then `FakeSoulseekNetwork` answers in process: no sockets, no DNS, nothing leaves
// the machine. Ported from meimei macOS/App/FakeSlskNetwork.swift (alice, the taken name, the
// search answer, the message echo, alice browsing our shares) with a few more fake users so
// the pages have something to show.
import Polymer

@MainActor
protocol SoulseekNetwork: AnyObject {
    /// Every event, on the main actor.
    var onEvent: (SlskEvent) -> Void { get set }
    func connect(_ credentials: SlskCredentials)
    func disconnect()
    func search(_ query: String, token: UInt32)
    func search(_ query: String, user: String, token: UInt32)
    func browse(_ user: String)
    func message(_ user: String, _ text: String)
    /// Fetches a file into `destination` (a local path).
    func download(id: UUID, user: String, path: String, size: UInt64, to destination: String)
    func cancelDownload(_ id: UUID)
    func setShares(_ index: SlskShareIndex)
    func setUploadSlots(_ n: Int)
    /// Brings Raven Tunnel up with a WireGuard config: its loopback port, or why not.
    func startTunnel(_ config: String) -> Result<UInt16, TunnelError>
    func stopTunnel()
}

struct TunnelError: Error, Sendable { let message: String }

/// A WireGuard configuration as Raven Tunnel reads it (meimei RavenTunnel.describe).
enum TunnelConfig {
    struct Summary: Equatable, Sendable { var endpoint: String; var address: String }

    static func describe(_ text: String) -> Result<Summary, TunnelError> {
        var section = "", values: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingWhitespace
            if line.hasPrefix("[") { section = line.lowercased(); continue }
            guard let eq = line.firstIndex(of: "="), !line.hasPrefix("#") else { continue }
            let key = String(line[..<eq]).trimmingWhitespace.lowercased(), value = String(line[line.index(after: eq)...]).trimmingWhitespace
            values[section + key] = value
        }
        for (key, name) in [("[interface]privatekey", "PrivateKey"), ("[interface]address", "Address"),
                            ("[peer]publickey", "PublicKey"), ("[peer]endpoint", "Endpoint")] where (values[key] ?? "").isEmpty {
            return .failure(TunnelError(message: "The configuration has no \(name)."))
        }
        let address = values["[interface]address"]!.split(separator: ",").first.map { String($0.split(separator: "/").first ?? $0) } ?? ""
        return .success(Summary(endpoint: values["[peer]endpoint"]!, address: address.trimmingWhitespace))
    }
}

/// The network in process. `advance(_:)` moves its clock; with `live` a task advances it while
/// anything is pending (the app), otherwise checks drive it step by step.
@MainActor
final class FakeSoulseekNetwork: SoulseekNetwork {
    var onEvent: (SlskEvent) -> Void = { _ in }

    struct Peer {
        let name: String
        let folders: [SlskFolder]
        let freeSlot: Bool
        let speed: Int
        let queue: Int
        /// Seconds before its search reply arrives.
        let delay: Double
        /// Refuses downloads with this reason.
        var refuses: String? = nil
    }

    private struct Job {
        let id: UUID
        let user: String
        let path: String
        let size: UInt64
        let destination: String
        var bytes: UInt64 = 0
        var phase = 0
        var wait: Double
    }

    let files: any FileSystem
    let live: Bool
    private(set) var now: Double = 0
    private(set) var loggedInAs: String?
    /// What we share, as alice saw it when she browsed.
    private(set) var browsedFolders: [SlskFolder]?
    /// Private messages sent through the fake (user, text).
    private(set) var delivered: [(String, String)] = []
    private var shares = SlskShareIndex.empty
    private var pending: [(at: Double, event: SlskEvent)] = []
    private var jobs: [Job] = []
    private var driver: Task<Void, Never>?
    let peers: [Peer]

    /// alice's file (meimei's), and its bytes.
    static let aliceFile = SlskFile(path: "Music\\Test Album\\01 Test Song.flac", size: 300_000, ext: "flac",
                                    duration: 200, sampleRate: 44_100, bitDepth: 16)

    static func bytes(for path: String, size: UInt64) -> [UInt8] {
        var seed = UInt32(truncatingIfNeeded: path.utf8.reduce(7) { $0 &* 31 &+ Int($1) })
        return (0..<Int(size)).map { i in seed = seed &* 1_103_515_245 &+ 12_345; return UInt8(truncatingIfNeeded: (seed >> 16) ^ UInt32(i)) }
    }

    init(files: any FileSystem, live: Bool = false) {
        self.files = files
        self.live = live
        peers = Self.catalogue()
    }

    // MARK: Commands

    func connect(_ c: SlskCredentials) {
        disconnectNow()
        if c.username == "taken" {
            schedule(0.2, .loginFailed(reason: "INVALIDPASS"))
            return
        }
        loggedInAs = c.username
        schedule(0.05, .listening(port: c.route.listens ? c.listenPort : nil))
        schedule(0.2, .loggedIn(greeting: "Welcome to the test network", seenAs: "203.0.113.24"))
        schedule(0.3, .connections(1))
        // A private message from alice, as the server relays it.
        schedule(0.6, .message(user: "alice", text: "hello from alice", sent: Date(timeIntervalSince1970: 1_800_000_000)))
        if shares.fileCount > 0 {
            schedule(0.8, .trace("peer", "alice  connected directly  127.0.0.1:2235"))
            schedule(0.9, .sharesRequested(user: "alice"))
            browsedFolders = shares.folders
        }
    }

    func disconnect() {
        guard loggedInAs != nil else { return }
        disconnectNow()
        emit(.disconnected(reason: nil))
    }

    private func disconnectNow() {
        loggedInAs = nil
        pending = []
        for j in jobs { emit(.download(SlskTransferUpdate(id: j.id, state: .failed("Disconnected."), bytes: j.bytes, size: j.size))) }
        jobs = []
    }

    func search(_ query: String, token: UInt32) { answer(query, token: token, from: peers) }

    func search(_ query: String, user: String, token: UInt32) { answer(query, token: token, from: peers.filter { $0.name == user }) }

    private func answer(_ query: String, token: UInt32, from asked: [Peer]) {
        guard loggedInAs != nil else { return }
        let words = query.lowercased().split(separator: " ").map(String.init)
        let wanted = words.filter { !$0.hasPrefix("-") }, unwanted = words.filter { $0.hasPrefix("-") }.map { String($0.dropFirst()) }
        for peer in asked {
            let files = peer.folders.flatMap(\.files).filter { f in
                let text = f.path.lowercased()
                return wanted.allSatisfy(text.has) && !unwanted.contains(where: text.has)
            }
            guard !files.isEmpty else { continue }
            schedule(peer.delay, .searchReply(SlskSearchReply(username: peer.name, token: token, files: files,
                                                               freeSlot: peer.freeSlot, speed: peer.speed, queue: peer.queue)))
        }
    }

    func browse(_ user: String) {
        guard loggedInAs != nil else { return }
        schedule(0, .trace("peer", "\(user)  file list requested"))
        guard let peer = peers.first(where: { $0.name == user }) else {
            schedule(0.4, .trace("peer", "\(user)  no address  the server knows no listening port"))
            schedule(2, .trace("peer", "\(user)  unreachable"))
            schedule(2, .browse(user: user, folders: nil))
            return
        }
        schedule(0.3, .trace("peer", "\(user)  connected directly  198.51.100.7:2234"))
        let total = peer.folders.reduce(0) { $0 + $1.files.count } * 120
        schedule(0.5, .browseProgress(user: user, received: total / 2, total: total))
        schedule(0.8, .browse(user: user, folders: peer.folders))
    }

    func message(_ user: String, _ text: String) {
        guard loggedInAs != nil else { return }
        delivered.append((user, text))
        if user == "alice" { schedule(0.5, .message(user: "alice", text: "got: " + text, sent: Date(timeIntervalSince1970: 1_800_000_000))) }
    }

    func download(id: UUID, user: String, path: String, size: UInt64, to destination: String) {
        guard loggedInAs != nil else {
            emit(.download(SlskTransferUpdate(id: id, state: .failed("Not connected."), bytes: 0, size: size)))
            return
        }
        jobs.append(Job(id: id, user: user, path: path, size: size, destination: destination, wait: 0.2))
        startDriver()
    }

    func cancelDownload(_ id: UUID) { jobs.removeAll { $0.id == id } }

    func setShares(_ index: SlskShareIndex) { shares = index }

    func setUploadSlots(_ n: Int) {}

    func startTunnel(_ config: String) -> Result<UInt16, TunnelError> {
        TunnelConfig.describe(config).map { _ in 9050 }
    }

    func stopTunnel() {}

    // MARK: Time

    /// Moves the fake's clock: due events fire, transfers move on.
    func advance(_ seconds: Double) {
        now += seconds
        while let i = pending.firstIndex(where: { $0.at <= now + 1e-9 }) {
            let e = pending.remove(at: i).event
            emit(e)
        }
        for i in jobs.indices.reversed() where i < jobs.count {
            step(i, seconds)
        }
    }

    private func step(_ i: Int, _ dt: Double) {
        var j = jobs[i]
        guard let peer = peers.first(where: { $0.name == j.user }) else {
            jobs.remove(at: i)
            emit(.download(SlskTransferUpdate(id: j.id, state: .failed("User is offline."), bytes: 0, size: j.size)))
            return
        }
        j.wait -= dt
        guard j.wait <= 1e-9 else { jobs[i] = j; return }
        switch j.phase {
        case 0:
            if let reason = peer.refuses {
                jobs.remove(at: i)
                emit(.download(SlskTransferUpdate(id: j.id, state: .failed(SlskReasons.plain(reason)), bytes: 0, size: j.size, denial: reason)))
                return
            }
            if peer.queue > 0 {
                emit(.download(SlskTransferUpdate(id: j.id, state: .remoteQueued(place: peer.queue), bytes: 0, size: j.size)))
                j.wait = Double(peer.queue) * 0.2
            }
            j.phase = 1
        case 1:
            emit(.download(SlskTransferUpdate(id: j.id, state: .connecting, bytes: 0, size: j.size)))
            j.phase = 2
            j.wait = 0.1
        default:
            j.bytes = min(j.size, j.bytes + UInt64(Double(peer.speed) * dt))
            if j.bytes >= j.size {
                jobs.remove(at: i)
                try? files.createDirectory(Path.parent(j.destination))
                do {
                    try files.write(Self.bytes(for: j.path, size: j.size), to: j.destination)
                    emit(.download(SlskTransferUpdate(id: j.id, state: .done(j.destination), bytes: j.size, size: j.size)))
                } catch {
                    emit(.download(SlskTransferUpdate(id: j.id, state: .failed("Could not save the file."), bytes: j.bytes, size: j.size)))
                }
                return
            }
            emit(.download(SlskTransferUpdate(id: j.id, state: .downloading, bytes: j.bytes, size: j.size)))
        }
        jobs[i] = j
    }

    private func schedule(_ after: Double, _ event: SlskEvent) {
        pending.append((now + after, event))
        startDriver()
    }

    private func emit(_ e: SlskEvent) { onEvent(e) }

    private func startDriver() {
        guard live, driver == nil else { return }
        driver = Task { @MainActor [weak self] in
            while let self, !self.pending.isEmpty || !self.jobs.isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
                self.advance(0.1)
            }
            self?.driver = nil
        }
    }

    // MARK: The fake users

    private static func catalogue() -> [Peer] {
        func f(_ p: String, _ size: UInt64, _ ext: String, br: Int? = nil, sr: Int? = nil, bd: Int? = nil, d: Int) -> SlskFile {
            SlskFile(path: p, size: size, ext: ext, bitrate: br, duration: d, sampleRate: sr, bitDepth: bd)
        }
        func album(_ folder: String, _ count: Int, _ ext: String, _ size: UInt64, br: Int? = nil, sr: Int? = nil, bd: Int? = nil,
                   extras: [String] = []) -> SlskFolder {
            let tracks = (1...count).map { f(folder + "\\" + Format.pad($0, 2) + " Track." + ext, size, ext, br: br, sr: sr, bd: bd, d: 180) }
            return SlskFolder(path: folder, files: tracks + extras.map { f(folder + "\\" + $0, 2_000, String($0.split(separator: ".").last ?? ""), d: 0) })
        }
        return [
            Peer(name: "alice", folders: [SlskFolder(path: "Music\\Test Album", files: [aliceFile])],
                 freeSlot: true, speed: 900_000, queue: 0, delay: 0.2),
            Peer(name: "tapehiss", folders: [album("Music\\Boards of Canada\\2002 - Geogaddi [FLAC 24-96]", 23, "flac", 480_000, sr: 96_000, bd: 24,
                                                   extras: ["cover.jpg", "01 Track.lrc"])],
                 freeSlot: true, speed: 4_800_000, queue: 0, delay: 0.3),
            Peer(name: "northern_lights", folders: [album("share\\BoC\\Geogaddi (2002)", 23, "mp3", 92_000, br: 320)],
                 freeSlot: false, speed: 1_200_000, queue: 6, delay: 0.5),
            Peer(name: "warp_archive", folders: [album("Electronic\\Boards Of Canada - Geogaddi", 23, "flac", 310_000, sr: 44_100, bd: 16)],
                 freeSlot: true, speed: 900_000, queue: 0, delay: 0.6, refuses: "Please share files first"),
            Peer(name: "lowfreq", folders: [album("Rips\\Boards of Canada\\Geogaddi (Warp, WARPCD101)", 23, "m4a", 70_000, br: 256)],
                 freeSlot: false, speed: 300_000, queue: 41, delay: 0.8),
            Peer(name: "cassette_ghost", folders: [SlskFolder(path: "incoming\\singles", files: [
                f("incoming\\singles\\Boards of Canada - Dawn Chorus.mp3", 81_000, "mp3", br: 320, d: 236)])],
                 freeSlot: true, speed: 2_100_000, queue: 0, delay: 0.4),
            Peer(name: "hexagon_sun", folders: [album("lossless\\BoC\\2002 Geogaddi", 23, "flac", 300_000, sr: 44_100, bd: 16, extras: ["folder.png"])],
                 freeSlot: false, speed: 2_600_000, queue: 2, delay: 0.7),
        ]
    }
}
