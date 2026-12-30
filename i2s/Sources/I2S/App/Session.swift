import Polymer

/// What comes back when i2s opens: level, shuffle and repeat always; the queue and the place in the
/// song, and the library page, as Settings asks. Kept in `<data>/session.json` (small, every few
/// seconds while something changes) and `<data>/queue.json` (only when the queue changes).
@MainActor
final class SessionKeeper {
    struct State: Codable, Equatable, Sendable {
        var volume = 1.0
        var shuffle = false
        var repeats = "off"
        var place = 0
        var position = 0.0
        var section = "all"
    }
    struct Queue: Codable, Equatable, Sendable {
        var tracks: [String] = []
        var order: [Int] = []
    }
    static let stateFile = "session.json", queueFile = "queue.json"

    private let player: Player, browser: Browser, settings: AppSettings
    private let folder: String, files: any FileSystem
    private var saved: State?
    private var savedQueue = -1
    private var loop: Task<Void, Never>?

    init(player: Player, browser: Browser, settings: AppSettings, folder: String, files: any FileSystem = Platform.files) {
        self.player = player; self.browser = browser; self.settings = settings
        self.folder = folder; self.files = files
    }

    /// Restores the last session into a player with nothing loaded, then keeps saving.
    func start() {
        guard loop == nil else { return }
        restore()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.save()
            }
        }
    }

    func restore() {
        func read<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
            (try? files.read(Path.join(folder, name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        guard let s = read(Self.stateFile, State.self) else { return }
        player.setVolume(s.volume)
        player.restoreModes(shuffle: s.shuffle, repeat: s.repeats == "all" ? .all : s.repeats == "one" ? .one : .off)
        if settings.data.rememberLastView, let section = LibrarySection(key: s.section), exists(section) { browser.open(section) }
        guard settings.data.resumeLastSession, let q = read(Self.queueFile, Queue.self), q.order.indices.contains(s.place) else { return }
        // Songs that have left the library leave the queue.
        var tracks: [MusicTrack] = [], moved: [Int: Int] = [:]
        for (i, id) in q.tracks.enumerated() {
            guard let t = UUID(uuidString: id).flatMap({ player.library.track(id: $0) }) else { continue }
            moved[i] = tracks.count
            tracks.append(t)
        }
        guard Set(q.order).count == q.order.count, let current = moved[q.order[s.place]] else { return }
        let order = q.order.compactMap { moved[$0] }
        player.restore(tracks, order: order, at: order.firstIndex(of: current) ?? 0, position: s.position)
    }

    private func exists(_ section: LibrarySection) -> Bool {
        switch section {
        case .playlist(let id): browser.library.playlist(id) != nil
        case .album(let key): browser.library.albums.contains { $0.key == key }
        default: true
        }
    }

    /// Writes what changed since the last time. While a streaming service shows, the last session
    /// of the user's own music stays as it was.
    func save() {
        guard player.library.service == nil else { return }
        let s = State(volume: player.volume, shuffle: player.shuffle, repeats: "\(player.repeatMode)", place: player.orderPos,
                      position: (player.position * 10).rounded() / 10, section: browser.section.key)
        if player.queueRevision != savedQueue {
            savedQueue = player.queueRevision
            let q = Queue(tracks: player.queue.map(\.id.uuidString), order: player.order)
            write(q, to: Self.queueFile)
        }
        if s != saved {
            saved = s
            write(s, to: Self.stateFile)
        }
    }

    /// Before quitting: the place in the song as it is now, on disk when this returns.
    func finishSaving() {
        guard loop != nil else { return }
        let was = synchronous
        synchronous = true
        defer { synchronous = was }
        savedQueue = -1
        saved = nil
        save()
    }

    private func write<T: Encodable & Sendable>(_ value: T, to name: String) {
        let folder = folder, files = files
        let run: @Sendable () -> Void = {
            guard let bytes = try? JSONEncoder().encode(value) else { return }
            try? files.createDirectory(folder)
            try? files.writeAtomically(bytes, to: Path.join(folder, name))
        }
        guard let queue = queues[name] else { return }
        if synchronous { queue.now(run) } else { queue.later(run) }
    }
    /// Checks write at once, and so does quitting.
    var synchronous = false
    private let queues = [SessionKeeper.stateFile: SaveQueue(), SessionKeeper.queueFile: SaveQueue()]
}
