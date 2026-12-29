// Windows backend for `Platform.workspace`: Explorer shows a file selected in its folder, and
// opens a file or folder with the app Windows has for it.
// UNVERIFIED: written without a Windows compiler.
#if os(Windows)
import WinSDK
import PolymerPlatform

public struct WindowsWorkspace: Workspace {
    public init() {}

    /// `explorer.exe /select,"C:\…\file"`: the file's folder with the file selected.
    @MainActor public func reveal(_ path: String) {
        _ = Self.start("explorer.exe /select,\"\(Self.native(path))\"")
    }

    /// `explorer.exe "C:\…\file"` opens a file with its default app, and a folder in Explorer.
    @MainActor @discardableResult public func open(_ path: String) -> Bool {
        guard Platform.files.exists(path) else { return false }
        return Self.start("explorer.exe \"\(Self.native(path))\"")
    }

    /// Windows separators; Windows paths cannot hold `"`, so quoting them is safe.
    static func native(_ path: String) -> String { String(path.map { $0 == "/" ? "\\" : $0 }) }

    /// Starts `commandLine` and does not wait for it (Explorer hands the work to the running shell).
    static func start(_ commandLine: String) -> Bool {
        var line = Array(commandLine.utf16) + [0]
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var info = PROCESS_INFORMATION()
        guard CreateProcessW(nil, &line, nil, nil, false, 0, nil, nil, &startup, &info) else { return false }
        CloseHandle(info.hProcess)
        CloseHandle(info.hThread)
        return true
    }
}
#endif
