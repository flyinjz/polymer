// Drives the real Win32 window path headlessly: one window that is created but never
// shown (no focus change, nothing on screen), fed input through the real message loop.
// Run by `polymer probe`; see Docs/DECISIONS.md 2026-12-16 (live probes).
#if os(Windows)
import WinSDK
import PolymerBase
import PolymerPlatform

public struct WindowsProbeReport {
    /// Every event the window delivered, in order.
    public var events: [WindowEvent] = []
    /// A main-actor task ran inside the message loop (timers and tasks are pumped).
    public var taskRan = false
    /// The window's scale after the probe's simulated DPI change (expected 1.5).
    public var scaleAfterDPIChange = 0.0
    /// A pixel GDI presented into a memory bitmap equals the frame's pixel there.
    public var presentMatches = false
    public var notes: [String] = []
}

public enum WindowsLiveProbe {
    /// Opens a hidden window with `handlers`, runs the input script inside the message loop,
    /// closes the window and returns when the loop has exited. `click` is a point (in points)
    /// to click before typing, e.g. the middle of a text field.
    @MainActor
    public static func run(options: WindowOptions, handlers: WindowHandlers, click: Point,
                           onOpen: @MainActor (any WindowSession) -> Void) throws -> WindowsProbeReport {
        var report = WindowsProbeReport()
        let box = ReportBox()
        var wrapped = handlers
        wrapped.onEvent = { event in
            box.report.events.append(event)
            handlers.onEvent(event)
        }
        Win32WindowHost.hidden = true
        defer { Win32WindowHost.hidden = false }
        let state = try Win32WindowHost.open(options: options, handlers: wrapped)
        onOpen(state)
        guard let hwnd = state.hwnd else { throw WindowError("probe window has no HWND") }
        Task { @MainActor in
            box.report.taskRan = true
            await script(hwnd: hwnd, state: state, click: click, box: box)
            _ = PostMessageW(hwnd, UINT(WM_CLOSE), 0, 0)
        }
        Win32WindowHost.runLoop()
        setKeys([]) // never leave a simulated modifier held on this thread
        report = box.report
        return report
    }

    @MainActor private final class ReportBox { var report = WindowsProbeReport() }

    /// Lets the message loop handle what was posted (and run timers) before the next step.
    @MainActor private static func settle() async {
        try? await Task.sleep(for: .milliseconds(30))
    }

    /// Sets this thread's key state (what GetKeyState reads); the real keyboard is untouched.
    private static func setKeys(_ held: [Int32]) {
        var keys = [UInt8](repeating: 0, count: 256)
        for vk in held { keys[Int(vk)] = 0x80 }
        _ = SetKeyboardState(&keys)
    }

    private static func keyLParam(_ vk: Int32, up: Bool) -> LPARAM {
        let scan = LPARAM(MapVirtualKeyW(UINT(vk), 0) & 0xFF)
        var l: LPARAM = 1 | (scan << 16)
        if up { l |= (1 << 30) | (1 << 31) }
        return l
    }

    /// A key press and release, posted so TranslateMessage in the loop makes WM_CHAR from it.
    @MainActor private static func press(_ hwnd: HWND, _ vk: Int32, system: Bool = false) async {
        let down = UINT(system ? WM_SYSKEYDOWN : WM_KEYDOWN), up = UINT(system ? WM_SYSKEYUP : WM_KEYUP)
        _ = PostMessageW(hwnd, down, WPARAM(vk), keyLParam(vk, up: false))
        _ = PostMessageW(hwnd, up, WPARAM(vk), keyLParam(vk, up: true))
        await settle()
    }

    private static func lParam(_ x: Int, _ y: Int) -> LPARAM {
        LPARAM((x & 0xFFFF) | ((y & 0xFFFF) << 16))
    }

    @MainActor
    private static func script(hwnd: HWND, state: Win32WindowState, click: Point, box: ReportBox) async {
        await settle()
        let px = Int(click.x * state.scale), py = Int(click.y * state.scale)
        _ = PostMessageW(hwnd, UINT(WM_MOUSEMOVE), 0, lParam(px, py))
        _ = PostMessageW(hwnd, UINT(WM_LBUTTONDOWN), 1, lParam(px, py))
        _ = PostMessageW(hwnd, UINT(WM_LBUTTONUP), 0, lParam(px, py))
        await settle()

        // "aB 1😀": plain, shifted, space, digit, then an emoji as a surrogate pair.
        setKeys([])
        await press(hwnd, 0x41)
        setKeys([VK_SHIFT, VK_LSHIFT])
        await press(hwnd, 0x42)
        setKeys([])
        await press(hwnd, VK_SPACE)
        await press(hwnd, 0x31)
        _ = PostMessageW(hwnd, UINT(WM_CHAR), 0xD83D, 1)
        _ = PostMessageW(hwnd, UINT(WM_CHAR), 0xDE00, 1)
        await settle()

        // Ctrl+K: Ctrl is the Mac Command key.
        setKeys([VK_CONTROL, VK_LCONTROL])
        await press(hwnd, 0x4B)
        setKeys([])

        // Alt alone must not enter menu mode (it would eat the next key): then "z".
        setKeys([VK_MENU, VK_LMENU])
        _ = PostMessageW(hwnd, UINT(WM_SYSKEYDOWN), WPARAM(VK_MENU), keyLParam(VK_MENU, up: false) | (1 << 29))
        setKeys([])
        _ = PostMessageW(hwnd, UINT(WM_SYSKEYUP), WPARAM(VK_MENU), keyLParam(VK_MENU, up: true))
        _ = SendMessageW(hwnd, UINT(WM_SYSCOMMAND), 0xF100, 0) // SC_KEYMENU, as DefWindowProc sends
        await settle()
        await press(hwnd, 0x5A)

        // Wheel (screen coordinates), resize, a DPI change to 144 (1.5x).
        var pt = POINT(x: LONG(px), y: LONG(py))
        _ = ClientToScreen(hwnd, &pt)
        _ = PostMessageW(hwnd, UINT(WM_MOUSEWHEEL), WPARAM(UInt32(bitPattern: Int32(-120) << 16)), lParam(Int(pt.x), Int(pt.y)))
        await settle()
        _ = SetWindowPos(hwnd, nil, 0, 0, 700, 460, UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
        await settle()
        var wr = RECT()
        _ = GetWindowRect(hwnd, &wr)
        var suggested = RECT(left: wr.left, top: wr.top, right: wr.left + 900, bottom: wr.top + 600)
        _ = SendMessageW(hwnd, 0x02E0, WPARAM(144 | (144 << 16)), withUnsafeMutablePointer(to: &suggested) { LPARAM(Int(bitPattern: $0)) })
        box.report.scaleAfterDPIChange = state.scale
        await settle()

        // Present through GDI into a memory bitmap and compare a pixel with the frame.
        state.renderNow()
        box.report.presentMatches = presentProbe(state: state, notes: &box.report.notes)
    }

    @MainActor
    private static func presentProbe(state: Win32WindowState, notes: inout [String]) -> Bool {
        // The window keeps no copy of the frame: ask for it as a repaint does (nothing changed, so
        // nothing is drawn) and present all of it.
        let fb = state.renderFrame()
        guard let hwnd = state.hwnd, !fb.isEmpty else {
            notes.append("no frame to present"); return false
        }
        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        let w = Int(client.right - client.left), h = Int(client.bottom - client.top)
        guard w == fb.width, h == fb.height else {
            notes.append("frame \(fb.width)x\(fb.height) does not match the client area \(w)x\(h)"); return false
        }
        var bmi = BITMAPINFO()
        bmi.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        bmi.bmiHeader.biWidth = LONG(w)
        bmi.bmiHeader.biHeight = -LONG(h)
        bmi.bmiHeader.biPlanes = 1
        bmi.bmiHeader.biBitCount = 32
        bmi.bmiHeader.biCompression = DWORD(BI_RGB)
        guard let dc = CreateCompatibleDC(nil) else { notes.append("CreateCompatibleDC failed"); return false }
        defer { _ = DeleteDC(dc) }
        var bits: UnsafeMutableRawPointer?
        guard let dib = CreateDIBSection(dc, &bmi, UINT(DIB_RGB_COLORS), &bits, nil, 0), let bits else {
            notes.append("CreateDIBSection failed"); return false
        }
        defer { _ = DeleteObject(dib) }
        let old = SelectObject(dc, dib)
        state.present(fb, rects: [PixelRect(x: 0, y: 0, width: fb.width, height: fb.height)], hdc: dc)
        _ = GdiFlush()
        _ = SelectObject(dc, old)
        let dst = bits.assumingMemoryBound(to: UInt8.self)
        // Every pixel: the frame goes out a band of rows at a time, so seams would show here.
        var mismatches = 0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                // The frame is RGBA, the DIB BGRA.
                let r = fb.pixels[i], g = fb.pixels[i + 1], b = fb.pixels[i + 2]
                if dst[i] != b || dst[i + 1] != g || dst[i + 2] != r {
                    mismatches += 1
                    if mismatches <= 4 {
                        notes.append("pixel (\(x),\(y)): presented BGR \(dst[i]),\(dst[i + 1]),\(dst[i + 2]), frame RGB \(r),\(g),\(b)")
                    }
                }
            }
        }
        if mismatches > 4 { notes.append("\(mismatches) pixels differ in all") }
        return mismatches == 0
    }
}
#endif
