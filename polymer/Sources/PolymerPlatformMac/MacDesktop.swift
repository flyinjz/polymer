// macOS: Finder reveal and open (NSWorkspace), folder watching (FSEvents),
// the clock (POSIX time, a CADisplayLink frame source), system display
// preferences (NSWorkspace accessibility options, AppleInterfaceStyle) and
// where the executable is, for resources.
#if os(macOS)
import AppKit
import CoreServices
import PolymerPlatform
import Synchronization

// MARK: - Workspace

public struct MacWorkspace: Workspace {
    public init() {}
    @MainActor public func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
    @MainActor @discardableResult public func open(_ path: String) -> Bool {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
    @MainActor @discardableResult public func openAddress(_ url: String) -> Bool {
        URL(string: url).map { NSWorkspace.shared.open($0) } ?? false
    }
}

// MARK: - File watching

/// FSEvents streams on the main queue, file-level events. FSEvents does its
/// own latency coalescing; the batcher then merges each callback's paths.
public struct MacFileWatcher: FileWatcher {
    public init() {}

    @MainActor public func watch(_ path: String, latency: Duration,
                                 handler: @escaping @MainActor @Sendable ([FileChange]) -> Void) throws(FileError) -> ClockTimer {
        var st = Darwin.stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            throw FileError(path: path, message: "cannot watch: not a folder")
        }
        // FSEvents reports resolved paths (/private/tmp for /tmp): map them back.
        var resolved = path
        if let r = realpath(path, nil) { resolved = String(cString: r); free(r) }
        let box = MacWatchBox(root: path, resolvedRoot: resolved, batcher: FileChangeBatcher(latency: .zero, handler: handler))
        let info = Unmanaged.passRetained(box).toOpaque()
        var context = FSEventStreamContext(version: 0, info: info, retain: nil, release: nil, copyDescription: nil)
        let (whole, atto) = latency.components
        let seconds = Double(whole) + Double(atto) / 1e18
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(kCFAllocatorDefault, macFSEventsCallback, &context, [resolved] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), seconds, flags) else {
            Unmanaged<MacWatchBox>.fromOpaque(info).release()
            throw FileError(path: path, message: "cannot watch: FSEvents refused the stream")
        }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
        let handle = MacStreamHandle(stream)
        return ClockTimer {
            DispatchQueue.main.async {
                let s = handle.stream
                FSEventStreamStop(s)
                FSEventStreamInvalidate(s)
                FSEventStreamRelease(s)
                box.batcher.cancel()
                Unmanaged.passUnretained(box).release()
            }
        }
    }
}

private final class MacStreamHandle: @unchecked Sendable {
    let stream: FSEventStreamRef
    init(_ stream: FSEventStreamRef) { self.stream = stream }
}

private final class MacWatchBox: Sendable {
    let root: String
    let resolvedRoot: String
    let batcher: FileChangeBatcher
    init(root: String, resolvedRoot: String, batcher: FileChangeBatcher) {
        self.root = root
        self.resolvedRoot = resolvedRoot
        self.batcher = batcher
    }
}

private func macFSEventsCallback(
    _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
    _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>, _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let box = Unmanaged<MacWatchBox>.fromOpaque(info).takeUnretainedValue()
    let cPaths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
    let rescanFlags = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
        | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
    var changes: [FileChange] = []
    for i in 0..<count {
        var p = String(cString: cPaths[i])
        if p.hasPrefix(box.resolvedRoot) { p = box.root + p.dropFirst(box.resolvedRoot.count) }
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        let f = Int(flags[i])
        if f & rescanFlags != 0 {
            changes.append(FileChange(p, .rescan))
        } else if access(p, F_OK) != 0 {
            // Flags accumulate a path's history; what is there now decides.
            changes.append(FileChange(p, .removed))
        } else if f & kFSEventStreamEventFlagItemCreated != 0, f & kFSEventStreamEventFlagItemRemoved == 0 {
            changes.append(FileChange(p, .created))
        } else {
            changes.append(FileChange(p, .modified))
        }
    }
    box.batcher.add(changes)
}

// MARK: - Clock

public enum MacClock {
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
                guard let screen = NSScreen.main else {
                    return SystemClock(wallTime: { 0 }, utcOffset: { _ in 0 }).frameTicks(handler)
                }
                let target = MacFrameTarget(handler)
                let link = screen.displayLink(target: target, selector: #selector(MacFrameTarget.step(_:)))
                link.add(to: .main, forMode: .common)
                let handle = MacDisplayLinkHandle(link)
                return ClockTimer { DispatchQueue.main.async { handle.link.invalidate() } }
            })
    }
}

/// Display-linked frames: called once per refresh of the screen the app is on, at its rate.
@MainActor private final class MacFrameTarget: NSObject {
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

private final class MacDisplayLinkHandle: @unchecked Sendable {
    let link: CADisplayLink
    init(_ link: CADisplayLink) { self.link = link }
}

// MARK: - System preferences

public final class MacSystemPreferences: SystemPreferencesSource, @unchecked Sendable {
    // Touched only on the main actor.
    @MainActor private var observers: [NSObjectProtocol] = []
    public init() {}

    @MainActor public var current: SystemPreferences {
        let ws = NSWorkspace.shared
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        return SystemPreferences(
            reduceMotion: ws.accessibilityDisplayShouldReduceMotion,
            reduceTransparency: ws.accessibilityDisplayShouldReduceTransparency,
            colorScheme: dark ? .dark : .light)
    }

    @MainActor public func setChangeHandler(_ handler: (@MainActor @Sendable (SystemPreferences) -> Void)?) {
        for o in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
            DistributedNotificationCenter.default().removeObserver(o)
        }
        observers = []
        guard let handler else { return }
        let notify: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { if let self { handler(self.current) } }
        }
        let a = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: notify)
        let b = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main, using: notify)
        observers = [a, b]
    }
}

// MARK: - Executable location

public enum MacAppLocation {
    /// Resources folder for this run (see `ResourceLocator.resolve`).
    public static func resourcesPath(files: any FileSystem) -> String {
        let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0]
        return ResourceLocator.resolve(executablePath: exe, currentDirectory: FileManager.default.currentDirectoryPath, files: files)
    }
}
#endif
