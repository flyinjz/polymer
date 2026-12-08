// Windows backend: the rest of `FileSystem` (info, remove, move, copy, atomic
// replace, append, ranged and streaming reads), child processes, the clock and
// the executable's location, through Win32 with UTF-16 paths.
// UNVERIFIED: written without a Windows compiler (on the Mac).
#if os(Windows)
import WinSDK
import PolymerPlatform
import Synchronization

/// FILETIME (100 ns ticks since 1601-01-01 UTC) and Unix seconds.
enum WindowsTime {
    static let unixEpochSeconds = 11_644_473_600.0

    static func seconds(_ ft: FILETIME) -> Double {
        let ticks = UInt64(ft.dwHighDateTime) << 32 | UInt64(ft.dwLowDateTime)
        return Double(ticks) / 1e7 - unixEpochSeconds
    }

    static func fileTime(_ seconds: Double) -> FILETIME {
        let ticks = UInt64(max(0, (seconds + unixEpochSeconds) * 1e7))
        return FILETIME(dwLowDateTime: DWORD(truncatingIfNeeded: ticks), dwHighDateTime: DWORD(truncatingIfNeeded: ticks >> 32))
    }
}

extension WindowsFileSystem {
    public func info(_ path: String) throws(FileError) -> FileInfo {
        let attributes = GetFileAttributesW(Self.wide(path))
        guard attributes != INVALID_FILE_ATTRIBUTES else { throw lastError(path, "cannot read info") }
        // Opening (not GetFileAttributesExW) follows links; FILE_FLAG_BACKUP_SEMANTICS opens folders too.
        let h = CreateFileW(Self.wide(path), 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                            DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
        guard h != INVALID_HANDLE_VALUE else { throw lastError(path, "cannot read info") }
        defer { CloseHandle(h) }
        var data = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(h, &data) else { throw lastError(path, "cannot read info") }
        let isDir = data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
        return FileInfo(
            size: isDir ? 0 : Int(UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow)),
            modified: WindowsTime.seconds(data.ftLastWriteTime),
            isDirectory: isDir,
            isSymbolicLink: attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0)
    }

    public func remove(_ path: String) throws(FileError) {
        let attributes = GetFileAttributesW(Self.wide(path))
        guard attributes != INVALID_FILE_ATTRIBUTES else { throw lastError(path, "cannot remove") }
        if attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 {
            // A linked folder (junction, symlink) is removed itself, never entered.
            if attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 {
                for name in try list(path) { try remove(Path.join(path, name)) }
            }
            guard RemoveDirectoryW(Self.wide(path)) else { throw lastError(path, "cannot remove folder") }
        } else {
            guard DeleteFileW(Self.wide(path)) else { throw lastError(path, "cannot remove") }
        }
    }

    public func move(_ path: String, to destination: String) throws(FileError) {
        // COPY_ALLOWED: files also move across volumes (folders do not, as on macOS and Linux).
        guard MoveFileExW(Self.wide(path), Self.wide(destination), DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED)) else {
            throw lastError(path, "cannot move to \(destination)")
        }
    }

    public func copy(_ path: String, to destination: String) throws(FileError) {
        guard CopyFileW(Self.wide(path), Self.wide(destination), false) else {
            throw lastError(path, "cannot copy to \(destination)")
        }
    }

    public func writeAtomically(_ bytes: [UInt8], to path: String) throws(FileError) {
        let temp = Path.join(Path.parent(path), "." + Path.fileName(path) + ".tmp-\(GetCurrentProcessId())")
        let h = CreateFileW(Self.wide(temp), DWORD(GENERIC_WRITE), 0, nil, DWORD(CREATE_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        guard h != INVALID_HANDLE_VALUE else { throw lastError(temp, "cannot create") }
        let ok = writeAll(h, bytes) && FlushFileBuffers(h)
        CloseHandle(h)
        guard ok, MoveFileExW(Self.wide(temp), Self.wide(path), DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) else {
            let error = lastError(path, "cannot replace")
            _ = DeleteFileW(Self.wide(temp))
            throw error
        }
    }

    public func append(_ bytes: [UInt8], to path: String) throws(FileError) {
        let h = CreateFileW(Self.wide(path), DWORD(FILE_APPEND_DATA), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_ALWAYS),
                            DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        guard h != INVALID_HANDLE_VALUE else { throw lastError(path, "cannot open") }
        defer { CloseHandle(h) }
        guard writeAll(h, bytes) else { throw lastError(path, "cannot write") }
    }

    public func read(_ path: String, offset: Int, count: Int) throws(FileError) -> [UInt8] {
        let reader = try openForReading(path)
        defer { reader.close() }
        return try reader.read(at: offset, count: count)
    }

    public func openForReading(_ path: String) throws(FileError) -> any FileReader {
        // Shared for writing and deleting too: a playing file can still be renamed or removed.
        let h = CreateFileW(Self.wide(path), DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                            DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        guard h != INVALID_HANDLE_VALUE else { throw lastError(path, "cannot open") }
        var size = LARGE_INTEGER()
        guard GetFileSizeEx(h, &size) else {
            let error = lastError(path, "cannot read size")
            CloseHandle(h)
            throw error
        }
        return WindowsFileReader(handle: h, size: Int(size.QuadPart), path: path)
    }

    private func writeAll(_ h: HANDLE?, _ bytes: [UInt8]) -> Bool {
        var done = 0
        while done < bytes.count {
            var put: DWORD = 0
            let want = DWORD(min(bytes.count - done, 1 << 30))
            let ok = bytes.withUnsafeBytes { WriteFile(h, $0.baseAddress! + done, want, &put, nil) }
            guard ok, put > 0 else { return false }
            done += Int(put)
        }
        return true
    }
}

final class WindowsFileReader: FileReader {
    /// The HANDLE's bits; 0 once closed.
    private let handle: Atomic<UInt>
    let size: Int
    let path: String

    init(handle: HANDLE?, size: Int, path: String) {
        self.handle = Atomic(UInt(bitPattern: handle))
        self.size = size
        self.path = path
    }
    deinit { close() }

    func read(at offset: Int, into buffer: UnsafeMutableRawBufferPointer) throws(FileError) -> Int {
        let bits = handle.load(ordering: .acquiring)
        guard bits != 0 else { throw FileError(path: path, message: "cannot read: the file was closed") }
        guard buffer.count > 0, offset >= 0 else { return 0 }
        // Positional read: the offset goes in OVERLAPPED.Offset/OffsetHigh, written by byte
        // offset (after Internal and InternalHigh, two ULONG_PTRs) to stay clear of the union.
        var overlapped = OVERLAPPED()
        withUnsafeMutableBytes(of: &overlapped) { raw in
            let at = 2 * MemoryLayout<UInt>.size
            raw.storeBytes(of: UInt32(truncatingIfNeeded: offset), toByteOffset: at, as: UInt32.self)
            raw.storeBytes(of: UInt32(truncatingIfNeeded: offset >> 32), toByteOffset: at + 4, as: UInt32.self)
        }
        var got: DWORD = 0
        let want = DWORD(min(buffer.count, 1 << 30))
        if ReadFile(HANDLE(bitPattern: bits), buffer.baseAddress, want, &got, &overlapped) { return Int(got) }
        let code = GetLastError()
        if code == DWORD(ERROR_HANDLE_EOF) { return 0 }
        throw FileError(path: path, message: "cannot read: Windows error \(code)")
    }

    func close() {
        let bits = handle.exchange(0, ordering: .acquiringAndReleasing)
        if bits != 0 { CloseHandle(HANDLE(bitPattern: bits)) }
    }
}

extension WindowsProcess {
    public func run(_ program: String, _ arguments: [String]) -> Int32? {
        // One command line, quoted the way the C runtime splits it; CreateProcessW looks the
        // first token up in PATH.
        func quote(_ s: String) -> String {
            if !s.isEmpty, !s.contains(where: { $0 == " " || $0 == "\t" || $0 == "\"" }) { return s }
            var out = "\"", slashes = 0
            for c in s {
                if c == "\\" { slashes += 1; continue }
                out += String(repeating: "\\", count: c == "\"" ? slashes * 2 + 1 : slashes) + String(c)
                slashes = 0
            }
            return out + String(repeating: "\\", count: slashes * 2) + "\""
        }
        var line = Array(([program] + arguments).map(quote).joined(separator: " ").utf16) + [0]
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var info = PROCESS_INFORMATION()
        guard CreateProcessW(nil, &line, nil, nil, false, 0, nil, nil, &startup, &info) else { return nil }
        defer { CloseHandle(info.hProcess); CloseHandle(info.hThread) }
        _ = WaitForSingleObject(info.hProcess, 0xFFFF_FFFF) // INFINITE
        var code: DWORD = 0
        guard GetExitCodeProcess(info.hProcess, &code) else { return nil }
        return Int32(bitPattern: code)
    }
}

// MARK: - Clock

public enum WindowsClock {
    /// Frames come from SystemClock's 120 Hz timer.
    public static func make() -> SystemClock {
        SystemClock(
            wallTime: {
                var ft = FILETIME()
                GetSystemTimePreciseAsFileTime(&ft)
                return WindowsTime.seconds(ft)
            },
            utcOffset: { wall in
                // The zone's rules at that moment (DST included), not today's offset.
                var utcFile = WindowsTime.fileTime(wall.rounded(.down))
                var utc = SYSTEMTIME(), local = SYSTEMTIME(), localFile = FILETIME()
                guard FileTimeToSystemTime(&utcFile, &utc), SystemTimeToTzSpecificLocalTime(nil, &utc, &local),
                      SystemTimeToFileTime(&local, &localFile) else { return 0 }
                return Int((WindowsTime.seconds(localFile) - WindowsTime.seconds(utcFile)).rounded())
            })
    }
}

// MARK: - Executable location

public enum WindowsAppLocation {
    /// Resources folder for this run (see `ResourceLocator.resolve`).
    public static func resourcesPath(files: any FileSystem) -> String {
        var exe = [UInt16](repeating: 0, count: 32_768)
        let n = Int(GetModuleFileNameW(nil, &exe, DWORD(exe.count)))
        var cwd = [UInt16](repeating: 0, count: 32_768)
        let m = Int(GetCurrentDirectoryW(DWORD(cwd.count), &cwd))
        func path(_ units: [UInt16], _ count: Int) -> String {
            count > 0 && count < units.count ? String(decoding: units[0..<count], as: UTF16.self).replacing("\\", with: "/") : ""
        }
        let exePath = n > 0 ? path(exe, n) : CommandLine.arguments[0].replacing("\\", with: "/")
        return ResourceLocator.resolve(executablePath: exePath, currentDirectory: path(cwd, m), files: files)
    }
}
#endif
