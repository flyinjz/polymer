// Picks and installs the backends for the OS being built. The only place
// outside the backends themselves where `#if os(...)` is allowed, so apps
// and tools never need one.
import PolymerBase
import PolymerPlatform
#if os(Windows)
import PolymerPlatformWindows
import PolymerGPUD3D12
#elseif os(macOS)
import PolymerPlatformMac
import PolymerGPUMetal
#elseif os(iOS)
import PolymerPlatformIOS
import PolymerGPUMetal
#elseif os(Linux)
import PolymerPlatformLinux
#endif

public enum PolymerBackends {
    /// Installs files, process, window, clipboard and audio output for this OS, and
    /// registers its GPU backends with `GPUBackends` (nil device there means the CPU Canvas).
    /// Call once, before anything uses `Platform`. `PolymerApplication.main()` does it for apps.
    public static func installDefault() {
        #if os(Windows)
        WindowsBackend.install()
        D3D12Backend.register()
        #elseif os(macOS)
        MacBackend.install()
        MetalBackend.register()
        #elseif os(iOS)
        IOSBackend.install()
        MetalBackend.register()
        #elseif os(Linux)
        LinuxBackend.install()
        #else
        #error("Polymer has no backends for this OS yet. Add a PolymerPlatform<OS> target with an install() and list it in PolymerBackends.")
        #endif
    }
}

/// What `PolymerBackends.probeWindow` saw. See `WindowsLiveProbe` for the script.
public struct LiveWindowProbeReport {
    public var events: [WindowEvent] = []
    public var taskRan = false
    public var scaleAfterDPIChange = 0.0
    public var presentMatches = false
    public var notes: [String] = []
}

extension PolymerBackends {
    /// Runs this OS's live window probe: a real native window that is never shown, driven
    /// through the real message loop. Nil where the OS has no probe yet.
    @MainActor
    public static func probeWindow(options: WindowOptions, handlers: WindowHandlers, click: Point,
                                   onOpen: @MainActor (any WindowSession) -> Void) throws -> LiveWindowProbeReport? {
        #if os(Windows)
        let r = try WindowsLiveProbe.run(options: options, handlers: handlers, click: click, onOpen: onOpen)
        return LiveWindowProbeReport(events: r.events, taskRan: r.taskRan, scaleAfterDPIChange: r.scaleAfterDPIChange,
                                     presentMatches: r.presentMatches, notes: r.notes)
        #else
        return nil
        #endif
    }
}
