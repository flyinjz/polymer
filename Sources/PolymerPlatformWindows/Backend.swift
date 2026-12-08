// Installs every Windows backend; called by `PolymerBackends.installDefault()`.
#if os(Windows)
import PolymerPlatform

public enum WindowsBackend {
    public static func install() {
        Platform.install(files: WindowsFileSystem(), process: WindowsProcess())
        Platform.installDesktop(windowRunner: WindowsWindowRunner(), clipboard: WindowsClipboard(), audioOutput: WindowsAudioOutputBackend())
        // UNVERIFIED: written without a Windows compiler (see WindowsServices.swift).
        Platform.installServices(
            paths: WindowsAppPaths.current(), fileDialogs: WindowsFileDialogs(), mediaControls: WindowsMediaControls(),
            systemMenu: WindowsSystemMenu(), notifications: WindowsNotifications(), power: WindowsPowerAssertion(),
            clock: WindowsClock.make(), operatingSystem: .windows,
            resourcesPath: WindowsAppLocation.resourcesPath(files: Platform.files))
    }
}
#endif
