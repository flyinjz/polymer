import Polymer

/// Live bar spectrum of what is playing (meimei `SpectrumView`, solid style: the pgr look has no
/// gradients). A `TimelineView` polls the shared analyzer at up to 60 Hz and eases toward each
/// frame; only its `Canvas` redraws, so nothing else in the window is evaluated. The timeline
/// stops 1.5 s after playback pauses, once the bars have fallen.
struct SpectrumView: View, Equatable {
    let analyzer: SpectrumAnalyzer
    let isPlaying: Bool
    var bandCount = 24
    var barSpacing = 2.0
    var showPeaks = true
    @State private var motion = SpectrumMotion()
    @State private var asleep = true
    @State private var sleeping: Task<Void, Never>?
    @Environment(\.theme) private var theme

    nonisolated static func == (a: SpectrumView, b: SpectrumView) -> Bool {
        a.analyzer === b.analyzer && a.isPlaying == b.isPlaying && a.bandCount == b.bandCount && a.barSpacing == b.barSpacing && a.showPeaks == b.showPeaks
    }

    var body: some View {
        let accent = theme.colors.accent, motion = motion, analyzer = analyzer
        let count = bandCount, spacing = barSpacing, peaks = showPeaks
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: asleep)) { timeline in
            Canvas { g, size in
                analyzer.refresh()
                motion.step(toward: analyzer.barLevels(count: count), at: timeline.time)
                Self.draw(motion, in: &g, size: size, spacing: spacing, peaks: peaks, color: accent)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: isPlaying, initial: true) { _, playing in
            sleeping?.cancel()
            if playing { asleep = false; return }
            sleeping = Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled { asleep = true }
            }
        }
    }

    static func draw(_ m: SpectrumMotion, in g: inout GraphicsContext, size: Size, spacing: Double, peaks: Bool, color: Color) {
        let count = m.levels.count
        guard count > 0, size.width > 0, size.height > 0 else { return }
        let gap = min(spacing, size.width / Double(count) * 0.5)
        let bar = max(1, (size.width - gap * Double(count - 1)) / Double(count)), h = size.height
        for i in 0..<count {
            let x = Double(i) * (bar + gap)
            let height = max(1, m.levels[i] * h)
            g.fill(Path(rect: Rect(x: x, y: h - height, width: bar, height: height)), with: .color(color))
            if peaks, m.peaks[i] > 0.02 {
                let y = h - m.peaks[i] * h
                g.fill(Path(rect: Rect(x: x, y: max(0, y - 1.5), width: bar, height: 1.5)), with: .color(color.opacity(0.9)))
            }
        }
    }
}

/// Per-frame bar state (meimei `SpectrumMotion`): fast attack, gravity-style release, and peak
/// caps that hold briefly before falling. Allocates only when the band count changes.
final class SpectrumMotion {
    private(set) var levels: [Double] = []
    private(set) var peaks: [Double] = []
    private var hold: [Double] = []
    private var last: Double?

    func step(toward target: [Double], at now: Double) {
        if levels.count != target.count {
            levels = [Double](repeating: 0, count: target.count)
            peaks = levels; hold = levels
        }
        let dt = min(0.1, max(0, now - (last ?? now)))
        last = now
        for i in target.indices {
            let goal = target[i]
            if goal > levels[i] { levels[i] += (goal - levels[i]) * min(1, dt * 28) } else { levels[i] = max(goal, levels[i] - dt * 1.4) }
            if levels[i] >= peaks[i] {
                peaks[i] = levels[i]; hold[i] = 0.55
            } else if hold[i] > 0 {
                hold[i] -= dt
            } else {
                peaks[i] = max(levels[i], peaks[i] - dt * 0.7)
            }
        }
    }
}
