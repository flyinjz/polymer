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
/// is ready the bar draws as a line.
@MainActor
@Observable
final class Waveforms {
    static let shared = Waveforms()
    static let bins = 240

    private var made: [UUID: Waveform] = [:]
    @ObservationIgnored private var pending: Set<UUID> = []
    @ObservationIgnored private var order: [UUID] = []

    func waveform(for track: MusicTrack?, library: MusicLibrary) -> Waveform? {
        guard let track else { return nil }
        if let w = made[track.id] { return w }
        guard pending.insert(track.id).inserted else { return nil }
        let path = track.path, channels = track.channels, frames = track.frames, files = library.files, id = track.id, bins = Self.bins
        Task { [weak self] in
            let levels = await Task.detached(priority: .utility) { Self.levels(path: path, channels: channels, frames: frames, files: files, bins: bins) }.value
            guard let self, let levels else { return }          // stays pending: a file that cannot be read is not retried
            self.pending.remove(id)
            self.made[id] = Waveform(levels)
            self.order.append(id)
            if self.order.count > 64 { self.made[self.order.removeFirst()] = nil }
        }
        return nil
    }

    /// RMS of each of `bins` slices of the file, scaled so the loudest is 1; nil when nothing could be read.
    nonisolated static func levels(path: String, channels: Int, frames: Int, files: any FileSystem, bins: Int) -> [Float]? {
        guard frames > 0, channels > 0, bins > 0 else { return nil }
        let stream = AudioFileStream(path: path, channels: channels, files: files)
        var sums = [Double](repeating: 0, count: bins), counts = [Int](repeating: 0, count: bins)
        var frame = 0
        while frame < frames {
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

/// The idle fade (`idleFade` seconds, 0 off): once nobody has touched any window for that long, the
/// top bar, the player bar and the browse and playlists panes dim; any input brings them back at
/// once. Looks twice a second while on; nothing runs while off.
@MainActor
@Observable
final class IdleFade {
    private(set) var idle = false
    @ObservationIgnored private var watch: Task<Void, Never>?

    func run(after seconds: Double) {
        watch?.cancel()
        watch = nil
        if idle { idle = false }
        guard seconds > 0 else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                let now = UserActivity.idleSeconds >= seconds
                if now != self.idle { self.idle = now }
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
