// Windows desktop backend: native Win32 window loop, StretchDIBits software
// presentation, dark title bar via DwmSetWindowAttribute, and UTF-16 clipboard.
#if os(Windows)
import WinSDK
// Linked for the main-queue handle below: main-actor jobs (tasks, timers) run on
// libdispatch's main queue, which nothing drains in a plain Win32 message loop.
import Dispatch
import Synchronization
import PolymerBase
import PolymerPlatform

/// The thread that runs the message loop (the main actor's). Window procedures enter
/// the main actor only on it; a message sent from any other thread gets DefWindowProcW.
let win32MessageThread = Atomic<DWORD>(0)

/// Records the calling (main-actor) thread as the message thread; done before the first
/// window is created, since CreateWindowExW sends its first messages straight away.
@MainActor func claimWin32MessageThread() {
    win32MessageThread.store(GetCurrentThreadId(), ordering: .relaxed)
}

/// True on the message-loop thread, where window procedures may assume the main actor.
func onWin32MessageThread() -> Bool {
    let owner = win32MessageThread.load(ordering: .relaxed)
    return owner != 0 && owner == GetCurrentThreadId()
}

// MARK: - Windows Clipboard

public struct WindowsClipboard: Clipboard {
    public init() {}

    public func getString() -> String? {
        guard OpenClipboard(nil) else { return nil }
        defer { CloseClipboard() }
        guard let handle = GetClipboardData(UINT(CF_UNICODETEXT)) else { return nil }
        guard let locked = GlobalLock(handle) else { return nil }
        defer { GlobalUnlock(handle) }

        let ptr = locked.assumingMemoryBound(to: UInt16.self)
        var length = 0
        while ptr[length] != 0 {
            length += 1
        }
        let units = UnsafeBufferPointer(start: ptr, count: length)
        return String(decoding: units, as: UTF16.self)
    }

    public func setString(_ text: String) {
        guard OpenClipboard(nil) else { return }
        defer { CloseClipboard() }
        EmptyClipboard()

        let utf16 = Array(text.utf16) + [0]
        let byteCount = SIZE_T(utf16.count * MemoryLayout<UInt16>.size)
        guard let hMem = GlobalAlloc(UINT(GMEM_MOVEABLE), byteCount) else { return }
        guard let locked = GlobalLock(hMem) else {
            GlobalFree(hMem)
            return
        }
        utf16.withUnsafeBytes { raw in
            if let src = raw.baseAddress {
                locked.copyMemory(from: src, byteCount: Int(byteCount))
            }
        }
        GlobalUnlock(hMem)
        if SetClipboardData(UINT(CF_UNICODETEXT), hMem) == nil {
            GlobalFree(hMem)
        }
    }
}

// MARK: - Windows Native Window Runner

public struct WindowsWindowRunner: WindowRunner {
    public init() {}

    @MainActor
    public func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool
    ) throws {
        try runWindow(options: options, onEvent: onEvent, renderFrame: renderFrame, needsAnimation: needsAnimation, onOpen: { _ in })
    }

    @MainActor
    public func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool,
        onOpen: @escaping @MainActor (any WindowSession) -> Void
    ) throws {
        let session = try openWindow(
            options: options,
            handlers: WindowHandlers(onEvent: onEvent, renderFrame: renderFrame, needsAnimation: needsAnimation)
        )
        onOpen(session)
        try runEventLoop()
    }

    // UNVERIFIED: written without a Windows compiler (multi-window split of the old run()).
    @MainActor
    public func openWindow(options: WindowOptions, handlers: WindowHandlers) throws -> any WindowSession {
        try Win32WindowHost.open(options: options, handlers: handlers)
    }

    /// Runs the message loop until the last Polymer window is destroyed.
    @MainActor
    public func runEventLoop() throws {
        Win32WindowHost.runLoop()
    }
}

// UNVERIFIED: written without a Windows compiler. libdispatch's runloop hooks (the ones
// CoreFoundation's run loop uses on Windows): an event signalled when the main queue has
// work, and the call that drains it. Plain C functions with no or one pointer argument.
@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func dispatchMainQueueHandle() -> HANDLE?
@_silgen_name("_dispatch_main_queue_callback_4CF")
private func dispatchMainQueueDrain(_ message: UnsafeMutableRawPointer?)

@MainActor
final class Win32WindowState: WindowSession {
    let options: WindowOptions
    let onEvent: @MainActor (WindowEvent) -> Void
    let renderFrame: @MainActor () -> FrameBuffer
    let needsAnimation: @MainActor () -> Bool

    var hwnd: HWND?
    var scale: Double = 1.0
    var trackingMouseLeave: Bool = false
    /// lParam of the last WM_MOUSEMOVE: Windows repeats moves with an unchanged position.
    var lastMoveLParam: LPARAM?
    /// The first half of a surrogate pair from WM_CHAR, waiting for the second.
    var highSurrogate: UInt32?
    var timerRunning: Bool = false
    /// Wakes the window once per display refresh while it animates; nil until the first
    /// animation, and when no compositor wait exists (then the 8 ms timer drives frames).
    var pacer: Win32FramePacer?
    private var pacerTried = false
    var lastTickCounter: Int64 = 0
    var perfFrequency: Double = 1.0
    /// A few rows of the frame as BGRA, on their way to GDI (`present`); about 1 MB at any width.
    /// The window keeps no copy of the frame: the view tree's kept image is the only one, and a
    /// repaint asks for it again (`renderFrame()` with nothing changed draws nothing).
    var stripScratch: [UInt8] = []
    static let stripScratchBytes = 1 << 20
    var closedDispatched: Bool = false
    /// The size of the last frame on screen; nil when it must be presented in full (first paint,
    /// resize). Keeping the frame itself would share its pixels with the view tree's kept image, so
    /// the next render would copy the whole image (a fresh allocation and a full-window memcpy).
    var frameSize: (width: Int, height: Int)?
    var renderScheduled = false

    var title: String {
        didSet {
            guard let hwnd else { return }
            let wide = Array(title.utf16) + [0]
            _ = SetWindowTextW(hwnd, wide)
        }
    }

    var cursor: CursorShape = .arrow

    /// Modifier keys last reported with `.modifiersChanged`.
    var modifiers: WindowModifiers = []
    /// Set by `beginDrag`: the OS move loop ate the button-up, so WM_LBUTTONDOWN sends it.
    var dragTookMouseUp = false
    /// Style and placement before full screen; nil when not full screen.
    var fullScreenRestore: (style: LONG_PTR, placement: WINDOWPLACEMENT)?

    init(options: WindowOptions, handlers: WindowHandlers) {
        self.options = options
        self.title = options.title
        self.onEvent = handlers.onEvent
        self.renderFrame = handlers.renderFrame
        self.needsAnimation = handlers.needsAnimation
        var freq = LARGE_INTEGER()
        if QueryPerformanceFrequency(&freq), freq.QuadPart > 0 {
            self.perfFrequency = Double(freq.QuadPart)
        }
        var now = LARGE_INTEGER()
        if QueryPerformanceCounter(&now) {
            self.lastTickCounter = now.QuadPart
        }
    }

    func requestRedraw() {
        scheduleRender()
    }

    /// Marks a render due; the message loop renders once after the queued messages are handled.
    func scheduleRender() {
        renderScheduled = true
    }

    /// Drops the kept frame and repaints all of it (first paint, resize).
    func invalidateAll() {
        frameSize = nil
        renderScheduled = false
        guard let hwnd else { return }
        _ = InvalidateRect(hwnd, nil, false)
    }

    /// Renders once and puts the damaged pixels straight on screen (nothing when nothing changed).
    func renderNow() {
        renderScheduled = false
        guard let hwnd else { return }
        let (fb, rects) = takeFrame()
        guard !rects.isEmpty, let hdc = GetDC(hwnd) else { return }
        present(fb, rects: rects, hdc: hdc)
        _ = ReleaseDC(hwnd, hdc)
    }

    /// WM_PAINT: the damage of a render it brings, and the area Windows asks for, from the view
    /// tree's kept image. Both go through a window DC: the paint DC is clipped to `area`.
    func paint(area: RECT) {
        renderScheduled = false
        guard let hwnd else { return }
        let taken = takeFrame()
        let fb = taken.0
        var rects = taken.1
        guard !fb.isEmpty else { return }
        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        let sx = Double(max(1, client.right - client.left)) / Double(fb.width)
        let sy = Double(max(1, client.bottom - client.top)) / Double(fb.height)
        let x0 = max(0, Int((Double(area.left) / sx).rounded(.down)))
        let y0 = max(0, Int((Double(area.top) / sy).rounded(.down)))
        let x1 = min(fb.width, Int((Double(area.right) / sx).rounded(.up)))
        let y1 = min(fb.height, Int((Double(area.bottom) / sy).rounded(.up)))
        if x0 < x1, y0 < y1 {
            // A damage rect inside the asked area is presented with it.
            rects = rects.filter { $0.x < x0 || $0.y < y0 || $0.x + $0.width > x1 || $0.y + $0.height > y1 }
            rects.append(PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        }
        guard !rects.isEmpty, let hdc = GetDC(hwnd) else { return }
        present(fb, rects: rects, hdc: hdc)
        _ = ReleaseDC(hwnd, hdc)
    }

    /// The current frame and the rects of it that the screen lacks: its damage, or all of it after
    /// a resize or a first paint. The caller drops the frame before the next render.
    func takeFrame() -> (FrameBuffer, [PixelRect]) {
        let old = frameSize
        let fb = renderFrame()
        frameSize = (fb.width, fb.height)
        guard !fb.isEmpty else { return (fb, []) }
        if let old, old.width == fb.width, old.height == fb.height, let damage = fb.damage {
            return (fb, damage)
        }
        return (fb, [PixelRect(x: 0, y: 0, width: fb.width, height: fb.height)])
    }

    /// Copies pixel rects of an RGBA8 frame to `hdc`, a band of rows at a time: each band is
    /// converted to the top-down BGRA GDI expects in `stripScratch`, then StretchDIBits copies it
    /// (stretched to the client area if the frame's size differs from it).
    func present(_ fb: FrameBuffer, rects: [PixelRect], hdc: HDC) {
        guard !fb.isEmpty, let hwnd else { return }
        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        let cw = max(1, Int(client.right - client.left)), ch = max(1, Int(client.bottom - client.top))
        let stretched = cw != fb.width || ch != fb.height
        let sx = Double(cw) / Double(fb.width), sy = Double(ch) / Double(fb.height)
        let w = fb.width
        var bmi = BITMAPINFO()
        bmi.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        bmi.bmiHeader.biPlanes = 1
        bmi.bmiHeader.biBitCount = 32
        bmi.bmiHeader.biCompression = DWORD(BI_RGB)
        fb.pixels.withUnsafeBytes { srcBuf in
            guard let src = srcBuf.baseAddress else { return }
            for r in rects {
                let x0 = max(0, r.x), y0 = max(0, r.y)
                let x1 = min(fb.width, r.x + r.width), y1 = min(fb.height, r.y + r.height)
                guard x0 < x1, y0 < y1 else { continue }
                let rw = x1 - x0
                let rows = max(1, min(y1 - y0, Self.stripScratchBytes / (rw * 4)))
                if stripScratch.count < rw * rows * 4 {
                    stripScratch = [UInt8](repeating: 0, count: max(rw * rows * 4, min(Self.stripScratchBytes, w * fb.height * 4)))
                }
                bmi.bmiHeader.biWidth = LONG(rw)
                var y = y0
                while y < y1 {
                    let n = min(rows, y1 - y)
                    bmi.bmiHeader.biHeight = -LONG(n) // Negative height = top-down DIB.
                    var dx = x0, dy = y, dw = rw, dh = n
                    if stretched {
                        // Bands and rects meet on the same rounded edges, so they tile.
                        dx = Int((Double(x0) * sx).rounded(.down)); dw = Int((Double(x1) * sx).rounded(.down)) - dx
                        dy = Int((Double(y) * sy).rounded(.down)); dh = Int((Double(y + n) * sy).rounded(.down)) - dy
                    }
                    stripScratch.withUnsafeMutableBytes { dstBuf in
                        guard let dst = dstBuf.baseAddress else { return }
                        // One 32-bit load and store per pixel, swapping the R and B bytes (little-endian
                        // RGBA reads as 0xAABBGGRR); the same bytes as four byte copies, and it vectorises.
                        var o = 0
                        for row in y..<(y + n) {
                            var i = (row * w + x0) * 4
                            let end = (row * w + x1) * 4
                            while i < end {
                                let p = src.loadUnaligned(fromByteOffset: i, as: UInt32.self)
                                let q = (p & 0xFF00_FF00) | ((p & 0x0000_00FF) << 16) | ((p >> 16) & 0x0000_00FF)
                                dst.storeBytes(of: q, toByteOffset: o, as: UInt32.self)
                                i &+= 4; o &+= 4
                            }
                        }
                        if dw > 0, dh > 0 {
                            _ = StretchDIBits(hdc, Int32(dx), Int32(dy), Int32(dw), Int32(dh),
                                              0, 0, Int32(rw), Int32(n), dst, &bmi,
                                              UINT(DIB_RGB_COLORS), DWORD(SRCCOPY))
                        }
                    }
                    y += n
                }
            }
        }
    }

    func close() {
        guard let hwnd else { return }
        _ = DestroyWindow(hwnd)
    }

    // UNVERIFIED: written without a Windows compiler. Window frames are in points from the
    // top-left of the main display (virtual-screen pixels / scale), the content area only.
    var windowFrame: Rect {
        guard let hwnd else { return .zero }
        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        var topLeft = POINT(x: 0, y: 0)
        _ = ClientToScreen(hwnd, &topLeft)
        return Rect(x: Double(topLeft.x) / scale, y: Double(topLeft.y) / scale,
                    width: Double(client.right - client.left) / scale, height: Double(client.bottom - client.top) / scale)
    }

    func setWindowFrame(_ frame: Rect) {
        guard let hwnd else { return }
        var rc = RECT(left: LONG((frame.minX * scale).rounded()), top: LONG((frame.minY * scale).rounded()),
                      right: LONG((frame.maxX * scale).rounded()), bottom: LONG((frame.maxY * scale).rounded()))
        if !options.titleBarHidden {
            let style = DWORD(truncatingIfNeeded: GetWindowLongPtrW(hwnd, GWL_STYLE))
            let exStyle = DWORD(truncatingIfNeeded: GetWindowLongPtrW(hwnd, GWL_EXSTYLE))
            _ = AdjustWindowRectEx(&rc, style, false, exStyle)
        }
        _ = SetWindowPos(hwnd, nil, rc.left, rc.top, rc.right - rc.left, rc.bottom - rc.top,
                         UINT(SWP_NOZORDER | SWP_NOACTIVATE))
    }

    func minimize() {
        guard let hwnd else { return }
        _ = ShowWindow(hwnd, SW_MINIMIZE)
    }

    func zoom() {
        guard let hwnd else { return }
        _ = ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE)
    }

    var isFullScreen: Bool { fullScreenRestore != nil }

    func setFloating(_ floating: Bool) {
        guard let hwnd else { return }
        // HWND_TOPMOST is (HWND)-1 and HWND_NOTOPMOST (HWND)-2; the importer drops both macros.
        let after = HWND(bitPattern: floating ? -1 : -2)
        _ = SetWindowPos(hwnd, after, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE))
    }

    var isFloating: Bool {
        guard let hwnd else { return false }
        return GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & LONG_PTR(WS_EX_TOPMOST) != 0
    }

    /// Borderless over the whole monitor, and back (style and placement restored).
    func toggleFullScreen() {
        guard let hwnd else { return }
        if let restore = fullScreenRestore {
            fullScreenRestore = nil
            _ = SetWindowLongPtrW(hwnd, GWL_STYLE, restore.style)
            var placement = restore.placement
            _ = SetWindowPlacement(hwnd, &placement)
            _ = SetWindowPos(hwnd, nil, 0, 0, 0, 0,
                             UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED))
            return
        }
        var placement = WINDOWPLACEMENT()
        placement.length = UINT(MemoryLayout<WINDOWPLACEMENT>.size)
        _ = GetWindowPlacement(hwnd, &placement)
        let style = GetWindowLongPtrW(hwnd, GWL_STYLE)
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        guard GetMonitorInfoW(MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)), &info) else { return }
        fullScreenRestore = (style, placement)
        _ = SetWindowLongPtrW(hwnd, GWL_STYLE, style & ~LONG_PTR(WS_CAPTION | WS_THICKFRAME))
        let m = info.rcMonitor
        _ = SetWindowPos(hwnd, nil, m.left, m.top, m.right - m.left, m.bottom - m.top,
                         UINT(SWP_NOOWNERZORDER | SWP_FRAMECHANGED))
    }

    func focus() {
        guard let hwnd else { return }
        if IsIconic(hwnd) { _ = ShowWindow(hwnd, SW_RESTORE) }
        _ = SetForegroundWindow(hwnd)
    }

    /// Hands the press to the OS move loop as if on a title bar (snap and Aero Shake included).
    func beginDrag() {
        guard let hwnd else { return }
        _ = ReleaseCapture()
        _ = SendMessageW(hwnd, UINT(WM_NCLBUTTONDOWN), WPARAM(HTCAPTION), 0)
        dragTookMouseUp = true
    }

    /// Reports the held modifiers when they changed since the last report.
    func syncModifiers() {
        let mods = Win32WindowHost.currentModifiers()
        var m: WindowModifiers = []
        if mods.shift { m.insert(.shift) }
        if mods.control { m.insert(.control) }
        if mods.option { m.insert(.option) }
        if mods.command { m.insert(.command) }
        guard m != modifiers else { return }
        modifiers = m
        onEvent(.modifiersChanged(m))
    }

    func syncAnimationTimer() {
        guard let hwnd else { return }
        let want = needsAnimation()
        if want && !timerRunning {
            var now = LARGE_INTEGER()
            if QueryPerformanceCounter(&now) {
                lastTickCounter = now.QuadPart
            }
            if !pacerTried {
                pacerTried = true
                pacer = Win32FramePacer.start(hwnd: hwnd, message: Win32WindowHost.frameMessage)
            }
            if let pacer {
                // One frame per display refresh, in step with the compositor.
                pacer.requestFrame()
            } else {
                // No compositor wait: an 8 ms user timer (it fires on the 15.6 ms system tick).
                _ = SetTimer(hwnd, Win32WindowHost.animationTimerID, 8, nil)
            }
            timerRunning = true
        } else if !want && timerRunning {
            // With a pacer nothing is asked for again, so its last frame message is ignored.
            if pacer == nil { _ = KillTimer(hwnd, Win32WindowHost.animationTimerID) }
            timerRunning = false
        }
    }

    /// The pacer's frame: advance and render as a timer tick does, then ask for the next one.
    func pacedFrame() {
        guard timerRunning else { return }   // the animation ended before this frame came
        handleTimerTick()                    // ends with syncAnimationTimer, which may stop it
        if timerRunning { pacer?.requestFrame() }
    }

    func handleTimerTick() {
        var now = LARGE_INTEGER()
        var dt = 1.0 / 60.0
        if QueryPerformanceCounter(&now) {
            let delta = now.QuadPart - lastTickCounter
            lastTickCounter = now.QuadPart
            if delta > 0 && perfFrequency > 0 {
                dt = min(max(Double(delta) / perfFrequency, 1e-4), 0.1)
            }
        }
        onEvent(.tick(dt: dt))
        // WM_TIMER only arrives once the queue is empty, so this is already a batch end
        // (and it also renders inside modal loops: live resize, menus).
        renderNow()
        syncAnimationTimer()
    }
}

@MainActor
enum Win32WindowHost {
    static let className = "PolymerWin32WindowClass"
    static let animationTimerID: UINT_PTR = 1
    /// Posted by a window's `Win32FramePacer` once per display refresh while it animates
    /// (WM_APP + 1 is the tray's, on its own window).
    static let frameMessage = UINT(WM_APP) + 2
    static var classRegistered = false
    static var windows: [UInt: Win32WindowState] = [:]
    /// Set by `WindowsLiveProbe`: windows are created but never shown (headless runs).
    static var hidden = false

    static func key(for hwnd: HWND) -> UInt {
        UInt(bitPattern: hwnd)
    }

    static func open(options: WindowOptions, handlers: WindowHandlers) throws -> Win32WindowState {
        claimWin32MessageThread()
        let hInstance = GetModuleHandleW(nil)
        let wideClass = Array(className.utf16) + [0]

        if !classRegistered {
            // Per-monitor DPI aware (v2): real pixels at the monitor's scale, never a
            // bitmap-stretched blurry window. DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 is -4.
            _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
            var wc = WNDCLASSEXW()
            wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
            wc.style = UINT(CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS)
            wc.lpfnWndProc = polymerWin32WndProc
            wc.hInstance = hInstance
            wc.hCursor = LoadCursorW(nil, UnsafePointer<UInt16>(bitPattern: 32512)) // IDC_ARROW
            wc.hbrBackground = nil
            let registered = wideClass.withUnsafeBufferPointer { ptr -> ATOM in
                wc.lpszClassName = ptr.baseAddress
                return RegisterClassExW(&wc)
            }
            if registered == 0 && GetLastError() != DWORD(ERROR_CLASS_ALREADY_EXISTS) {
                throw WindowError("RegisterClassExW failed with error \(GetLastError())")
            }
            classRegistered = true
        }

        var style = DWORD(WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX)
        if options.resizable {
            style |= DWORD(WS_THICKFRAME | WS_MAXIMIZEBOX)
        }
        // A hidden title bar keeps the caption styles (snap, minimise animation, taskbar
        // behaviour); WM_NCCALCSIZE gives the whole window to the client area instead.
        if options.windowButtonsHidden && !options.titleBarHidden {
            style &= ~DWORD(WS_SYSMENU)
        }
        let exStyle = options.floating ? DWORD(WS_EX_TOPMOST) : 0

        var rect = RECT(left: 0, top: 0, right: LONG(options.width), bottom: LONG(options.height))
        if !options.titleBarHidden {
            _ = AdjustWindowRectEx(&rect, style, false, exStyle)
        }
        let winW = Int32(rect.right - rect.left)
        let winH = Int32(rect.bottom - rect.top)

        let wideTitle = Array(options.title.utf16) + [0]
        guard let hwnd = CreateWindowExW(
            exStyle,
            wideClass,
            wideTitle,
            style,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            winW,
            winH,
            nil,
            nil,
            hInstance,
            nil
        ) else {
            throw WindowError("CreateWindowExW failed with error \(GetLastError())")
        }

        let state = Win32WindowState(options: options, handlers: handlers)
        state.hwnd = hwnd
        let dpi = GetDpiForWindow(hwnd)
        state.scale = dpi > 0 ? Double(dpi) / 96.0 : 1.0
        windows[key(for: hwnd)] = state
        // UNVERIFIED: written without a Windows compiler. Files dropped from Explorer arrive as WM_DROPFILES.
        DragAcceptFiles(hwnd, true)

        if options.darkGlass {
            enableDarkTitleBar(hwnd: hwnd)
        }
        if options.titleBarHidden {
            // Recompute the frame now that WM_NCCALCSIZE answers for this window.
            _ = SetWindowPos(hwnd, nil, 0, 0, 0, 0,
                             UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))
        }
        // UNVERIFIED: a saved position is used only when some monitor shows it.
        if let origin = options.origin {
            let saved = Rect(origin: origin, size: Size(width: Double(options.width), height: Double(options.height)))
            var px = RECT(left: LONG(saved.minX * state.scale), top: LONG(saved.minY * state.scale),
                          right: LONG(saved.maxX * state.scale), bottom: LONG(saved.maxY * state.scale))
            if MonitorFromRect(&px, DWORD(MONITOR_DEFAULTTONULL)) != nil {
                state.setWindowFrame(saved)
            }
        }

        if !hidden {
            _ = ShowWindow(hwnd, SW_SHOWDEFAULT)
            _ = UpdateWindow(hwnd)
        }

        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        let logicalW = Double(max(1, client.right - client.left)) / state.scale
        let logicalH = Double(max(1, client.bottom - client.top)) / state.scale
        state.onEvent(.resized(size: Size(width: logicalW, height: logicalH), scale: state.scale))
        state.invalidateAll()
        state.syncAnimationTimer()
        return state
    }

    /// Handles every queued message, renders each window that asked once, then sleeps until
    /// a message or main-queue work arrives. Returns when the last window is destroyed.
    static func runLoop() {
        guard !windows.isEmpty else { return }
        claimWin32MessageThread()
        // UNVERIFIED: written without a Windows compiler.
        let mainQueue = dispatchMainQueueHandle()
        var msg = MSG()
        var quit = false
        while !quit {
            while PeekMessageW(&msg, nil, 0, 0, UINT(PM_REMOVE)) {
                if msg.message == UINT(WM_QUIT) { quit = true; break }
                _ = TranslateMessage(&msg)
                _ = DispatchMessageW(&msg)
            }
            if quit { break }
            for state in windows.values where state.renderScheduled { state.renderNow() }
            if mainQueue != nil {
                var handle: HANDLE? = mainQueue
                // 0xFFFFFFFF = INFINITE, 0x04FF = QS_ALLINPUT, 0x0004 = MWMO_INPUTAVAILABLE.
                let woke = MsgWaitForMultipleObjectsEx(1, &handle, 0xFFFF_FFFF, 0x04FF, 0x0004)
                if woke == 0 { dispatchMainQueueDrain(nil) } // WAIT_OBJECT_0: the main queue has work.
            } else {
                _ = WaitMessage()
            }
        }
    }

    private static func enableDarkTitleBar(hwnd: HWND) {
        // Dynamically resolve DwmSetWindowAttribute from dwmapi.dll to avoid link-time dependency.
        typealias DwmSetWindowAttributeFn = @convention(c) (HWND, DWORD, UnsafeRawPointer?, DWORD) -> HRESULT
        let dllName = Array("dwmapi.dll".utf16) + [0]
        guard let module = LoadLibraryW(dllName) else { return }
        defer { _ = FreeLibrary(module) }
        guard let sym = GetProcAddress(module, "DwmSetWindowAttribute") else { return }
        let fn = unsafeBitCast(sym, to: DwmSetWindowAttributeFn.self)
        var enabled: DWORD = 1
        // DWMWA_USE_IMMERSIVE_DARK_MODE = 20 (Windows 10 2004+ / Windows 11).
        _ = fn(hwnd, 20, &enabled, DWORD(MemoryLayout<DWORD>.size))
    }

    static func applyCornerStyle(hwnd: HWND, style: WindowCornerStyle) {
        typealias DwmSetWindowAttributeFn = @convention(c) (HWND, DWORD, UnsafeRawPointer?, DWORD) -> HRESULT
        let dllName = Array("dwmapi.dll".utf16) + [0]
        guard let module = LoadLibraryW(dllName) else { return }
        defer { _ = FreeLibrary(module) }
        guard let sym = GetProcAddress(module, "DwmSetWindowAttribute") else { return }
        let fn = unsafeBitCast(sym, to: DwmSetWindowAttributeFn.self)
        // DWMWA_WINDOW_CORNER_PREFERENCE = 33; DWMWCP_DEFAULT 0, DONOTROUND 1, ROUND 2 (8 px), ROUNDSMALL 3 (4 px).
        var pref: DWORD = switch style {
        case .system: 0
        case .square: 1
        case .rounded(let r): r < 1 ? 1 : r < 6 ? 3 : 2
        }
        _ = fn(hwnd, 33, &pref, DWORD(MemoryLayout<DWORD>.size))
    }

    static func pointFromLParam(_ lParam: LPARAM, scale: Double) -> Point {
        let rawX = Int16(truncatingIfNeeded: Int(lParam) & 0xFFFF)
        let rawY = Int16(truncatingIfNeeded: (Int(lParam) >> 16) & 0xFFFF)
        return Point(x: Double(rawX) / scale, y: Double(rawY) / scale)
    }

    /// Held modifiers in Mac terms: Ctrl is reported as Command (Ctrl+C copies, Ctrl+K opens
    /// the palette, as Cmd does on the Mac) and the Windows key as Control. AltGr (Ctrl+Alt
    /// on many layouts) types characters, so `altGr` tells keys not to treat it as a shortcut.
    static func currentModifiers() -> (shift: Bool, control: Bool, option: Bool, command: Bool, altGr: Bool) {
        let shift = (GetKeyState(Int32(VK_SHIFT)) & Int16(bitPattern: 0x8000)) != 0
        let ctrl = (GetKeyState(Int32(VK_CONTROL)) & Int16(bitPattern: 0x8000)) != 0
        let option = (GetKeyState(Int32(VK_MENU)) & Int16(bitPattern: 0x8000)) != 0
        let win = ((GetKeyState(Int32(VK_LWIN)) | GetKeyState(Int32(VK_RWIN))) & Int16(bitPattern: 0x8000)) != 0
        return (shift, win, option, ctrl, ctrl && option)
    }

    static func mapVirtualKey(_ vk: UInt32) -> (name: String, defaultChar: String)? {
        switch Int32(vk) {
        case VK_TAB: return ("tab", "\t")
        case VK_RETURN: return ("return", "\r")
        case VK_ESCAPE: return ("escape", "\u{1B}")
        case VK_BACK: return ("delete", "\u{7F}")
        case VK_DELETE: return ("deleteforward", "\u{F728}")
        case VK_UP: return ("up", "\u{F700}")
        case VK_DOWN: return ("down", "\u{F701}")
        case VK_LEFT: return ("left", "\u{F702}")
        case VK_RIGHT: return ("right", "\u{F703}")
        case VK_HOME: return ("home", "\u{F729}")
        case VK_END: return ("end", "\u{F72B}")
        case VK_PRIOR: return ("pageup", "\u{F72C}")
        case VK_NEXT: return ("pagedown", "\u{F72D}")
        default:
            if vk >= 0x70 && vk <= 0x7B { // VK_F1...VK_F12: "f1"..."f12", U+F704...U+F70F as AppKit.
                let n = vk - 0x6F
                return ("f\(n)", String(Unicode.Scalar(0xF703 + n)!))
            }
            return nil
        }
    }

    /// The unshifted character a key types on the current layout ("k", "1", ","), lowercased:
    /// the key name of a printable key, as `charactersIgnoringModifiers` gives on the Mac.
    /// Nil for dead keys and keys that type nothing.
    static func printableKey(_ vk: UInt32) -> String? {
        let mapped = MapVirtualKeyW(vk, 2) // MAPVK_VK_TO_CHAR; the top bit marks a dead key.
        guard mapped >= 0x20, mapped & 0x8000_0000 == 0, let scalar = Unicode.Scalar(mapped) else { return nil }
        let lower = String(scalar).lowercased()
        return lower.count == 1 ? lower : String(scalar)
    }

    static func handleMessage(hwnd: HWND, uMsg: UINT, wParam: WPARAM, lParam: LPARAM) -> LRESULT {
        guard let state = windows[key(for: hwnd)] else {
            return DefWindowProcW(hwnd, uMsg, wParam, lParam)
        }

        switch uMsg {
        case UINT(WM_SIZE):
            let w = Int(lParam & 0xFFFF)
            let h = Int((lParam >> 16) & 0xFFFF)
            if w > 0 && h > 0 {
                let size = Size(width: Double(w) / state.scale, height: Double(h) / state.scale)
                state.onEvent(.resized(size: size, scale: state.scale))
                state.invalidateAll()
                state.syncAnimationTimer()
            }
            return 0

        case UINT(WM_GETMINMAXINFO):
            if let mmi = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(truncatingIfNeeded: lParam)) {
                mmi.pointee.ptMinTrackSize.x = LONG(Double(state.options.minWidth) * state.scale)
                mmi.pointee.ptMinTrackSize.y = LONG(Double(state.options.minHeight) * state.scale)
                return 0
            }

        case UINT(WM_NCCALCSIZE):
            // UNVERIFIED: no title bar: the client area is the whole window (inset by the
            // frame when maximised, which Windows sizes past the monitor edge).
            if state.options.titleBarHidden && wParam != 0 {
                if IsZoomed(hwnd), let params = UnsafeMutablePointer<NCCALCSIZE_PARAMS>(bitPattern: Int(truncatingIfNeeded: lParam)) {
                    let dpi = GetDpiForWindow(hwnd)
                    let border = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi)
                    params.pointee.rgrc.0.left += border
                    params.pointee.rgrc.0.top += border
                    params.pointee.rgrc.0.right -= border
                    params.pointee.rgrc.0.bottom -= border
                }
                return 0
            }

        case UINT(WM_NCHITTEST):
            // UNVERIFIED: resize edges for a window without a title bar (6 pt in from each edge).
            if state.options.titleBarHidden && state.options.resizable && !IsZoomed(hwnd) && !state.isFullScreen {
                var pt = POINT(
                    x: LONG(Int16(truncatingIfNeeded: Int(truncatingIfNeeded: lParam) & 0xFFFF)),
                    y: LONG(Int16(truncatingIfNeeded: (Int(truncatingIfNeeded: lParam) >> 16) & 0xFFFF))
                )
                _ = ScreenToClient(hwnd, &pt)
                var client = RECT()
                _ = GetClientRect(hwnd, &client)
                let edge = LONG(6 * state.scale)
                let left = pt.x < edge, right = pt.x >= client.right - edge
                let top = pt.y < edge, bottom = pt.y >= client.bottom - edge
                // HTLEFT 10, HTRIGHT 11, HTTOP 12, HTTOPLEFT 13, HTTOPRIGHT 14, HTBOTTOM 15, HTBOTTOMLEFT 16, HTBOTTOMRIGHT 17.
                if top && left { return 13 }
                if top && right { return 14 }
                if bottom && left { return 16 }
                if bottom && right { return 17 }
                if left { return 10 }
                if right { return 11 }
                if top { return 12 }
                if bottom { return 15 }
                return 1 // HTCLIENT
            }

        case UINT(WM_EXITSIZEMOVE):
            state.onEvent(.frameChanged(state.windowFrame))
            return 0

        case UINT(WM_ACTIVATE):
            // LOWORD(wParam) is WA_INACTIVE (0) when another window takes the focus.
            state.onEvent(.focusChanged((Int(truncatingIfNeeded: wParam) & 0xFFFF) != 0))
            state.scheduleRender()

        case UINT(WM_XBUTTONDOWN), UINT(WM_XBUTTONUP):
            // UNVERIFIED: HIWORD(wParam) is XBUTTON1 (1, back) or XBUTTON2 (2, forward).
            state.syncModifiers()
            let which = (Int(truncatingIfNeeded: wParam) >> 16) & 0xFFFF
            let button: WindowMouseButton = which == 1 ? .back : .forward
            let p = pointFromLParam(lParam, scale: state.scale)
            state.onEvent(uMsg == UINT(WM_XBUTTONDOWN) ? .pointerDown(p, button) : .pointerUp(p, button))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 1 // TRUE: handled, as WM_XBUTTON* expects.

        case UINT(WM_PAINT):
            var ps = PAINTSTRUCT()
            if BeginPaint(hwnd, &ps) != nil {
                state.paint(area: ps.rcPaint)
                _ = EndPaint(hwnd, &ps)
            }
            return 0

        case UINT(WM_ERASEBKGND):
            return 1

        case UINT(WM_MOUSEMOVE):
            // Windows sends moves without motion (after clicks, key presses, window changes).
            if lParam == state.lastMoveLParam { return 0 }
            state.lastMoveLParam = lParam
            if !state.trackingMouseLeave {
                var tme = TRACKMOUSEEVENT()
                tme.cbSize = DWORD(MemoryLayout<TRACKMOUSEEVENT>.size)
                tme.dwFlags = DWORD(TME_LEAVE)
                tme.hwndTrack = hwnd
                _ = TrackMouseEvent(&tme)
                state.trackingMouseLeave = true
            }
            state.syncModifiers()
            state.onEvent(.pointerMoved(pointFromLParam(lParam, scale: state.scale)))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_MOUSELEAVE):
            state.trackingMouseLeave = false
            state.lastMoveLParam = nil
            state.onEvent(.pointerExited)
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_LBUTTONDOWN), UINT(WM_LBUTTONDBLCLK):
            // CS_DBLCLKS turns the second press of a double-click into WM_LBUTTONDBLCLK.
            if IsWindowVisible(hwnd) { _ = SetCapture(hwnd) }
            state.syncModifiers()
            state.dragTookMouseUp = false
            let clicks = uMsg == UINT(WM_LBUTTONDBLCLK) ? 2 : 1
            state.onEvent(.pointerDown(pointFromLParam(lParam, scale: state.scale), .left, clickCount: clicks))
            if state.dragTookMouseUp {
                // beginDrag ran the OS move loop, which ate WM_LBUTTONUP.
                state.dragTookMouseUp = false
                var pt = POINT()
                _ = GetCursorPos(&pt)
                _ = ScreenToClient(hwnd, &pt)
                state.onEvent(.pointerUp(Point(x: Double(pt.x) / state.scale, y: Double(pt.y) / state.scale), .left))
            }
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_LBUTTONUP):
            _ = ReleaseCapture()
            state.onEvent(.pointerUp(pointFromLParam(lParam, scale: state.scale), .left))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_RBUTTONDOWN):
            state.syncModifiers()
            state.onEvent(.pointerDown(pointFromLParam(lParam, scale: state.scale), .right))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_RBUTTONUP):
            state.onEvent(.pointerUp(pointFromLParam(lParam, scale: state.scale), .right))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_MBUTTONDOWN):
            state.onEvent(.pointerDown(pointFromLParam(lParam, scale: state.scale), .middle))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_MBUTTONUP):
            state.onEvent(.pointerUp(pointFromLParam(lParam, scale: state.scale), .middle))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_MOUSEWHEEL), UINT(WM_MOUSEHWHEEL):
            state.syncModifiers()
            var pt = POINT(
                x: LONG(Int16(truncatingIfNeeded: Int(truncatingIfNeeded: lParam) & 0xFFFF)),
                y: LONG(Int16(truncatingIfNeeded: (Int(truncatingIfNeeded: lParam) >> 16) & 0xFFFF))
            )
            _ = ScreenToClient(hwnd, &pt)
            let wheelDelta = Int16(truncatingIfNeeded: Int(truncatingIfNeeded: wParam >> 16))
            let step = Double(wheelDelta) / 120.0 * 40.0
            let loc = Point(x: Double(pt.x) / state.scale, y: Double(pt.y) / state.scale)
            // Windows counts a turn away from the user (up) and a tilt right as positive; a scroll's
            // dy is negative toward the top and dx positive toward the right, as on the Mac.
            if uMsg == UINT(WM_MOUSEWHEEL) {
                state.onEvent(.scroll(at: loc, dx: 0, dy: -step))
            } else {
                state.onEvent(.scroll(at: loc, dx: step, dy: 0))
            }
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_KEYDOWN), UINT(WM_SYSKEYDOWN), UINT(WM_KEYUP), UINT(WM_SYSKEYUP):
            let isDown = (uMsg == UINT(WM_KEYDOWN) || uMsg == UINT(WM_SYSKEYDOWN))
            let isRepeat = isDown && ((lParam & (1 << 30)) != 0)
            state.syncModifiers()
            let mods = currentModifiers()
            let vk = UInt32(truncatingIfNeeded: wParam)
            var mapped = mapVirtualKey(vk)
            if mapped == nil, let key = printableKey(vk) {
                // A press that types text arrives as WM_CHAR (layout, shift, AltGr, IME applied);
                // only shortcut presses and releases are sent from here, so text is typed once.
                let shortcut = (mods.command || mods.option || mods.control) && !mods.altGr
                if isDown && !shortcut { break }
                mapped = (key == " " ? "space" : key, key)
            }
            if let mapped {
                let ev = WindowKeyEvent(
                    key: mapped.name,
                    characters: mapped.defaultChar,
                    shift: mods.shift,
                    control: mods.control,
                    option: mods.option,
                    command: mods.command,
                    isRepeat: isRepeat,
                    isDown: isDown
                )
                state.onEvent(.key(ev))
                state.scheduleRender()
                state.syncAnimationTimer()
                // Alt+F4 still reaches DefWindowProcW, which closes the window.
                if !(mods.option && wParam == WPARAM(VK_F4)) { return 0 }
            }

        case UINT(WM_CHAR):
            var codeUnit = UInt32(truncatingIfNeeded: wParam)
            // Characters past U+FFFF (emoji) arrive as two WM_CHARs, a UTF-16 surrogate pair.
            if codeUnit >= 0xD800 && codeUnit <= 0xDBFF {
                state.highSurrogate = codeUnit
                return 0
            }
            if codeUnit >= 0xDC00 && codeUnit <= 0xDFFF, let high = state.highSurrogate {
                codeUnit = 0x10000 + ((high - 0xD800) << 10) + (codeUnit - 0xDC00)
            }
            state.highSurrogate = nil
            if codeUnit >= 0x20 && codeUnit != 0x7F, let scalar = Unicode.Scalar(codeUnit) {
                let text = String(scalar)
                let mods = currentModifiers()
                let lower = text.lowercased()
                let ev = WindowKeyEvent(
                    key: text == " " ? "space" : (lower.count == 1 ? lower : text),
                    characters: text,
                    shift: mods.shift,
                    control: mods.control,
                    // Typed with AltGr (Ctrl+Alt): text, not a Cmd+Option shortcut.
                    option: mods.option && !mods.altGr,
                    command: mods.command && !mods.altGr,
                    isRepeat: (lParam & (1 << 30)) != 0,
                    isDown: true
                )
                state.onEvent(.key(ev))
                state.scheduleRender()
                state.syncAnimationTimer()
                return 0
            }

        case UINT(WM_SYSCHAR):
            // Alt+letter has no menu to open: without this Windows plays the error sound.
            // Alt+Space still opens the system menu.
            if wParam != 0x20 { return 0 }

        case UINT(WM_SYSCOMMAND):
            // SC_KEYMENU with no character: Alt or F10 alone would enter menu mode and eat
            // the next key presses. There is no menu bar to move to.
            if Int(truncatingIfNeeded: wParam) & 0xFFF0 == 0xF100 && lParam == 0 { return 0 }

        case 0x02E0: // WM_DPICHANGED: the window moved to a monitor with another scale.
            state.scale = Double((Int(truncatingIfNeeded: wParam) >> 16) & 0xFFFF) / 96.0
            if let r = UnsafePointer<RECT>(bitPattern: Int(truncatingIfNeeded: lParam))?.pointee {
                _ = SetWindowPos(hwnd, nil, r.left, r.top, r.right - r.left, r.bottom - r.top,
                                 UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            }
            var client = RECT()
            _ = GetClientRect(hwnd, &client)
            state.onEvent(.resized(size: Size(width: Double(max(1, client.right - client.left)) / state.scale,
                                              height: Double(max(1, client.bottom - client.top)) / state.scale),
                                   scale: state.scale))
            state.invalidateAll()
            return 0

        case UINT(WM_DROPFILES):
            // UNVERIFIED: written without a Windows compiler.
            guard let drop = HDROP(bitPattern: UInt(wParam)) else { return 0 }
            defer { DragFinish(drop) }
            let count = DragQueryFileW(drop, 0xFFFF_FFFF, nil, 0)
            var paths: [String] = []
            for i in 0..<count {
                let length = DragQueryFileW(drop, i, nil, 0)
                guard length > 0 else { continue }
                var buffer = [UInt16](repeating: 0, count: Int(length) + 1)
                _ = DragQueryFileW(drop, i, &buffer, length + 1)
                paths.append(String(decoding: buffer.prefix(Int(length)), as: UTF16.self).replacing("\\", with: "/"))
            }
            var pt = POINT()
            _ = DragQueryPoint(drop, &pt)
            guard !paths.isEmpty else { return 0 }
            state.onEvent(.filesDropped(paths: paths, at: Point(x: Double(pt.x) / state.scale, y: Double(pt.y) / state.scale)))
            state.scheduleRender()
            state.syncAnimationTimer()
            return 0

        case UINT(WM_TIMER):
            if wParam == animationTimerID {
                state.handleTimerTick()
                return 0
            }

        case frameMessage:
            state.pacedFrame()
            return 0

        case UINT(WM_DESTROY):
            if state.timerRunning {
                _ = KillTimer(hwnd, animationTimerID)
                state.timerRunning = false
            }
            state.pacer?.stop()
            state.pacer = nil
            if !state.closedDispatched {
                state.closedDispatched = true
                state.onEvent(.closed)
            }
            windows.removeValue(forKey: key(for: hwnd))
            if windows.isEmpty { PostQuitMessage(0) }
            return 0

        default:
            break
        }

        return DefWindowProcW(hwnd, uMsg, wParam, lParam)
    }
}

/// Wakes a window once per display refresh while it animates, from a thread of its own that
/// waits on the compositor: `DCompositionWaitForCompositorClock` (Windows 11, as Chromium's
/// vsync thread) or else `DwmFlush` (Vista and later), both loaded at run time. A user timer
/// cannot do this: it fires on the 15.6 ms system tick, so animations ran at 64 Hz at best,
/// out of step with the display, on every screen. The window asks for each frame
/// (`requestFrame`), so at most one frame message is ever queued.
final class Win32FramePacer {
    private typealias CompositorClockFn = @convention(c) (UInt32, UnsafeRawPointer?, UInt32) -> UInt32
    private typealias DwmFlushFn = @convention(c) () -> Int32

    private let window: UInt
    private let message: UINT
    /// Auto-reset: set by the window thread to ask for one more frame, or to stop.
    private let wake: HANDLE
    private let quit = Atomic<Bool>(false)
    private var thread: HANDLE?
    private let compositorClock: CompositorClockFn?
    private let dwmFlush: DwmFlushFn?

    private init(window: UInt, message: UINT, wake: HANDLE, compositorClock: CompositorClockFn?, dwmFlush: DwmFlushFn?) {
        self.window = window
        self.message = message
        self.wake = wake
        self.compositorClock = compositorClock
        self.dwmFlush = dwmFlush
    }

    deinit {
        CloseHandle(wake)
        if let thread { CloseHandle(thread) }
    }

    /// Starts the thread; nil when neither wait exists or the thread cannot be made.
    static func start(hwnd: HWND, message: UINT) -> Win32FramePacer? {
        let clock = symbol("dcomp.dll", "DCompositionWaitForCompositorClock", as: CompositorClockFn.self)
        let flush = symbol("dwmapi.dll", "DwmFlush", as: DwmFlushFn.self)
        guard clock != nil || flush != nil, let wake = CreateEventW(nil, false, false, nil) else { return nil }
        let pacer = Win32FramePacer(window: UInt(bitPattern: hwnd), message: message, wake: wake,
                                    compositorClock: clock, dwmFlush: flush)
        // The thread keeps the pacer alive until it returns.
        let context = Unmanaged.passRetained(pacer).toOpaque()
        guard let h = CreateThread(nil, 0, win32FramePacerThread, context, 0, nil) else {
            Unmanaged<Win32FramePacer>.fromOpaque(context).release()
            return nil
        }
        pacer.thread = h
        return pacer
    }

    /// The library stays loaded for the life of the process: the thread calls into it.
    private static func symbol<F>(_ dll: String, _ name: String, as type: F.Type) -> F? {
        let wide = Array(dll.utf16) + [0]
        guard let module = LoadLibraryW(wide), let sym = GetProcAddress(module, name) else { return nil }
        return unsafeBitCast(sym, to: F.self)
    }

    /// Asks for one frame message after the next refresh (window thread).
    func requestFrame() {
        _ = SetEvent(wake)
    }

    /// Ends the thread (window thread, when the window is destroyed).
    func stop() {
        quit.store(true, ordering: .releasing)
        _ = SetEvent(wake)
        if let thread { _ = WaitForSingleObject(thread, 1000) }
    }

    /// Body of the thread.
    fileprivate func run() {
        var freq = LARGE_INTEGER()
        _ = QueryPerformanceFrequency(&freq)
        // A wait shorter than 1 ms did not wait: the display is off, the desktop occluded or
        // composition paused. Sleeping a frame then keeps the thread from spinning (as Zed's gpui).
        let early = max(Int64(1), freq.QuadPart / 1000)
        var clockFailures = 0
        while true {
            _ = WaitForSingleObject(wake, 0xFFFF_FFFF)   // INFINITE
            if quit.load(ordering: .acquiring) { return }
            var t0 = LARGE_INTEGER(), t1 = LARGE_INTEGER()
            _ = QueryPerformanceCounter(&t0)
            var waited = false
            if let clock = compositorClock, clockFailures < 3 {
                // STATUS_SUCCESS (0) once the compositor clock ticks; 100 ms bounds a lost adapter.
                waited = clock(0, nil, 100) == 0
                clockFailures = waited ? 0 : clockFailures + 1
            } else if let flush = dwmFlush {
                waited = flush() >= 0
            }
            _ = QueryPerformanceCounter(&t1)
            if !waited || t1.QuadPart - t0.QuadPart < early { Sleep(16) }
            if quit.load(ordering: .acquiring) { return }
            if let hwnd = HWND(bitPattern: window) { _ = PostMessageW(hwnd, message, 0, 0) }
        }
    }
}

private let win32FramePacerThread: LPTHREAD_START_ROUTINE = { context in
    guard let context else { return 1 }
    let pacer = Unmanaged<Win32FramePacer>.fromOpaque(context)
    pacer.takeUnretainedValue().run()
    pacer.release()
    return 0
}

private let polymerWin32WndProc: WNDPROC = { hwnd, uMsg, wParam, lParam in
    guard let hwnd else { return 0 }
    guard onWin32MessageThread() else { return DefWindowProcW(hwnd, uMsg, wParam, lParam) }
    let bits = Int(bitPattern: hwnd)
    return MainActor.assumeIsolated {
        Win32WindowHost.handleMessage(hwnd: HWND(bitPattern: bits)!, uMsg: uMsg, wParam: wParam, lParam: lParam)
    }
}
#endif
