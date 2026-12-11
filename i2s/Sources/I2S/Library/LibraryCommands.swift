import Polymer

/// meimei's library shortcuts as commands: ⌘N New Playlist (with the selection when rows are
/// selected), ⌘[ / ⌘] back and forward through the visited views.
@MainActor
enum LibraryCommands {
    static let group = "library"

    static func register(in registry: CommandRegistry, browser: Browser) {
        registry.register([
            Command(id: "library.newPlaylist", title: "New Playlist…", category: "Library", shortcut: KeyShortcut("n", modifiers: .command)) {
                browser.newPlaylist(with: browser.selectedRows.map(\.id))
            },
            Command(id: "library.back", title: "Back", category: "Library", shortcut: KeyShortcut("[", modifiers: .command),
                    isEnabled: { browser.canGoBack }) { browser.goBack() },
            Command(id: "library.forward", title: "Forward", category: "Library", shortcut: KeyShortcut("]", modifiers: .command),
                    isEnabled: { browser.canGoForward }) { browser.goForward() },
        ])
        registry.registerGroup(CommandGroup(id: group, title: "Library", items: [
            .command("library.newPlaylist"), .separator, .command("library.back"), .command("library.forward"),
        ]))
    }
}
