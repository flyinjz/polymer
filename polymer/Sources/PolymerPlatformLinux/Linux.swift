#if os(Linux)
import Dispatch
import Glibc
import PolymerBase
import PolymerPlatform
import Synchronization

// Installs every Linux backend; called by `PolymerBackends.installDefault()`.

public enum LinuxBackend {
    public static func install() {
        Platform.install(files: LinuxFileSystem(), process: LinuxProcess())
        Platform.installDesktop(windowRunner: LinuxWindowRunner(), clipboard: LinuxClipboard(), audioOutput: HeadlessAudioOutputBackend())
        // Real folders; the other services keep their headless defaults (see below).
        Platform.installServices(
            paths: LinuxAppPaths.current(), workspace: LinuxWorkspace(), fileWatcher: LinuxFileWatcher(),
            clock: LinuxClock.make(), operatingSystem: .linux,
            resourcesPath: LinuxAppLocation.resourcesPath(files: Platform.files),
            parallel: LinuxParallelWork())
    }
}

/// libdispatch's pool, one thread per core.
public struct LinuxParallelWork: ParallelWork {
    public let width: Int
    public init() { width = max(1, sysconf(Int32(_SC_NPROCESSORS_ONLN))) }
    public func run(_ count: Int, _ body: @Sendable (Int) -> Void) {
        if count <= 1 || width <= 1 { for i in 0..<count { body(i) }; return }
        DispatchQueue.concurrentPerform(iterations: count, execute: body)
    }
}

// Linux backend: files and process through POSIX (Glibc).

public struct LinuxFileSystem: FileSystem {
    public init() {}

    func failure(_ path: String, _ what: String) -> FileError {
        FileError(path: path, message: "\(what): \(String(cString: strerror(errno)))")
    }

    public func read(_ path: String) throws(FileError) -> [UInt8] {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw failure(path, "cannot open") }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw failure(path, "cannot read size") }
        let n = Int(st.st_size)
        var out = [UInt8](repeating: 0, count: n)
        var done = 0
        while done < n {
            let got = out.withUnsafeMutableBytes { Glibc.read(fd, $0.baseAddress! + done, n - done) }
            guard got > 0 else { throw failure(path, "cannot read") }
            done += got
        }
        return out
    }

    public func write(_ bytes: [UInt8], to path: String) throws(FileError) {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw failure(path, "cannot create") }
        defer { close(fd) }
        var done = 0
        while done < bytes.count {
            let put = bytes.withUnsafeBytes { Glibc.write(fd, $0.baseAddress! + done, bytes.count - done) }
            guard put > 0 else { throw failure(path, "cannot write") }
            done += put
        }
    }

    public func exists(_ path: String) -> Bool { access(path, F_OK) == 0 }

    public func createDirectory(_ path: String) throws(FileError) {
        if path.isEmpty || exists(path) { return }
        let parent = Path.parent(path)
        if !parent.isEmpty { try createDirectory(parent) }
        if mkdir(path, 0o755) != 0, errno != EEXIST { throw failure(path, "cannot create folder") }
    }

    public func list(_ path: String) throws(FileError) -> [String] {
        guard let dir = opendir(path) else { throw failure(path, "cannot list") }
        defer { closedir(dir) }
        var names: [String] = []
        while let e = readdir(dir) {
            let name = withUnsafeBytes(of: e.pointee.d_name) { raw in
                String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return names.sorted()
    }
}

public struct LinuxProcess: Process {
    public init() {}
    public var arguments: [String] { CommandLine.arguments }
    public func environment(_ name: String) -> String? {
        guard let v = getenv(name) else { return nil }
        return String(cString: v)
    }
    public func writeStandardError(_ text: String) {
        let bytes = Array(text.utf8)
        bytes.withUnsafeBytes { _ = Glibc.write(STDERR_FILENO, $0.baseAddress, $0.count) }
    }
    public func exit(_ code: Int32) -> Never {
        fflush(nil)
        Glibc.exit(code)
    }
}

// Linux backend: the rest of `FileSystem`, child processes, xdg-open,
// inotify folder watching, the clock and the executable's location.
// UNVERIFIED: not yet compiled (no Linux toolchain on the machine that wrote it).

extension LinuxFileSystem {
    public func info(_ path: String) throws(FileError) -> FileInfo {
        var st = Glibc.stat()
        guard stat(path, &st) == 0 else { throw failure(path, "cannot read info") }
        var lst = Glibc.stat()
        let isLink = lstat(path, &lst) == 0 && (lst.st_mode & S_IFMT) == S_IFLNK
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        return FileInfo(
            size: isDir ? 0 : Int(st.st_size),
            modified: Double(st.st_mtim.tv_sec) + Double(st.st_mtim.tv_nsec) / 1e9,
            isDirectory: isDir, isSymbolicLink: isLink)
    }

    public func remove(_ path: String) throws(FileError) {
        var st = Glibc.stat()
        guard lstat(path, &st) == 0 else { throw failure(path, "cannot remove") }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            for name in try list(path) { try remove(Path.join(path, name)) }
            guard rmdir(path) == 0 else { throw failure(path, "cannot remove folder") }
        } else {
            guard unlink(path) == 0 else { throw failure(path, "cannot remove") }
        }
    }

    public func move(_ path: String, to destination: String) throws(FileError) {
        if rename(path, destination) == 0 { return }
        guard errno == EXDEV, !(try info(path)).isDirectory else { throw failure(path, "cannot move to \(destination)") }
        try copy(path, to: destination)
        try remove(path)
    }

    public func copy(_ path: String, to destination: String) throws(FileError) {
        let src = open(path, O_RDONLY)
        guard src >= 0 else { throw failure(path, "cannot open") }
        defer { close(src) }
        var st = Glibc.stat()
        guard fstat(src, &st) == 0 else { throw failure(path, "cannot read info") }
        let dst = open(destination, O_WRONLY | O_CREAT | O_TRUNC, st.st_mode & 0o7777)
        guard dst >= 0 else { throw failure(destination, "cannot create") }
        defer { close(dst) }
        _ = fchmod(dst, st.st_mode & 0o7777)
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let got = buffer.withUnsafeMutableBytes { Glibc.read(src, $0.baseAddress, $0.count) }
            if got < 0, errno == EINTR { continue }
            guard got >= 0 else { throw failure(path, "cannot read") }
            if got == 0 { return }
            guard writeAll(dst, Array(buffer[0..<got])) else { throw failure(destination, "cannot write") }
        }
    }

    public func writeAtomically(_ bytes: [UInt8], to path: String) throws(FileError) {
        let temp = Path.join(Path.parent(path), "." + Path.fileName(path) + ".tmp-\(getpid())")
        let fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw failure(temp, "cannot create") }
        let ok = writeAll(fd, bytes) && fsync(fd) == 0
        close(fd)
        guard ok, rename(temp, path) == 0 else {
            let error = failure(path, "cannot replace")
            unlink(temp)
            throw error
        }
    }

    public func append(_ bytes: [UInt8], to path: String) throws(FileError) {
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { throw failure(path, "cannot open") }
        defer { close(fd) }
        guard writeAll(fd, bytes) else { throw failure(path, "cannot write") }
    }

    public func read(_ path: String, offset: Int, count: Int) throws(FileError) -> [UInt8] {
        let reader = try openForReading(path)
        defer { reader.close() }
        return try reader.read(at: offset, count: count)
    }

    public func openForReading(_ path: String) throws(FileError) -> any FileReader {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw failure(path, "cannot open") }
        var st = Glibc.stat()
        guard fstat(fd, &st) == 0 else { close(fd); throw failure(path, "cannot read size") }
        return LinuxFileReader(fd: fd, size: Int(st.st_size), path: path)
    }

    private func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
        var done = 0
        while done < bytes.count {
            let put = bytes.withUnsafeBytes { Glibc.write(fd, $0.baseAddress! + done, bytes.count - done) }
            if put < 0, errno == EINTR { continue }
            guard put > 0 else { return false }
            done += put
        }
        return true
    }
}

final class LinuxFileReader: FileReader {
    private let fd: Atomic<Int32>
    let size: Int
    let path: String

    init(fd: Int32, size: Int, path: String) {
        self.fd = Atomic(fd)
        self.size = size
        self.path = path
    }
    deinit { close() }

    func read(at offset: Int, into buffer: UnsafeMutableRawBufferPointer) throws(FileError) -> Int {
        let f = fd.load(ordering: .acquiring)
        guard f >= 0 else { throw FileError(path: path, message: "cannot read: the file was closed") }
        guard buffer.count > 0, offset >= 0 else { return 0 }
        while true {
            let got = pread(f, buffer.baseAddress, buffer.count, off_t(offset))
            if got >= 0 { return got }
            if errno != EINTR { throw FileError(path: path, message: "cannot read: \(String(cString: strerror(errno)))") }
        }
    }

    func close() {
        let f = fd.exchange(-1, ordering: .acquiringAndReleasing)
        if f >= 0 { Glibc.close(f) }
    }
}

extension LinuxProcess {
    public func run(_ program: String, _ arguments: [String]) -> Int32? {
        var argv: [UnsafeMutablePointer<CChar>?] = ([program] + arguments).map { strdup($0) }
        argv.append(nil)
        defer { for p in argv { free(p) } }
        var pid: pid_t = 0
        guard posix_spawnp(&pid, program, nil, nil, argv, environ) == 0 else { return nil }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { return nil }
        }
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }
}

// MARK: - Workspace

/// `xdg-open`; reveal opens the containing folder (there is no portable "select").
public struct LinuxWorkspace: Workspace {
    public init() {}
    @MainActor public func reveal(_ path: String) { _ = LinuxProcess().run("xdg-open", [Path.parent(path)]) }
    @MainActor @discardableResult public func open(_ path: String) -> Bool { LinuxProcess().run("xdg-open", [path]) == 0 }
}

// MARK: - Clock

public enum LinuxClock {
    /// Frames come from SystemClock's 120 Hz timer (no display link without a window system).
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
                return Int(parts.tm_gmtoff)
            })
    }
}

// MARK: - Executable location

public enum LinuxAppLocation {
    public static func resourcesPath(files: any FileSystem) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = readlink("/proc/self/exe", &buf, buf.count - 1)
        let exe = n > 0 ? String(decoding: buf[0..<n].map { UInt8(bitPattern: $0) }, as: UTF8.self) : CommandLine.arguments[0]
        var cwd = [CChar](repeating: 0, count: 4096)
        let dir = getcwd(&cwd, cwd.count) != nil ? String(cString: cwd) : ""
        return ResourceLocator.resolve(executablePath: exe, currentDirectory: dir, files: files)
    }
}

// MARK: - File watching (inotify)

/// One inotify instance per watch, a watch per folder (added as folders
/// appear), read on its own thread; changes go through a `FileChangeBatcher`.
public struct LinuxFileWatcher: FileWatcher {
    public init() {}

    @MainActor public func watch(_ path: String, latency: Duration,
                                 handler: @escaping @MainActor @Sendable ([FileChange]) -> Void) throws(FileError) -> ClockTimer {
        guard (try? LinuxFileSystem().info(path))?.isDirectory == true else {
            throw FileError(path: path, message: "cannot watch: not a folder")
        }
        let fd = inotify_init1(Int32(IN_CLOEXEC))
        guard fd >= 0 else { throw FileError(path: path, message: "cannot watch: inotify_init1 failed (\(String(cString: strerror(errno))))") }
        var pipeFDs: [Int32] = [0, 0]
        guard pipe(&pipeFDs) == 0 else { close(fd); throw FileError(path: path, message: "cannot watch: pipe failed") }
        let w = LinuxInotifyWatch(root: path, fd: fd, stopRead: pipeFDs[0], stopWrite: pipeFDs[1],
                                  batcher: FileChangeBatcher(latency: latency, handler: handler))
        w.addTree(path)
        w.start()
        return ClockTimer { w.stop() }
    }
}

private final class LinuxInotifyWatch: @unchecked Sendable {
    let root: String
    let fd: Int32
    let stopRead: Int32
    let stopWrite: Int32
    let batcher: FileChangeBatcher
    /// Watch descriptor -> folder; only the reader thread touches it after start.
    var folders: [Int32: String] = [:]
    static let mask = UInt32(IN_CREATE | IN_DELETE | IN_MODIFY | IN_CLOSE_WRITE | IN_ATTRIB | IN_MOVED_FROM | IN_MOVED_TO)

    init(root: String, fd: Int32, stopRead: Int32, stopWrite: Int32, batcher: FileChangeBatcher) {
        self.root = root
        self.fd = fd
        self.stopRead = stopRead
        self.stopWrite = stopWrite
        self.batcher = batcher
    }

    func addTree(_ folder: String) {
        let wd = inotify_add_watch(fd, folder, Self.mask)
        if wd >= 0 { folders[wd] = folder }
        guard let entries = try? LinuxFileSystem().walk(folder) else { return }
        for e in entries where e.info.isDirectory && !e.info.isSymbolicLink {
            let wd = inotify_add_watch(fd, e.path, Self.mask)
            if wd >= 0 { folders[wd] = e.path }
        }
    }

    func start() {
        let box = Unmanaged.passRetained(self).toOpaque()
        var thread = pthread_t()
        pthread_create(&thread, nil, { arg in
            let w = Unmanaged<LinuxInotifyWatch>.fromOpaque(arg!).takeRetainedValue()
            w.readLoop()
            return nil
        }, box)
        pthread_detach(thread)
    }

    func stop() {
        batcher.cancel()
        var b: UInt8 = 1
        _ = Glibc.write(stopWrite, &b, 1)
    }

    private func readLoop() {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var fds = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0), pollfd(fd: stopRead, events: Int16(POLLIN), revents: 0)]
        loop: while true {
            guard poll(&fds, 2, -1) >= 0 || errno == EINTR else { break }
            if fds[1].revents != 0 { break }
            guard fds[0].revents != 0 else { continue }
            let n = buffer.withUnsafeMutableBytes { Glibc.read(fd, $0.baseAddress, $0.count) }
            if n < 0 { if errno == EINTR { continue } else { break loop } }
            var changes: [FileChange] = []
            var i = 0
            let header = MemoryLayout<inotify_event>.size
            while i + header <= n {
                let (wd, mask, len) = buffer.withUnsafeBytes { raw -> (Int32, UInt32, Int) in
                    let e = raw.loadUnaligned(fromByteOffset: i, as: inotify_event.self)
                    return (e.wd, e.mask, Int(e.len))
                }
                let nameBytes = buffer[(i + header)..<(i + header + len)].prefix { $0 != 0 }
                i += header + len
                if mask & UInt32(IN_Q_OVERFLOW) != 0 { changes.append(FileChange(root, .rescan)); continue }
                guard let folder = folders[wd] else { continue }
                let path = nameBytes.isEmpty ? folder : Path.join(folder, String(decoding: nameBytes, as: UTF8.self))
                if mask & UInt32(IN_IGNORED) != 0 { folders[wd] = nil; continue }
                if mask & UInt32(IN_CREATE | IN_MOVED_TO) != 0 {
                    changes.append(FileChange(path, .created))
                    if mask & UInt32(IN_ISDIR) != 0 {
                        addTree(path)
                        for e in (try? LinuxFileSystem().walk(path)) ?? [] { changes.append(FileChange(e.path, .created)) }
                    }
                } else if mask & UInt32(IN_DELETE | IN_MOVED_FROM) != 0 {
                    changes.append(FileChange(path, .removed))
                } else {
                    changes.append(FileChange(path, .modified))
                }
            }
            batcher.add(changes)
        }
        close(fd)
        close(stopRead)
        close(stopWrite)
    }
}

// Linux OS services. Folders follow the XDG base directory and user-dirs
// specs; dialogs, media keys, menus, notifications and sleep inhibition stay
// headless (they need D-Bus portals and a display server, which the Linux
// backend does not drive yet).

public enum LinuxAppPaths {
    /// `$XDG_DATA_HOME`, `$XDG_CACHE_HOME`, the XDG music and documents
    /// folders from `~/.config/user-dirs.dirs`, and `$TMPDIR`, with the spec's defaults.
    public static func current(files: any FileSystem = LinuxFileSystem()) -> AppPaths {
        func env(_ name: String) -> String? {
            guard let v = getenv(name) else { return nil }
            let s = String(cString: v)
            return s.isEmpty ? nil : s
        }
        let home = env("HOME") ?? "/"
        let config = env("XDG_CONFIG_HOME") ?? Path.join(home, ".config")
        let userDirs = (try? files.readText(Path.join(config, "user-dirs.dirs"))) ?? ""
        return AppPaths(
            appData: env("XDG_DATA_HOME") ?? Path.join(home, ".local/share"),
            cache: env("XDG_CACHE_HOME") ?? Path.join(home, ".cache"),
            music: userDir("XDG_MUSIC_DIR", in: userDirs, home: home) ?? Path.join(home, "Music"),
            documents: userDir("XDG_DOCUMENTS_DIR", in: userDirs, home: home) ?? Path.join(home, "Documents"),
            temp: env("TMPDIR") ?? "/tmp",
            fallbackFontPaths: [
                "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
                "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
                "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            ].filter { files.exists($0) }
        )
    }

    /// Reads `NAME="$HOME/Music"` lines (the only form the spec allows).
    static func userDir(_ name: String, in text: String, home: String) -> String? {
        for line in text.split(separator: "\n") where line.hasPrefix(name + "=") {
            var value = line.dropFirst(name.count + 1)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = value.dropFirst().dropLast() }
            var s = String(value)
            if s.hasPrefix("$HOME") { s = home + s.dropFirst(5) }
            while s.count > 1, s.hasSuffix("/") { s.removeLast() }
            return s.isEmpty ? nil : s
        }
        return nil
    }
}

// Linux desktop backend: headless-first window runner and in-memory clipboard.

public final class LinuxClipboard: Clipboard {
    private let backing = InMemoryClipboard()

    public init() {}

    public func getString() -> String? {
        backing.getString()
    }

    public func setString(_ text: String) {
        backing.setString(text)
    }
}

public struct LinuxWindowRunner: WindowRunner {
    private let headlessEvents: [WindowEvent]?

    /// Creates a Linux window runner. Supply `headlessEvents` to drive a deterministic
    /// scripted session headlessly; omitting it returns an actionable error explaining
    /// that interactive display windows require Windows (Win32) or macOS (AppKit).
    public init(headlessEvents: [WindowEvent]? = nil) {
        self.headlessEvents = headlessEvents
    }

    @MainActor
    public func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool
    ) throws {
        if let headlessEvents {
            let runner = HeadlessWindowRunner(events: headlessEvents)
            try runner.runWindow(
                options: options,
                onEvent: onEvent,
                renderFrame: renderFrame,
                needsAnimation: needsAnimation
            )
            return
        }
        throw WindowError(
            "interactive native windows require Windows (Win32) or macOS (AppKit); "
                + "on Linux, use HeadlessWindowRunner or LinuxWindowRunner(headlessEvents:) for deterministic headless execution"
        )
    }
}
#endif
