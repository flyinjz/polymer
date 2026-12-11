import Polymer

/// meimei's Playback menu as commands, with its shortcuts: ⌘→ / ⌘← next and previous, ⌘. stop,
/// ⌘↑ / ⌘↓ volume by 5 %, ⌥⌘S shuffle, ⌥⌘R repeat; the media keys run the same commands. Space
/// (play / pause) is not a shortcut here: as one it would take the key from text fields.
@MainActor
enum PlayerCommands {
    static let group = "playback"

    static func register(in registry: CommandRegistry, player: Player) {
        let commands = [
            Command(id: .mediaPlayPause, title: "Play / Pause", category: "Playback") { player.toggle() },
            Command(id: .mediaNext, title: "Next Track", category: "Playback", shortcut: KeyShortcut(.rightArrow, modifiers: .command),
                    isEnabled: { player.current != nil }) { player.next() },
            Command(id: .mediaPrevious, title: "Previous Track", category: "Playback", shortcut: KeyShortcut(.leftArrow, modifiers: .command),
                    isEnabled: { player.current != nil }) { player.previous() },
            Command(id: .mediaStop, title: "Stop", category: "Playback", shortcut: KeyShortcut(".", modifiers: .command),
                    isEnabled: { player.current != nil }) { player.stop() },
            Command(id: "playback.volumeUp", title: "Volume Up", category: "Playback", shortcut: KeyShortcut(.upArrow, modifiers: .command)) {
                player.setVolume(player.volume + 0.05)
            },
            Command(id: "playback.volumeDown", title: "Volume Down", category: "Playback", shortcut: KeyShortcut(.downArrow, modifiers: .command)) {
                player.setVolume(player.volume - 0.05)
            },
            Command(id: "playback.shuffle", title: "Shuffle", category: "Playback", shortcut: KeyShortcut("s", modifiers: [.command, .option]),
                    isChecked: { player.shuffle }) { player.toggleShuffle() },
            Command(id: "playback.repeat", title: "Cycle Repeat Mode", category: "Playback", shortcut: KeyShortcut("r", modifiers: [.command, .option])) {
                player.cycleRepeat()
            },
            Command(id: "playback.upNext", title: "Up Next", category: "Playback", isEnabled: { player.current != nil }) {
                player.showsUpNext = true
            },
        ]
        registry.register(commands)
        registry.registerGroup(CommandGroup(id: group, title: "Playback", items: [
            .command(.mediaPlayPause), .command(.mediaNext), .command(.mediaPrevious), .command(.mediaStop), .separator,
            .command("playback.volumeUp"), .command("playback.volumeDown"), .separator,
            .command("playback.shuffle"), .command("playback.repeat"), .separator, .command("playback.upNext"),
        ]))
    }
}
