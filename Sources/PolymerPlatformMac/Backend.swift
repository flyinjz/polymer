// Installs every macOS backend; called by `PolymerBackends.installDefault()`.
#if os(macOS)
import PolymerPlatform

public enum MacBackend {
    public static func install() {
        Platform.install(files: MacFileSystem(), process: MacProcess())
        Platform.installDesktop(windowRunner: MacWindowRunner(), clipboard: MacClipboard(), audioOutput: MacAudioOutputBackend())
        Platform.installServices(
            paths: MacAppPaths.current(), fileDialogs: MacFileDialogs(), mediaControls: MacMediaControls(),
            systemMenu: MacSystemMenu(), notifications: MacNotifications(), power: MacPowerAssertion(),
            workspace: MacWorkspace(), fileWatcher: MacFileWatcher(), clock: MacClock.make(),
            systemPreferences: MacSystemPreferences(), operatingSystem: .macOS,
            resourcesPath: MacAppLocation.resourcesPath(files: Platform.files))
    }
}
#endif
