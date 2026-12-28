// Connects the app's commands to OS services: the system menu is built from
// the CommandRegistry, and media keys run commands, so an app declares each
// action once and every OS surface uses it.
import PolymerPlatform
import PolymerUI

extension CommandGroup {
    /// Commands in the group with this id go to the macOS Dock menu and the
    /// Windows tray menu instead of the menu bar.
    public static let quickActionsID = "system.quickActions"
}

extension CommandID {
    /// Run by the play/pause media key, and by play or pause when the app has no separate command.
    public static let mediaPlayPause: CommandID = "media.playPause"
    public static let mediaPlay: CommandID = "media.play"
    public static let mediaPause: CommandID = "media.pause"
    public static let mediaStop: CommandID = "media.stop"
    public static let mediaNext: CommandID = "media.next"
    public static let mediaPrevious: CommandID = "media.previous"
}

extension CommandRegistry {
    /// The system menu for these commands: each group (in registration order)
    /// becomes a menu bar menu, the `CommandGroup.quickActionsID` group the
    /// Dock or tray menu. Commands that are not registered are left out.
    public func systemMenuDescription(appName: String) -> SystemMenuDescription {
        func items(_ group: CommandGroup) -> [SystemMenuItem] {
            group.items.compactMap { item in
                switch item {
                case .separator:
                    return .separator
                case .command(let id):
                    guard let cmd = command(for: id) else { return nil }
                    return .command(id: id.rawValue, title: cmd.title, shortcut: cmd.shortcut.flatMap(Self.menuShortcut))
                }
            }
        }
        var description = SystemMenuDescription(appName: appName)
        for group in allGroups {
            if group.id == CommandGroup.quickActionsID {
                description.quickActions = items(group)
            } else {
                description.menuBar.append(SystemMenuGroup(title: group.title, items: items(group)))
            }
        }
        return description
    }

    /// Live enabled and checked state for a system menu item.
    public func systemMenuState(_ id: String) -> SystemMenuItemState {
        guard let cmd = command(for: CommandID(id)) else { return SystemMenuItemState(isEnabled: false) }
        return SystemMenuItemState(isEnabled: cmd.isEnabled(), isChecked: cmd.isChecked?())
    }

    /// Runs the command for a media key (`CommandID.mediaPlayPause`, ...).
    /// Play and pause fall back to play/pause. Seeking is not a command:
    /// handle it in `WindowHost.mediaCommandHandler`. Returns true when a command ran.
    @discardableResult
    public func handleMediaCommand(_ media: MediaCommand) -> Bool {
        switch media {
        case .playPause: return execute(.mediaPlayPause)
        case .play: return command(for: .mediaPlay) != nil ? execute(.mediaPlay) : execute(.mediaPlayPause)
        case .pause: return command(for: .mediaPause) != nil ? execute(.mediaPause) : execute(.mediaPlayPause)
        case .stop: return execute(.mediaStop)
        case .next: return execute(.mediaNext)
        case .previous: return execute(.mediaPrevious)
        case .seek: return false
        }
    }

    /// A key alone (Space) stays out of the menu bar: the OS would take it there before a text
    /// field could type it. The window runs it when no view wanted the key.
    static func menuShortcut(_ s: KeyShortcut) -> SystemMenuShortcut? { s.modifiers.isEmpty ? nil : systemShortcut(s) }

    static func systemShortcut(_ s: KeyShortcut) -> SystemMenuShortcut {
        let names: [Character: String] = [
            "\u{F700}": "up", "\u{F701}": "down", "\u{F702}": "left", "\u{F703}": "right",
            "\u{F728}": "deleteforward", "\u{F729}": "home", "\u{F72B}": "end", "\u{F72C}": "pageup",
            "\u{F72D}": "pagedown", "\u{F739}": "clear", "\u{1B}": "escape", "\u{7F}": "delete",
            "\t": "tab", " ": "space", "\r": "return",
        ]
        let c = s.key.character
        return SystemMenuShortcut(
            key: names[c] ?? String(c).lowercased(),
            command: s.modifiers.contains(.command),
            shift: s.modifiers.contains(.shift),
            option: s.modifiers.contains(.option),
            control: s.modifiers.contains(.control)
        )
    }
}

extension WindowHost {
    /// Sends the commands to the system menu and listens to media keys.
    /// `run` calls it; the menu is sent again whenever commands change.
    public func connectSystemServices() {
        updateSystemMenu()
        Platform.mediaControls.setHandler { [weak self] media in
            self?.handle(media)
        }
    }

    /// Sends the current commands to `Platform.systemMenu`.
    public func updateSystemMenu() {
        let commands = commands
        publishedMenuRevision = commands.revision
        Platform.systemMenu.update(
            commands.systemMenuDescription(appName: windowConfig.title),
            handler: SystemMenuHandler(
                perform: { [weak commands] id in _ = commands?.execute(CommandID(id)) },
                state: { [weak commands] id in commands?.systemMenuState(id) ?? SystemMenuItemState(isEnabled: false) }
            )
        )
    }

    /// Routes one media command: `mediaCommandHandler` first, then the media commands.
    @discardableResult
    public func handle(_ media: MediaCommand) -> Bool {
        if let handler = mediaCommandHandler, handler(media) { return true }
        return commands.handleMediaCommand(media)
    }
}
