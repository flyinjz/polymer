// Linux backend: the rest of `FileSystem`, child processes, xdg-open,
// inotify folder watching, the clock and the executable's location.
// UNVERIFIED: not yet compiled (no Linux toolchain on the machine that wrote it).
#if os(Linux)
import Glibc
import PolymerPlatform
import Synchronization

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
#endif
