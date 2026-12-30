// macOS OS services: standard folders (FileManager), dialogs (NSOpenPanel,
// NSSavePanel), media keys and now-playing (MediaPlayer), the menu bar and
// Dock menu (AppKit), local notifications (UserNotifications), sleep
// prevention (IOKit power assertions) and audio device changes (CoreAudio).
#if os(macOS)
import AppKit
import CoreAudio
import IOKit.pwr_mgt
import MediaPlayer
import PolymerPlatform
import UniformTypeIdentifiers
import UserNotifications

/// Runs `body` on the main actor after the current OS callback returns.
/// OS callbacks here arrive on the main thread or a private queue; hopping
/// always keeps the order and never runs app code inside the OS call.
private func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated(body) }
}

// MARK: - Paths

public enum MacAppPaths {
    /// The user's folders from FileManager (sandbox containers included).
    public static func current() -> AppPaths {
        let fm = FileManager.default
        func folder(_ d: FileManager.SearchPathDirectory, _ fallback: String) -> String {
            let p = fm.urls(for: d, in: .userDomainMask).first?.path ?? (NSHomeDirectory() + "/" + fallback)
            return trimmed(p)
        }
        return AppPaths(
            appData: folder(.applicationSupportDirectory, "Library/Application Support"),
            cache: folder(.cachesDirectory, "Library/Caches"),
            music: folder(.musicDirectory, "Music"),
            documents: folder(.documentDirectory, "Documents"),
            temp: trimmed(fm.temporaryDirectory.path),
            fallbackFontPaths: [
                "/System/Library/Fonts/AppleSDGothicNeo.ttc",
                "/System/Library/Fonts/Hiragino Sans GB.ttc",
                "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
                "/System/Library/Fonts/HelveticaNeue.ttc",
            ].filter { fm.fileExists(atPath: $0) }
        )
    }

    private static func trimmed(_ p: String) -> String {
        var p = p
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

// MARK: - File dialogs

public struct MacFileDialogs: FileDialogs {
    public init() {}

    @MainActor private func configure(_ panel: NSSavePanel, _ o: FileDialogOptions) {
        if !o.title.isEmpty { panel.title = o.title; panel.message = o.title }
        if let dir = o.directory { panel.directoryURL = URL(fileURLWithPath: dir, isDirectory: true) }
        let exts = o.filters.flatMap(\.extensions)
        if !o.filters.isEmpty, !o.filters.contains(where: { $0.extensions.isEmpty }) {
            panel.allowedContentTypes = exts.compactMap { UTType(filenameExtension: $0) }
        }
    }

    @MainActor public func openFiles(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable ([String]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = options.allowsMultipleSelection
        configure(panel, options)
        let paths = panel.runModal() == .OK ? panel.urls.map(\.path) : []
        completion(paths)
    }

    @MainActor public func openFolder(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        configure(panel, options)
        completion(panel.runModal() == .OK ? panel.url?.path : nil)
    }

    @MainActor public func saveFile(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = options.suggestedName
        configure(panel, options)
        completion(panel.runModal() == .OK ? panel.url?.path : nil)
    }
}

// MARK: - Media controls

@MainActor
private final class MacMediaState {
    static let shared = MacMediaState()
    var listening = false
    var artworkBytes: [UInt8]?
    var artwork: MPMediaItemArtwork?
}

public struct MacMediaControls: MediaControls {
    public init() {}

    @MainActor public func setHandler(_ handler: (@MainActor @Sendable (MediaCommand) -> Void)?) {
        let center = MPRemoteCommandCenter.shared()
        let simple: [(MPRemoteCommand, MediaCommand)] = [
            (center.togglePlayPauseCommand, .playPause),
            (center.playCommand, .play),
            (center.pauseCommand, .pause),
            (center.stopCommand, .stop),
            (center.nextTrackCommand, .next),
            (center.previousTrackCommand, .previous),
        ]
        let all = simple.map(\.0) + [center.changePlaybackPositionCommand]
        if MacMediaState.shared.listening {
            for c in all { c.removeTarget(nil) }
        }
        MacMediaState.shared.listening = handler != nil
        for c in all { c.isEnabled = handler != nil }
        guard let handler else { return }
        for (command, media) in simple {
            command.addTarget { _ in
                onMain { handler(media) }
                return .success
            }
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            onMain { handler(.seek(to: t)) }
            return .success
        }
    }

    @MainActor public func publish(_ info: NowPlaying?) {
        let center = MPNowPlayingInfoCenter.default()
        guard let info else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var dict: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.artist,
            MPMediaItemPropertyAlbumTitle: info.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: info.position,
            MPNowPlayingInfoPropertyPlaybackRate: info.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let d = info.duration { dict[MPMediaItemPropertyPlaybackDuration] = d }
        let state = MacMediaState.shared
        if let art = info.artwork {
            // Decode once per distinct cover, not on every publish.
            if state.artworkBytes != art.bytes {
                state.artworkBytes = art.bytes
                state.artwork = NSImage(data: Data(art.bytes)).map { image in
                    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                }
            }
            if let a = state.artwork { dict[MPMediaItemPropertyArtwork] = a }
        }
        center.nowPlayingInfo = dict
        center.playbackState = info.isPlaying ? .playing : .paused
    }
}

// MARK: - System menu

@MainActor
private final class MacMenuTarget: NSObject, NSMenuItemValidation, NSApplicationDelegate {
    static let shared = MacMenuTarget()
    var handler: SystemMenuHandler?
    var dockMenu: NSMenu?

    @objc func performCommand(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        handler?.perform(id)
    }

    /// Quit closes the windows, so the app gets its `.closed` event and saves.
    @objc func quit(_ sender: Any?) {
        let windows = NSApp.windows.filter(\.isVisible)
        if windows.isEmpty { NSApp.terminate(nil) } else { windows.forEach { $0.close() } }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(performCommand(_:)), let id = item.representedObject as? String,
              let handler else { return true }
        let s = handler.state(id)
        item.state = s.isChecked == true ? .on : .off
        return s.isEnabled
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { dockMenu }
}

public struct MacSystemMenu: SystemMenu {
    public init() {}

    @MainActor public func update(_ description: SystemMenuDescription, handler: SystemMenuHandler) {
        let app = NSApplication.shared
        let target = MacMenuTarget.shared
        target.handler = handler

        let bar = NSMenu()
        let appMenu = NSMenu(title: description.appName)
        appMenu.addItem(withTitle: "Hide \(description.appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: "Quit \(description.appName)", action: #selector(MacMenuTarget.quit(_:)), keyEquivalent: "q")
        quit.target = target
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        bar.addItem(appItem)

        for group in description.menuBar {
            let item = NSMenuItem()
            item.submenu = Self.menu(group.title, group.items, target)
            bar.addItem(item)
        }
        app.mainMenu = bar

        target.dockMenu = description.quickActions.isEmpty ? nil : Self.menu("", description.quickActions, target)
        if app.delegate == nil { app.delegate = target }
    }

    @MainActor private static func menu(_ title: String, _ items: [SystemMenuItem], _ target: MacMenuTarget) -> NSMenu {
        let menu = NSMenu(title: title)
        for item in items {
            switch item {
            case .separator:
                menu.addItem(.separator())
            case .submenu(let t, let sub):
                let m = NSMenuItem(title: t, action: nil, keyEquivalent: "")
                m.submenu = Self.menu(t, sub, target)
                menu.addItem(m)
            case .command(let id, let t, let shortcut):
                let m = NSMenuItem(title: t, action: #selector(MacMenuTarget.performCommand(_:)), keyEquivalent: "")
                m.target = target
                m.representedObject = id
                if let s = shortcut {
                    m.keyEquivalent = keyEquivalent(s.key)
                    var mask: NSEvent.ModifierFlags = []
                    if s.command { mask.insert(.command) }
                    if s.shift { mask.insert(.shift) }
                    if s.option { mask.insert(.option) }
                    if s.control { mask.insert(.control) }
                    m.keyEquivalentModifierMask = mask
                }
                menu.addItem(m)
            }
        }
        return menu
    }

    private static func keyEquivalent(_ key: String) -> String {
        let special: [String: Int] = [
            "up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey, "left": NSLeftArrowFunctionKey,
            "right": NSRightArrowFunctionKey, "deleteforward": NSDeleteFunctionKey, "home": NSHomeFunctionKey,
            "end": NSEndFunctionKey, "pageup": NSPageUpFunctionKey, "pagedown": NSPageDownFunctionKey,
            "clear": NSClearLineFunctionKey, "escape": 0x1B, "delete": 0x08, "tab": 0x09, "space": 0x20, "return": 0x0D,
        ]
        if let code = special[key], let scalar = Unicode.Scalar(code) { return String(Character(scalar)) }
        return key
    }
}

// MARK: - Notifications

public struct MacNotifications: Notifications {
    public init() {}

    /// UserNotifications needs an app bundle; a bare executable (`swift run`) has none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    @MainActor public func requestAuthorization(_ completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard let center else { completion(false); return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            onMain { completion(granted) }
        }
    }

    @MainActor public func post(_ notification: LocalNotification) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }

    @MainActor public func remove(id: String) {
        guard let center else { return }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
}

// MARK: - Power

@MainActor
private final class MacPowerState {
    static let shared = MacPowerState()
    var assertion: IOPMAssertionID?
}

public struct MacPowerAssertion: PowerAssertion {
    public init() {}

    @MainActor public var isPreventingSleep: Bool { MacPowerState.shared.assertion != nil }

    @MainActor public func preventSleep(_ prevent: Bool, reason: String) {
        let state = MacPowerState.shared
        if prevent, state.assertion == nil {
            var id = IOPMAssertionID(0)
            // Idle system sleep only: the display may still sleep while music plays.
            let r = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
            if r == kIOReturnSuccess { state.assertion = id }
        } else if !prevent, let id = state.assertion {
            IOPMAssertionRelease(id)
            state.assertion = nil
        }
    }
}

// MARK: - Audio device changes

@MainActor
private final class MacAudioDeviceWatcher {
    static let shared = MacAudioDeviceWatcher()
    var handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?
    private var block: AudioObjectPropertyListenerBlock?
    private var addresses = [
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain),
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain),
    ]

    func set(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) {
        self.handler = handler
        let system = AudioObjectID(kAudioObjectSystemObject)
        if handler != nil, block == nil {
            let b: AudioObjectPropertyListenerBlock = { count, addrs in
                var events: [AudioDeviceEvent] = []
                for i in 0..<Int(count) {
                    if addrs[i].mSelector == kAudioHardwarePropertyDefaultOutputDevice {
                        events.append(.defaultOutputChanged(deviceID: Self.defaultOutputID()))
                    } else {
                        events.append(.devicesChanged)
                    }
                }
                onMain { for e in events { MacAudioDeviceWatcher.shared.handler?(e) } }
            }
            for i in addresses.indices {
                AudioObjectAddPropertyListenerBlock(system, &addresses[i], DispatchQueue.main, b)
            }
            block = b
        } else if handler == nil, let b = block {
            for i in addresses.indices {
                AudioObjectRemovePropertyListenerBlock(system, &addresses[i], DispatchQueue.main, b)
            }
            block = nil
        }
    }

    nonisolated static func defaultOutputID() -> String? {
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != kAudioObjectUnknown ? "coreaudio-\(id)" : nil
    }
}

extension MacAudioOutputBackend {
    @MainActor public func setDeviceChangeHandler(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) {
        MacAudioDeviceWatcher.shared.set(handler)
    }
}
// MARK: - HTTP Client (URLSession)

public final class MacHTTPClient: HTTPClient, @unchecked Sendable {
    public init() {}
    public func get(_ url: String, headers: [String: String]) async throws(HTTPError) -> HTTPResponse {
        try await send("GET", url, headers: headers, body: [])
    }
    public func send(_ method: String, _ url: String, headers: [String: String], body: [UInt8]) async throws(HTTPError) -> HTTPResponse {
        guard let u = URL(string: url) else { throw HTTPError("invalid URL: \(url)") }
        var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("i2s/0.2", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpMethod = method
        if !body.isEmpty { req.httpBody = Data(body) }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let http = resp as? HTTPURLResponse
            var fields: [String: String] = [:]
            for (k, v) in http?.allHeaderFields ?? [:] { if let k = k as? String, let v = v as? String { fields[k.lowercased()] = v } }
            return HTTPResponse(status: http?.statusCode ?? 200, body: Array(data), headers: fields)
        } catch {
            throw HTTPError(error.localizedDescription)
        }
    }
}

#endif
