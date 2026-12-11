import Polymer

/// What the overlays and the Settings window show (meimei kept these in `SettingsNavigator` and
/// the main window's @State): whether the command palette is open, its search, the Settings page.
/// One object for every window, so ⌘K, ⌘, and the palette's commands reach them from anywhere.
@MainActor
@Observable
final class AppUI {
    var paletteOpen = false
    var settingsSection: SettingsSection = .layout
    var settingsPanel: PanelKind = .nowPlayingRail
    /// Sent to Sources from Downloads while Soulseek is off: the notice is in the accent.
    var soulseekPrompted = false
    /// Enable Soulseek was pressed: networking is not in this version.
    var soulseekNotice = false
    /// The palette's search and results; kept between openings with its library index.
    let palette = PaletteModel()
    /// The main window's `openWindow`, for commands (they run outside any view).
    @ObservationIgnored var openWindow: OpenWindowAction?

    static let paletteCommand: CommandID = "app.commandPalette"
    static let settingsCommand: CommandID = "app.settings"
    static let downloadsCommand: CommandID = "app.downloads"

    /// Opens Settings, at `section` when given (meimei `SettingsNavigator.target`).
    func openSettings(_ section: SettingsSection? = nil) {
        if let section { settingsSection = section }
        soulseekPrompted = section == .sources
        openWindow?(id: AppWindows.settings)
    }

    /// ⌘K opens and closes the palette; ⌘, opens Settings (meimei's shortcuts).
    func register(in registry: CommandRegistry) {
        registry.register([
            Command(id: Self.paletteCommand, title: "Command Palette", category: "View", shortcut: KeyShortcut("k", modifiers: .command)) {
                self.paletteOpen.toggle()
            },
            Command(id: Self.settingsCommand, title: "Settings…", category: "App", shortcut: KeyShortcut(",", modifiers: .command)) {
                self.openSettings()
            },
            Command(id: Self.downloadsCommand, title: "Downloads…", category: "App", shortcut: KeyShortcut("d", modifiers: [.command, .shift])) {
                if let open = self.openWindow { AppWindows.openDownloads(ui: self, openWindow: open) }
            },
        ])
        registry.registerGroup(CommandGroup(id: "view", title: "View", items: [.command(Self.paletteCommand), .command(Self.settingsCommand),
                                                                              .command(Self.downloadsCommand)]))
    }
}

private enum AppUIKey: EnvironmentKey { static var defaultValue: AppUI? { nil } }

extension EnvironmentValues {
    var appUI: AppUI? {
        get { self[AppUIKey.self] }
        set { self[AppUIKey.self] = newValue }
    }
}
