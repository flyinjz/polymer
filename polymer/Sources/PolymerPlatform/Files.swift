// What `FileSystem` returns besides bytes: file facts, streaming readers and
// a recursive walk built on `list` + `info`. Standard library only.
import PolymerBase

/// Facts about a file or folder, as `FileSystem.info` returns them.
public struct FileInfo: Equatable, Hashable, Sendable {
    /// Bytes in the file (0 for folders).
    public var size: Int
    /// Last change of the contents, in seconds since 1970-01-01 00:00 UTC.
    public var modified: Double
    public var isDirectory: Bool
    /// The path itself is a symbolic link (or Windows reparse point); the
    /// other fields describe what it points to.
    public var isSymbolicLink: Bool

    public init(size: Int, modified: Double, isDirectory: Bool, isSymbolicLink: Bool = false) {
        self.size = size
        self.modified = modified
        self.isDirectory = isDirectory
        self.isSymbolicLink = isSymbolicLink
    }
}

/// One entry of `FileSystem.walk`.
public struct FileEntry: Equatable, Hashable, Sendable {
    /// Full path ('/' separators): the walked folder joined with the relative path.
    public var path: String
    public var info: FileInfo
    public init(path: String, info: FileInfo) { self.path = path; self.info = info }
}

/// An open file for streaming reads (audio decoding, large files). Reads are
/// positional, so a reader keeps no cursor and may be shared between threads.
/// `close()` is called on deinit if not before.
public protocol FileReader: AnyObject, Sendable {
    /// The size when the file was opened.
    var size: Int { get }
    /// Reads up to `buffer.count` bytes starting at `offset` into `buffer`;
    /// returns how many were read (0 at the end). Allocates nothing.
    func read(at offset: Int, into buffer: UnsafeMutableRawBufferPointer) throws(FileError) -> Int
    func close()
}

extension FileReader {
    /// Up to `count` bytes from `offset` (fewer at the end of the file).
    public func read(at offset: Int, count: Int) throws(FileError) -> [UInt8] {
        let want = max(0, min(count, size - offset))
        var out = [UInt8](repeating: 0, count: want)
        var done = 0
        var failure: FileError?
        out.withUnsafeMutableBytes { raw in
            while done < want {
                do throws(FileError) {
                    let got = try read(at: offset + done, into: UnsafeMutableRawBufferPointer(rebasing: raw[done...]))
                    if got == 0 { break }
                    done += got
                } catch { failure = error; break }
            }
        }
        if let failure { throw failure }
        if done < want { out.removeLast(want - done) }
        return out
    }
}

extension FileSystem {
    /// Every file and folder below `path` (not `path` itself), depth first,
    /// sorted by name within each folder. Linked folders are listed but not
    /// entered (no cycles); subfolders that cannot be read are listed and skipped.
    public func walk(_ path: String) throws(FileError) -> [FileEntry] {
        var out: [FileEntry] = []
        try walk(path, into: &out, isRoot: true)
        return out
    }

    private func walk(_ folder: String, into out: inout [FileEntry], isRoot: Bool) throws(FileError) {
        let names: [String]
        do { names = try list(folder) } catch { if isRoot { throw error } else { return } }
        for name in names {
            let child = Path.join(folder, name)
            guard let info = try? info(child) else { continue }
            out.append(FileEntry(path: child, info: info))
            if info.isDirectory && !info.isSymbolicLink { try walk(child, into: &out, isRoot: false) }
        }
    }
}
