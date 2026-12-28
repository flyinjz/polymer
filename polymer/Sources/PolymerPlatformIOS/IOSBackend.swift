// Installs every iOS backend; called by `PolymerBackends.installDefault()`.
// Files and the process come from the Mac backend (both are POSIX on Darwin).
// Written on Linux and compiled by the iOS build on GitHub (.github/workflows/apple.yml);
// never run on a phone yet (see Docs/HANDOFF.md).
#if os(iOS)
import Foundation
import PolymerPlatform
import PolymerPlatformMac
import UIKit

public enum IOSBackend {
    public static func install() {
        Platform.install(files: MacFileSystem(), process: MacProcess())
        Platform.installDesktop(windowRunner: IOSWindowRunner(), clipboard: IOSClipboard(), audioOutput: IOSAudioOutputBackend())
        Platform.installServices(paths: IOSAppPaths.current(), mediaControls: IOSMediaControls(), clock: IOSClock.make(), operatingSystem: .iOS,
                                 resourcesPath: Bundle.main.bundlePath, parallel: DarwinParallelWork())
    }
}

/// The app's own folders. `music` is Documents, which the Files app shows as the app's
/// folder (`UIFileSharingEnabled`): music copied there is the library.
public enum IOSAppPaths {
    public static func current() -> AppPaths {
        let fm = FileManager.default
        func folder(_ d: FileManager.SearchPathDirectory, _ fallback: String) -> String {
            var p = fm.urls(for: d, in: .userDomainMask).first?.path ?? (NSHomeDirectory() + "/" + fallback)
            while p.count > 1, p.hasSuffix("/") { p.removeLast() }
            return p
        }
        let documents = folder(.documentDirectory, "Documents")
        var temp = NSTemporaryDirectory()
        while temp.count > 1, temp.hasSuffix("/") { temp.removeLast() }
        return AppPaths(appData: folder(.applicationSupportDirectory, "Library/Application Support"),
                        cache: folder(.cachesDirectory, "Library/Caches"),
                        music: documents, documents: documents, temp: temp)
    }
}

public struct IOSClipboard: Clipboard {
    public init() {}
    public func getString() -> String? {
        if Thread.isMainThread { return MainActor.assumeIsolated { UIPasteboard.general.string } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { UIPasteboard.general.string } }
    }
    public func setString(_ text: String) {
        DispatchQueue.main.async { MainActor.assumeIsolated { UIPasteboard.general.string = text } }
    }
}

/// Wall time from the C clock; frames from a display link on the main screen.
public enum IOSClock {
    public static func make() -> SystemClock {
        SystemClock(
            wallTime: {
                var ts = timespec()
                clock_gettime(CLOCK_REALTIME, &ts)
                return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
            },
            utcOffset: { wall in
                var t = time_t(wall.rounded(.down))
                var parts = tm()
                localtime_r(&t, &parts)
                return parts.tm_gmtoff
            },
            frameSource: { handler in
                let target = IOSFrameTarget(handler)
                let link = CADisplayLink(target: target, selector: #selector(IOSFrameTarget.step(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                let handle = IOSDisplayLinkHandle(link)
                return ClockTimer { DispatchQueue.main.async { handle.link.invalidate() } }
            })
    }
}

@MainActor private final class IOSFrameTarget: NSObject {
    let handler: @MainActor @Sendable (Double) -> Void
    var last: CFTimeInterval = 0
    init(_ handler: @escaping @MainActor @Sendable (Double) -> Void) { self.handler = handler }
    @objc func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = last == 0 ? link.duration : now - last
        last = now
        handler(min(max(dt, 1e-4), 0.1))
    }
}

private final class IOSDisplayLinkHandle: @unchecked Sendable {
    let link: CADisplayLink
    init(_ link: CADisplayLink) { self.link = link }
}
#endif
