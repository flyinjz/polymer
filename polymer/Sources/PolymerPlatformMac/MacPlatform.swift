// macOS backend: files and process through POSIX. iOS uses the same two (PolymerPlatformIOS).
// Written on Windows and not yet compiled on a Mac (see Docs/HANDOFF.md).
#if os(macOS) || os(iOS)
import Darwin
import Dispatch
import PolymerBase
import PolymerPlatform

public struct MacFileSystem: FileSystem {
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
            let got = out.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + done, n - done) }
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
            let put = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + done, bytes.count - done) }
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
            // Bounded by d_namlen: never read past the fixed-size field.
            let name = withUnsafeBytes(of: e.pointee.d_name) { raw in
                String(decoding: raw.prefix(min(Int(e.pointee.d_namlen), raw.count)), as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return names.sorted()
    }
}

public struct MacProcess: Process {
    public init() {}
    public var arguments: [String] { CommandLine.arguments }
    public func environment(_ name: String) -> String? {
        guard let v = getenv(name) else { return nil }
        return String(cString: v)
    }
    public func writeStandardError(_ text: String) {
        let bytes = Array(text.utf8)
        bytes.withUnsafeBytes { _ = Darwin.write(STDERR_FILENO, $0.baseAddress, $0.count) }
    }
    public func exit(_ code: Int32) -> Never {
        fflush(nil)
        Darwin.exit(code)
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
#endif
