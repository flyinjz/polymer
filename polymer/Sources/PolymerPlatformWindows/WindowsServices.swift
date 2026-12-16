// UNVERIFIED: written without a Windows compiler (whole file). Compile and
// try each service on the Windows PC; see Docs/HANDOFF.md.
//
// Windows OS services: known folders (SHGetKnownFolderPath), file dialogs
// (IFileOpenDialog / IFileSaveDialog), media keys (RegisterHotKey on the
// VK_MEDIA_* keys), a tray icon with the quick-actions menu and balloon
// notifications (Shell_NotifyIconW), and sleep prevention
// (SetThreadExecutionState). The tray, hotkeys and balloons share one hidden
// window owned by `WindowsServiceWindow`.
#if os(Windows)
import WinSDK
import PolymerPlatform

private func wide(_ s: String) -> [UInt16] { Array(s.utf16) + [0] }

private func string(from p: UnsafePointer<UInt16>) -> String {
    var n = 0
    while p[n] != 0 { n += 1 }
    return String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF16.self)
}

private func slashed(_ path: String) -> String {
    var p = path.replacing("\\", with: "/")
    while p.count > 3, p.hasSuffix("/") { p.removeLast() }
    return p
}

/// Copies `s` into a fixed-size UTF-16 C array field (szTip, szInfo, ...), truncating.
private func copyWide<T>(_ s: String, into field: inout T) {
    withUnsafeMutableBytes(of: &field) { raw in
        let buf = raw.bindMemory(to: UInt16.self)
        let units = Array(s.utf16.prefix(buf.count - 1))
        for i in 0..<units.count { buf[i] = units[i] }
        buf[units.count] = 0
    }
}

// MARK: - Paths

public enum WindowsAppPaths {
    // UNVERIFIED: written without a Windows compiler.
    public static func current() -> AppPaths {
        func known(_ id: KNOWNFOLDERID, _ fallback: String) -> String {
            var id = id
            var out: PWSTR?
            let hr = SHGetKnownFolderPath(&id, DWORD(0), nil, &out)
            defer { if let out { CoTaskMemFree(out) } }
            guard hr >= 0, let out else { return fallback }
            return slashed(string(from: out))
        }
        var buffer = [UInt16](repeating: 0, count: Int(MAX_PATH) + 1)
        let n = GetTempPathW(DWORD(buffer.count), &buffer)
        let temp = n > 0 ? slashed(String(decoding: buffer.prefix(Int(n)), as: UTF16.self)) : "C:/Windows/Temp"
        return AppPaths(
            appData: known(FOLDERID_RoamingAppData, "C:/Users/Default/AppData/Roaming"),
            cache: known(FOLDERID_LocalAppData, "C:/Users/Default/AppData/Local"),
            music: known(FOLDERID_Music, "C:/Users/Default/Music"),
            documents: known(FOLDERID_Documents, "C:/Users/Default/Documents"),
            temp: temp,
            fallbackFontPaths: [
                "C:/Windows/Fonts/malgun.ttf",
                "C:/Windows/Fonts/YuGothR.ttc",
                "C:/Windows/Fonts/msyh.ttc",
                "C:/Windows/Fonts/segoeui.ttf",
            ]
        )
    }
}

// MARK: - Hidden service window (tray, hotkeys)

@MainActor
final class WindowsServiceWindow {
    static let shared = WindowsServiceWindow()

    static let trayMessage = UINT(WM_APP) + 1
    static let trayID: UINT = 1

    var hwnd: HWND?
    var mediaHandler: (@MainActor @Sendable (MediaCommand) -> Void)?
    var hotkeysRegistered = false
    var trayAdded = false
    var tooltip = "Polymer"
    var appName = "Polymer"
    var quickActions: [SystemMenuItem] = []
    var menuHandler: SystemMenuHandler?
    /// Command ids of the open tray menu; WM_COMMAND item n runs ids[n - 1].
    var trayMenuIDs: [String] = []

    // UNVERIFIED: written without a Windows compiler.
    /// A hidden top-level popup (not message-only, so it can own the tray menu).
    func window() -> HWND? {
        if let hwnd { return hwnd }
        claimWin32MessageThread()
        let instance = GetModuleHandleW(nil)
        let className = wide("PolymerServiceWindow")
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.lpfnWndProc = polymerServiceWndProc
        wc.hInstance = instance
        className.withUnsafeBufferPointer { wc.lpszClassName = $0.baseAddress; _ = RegisterClassExW(&wc) }
        hwnd = CreateWindowExW(0, className, className, DWORD(WS_POPUP), 0, 0, 0, 0, nil, nil, instance, nil)
        return hwnd
    }

    // UNVERIFIED: written without a Windows compiler.
    func setMediaHandler(_ handler: (@MainActor @Sendable (MediaCommand) -> Void)?) {
        mediaHandler = handler
        guard let hwnd = window() else { return }
        let keys: [(Int32, UINT)] = [
            (1, UINT(VK_MEDIA_PLAY_PAUSE)), (2, UINT(VK_MEDIA_NEXT_TRACK)),
            (3, UINT(VK_MEDIA_PREV_TRACK)), (4, UINT(VK_MEDIA_STOP)),
        ]
        if handler != nil, !hotkeysRegistered {
            // Fails per key if another app (another player) holds it.
            for (id, vk) in keys { _ = RegisterHotKey(hwnd, id, 0, vk) }
            hotkeysRegistered = true
        } else if handler == nil, hotkeysRegistered {
            for (id, _) in keys { _ = UnregisterHotKey(hwnd, id) }
            hotkeysRegistered = false
        }
    }

    // UNVERIFIED: written without a Windows compiler.
    func baseIconData() -> NOTIFYICONDATAW {
        var nid = NOTIFYICONDATAW()
        nid.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        nid.hWnd = window()
        nid.uID = Self.trayID
        return nid
    }

    // UNVERIFIED: written without a Windows compiler.
    func ensureTray() {
        guard !trayAdded, window() != nil else { return }
        var nid = baseIconData()
        nid.uFlags = UINT(NIF_MESSAGE | NIF_ICON | NIF_TIP)
        nid.uCallbackMessage = Self.trayMessage
        nid.hIcon = LoadIconW(GetModuleHandleW(nil), UnsafePointer<UInt16>(bitPattern: 1))
            ?? LoadIconW(nil, UnsafePointer<UInt16>(bitPattern: 32512)) // IDI_APPLICATION
        copyWide(tooltip, into: &nid.szTip)
        trayAdded = Shell_NotifyIconW(DWORD(NIM_ADD), &nid)
    }

    // UNVERIFIED: written without a Windows compiler.
    func setTooltip(_ text: String) {
        tooltip = text
        guard trayAdded else { return }
        var nid = baseIconData()
        nid.uFlags = UINT(NIF_TIP)
        copyWide(text, into: &nid.szTip)
        _ = Shell_NotifyIconW(DWORD(NIM_MODIFY), &nid)
    }

    // UNVERIFIED: written without a Windows compiler.
    func balloon(title: String, body: String) {
        ensureTray()
        guard trayAdded else { return }
        var nid = baseIconData()
        nid.uFlags = UINT(NIF_INFO)
        nid.dwInfoFlags = DWORD(NIIF_INFO)
        copyWide(title, into: &nid.szInfoTitle)
        copyWide(body.isEmpty ? " " : body, into: &nid.szInfo)
        _ = Shell_NotifyIconW(DWORD(NIM_MODIFY), &nid)
    }

    // UNVERIFIED: written without a Windows compiler.
    func removeTray() {
        guard trayAdded else { return }
        var nid = baseIconData()
        _ = Shell_NotifyIconW(DWORD(NIM_DELETE), &nid)
        trayAdded = false
    }

    // UNVERIFIED: written without a Windows compiler.
    /// Builds the quick-actions popup with live states and shows it at the cursor;
    /// the pick arrives as WM_COMMAND (TPM_RETURNCMD is unusable: Swift imports BOOL as Bool).
    func showTrayMenu() {
        guard let hwnd = window(), let handler = menuHandler, !quickActions.isEmpty else { return }
        var ids: [String] = []
        func build(_ items: [SystemMenuItem]) -> HMENU? {
            guard let menu = CreatePopupMenu() else { return nil }
            for item in items {
                switch item {
                case .separator:
                    _ = AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
                case .submenu(let title, let sub):
                    if let child = build(sub) {
                        _ = AppendMenuW(menu, UINT(MF_POPUP), UINT_PTR(UInt(bitPattern: child)), wide(title))
                    }
                case .command(let id, let title, _):
                    ids.append(id)
                    let s = handler.state(id)
                    var flags = UINT(MF_STRING)
                    if !s.isEnabled { flags |= UINT(MF_GRAYED) }
                    if s.isChecked == true { flags |= UINT(MF_CHECKED) }
                    _ = AppendMenuW(menu, flags, UINT_PTR(ids.count), wide(title))
                }
            }
            return menu
        }
        guard let menu = build(quickActions) else { return }
        var pt = POINT()
        _ = GetCursorPos(&pt)
        _ = SetForegroundWindow(hwnd)
        trayMenuIDs = ids
        _ = TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), pt.x, pt.y, 0, hwnd, nil)
        _ = PostMessageW(hwnd, UINT(WM_NULL), 0, 0)
        _ = DestroyMenu(menu)
    }

    // UNVERIFIED: written without a Windows compiler.
    func handle(_ hwnd: HWND, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        switch msg {
        case UINT(WM_HOTKEY):
            let command: MediaCommand? = switch Int(wParam) {
            case 1: .playPause
            case 2: .next
            case 3: .previous
            case 4: .stop
            default: nil
            }
            if let command { mediaHandler?(command) }
            return 0
        case UINT(WM_COMMAND):
            let index = Int(UInt(wParam) & 0xFFFF)
            if index >= 1, index <= trayMenuIDs.count { menuHandler?.perform(trayMenuIDs[index - 1]) }
            return 0
        case Self.trayMessage:
            let event = UINT(UInt(bitPattern: Int(lParam)) & 0xFFFF)
            if event == UINT(WM_RBUTTONUP) || event == UINT(WM_CONTEXTMENU) { showTrayMenu() }
            return 0
        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam)
        }
    }
}

private let polymerServiceWndProc: WNDPROC = { hwnd, msg, wParam, lParam in
    guard let hwnd else { return 0 }
    guard onWin32MessageThread() else { return DefWindowProcW(hwnd, msg, wParam, lParam) }
    let bits = Int(bitPattern: hwnd)
    return MainActor.assumeIsolated {
        WindowsServiceWindow.shared.handle(HWND(bitPattern: bits)!, msg, wParam, lParam)
    }
}

// MARK: - Media controls

public struct WindowsMediaControls: MediaControls {
    public init() {}

    // UNVERIFIED: written without a Windows compiler.
    @MainActor public func setHandler(_ handler: (@MainActor @Sendable (MediaCommand) -> Void)?) {
        WindowsServiceWindow.shared.setMediaHandler(handler)
    }

    // UNVERIFIED: written without a Windows compiler.
    /// The tray tooltip shows the track until System Media Transport Controls
    /// (WinRT) are wired; the Windows media overlay does not show it yet.
    @MainActor public func publish(_ info: NowPlaying?) {
        let service = WindowsServiceWindow.shared
        guard service.trayAdded else { return }
        if let info {
            service.setTooltip(info.artist.isEmpty ? info.title : "\(info.title) - \(info.artist)")
        } else {
            service.setTooltip(service.appName)
        }
    }
}

// MARK: - System menu (tray)

public struct WindowsSystemMenu: SystemMenu {
    public init() {}

    // UNVERIFIED: written without a Windows compiler.
    /// Windows apps draw their own menu bar, so only the quick actions are
    /// used: they become the tray icon's right-click menu.
    @MainActor public func update(_ description: SystemMenuDescription, handler: SystemMenuHandler) {
        let service = WindowsServiceWindow.shared
        service.menuHandler = handler
        service.quickActions = description.quickActions
        service.appName = description.appName
        service.tooltip = description.appName
        if description.quickActions.isEmpty {
            service.removeTray()
        } else {
            service.ensureTray()
            service.setTooltip(description.appName)
        }
    }
}

// MARK: - Notifications (tray balloons)

public struct WindowsNotifications: Notifications {
    public init() {}

    @MainActor public func requestAuthorization(_ completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        completion(true)
    }

    // UNVERIFIED: written without a Windows compiler.
    /// Shown as a tray balloon, which Windows 10 and 11 display as a toast.
    @MainActor public func post(_ notification: LocalNotification) {
        WindowsServiceWindow.shared.balloon(title: notification.title, body: notification.body)
    }

    /// Balloons cannot be withdrawn one by one; they time out by themselves.
    @MainActor public func remove(id: String) {}
}

// MARK: - Power

@MainActor private var windowsPreventingSleep = false

public struct WindowsPowerAssertion: PowerAssertion {
    public init() {}

    @MainActor public var isPreventingSleep: Bool { windowsPreventingSleep }

    // UNVERIFIED: written without a Windows compiler.
    /// ES_CONTINUOUS | ES_SYSTEM_REQUIRED: the system stays awake, the display may sleep.
    /// The state belongs to the calling thread, so it is always set from the main thread.
    @MainActor public func preventSleep(_ prevent: Bool, reason: String) {
        guard prevent != windowsPreventingSleep else { return }
        let continuous: EXECUTION_STATE = 0x8000_0000
        let systemRequired: EXECUTION_STATE = 0x0000_0001
        _ = SetThreadExecutionState(prevent ? continuous | systemRequired : continuous)
        windowsPreventingSleep = prevent
    }
}

// MARK: - File dialogs

public struct WindowsFileDialogs: FileDialogs {
    public init() {}

    // FILEOPENDIALOGOPTIONS bits.
    private static let overwritePrompt: DWORD = 0x2
    private static let pickFolders: DWORD = 0x20
    private static let forceFileSystem: DWORD = 0x40
    private static let allowMultiSelect: DWORD = 0x200
    private static let pathMustExist: DWORD = 0x800
    private static let fileMustExist: DWORD = 0x1000

    @MainActor private static var comReady = false

    // UNVERIFIED: written without a Windows compiler.
    @MainActor private static func initCOM() {
        guard !comReady else { return }
        _ = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        comReady = true
    }

    @MainActor public func openFiles(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable ([String]) -> Void) {
        completion(Self.runOpen(options, folders: false))
    }

    @MainActor public func openFolder(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        completion(Self.runOpen(options, folders: true).first)
    }

    @MainActor public func saveFile(_ options: FileDialogOptions, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        completion(Self.runSave(options))
    }

    // UNVERIFIED: written without a Windows compiler.
    /// Wide strings for COMDLG_FILTERSPEC, alive until `free` is called.
    private struct FilterSpecs {
        var specs: [COMDLG_FILTERSPEC] = []
        var buffers: [UnsafeMutablePointer<UInt16>] = []

        init(_ filters: [FileTypeFilter]) {
            func alloc(_ s: String) -> UnsafeMutablePointer<UInt16> {
                let w = wide(s)
                let p = UnsafeMutablePointer<UInt16>.allocate(capacity: w.count)
                p.initialize(from: w, count: w.count)
                return p
            }
            for f in filters {
                let pattern = f.extensions.isEmpty ? "*.*" : f.extensions.map { "*." + $0 }.joined(separator: ";")
                let name = alloc(f.name)
                let spec = alloc(pattern)
                buffers += [name, spec]
                specs.append(COMDLG_FILTERSPEC(pszName: UnsafePointer(name), pszSpec: UnsafePointer(spec)))
            }
        }

        func free() { for b in buffers { b.deallocate() } }
    }

    // UNVERIFIED: written without a Windows compiler.
    private static func shellItem(_ path: String) -> UnsafeMutablePointer<IShellItem>? {
        var iid = IID_IShellItem
        var raw: UnsafeMutableRawPointer?
        let hr = SHCreateItemFromParsingName(wide(path.replacing("/", with: "\\")), nil, &iid, &raw)
        return hr >= 0 ? raw?.assumingMemoryBound(to: IShellItem.self) : nil
    }

    // UNVERIFIED: written without a Windows compiler.
    private static func path(of item: UnsafeMutablePointer<IShellItem>) -> String? {
        var name: PWSTR?
        guard item.pointee.lpVtbl.pointee.GetDisplayName(item, SIGDN_FILESYSPATH, &name) >= 0, let name else { return nil }
        defer { CoTaskMemFree(name) }
        return slashed(string(from: name))
    }

    // UNVERIFIED: written without a Windows compiler.
    @MainActor private static func runOpen(_ o: FileDialogOptions, folders: Bool) -> [String] {
        initCOM()
        var clsid = CLSID_FileOpenDialog
        var iid = IID_IFileOpenDialog
        var raw: UnsafeMutableRawPointer?
        guard CoCreateInstance(&clsid, nil, DWORD(CLSCTX_INPROC_SERVER.rawValue), &iid, &raw) >= 0,
              let dialog = raw?.assumingMemoryBound(to: IFileOpenDialog.self) else { return [] }
        let v = dialog.pointee.lpVtbl.pointee
        defer { _ = v.Release(dialog) }

        var flags: DWORD = 0
        _ = v.GetOptions(dialog, &flags)
        flags |= forceFileSystem | pathMustExist
        if folders { flags |= pickFolders } else { flags |= fileMustExist }
        if o.allowsMultipleSelection && !folders { flags |= allowMultiSelect }
        _ = v.SetOptions(dialog, flags)
        if !o.title.isEmpty { _ = v.SetTitle(dialog, wide(o.title)) }
        if let dir = o.directory, let item = shellItem(dir) {
            _ = v.SetFolder(dialog, item)
            _ = item.pointee.lpVtbl.pointee.Release(item)
        }
        let filters = FilterSpecs(folders ? [] : o.filters)
        defer { filters.free() }
        if !filters.specs.isEmpty { _ = v.SetFileTypes(dialog, UINT(filters.specs.count), filters.specs) }

        guard v.Show(dialog, GetActiveWindow()) >= 0 else { return [] }

        var arrayRaw: UnsafeMutablePointer<IShellItemArray>?
        guard v.GetResults(dialog, &arrayRaw) >= 0, let array = arrayRaw else { return [] }
        let av = array.pointee.lpVtbl.pointee
        defer { _ = av.Release(array) }
        var count: DWORD = 0
        _ = av.GetCount(array, &count)
        var paths: [String] = []
        for i in 0..<count {
            var itemRaw: UnsafeMutablePointer<IShellItem>?
            guard av.GetItemAt(array, i, &itemRaw) >= 0, let item = itemRaw else { continue }
            if let p = path(of: item) { paths.append(p) }
            _ = item.pointee.lpVtbl.pointee.Release(item)
        }
        return paths
    }

    // UNVERIFIED: written without a Windows compiler.
    @MainActor private static func runSave(_ o: FileDialogOptions) -> String? {
        initCOM()
        var clsid = CLSID_FileSaveDialog
        var iid = IID_IFileSaveDialog
        var raw: UnsafeMutableRawPointer?
        guard CoCreateInstance(&clsid, nil, DWORD(CLSCTX_INPROC_SERVER.rawValue), &iid, &raw) >= 0,
              let dialog = raw?.assumingMemoryBound(to: IFileSaveDialog.self) else { return nil }
        let v = dialog.pointee.lpVtbl.pointee
        defer { _ = v.Release(dialog) }

        var flags: DWORD = 0
        _ = v.GetOptions(dialog, &flags)
        _ = v.SetOptions(dialog, flags | forceFileSystem | overwritePrompt | pathMustExist)
        if !o.title.isEmpty { _ = v.SetTitle(dialog, wide(o.title)) }
        if !o.suggestedName.isEmpty { _ = v.SetFileName(dialog, wide(o.suggestedName)) }
        if let dir = o.directory, let item = shellItem(dir) {
            _ = v.SetFolder(dialog, item)
            _ = item.pointee.lpVtbl.pointee.Release(item)
        }
        let filters = FilterSpecs(o.filters)
        defer { filters.free() }
        if !filters.specs.isEmpty {
            _ = v.SetFileTypes(dialog, UINT(filters.specs.count), filters.specs)
            if let ext = o.filters.first?.extensions.first { _ = v.SetDefaultExtension(dialog, wide(ext)) }
        }

        guard v.Show(dialog, GetActiveWindow()) >= 0 else { return nil }
        var itemRaw: UnsafeMutablePointer<IShellItem>?
        guard v.GetResult(dialog, &itemRaw) >= 0, let item = itemRaw else { return nil }
        defer { _ = item.pointee.lpVtbl.pointee.Release(item) }
        return path(of: item)
    }
}
#endif
