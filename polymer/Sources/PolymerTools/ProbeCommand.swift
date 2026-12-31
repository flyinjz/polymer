// `polymer probe`: drives a real, hidden native window through the platform backend
// (input, shortcuts, DPI change, presentation) and checks what the app saw.
// Windows only for now; elsewhere it reports that there is no live probe.
import PolymerBase
import PolymerPlatform
import PolymerRender
import PolymerUI
import PolymerApp
import PolymerBackends
import Synchronization

@MainActor
func probeCommand() throws {
    final class Box { var text = ""; var fired = 0 }
    let box = Box()
    let commands = CommandRegistry()
    commands.register(Command(id: "probe.k", title: "Probe", shortcut: KeyShortcut("k", modifiers: .command)) {
        box.fired += 1
    })
    let app = WindowHost(windowConfig: WindowConfig(), commands: commands) {
        TextField("Type", text: Binding(get: { box.text }, set: { box.text = $0 }))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    guard let report = try PolymerBackends.probeWindow(
        options: app.windowOptions, handlers: app.handlers,
        click: Point(x: 480, y: 320), onOpen: { app.attach($0) }
    ) else {
        print("No live probe on this OS.")
        return
    }

    var failures: [String] = []
    func expect(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }
    expect(report.taskRan, "the probe script did not run")
    expect(box.text == "aB 1\u{1F600}z", "typed text is \"\(box.text)\", expected \"aB 1\u{1F600}z\"")
    expect(box.fired == 1, "Ctrl+K fired the command \(box.fired) times, expected 1")
    expect(report.events.contains { if case .scroll = $0 { return true }; return false }, "no scroll event")
    expect(report.events.contains { if case .resized = $0 { return true }; return false }, "no resize event")
    expect(report.events.contains { if case .closed = $0 { return true }; return false }, "no close event")
    expect(abs(report.scaleAfterDPIChange - 1.5) < 1e-9, "scale after DPI change is \(report.scaleAfterDPIChange), expected 1.5")
    expect(report.presentMatches, "presented pixels differ from the rendered frame")
    for note in report.notes { print("note: \(note)") }
    if failures.isEmpty {
        print("probe: all live window checks passed (\(report.events.count) events)")
    } else {
        for f in failures { print("FAIL: \(f)") }
        Platform.process.exit(1)
    }
}

/// Shows a paused song with a cover in the OS's media controls for a moment. The OS asks for the
/// cover on a thread of its own: code that belongs to the main actor crashes there.
@MainActor
func mediaProbe() async throws {
    let cover = Bitmap(width: 64, height: 64)
    for second in 0..<3 {
        Platform.mediaControls.publish(NowPlaying(title: "Polymer probe", artist: "", album: "", duration: 10, position: Double(second),
                                                  isPlaying: false, artwork: NowPlayingArtwork(bytes: PNG.encode(cover))))
        try await Task.sleep(for: .milliseconds(300))
    }
    Platform.mediaControls.publish(nil)
    print("media: a cover was shown and taken away")
}

/// Opens the default audio output in shared mode, renders silence for a moment, stops,
/// closes and opens it again: proves the device path (open, render thread, stop, release)
/// without making a sound. Never exclusive mode. Skipped when there is no device.
func audioProbe() async throws {
    let backend = Platform.audioOutput
    guard let device = backend.defaultDevice() else {
        print("audio: no output device, skipped")
        return
    }
    // Then the way bit-perfect playback opens it, still shared, at the rate the device has already.
    var rate = device.sampleRates.first ?? 48_000
    for round in 1...3 {
        let calls = Atomic<Int>(0)
        let stream = try backend.openStream(
            device: nil, format: AudioStreamFormat(sampleRate: rate, channelCount: 2, matchesDevice: round == 3)
        ) { samples, _, _ in
            for i in samples.indices { samples[i] = 0 }
            calls.add(1, ordering: .relaxed)
        }
        try stream.start()
        try await Task.sleep(for: .milliseconds(300))
        stream.stop()
        let n = calls.load(ordering: .relaxed)
        guard n > 2 else {
            print("FAIL: audio round \(round): \(n) render callbacks in 300 ms on \(device.name)")
            Platform.process.exit(1)
        }
        let path = stream.path
        guard !path.exclusive else {
            print("FAIL: audio round \(round): took \(device.name) from the other apps")
            Platform.process.exit(1)
        }
        print("audio: round \(round): \(n) silent render callbacks at \(Int(rate)) Hz; device at \(Int(path.deviceRate)) Hz, \(path.encoding), \(path.isAlone ? "alone" : "with other apps")")
        rate = path.deviceRate
    }
}
