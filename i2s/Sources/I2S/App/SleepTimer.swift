import Polymer

/// Pauses the music after a time, or at the end of the song or album. The last seconds fade out;
/// the song then waits, paused, where it stopped. `Player.refresh` moves the timer on.
@MainActor
@Observable
final class SleepTimer {
    enum Mode: Equatable, Sendable { case off, minutes(Int), song, album }

    private(set) var mode = Mode.off
    /// What is left, for the player bar: "24 min", "40 s", "song", "album"; empty when off.
    private(set) var left = ""
    var isOn: Bool { mode != .off }

    /// The length offered beside the fixed ones, and the one the command starts (Settings).
    @ObservationIgnored var usual = 30
    /// Seconds of fade-out before the end.
    @ObservationIgnored var fade = 20.0
    /// The monotonic clock in seconds (checks set their own).
    @ObservationIgnored var uptime: @MainActor () -> Double = {
        let d = Platform.clock.uptime
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
    @ObservationIgnored private var deadline = 0.0
    @ObservationIgnored private var fading = false
    /// Runs when the timer is set (the player's refresh loop has to be running).
    @ObservationIgnored var onStart: (@MainActor () -> Void)?

    static let choices = [15, 30, 45, 60, 90]

    /// Starts the timer, replaces it, or turns it off.
    func set(_ new: Mode) {
        if mode != new { mode = new }
        if case .minutes(let m) = new { deadline = uptime() + Double(m) * 60 }
        fading = false
        show()
        if new != .off { onStart?() }
    }

    /// Adds time to a running countdown.
    func extend(by minutes: Int) {
        guard case .minutes(let m) = mode else { return }
        deadline += Double(minutes) * 60
        mode = .minutes(m + minutes)
        show()
    }

    /// A new song started during the fade: it plays at full level, so the fade begins again.
    func songStarted() { fading = false }

    /// Called by the player ten times a second.
    func tick(_ player: Player) {
        switch mode {
        case .off:
            if player.pausesAtTrackEnd { player.pausesAtTrackEnd = false }
        case .minutes:
            if player.pausesAtTrackEnd { player.pausesAtTrackEnd = false }
            let remaining = deadline - uptime()
            if player.isPlaying {
                // Added time during the fade: back up.
                if fading, remaining > fade + 1 { fading = false; player.fadeBackIn() }
                if !fading, remaining <= max(fade, 0.05) {
                    fading = true
                    player.fadeOut(over: remaining)
                }
            } else if remaining <= 0 || fading {
                set(.off)
                return
            }
            show()
        case .song, .album:
            // The engine turns its own request off when it stops there.
            if armed && !player.isPlaying && (!player.pausesAtTrackEnd || player.queueEnded) { armed = false; set(.off); return }
            let ends = mode == .song || player.endsAlbumHere
            player.pausesAtTrackEnd = ends && player.isPlaying
            armed = player.pausesAtTrackEnd
        }
    }
    @ObservationIgnored private var armed = false

    private func show() {
        let text: String = switch mode {
        case .off: ""
        case .song: "song"
        case .album: "album"
        case .minutes:
            { s in s >= 60 ? "\(Int((s / 60).rounded(.up))) min" : "\(Int(max(0, s).rounded(.up))) s" }(deadline - uptime())
        }
        if left != text { left = text }
    }

    /// The timer's choices, with what is on checked (the player bar's button and menus).
    func menu(custom minutes: Int) -> [MenuEntry] {
        var list = Self.choices
        if !list.contains(minutes) { list.append(minutes); list.sort() }
        var out: [MenuEntry] = []
        if isOn {
            out.append(.title("Sleep timer", subtitle: mode == .song ? "Stops after this song" : mode == .album ? "Stops after this album" : "\(left) left"))
            if case .minutes = mode { out.append(.action("Add 15 Minutes", icon: "plus") { self.extend(by: 15) }) }
            out += [.action("Turn Off", icon: "xmark.circle.fill") { self.turnOff() }, .divider]
        }
        out += list.map { m in .action("\(m) Minutes", checked: mode == .minutes(m)) { self.set(.minutes(m)) } }
        out += [.divider,
                .action("End of This Song", checked: mode == .song) { self.set(.song) },
                .action("End of This Album", checked: mode == .album) { self.set(.album) }]
        return out
    }

    /// Off by hand: a fade under way comes back up.
    func turnOff() {
        let wasFading = fading
        set(.off)
        if wasFading { onCancelFade?() }
    }
    @ObservationIgnored var onCancelFade: (@MainActor () -> Void)?
}
