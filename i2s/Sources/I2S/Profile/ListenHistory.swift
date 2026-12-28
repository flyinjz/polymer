// Ported from meimei macOS/Models/ListenHistory.swift (the app side of the listening history)
// without the Keychain and Secure Enclave pieces: the log is opened off the main actor at
// launch and appended to off it, one write after another. `ListenTracker` times what is
// actually heard and is driven by `Player` where it counts plays (`recordPlay`).
import Polymer

/// The history as the app sees it: opened off the main actor at launch, then appended to as
/// listens finish.
@MainActor
@Observable
final class ListenHistory {
    static let folderName = "History"

    private(set) var listens: [Listen] = []
    private(set) var report = ListenLog.Report()
    private(set) var isReady = false
    /// Why the history couldn't be opened, if it couldn't.
    private(set) var failure: String?
    /// Called with each listen once it's on disk.
    @ObservationIgnored var onListen: ((Listen) -> Void)?

    @ObservationIgnored private var log: ListenLog?
    /// The write in flight; the next one waits for it.
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Listens kept in memory only (screens, a headless run).
    @ObservationIgnored private var memoryDevice: UUID?

    var device: UUID? { log?.identity.device ?? memoryDevice }
    var stats: ListenStats { ListenStats(listens) }

    init() {}

    /// A history in memory holding `listens` (screens and checks; nothing is written).
    init(preview listens: [Listen], device: UUID) {
        self.listens = listens
        memoryDevice = device
        report.accepted = listens.count
        isReady = true
    }

    /// Opens the history kept in `<dataFolder>/History` off the main actor.
    func open(dataFolder: String, files: any FileSystem = Platform.files) {
        let dir = Path.join(dataFolder, Self.folderName)
        pending = Task { [weak self] in
            let result = await Task.detached { () -> Result<ListenLog, any Error> in
                do { return .success(try ListenLog(dir: dir, files: files, now: MusicLibrary.now())) } catch { return .failure(error) }
            }.value
            self?.opened(result)
        }
    }

    private func opened(_ result: Result<ListenLog, any Error>) {
        switch result {
        case .success(let log):
            self.log = log
            listens = log.listens
            report = log.report
            if !log.report.isClean {
                Platform.process.writeStandardError("i2s: history check: \(log.report.accepted) accepted, \(log.report.rejected) rejected, "
                                                    + "\(log.report.implausible) implausible, \(log.report.gaps) gaps\n")
            }
        case .failure(let error):
            failure = String(describing: error)
            Platform.process.writeStandardError("i2s: history could not be opened: \(failure!)\n")
        }
        isReady = true
    }

    func record(_ listen: Listen, now: Date = MusicLibrary.now()) {
        guard let log else {
            if memoryDevice != nil { listens.append(listen); report.accepted += 1; onListen?(listen) }
            return
        }
        let previous = pending
        pending = Task { [weak self] in
            await previous?.value
            let result = await Task.detached { () -> Result<Listen, any Error> in
                do { return .success(try log.append(listen, now: now)) } catch { return .failure(error) }
            }.value
            switch result {
            case .success(let l):
                self?.listens.append(l)
                self?.report.accepted += 1
                self?.onListen?(l)
            case .failure(let error):
                Platform.process.writeStandardError("i2s: listen not recorded: \(error)\n")
            }
        }
    }

    /// Off: finished listens are not kept (Settings). What is there stays.
    @ObservationIgnored var records = true

    /// Forgets every listen; the history starts again, empty.
    func clear() {
        let previous = pending, log = log
        pending = Task { [weak self] in
            await previous?.value
            if let log { await Task.detached { log.clear() }.value }
            self?.listens = []
            self?.report = ListenLog.Report()
        }
    }

    /// Waits for the open and the writes in flight.
    func settle() async { await pending?.value }
}

/// Times how long the current track is actually heard and hands finished listens to the
/// history. Time counts only while playing with the volume above zero, by the monotonic
/// clock: seeking ahead or changing the date adds nothing. Every full play counts, repeat-one
/// included (`Player` begins a new listen wherever it counts a play).
@MainActor
final class ListenTracker {
    let history: ListenHistory
    /// The monotonic clock in seconds and the wall clock (checks set their own).
    var uptime: () -> Double = { let d = Platform.clock.uptime; return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
    var now: () -> Date = { MusicLibrary.now() }
    private var track: MusicTrack?
    private var startedAt: Date?
    private var heard = 0.0
    private var audibleSince: Double?

    init(history: ListenHistory) { self.history = history }

    /// The playing track changed or started again from the top: the last listen ends here.
    func begin(_ t: MusicTrack?, audible: Bool) {
        finish()
        track = t
        setAudible(audible)
    }

    /// Playing with the volume above zero, or not (called on every player refresh: cheap).
    func setAudible(_ playing: Bool) {
        let audible = playing && track != nil
        if audible, audibleSince == nil {
            audibleSince = uptime()
            if startedAt == nil { startedAt = now() }
        } else if !audible, let since = audibleSince {
            heard += uptime() - since
            audibleSince = nil
        }
    }

    /// Ends the current listen; records it if it was heard long enough.
    func finish() {
        if let since = audibleSince { heard += uptime() - since }
        defer { track = nil; startedAt = nil; heard = 0; audibleSince = nil }
        guard history.records, let t = track, let startedAt, let device = history.device,
              ListenRules.counts(heard: heard, duration: t.duration) else { return }
        history.record(Listen(id: UUID(), trackID: t.id, trackKey: Listen.key(for: t), title: t.title, artist: t.displayArtist,
                              album: t.album, albumArtist: t.albumArtist, trackDuration: t.duration, startedAt: startedAt,
                              endedAt: now(), heardSeconds: heard, device: device), now: now())
    }
}
