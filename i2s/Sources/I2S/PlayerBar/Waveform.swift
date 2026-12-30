import Polymer

/// A track's loudness over its length, for the waveform seek bar (`SliderStyleOption.waveform`):
/// `bins` values from 0 to 1, the RMS of each slice against the loudest slice.
final class Waveform: Sendable {
    let levels: [Float]
    init(_ levels: [Float]) { self.levels = levels }

    /// The level at `t` (0 at the start, 1 at the end).
    func level(at t: Double) -> Double {
        guard !levels.isEmpty else { return 0 }
        return Double(levels[min(levels.count - 1, max(0, Int(t * Double(levels.count))))])
    }
}

/// The waveforms of tracks played this session. A track's is read once, off the main actor, the
/// first time the waveform seek bar shows it (the file is decoded once more, start to end); until it
/// is ready the bar draws as a line. One file is read at a time: skipping through songs cancels the reading of the one
/// left, so quick skips never pile up decodes.
@MainActor
@Observable
final class Waveforms {
    static let shared = Waveforms()
    static let bins = 240

    private var made: [UUID: Waveform] = [:]
    /// Files that could not be read: not tried again this session.
    @ObservationIgnored private var unreadable: Set<UUID> = []
    @ObservationIgnored private var order: [UUID] = []
    @ObservationIgnored private var reading: (id: UUID, task: Task<Void, Never>)?

    func waveform(for track: MusicTrack?, library: MusicLibrary) -> Waveform? {
        guard let track, track.uri == nil else { return nil }
        if let w = made[track.id] { return w }
        guard !unreadable.contains(track.id), reading?.id != track.id else { return nil }
        reading?.task.cancel()
        let path = track.path, channels = track.channels, frames = track.frames, files = library.files, id = track.id, bins = Self.bins
        let job = Task.detached(priority: .utility) { Self.levels(path: path, channels: channels, frames: frames, files: files, bins: bins) }
        reading = (id, Task { [weak self] in
            // Cancelling this task cancels the reading too.
            let levels = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard let self, !Task.isCancelled else { return }
            if self.reading?.id == id { self.reading = nil }
            guard let levels else { self.unreadable.insert(id); return }
            self.made[id] = Waveform(levels)
            self.order.append(id)
            if self.order.count > 64 { self.made[self.order.removeFirst()] = nil }
        })
        return nil
    }

    /// RMS of each of `bins` slices of the file, scaled so the loudest is 1; nil when nothing could be read.
    nonisolated static func levels(path: String, channels: Int, frames: Int, files: any FileSystem, bins: Int) -> [Float]? {
        guard frames > 0, channels > 0, bins > 0 else { return nil }
        let stream = AudioFileStream(path: path, channels: channels, files: files)
        var sums = [Double](repeating: 0, count: bins), counts = [Int](repeating: 0, count: bins)
        var frame = 0
        while frame < frames {
            if Task.isCancelled { return nil }
            let chunk = stream.read(frame, 65_536)
            if chunk.isEmpty { break }
            var i = chunk.startIndex
            while i + channels <= chunk.endIndex {
                var v = 0.0
                for c in 0..<channels { v += chunk[i + c] * chunk[i + c] }
                let b = min(bins - 1, frame * bins / frames)
                sums[b] += v / Double(channels)
                counts[b] += 1
                i += channels
                frame += 1
            }
        }
        guard frame > 0 else { return nil }
        var levels = [Float](repeating: 0, count: bins)
        for b in 0..<bins where counts[b] > 0 { levels[b] = Float((sums[b] / Double(counts[b])).squareRoot()) }
        let top = levels.max() ?? 0
        return top > 0 ? levels.map { $0 / top } : nil
    }
}

/// A time whose digits change one at a time (Flip digits): a changed character drops in over
/// 120 ms while the others stay. Reduced motion shows the change at once (Polymer drops the move).
struct FlipText: View {
    let text: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                ZStack {
                    ForEach([ch], id: \.self) { c in Text(String(c)).transition(Self.flip) }
                }
            }
        }
    }

    static let flip = AnyTransition.asymmetric(insertion: AnyTransition.opacity.combined(with: .offset(y: -5)),
                                               removal: AnyTransition.opacity.combined(with: .offset(y: 5)))
        .animation(Animation.easeOut(duration: 0.12))
}

/// The idle fade (`idleFade` seconds, 0 off): once nobody has touched any window for that long, the top bar, the
/// player bar and the browse and playlists panes dim; any input brings them back at once. Nothing polls: one sleep runs
/// until the time could be up (and again for what is left after input), and while dimmed only Polymer's input hook
/// is waiting, which undims at once.
@MainActor
@Observable
final class IdleFade {
    private(set) var idle = false
    @ObservationIgnored private var seconds = 0.0
    @ObservationIgnored private var watch: Task<Void, Never>?

    func run(after seconds: Double) {
        self.seconds = max(0, seconds)
        if self.seconds > 0 {
            UserActivity.onInput = { [weak self] in self?.touched() }
        } else {
            UserActivity.onInput = nil
        }
        if idle { idle = false }
        restart()
    }

    private func touched() {
        guard idle else { return }
        idle = false
        restart()
    }

    private func restart() {
        watch?.cancel()
        watch = nil
        guard seconds > 0 else { return }
        let seconds = seconds
        watch = Task { [weak self] in
            while !Task.isCancelled {
                let left = seconds - UserActivity.idleSeconds
                if left <= 0 {
                    if let self, !self.idle { self.idle = true }
                    return
                }
                try? await Task.sleep(for: .milliseconds(Int(left * 1000) + 20))
            }
        }
    }
}

private enum IdleDimKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// The window has been left alone for the idle fade's time: the chrome dims.
    var idleDim: Bool {
        get { self[IdleDimKey.self] }
        set { self[IdleDimKey.self] = newValue }
    }
}

extension View {
    /// Dims to 35 % while the window is left alone, slowly; back at once on any input. Stays hit-testable.
    func idleDimmed(_ dim: Bool) -> some View {
        opacity(dim ? 0.35 : 1).animation(dim ? Animation.easeOut(duration: 0.8) : nil, value: dim)
    }
}
