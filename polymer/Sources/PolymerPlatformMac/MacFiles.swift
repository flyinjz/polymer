// macOS backend: the rest of `FileSystem` (info, remove, move, copy, atomic
// replace, append, ranged and streaming reads) and child processes, through POSIX.
// Also built for iOS, which uses the same file system.
#if os(macOS) || os(iOS)
import Darwin
import PolymerPlatform
import Synchronization

extension MacFileSystem {
    public func info(_ path: String) throws(FileError) -> FileInfo {
        var st = Darwin.stat()
        guard stat(path, &st) == 0 else { throw failure(path, "cannot read info") }
        var lst = Darwin.stat()
        let isLink = lstat(path, &lst) == 0 && (lst.st_mode & S_IFMT) == S_IFLNK
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        return FileInfo(
            size: isDir ? 0 : Int(st.st_size),
            modified: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9,
            isDirectory: isDir, isSymbolicLink: isLink)
    }

    public func remove(_ path: String) throws(FileError) {
        var st = Darwin.stat()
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
        if unlink(destination) != 0, errno != ENOENT { throw failure(destination, "cannot replace") }
        // Clones on APFS (instant, no extra space), copies elsewhere; keeps permissions.
        guard copyfile(path, destination, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE)) == 0 else {
            throw failure(path, "cannot copy to \(destination)")
        }
    }

    public func writeAtomically(_ bytes: [UInt8], to path: String) throws(FileError) {
        let temp = Path.join(Path.parent(path), "." + Path.fileName(path) + ".tmp-\(getpid())")
        let fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw failure(temp, "cannot create") }
        var ok = writeAll(fd, bytes)
        // F_FULLFSYNC reaches the disk platters/flash, plain fsync only the drive cache.
        if ok, fcntl(fd, F_FULLFSYNC) != 0 { ok = fsync(fd) == 0 }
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
        var st = Darwin.stat()
        guard fstat(fd, &st) == 0 else { close(fd); throw failure(path, "cannot read size") }
        return MacFileReader(fd: fd, size: Int(st.st_size), path: path)
    }

    private func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
        var done = 0
        while done < bytes.count {
            let put = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + done, bytes.count - done) }
            if put < 0, errno == EINTR { continue }
            guard put > 0 else { return false }
            done += put
        }
        return true
    }
}

final class MacFileReader: FileReader {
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
        if f >= 0 { Darwin.close(f) }
    }
}

extension MacProcess {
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
#endif
