// Installs every Linux backend; called by `PolymerBackends.installDefault()`.
#if os(Linux)
import PolymerPlatform

public enum LinuxBackend {
    public static func install() {
        Platform.install(files: LinuxFileSystem(), process: LinuxProcess())
        Platform.installDesktop(windowRunner: LinuxWindowRunner(), clipboard: LinuxClipboard(), audioOutput: HeadlessAudioOutputBackend())
        // Real folders; the other services keep their headless defaults (see LinuxServices.swift).
        Platform.installServices(
            paths: LinuxAppPaths.current(), workspace: LinuxWorkspace(), fileWatcher: LinuxFileWatcher(),
            clock: LinuxClock.make(), operatingSystem: .linux,
            resourcesPath: LinuxAppLocation.resourcesPath(files: Platform.files))
    }
}
#endif
