// Installs every macOS backend; called by `PolymerBackends.installDefault()`.
#if os(macOS)
import PolymerPlatform
import Darwin
import Dispatch

public enum MacBackend {
    public static func install() {
        MacCrashLog.install()
        Platform.install(files: MacFileSystem(), process: MacProcess())
        Platform.installDesktop(windowRunner: MacWindowRunner(), clipboard: MacClipboard(), audioOutput: MacAudioOutputBackend())
        Platform.installServices(
            paths: MacAppPaths.current(), fileDialogs: MacFileDialogs(), mediaControls: MacMediaControls(),
            systemMenu: MacSystemMenu(), notifications: MacNotifications(), power: MacPowerAssertion(),
            workspace: MacWorkspace(), fileWatcher: MacFileWatcher(), clock: MacClock.make(),
            systemPreferences: MacSystemPreferences(), operatingSystem: .macOS,
            resourcesPath: MacAppLocation.resourcesPath(files: Platform.files),
            http: MacHTTPClient(), parallel: DarwinParallelWork())
    }
}

/// libdispatch's pool, one thread per core (iOS uses it too).
public struct DarwinParallelWork: ParallelWork {
    public let width: Int
    public init() { width = max(1, sysconf(_SC_NPROCESSORS_ONLN)) }
    public func run(_ count: Int, _ body: @Sendable (Int) -> Void) {
        if count <= 1 || width <= 1 { for i in 0..<count { body(i) }; return }
        DispatchQueue.concurrentPerform(iterations: count, execute: body)
    }
}

/// Writes a minimal async-signal-safe backtrace to `~/Library/Logs/i2s-crash.log` on fatal signals,
/// then re-raises the default handler so macOS DiagnosticReports also captures the full crash.
enum MacCrashLog {
    private nonisolated(unsafe) static var installed = false
    private nonisolated(unsafe) static var logPath: [CChar] = []

    static func install() {
        guard !installed else { return }
        installed = true
        if let home = getenv("HOME") {
            let p = String(cString: home) + "/Library/Logs/i2s-crash.log"
            logPath = Array(p.utf8CString)
        }
        let handler: @convention(c) (Int32) -> Void = { sig in
            MacCrashLog.logPath.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                let fd = open(base, O_WRONLY | O_CREAT | O_APPEND, 0o644)
                if fd >= 0 {
                    let msg = "\n=== i2s fatal signal \(sig) ===\n"
                    _ = msg.withCString { write(fd, $0, strlen($0)) }
                    var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
                    let n = backtrace(&frames, Int32(frames.count))
                    backtrace_symbols_fd(&frames, n, fd)
                    close(fd)
                }
            }
            signal(sig, SIG_DFL)
            raise(sig)
        }
        for sig in [SIGSEGV, SIGBUS, SIGABRT, SIGILL] { signal(sig, handler) }
    }
}
#endif
