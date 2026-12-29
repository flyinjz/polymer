// Installs every Windows backend; called by `PolymerBackends.installDefault()`.
#if os(Windows)
import Dispatch
import PolymerBase
import PolymerPlatform
import WinSDK

public enum WindowsBackend {
    public static func install() {
        Platform.install(files: WindowsFileSystem(), process: WindowsProcess())
        Platform.installDesktop(windowRunner: WindowsWindowRunner(), clipboard: WindowsClipboard(), audioOutput: WindowsAudioOutputBackend())
        // UNVERIFIED: written without a Windows compiler (see WindowsServices.swift).
        Platform.installServices(
            paths: WindowsAppPaths.current(), fileDialogs: WindowsFileDialogs(), mediaControls: WindowsMediaControls(),
            systemMenu: WindowsSystemMenu(), notifications: WindowsNotifications(), power: WindowsPowerAssertion(), workspace: WindowsWorkspace(),
            clock: WindowsClock.make(), operatingSystem: .windows,
            resourcesPath: WindowsAppLocation.resourcesPath(files: Platform.files),
            parallel: WindowsParallelWork())
    }
}

/// libdispatch's pool (the Windows thread pool underneath), one thread per logical processor.
public struct WindowsParallelWork: ParallelWork {
    public let width: Int
    // UNVERIFIED: written without a Windows compiler. 0xFFFF is ALL_PROCESSOR_GROUPS.
    public init() { width = max(1, Int(GetActiveProcessorCount(0xFFFF))) }
    public func run(_ count: Int, _ body: @Sendable (Int) -> Void) {
        if count <= 1 || width <= 1 { for i in 0..<count { body(i) }; return }
        DispatchQueue.concurrentPerform(iterations: count, execute: body)
    }
}
#endif
