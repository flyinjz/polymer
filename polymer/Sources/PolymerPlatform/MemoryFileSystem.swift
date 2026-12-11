// A file system held in memory, for checks and headless tools. It behaves
// as the real backends do (same errors for the same mistakes), so code
// checked against it runs unchanged on disk.
import PolymerBase
import Synchronization

/// Files and folders in memory. Folders are created implicitly by
/// `createDirectory`; writes need the parent folder to exist. Modification
/// times come from `clock` (a fixed `ManualClock` unless given).
public final class InMemoryFileSystem: FileSystem {
    private struct File {
        var bytes: [UInt8]
        var modified: Double
    }
    private struct State {
        var files: [String: File] = [:]
        var folders: [String: Double] = ["": 0]
    }
    private let state = Mutex(State())
    private let clock: any PlatformClock

    public init(clock: any PlatformClock = ManualClock()) { self.clock = clock }

    private static func normalize(_ path: String) -> String {
        var p = path
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p == "/" ? "" : p
    }

    private static func isInside(_ path: String, _ folder: String) -> Bool {
        folder.isEmpty ? !path.isEmpty : path.hasPrefix(folder + "/")
    }

    public func read(_ path: String) throws(FileError) -> [UInt8] {
        let p = Self.normalize(path)
        guard let file = state.withLock({ $0.files[p] }) else {
            throw FileError(path: path, message: "no such file")
        }
        return file.bytes
    }

    public func write(_ bytes: [UInt8], to path: String) throws(FileError) {
        let p = Self.normalize(path)
        let now = clock.wallTime
        let ok = state.withLock { s -> Bool in
            guard s.folders[p] == nil, s.folders[Path.parent(p)] != nil else { return false }
            s.files[p] = File(bytes: bytes, modified: now)
            return true
        }
        if !ok { throw FileError(path: path, message: "cannot create: the folder does not exist or the path is a folder") }
    }

    public func exists(_ path: String) -> Bool {
        let p = Self.normalize(path)
        return state.withLock { $0.files[p] != nil || $0.folders[p] != nil }
    }

    public func createDirectory(_ path: String) throws(FileError) {
        var p = Self.normalize(path)
        let now = clock.wallTime
        let clash = state.withLock { s -> Bool in
            while !p.isEmpty {
                if s.files[p] != nil { return true }
                if s.folders[p] == nil { s.folders[p] = now }
                p = Path.parent(p)
            }
            return false
        }
        if clash { throw FileError(path: path, message: "cannot create folder: a file is in the way") }
    }

    public func list(_ path: String) throws(FileError) -> [String] {
        let p = Self.normalize(path)
        let names = state.withLock { s -> [String]? in
            guard s.folders[p] != nil else { return nil }
            var out: Set<String> = []
            for key in s.files.keys where Path.parent(key) == p { out.insert(Path.fileName(key)) }
            for key in s.folders.keys where !key.isEmpty && key != p && Path.parent(key) == p { out.insert(Path.fileName(key)) }
            return out.sorted()
        }
        guard let names else { throw FileError(path: path, message: "cannot list: no such folder") }
        return names
    }

    public func info(_ path: String) throws(FileError) -> FileInfo {
        let p = Self.normalize(path)
        let info = state.withLock { s -> FileInfo? in
            if let f = s.files[p] { return FileInfo(size: f.bytes.count, modified: f.modified, isDirectory: false) }
            if let m = s.folders[p] { return FileInfo(size: 0, modified: m, isDirectory: true) }
            return nil
        }
        guard let info else { throw FileError(path: path, message: "no such file or folder") }
        return info
    }

    public func remove(_ path: String) throws(FileError) {
        let p = Self.normalize(path)
        let ok = state.withLock { s -> Bool in
            if s.files.removeValue(forKey: p) != nil { return true }
            guard !p.isEmpty, s.folders[p] != nil else { return false }
            s.folders = s.folders.filter { $0.key != p && !Self.isInside($0.key, p) }
            s.files = s.files.filter { !Self.isInside($0.key, p) }
            return true
        }
        if !ok { throw FileError(path: path, message: "cannot remove: no such file or folder") }
    }

    public func move(_ path: String, to destination: String) throws(FileError) {
        let from = Self.normalize(path), to = Self.normalize(destination)
        let error = state.withLock { s -> String? in
            guard s.folders[Path.parent(to)] != nil else { return "cannot move: the destination folder does not exist" }
            if let f = s.files[from] {
                guard s.folders[to] == nil else { return "cannot move: a folder is at the destination" }
                s.files[from] = nil
                s.files[to] = f
                return nil
            }
            guard let m = s.folders[from], !from.isEmpty else { return "cannot move: no such file or folder" }
            guard s.files[to] == nil, s.folders[to] == nil else { return "cannot move: something is already at the destination" }
            guard !Self.isInside(to, from) else { return "cannot move a folder into itself" }
            func rebased(_ key: String) -> String { to + key.dropFirst(from.count) }
            var folders = s.folders.filter { $0.key != from && !Self.isInside($0.key, from) }
            for (k, v) in s.folders where Self.isInside(k, from) { folders[rebased(k)] = v }
            folders[to] = m
            var files = s.files.filter { !Self.isInside($0.key, from) }
            for (k, v) in s.files where Self.isInside(k, from) { files[rebased(k)] = v }
            s.folders = folders
            s.files = files
            return nil
        }
        if let error { throw FileError(path: path, message: error) }
    }

    public func copy(_ path: String, to destination: String) throws(FileError) {
        try write(read(path), to: destination)
    }

    public func writeAtomically(_ bytes: [UInt8], to path: String) throws(FileError) {
        try write(bytes, to: path)
    }

    public func append(_ bytes: [UInt8], to path: String) throws(FileError) {
        let p = Self.normalize(path)
        let old = state.withLock { $0.files[p]?.bytes } ?? []
        try write(old + bytes, to: path)
    }

    public func read(_ path: String, offset: Int, count: Int) throws(FileError) -> [UInt8] {
        let bytes = try read(path)
        let start = min(max(0, offset), bytes.count)
        return Array(bytes[start..<min(bytes.count, start + max(0, count))])
    }

    public func openForReading(_ path: String) throws(FileError) -> any FileReader {
        MemoryFileReader(bytes: try read(path))
    }
}

/// Reads a snapshot of the bytes taken when the file was opened.
private final class MemoryFileReader: FileReader {
    let bytes: [UInt8]
    init(bytes: [UInt8]) { self.bytes = bytes }
    var size: Int { bytes.count }
    func read(at offset: Int, into buffer: UnsafeMutableRawBufferPointer) throws(FileError) -> Int {
        guard offset >= 0, offset < bytes.count, buffer.count > 0 else { return 0 }
        let n = min(buffer.count, bytes.count - offset)
        bytes.withUnsafeBytes { src in buffer.baseAddress!.copyMemory(from: src.baseAddress! + offset, byteCount: n) }
        return n
    }
    func close() {}
}
