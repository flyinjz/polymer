// Picks and installs the backends for the OS being built. The only place
// outside the backends themselves where `#if os(...)` is allowed, so apps
// and tools never need one.
import PolymerPlatform
#if os(Windows)
import PolymerPlatformWindows
import PolymerGPUD3D12
#elseif os(macOS)
import PolymerPlatformMac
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
        #elseif os(Linux)
        LinuxBackend.install()
        #else
        #error("Polymer has no backends for this OS yet. Add a PolymerPlatform<OS> target with an install() and list it in PolymerBackends.")
        #endif
    }
}
