// Several windows per app (WindowManager, Window scenes, openWindow/dismissWindow,
// WindowControl, WindowDragArea) on the headless window server: every window opens,
// renders to its own image, focuses, closes and keeps its frame; nothing reaches a display.
import PolymerApp
import PolymerBase
import PolymerPlatform
import PolymerUI

@MainActor
private final class WindowProbe {
    var back = 0
    var forward = 0
}

private struct WindowCheckMain: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 0) {
            Color(hex: 0x303030).frame(width: 100, height: 40)
                .onTapGesture { openWindow(id: "equalizer") }.accessibilityIdentifier("open-eq")
                .pointerStyle(.link)
            Color(hex: 0x404040).frame(width: 100, height: 40)
                .onTapGesture { openWindow(id: "mini") }.accessibilityIdentifier("open-mini")
            Color(hex: 0x202020)
        }
    }
}

private struct WindowCheckEqualizer: View {
    @Environment(\.dismissWindow) private var dismissWindow
    var body: some View {
        VStack(spacing: 0) {
            Color(hex: 0xC03030).frame(width: 40, height: 20)
                .onTapGesture { dismissWindow() }.accessibilityIdentifier("eq-close")
            Color(hex: 0xC03030)
        }
    }
}

private struct WindowCheckMini: View {
    @Environment(\.windowControl) private var window
    var body: some View {
        HStack(spacing: 0) {
            WindowDragArea {
                HStack(spacing: 0) {
                    // A title band's own buttons sit inside its drag area: a press on one is a click.
                    Button { window.minimize() } label: { Color(hex: 0x2040A0).frame(width: 16, height: 16) }
                        .accessibilityIdentifier("mini-inner-min")
                    Color(hex: 0x3050C0).accessibilityIdentifier("mini-drag")
                }
            }.frame(width: 80)
            Color(hex: 0x505050).frame(width: 20, height: 20).onTapGesture { window.minimize() }.accessibilityIdentifier("mini-min")
            Color(hex: 0x606060).frame(width: 20, height: 20).onTapGesture { window.zoom() }.accessibilityIdentifier("mini-zoom")
            Color(hex: 0x707070).frame(width: 20, height: 20).onTapGesture { window.toggleFullScreen() }.accessibilityIdentifier("mini-full")
            Color(hex: 0x808080).frame(width: 20, height: 20).onTapGesture { window.close() }.accessibilityIdentifier("mini-close")
        }
    }
}

@MainActor
private final class WindowCheckQuits { var count = 0 }

private struct WindowCheckApp: PolymerApplication {
    let quits = WindowCheckQuits()
    func willQuit() { quits.count += 1 }
    let probe = WindowProbe()
    let commands = CommandRegistry()

    init() {
        let probe = probe
        commands.register(Command(id: .goBack, title: "Back", perform: { probe.back += 1 }))
        commands.register(Command(id: .goForward, title: "Forward", perform: { probe.forward += 1 }))
    }

    var windowConfig: WindowConfig { WindowConfig(id: "main", title: "WindowCheck", initialSize: Size(width: 300, height: 200)) }
    func makeBody() -> some View { WindowCheckMain() }
    var windows: [Window] {
        [
            Window("Equalizer", id: "equalizer", defaultSize: Size(width: 200, height: 120), minSize: Size(width: 150, height: 100)) {
                WindowCheckEqualizer()
            },
            Window("Mini Player", id: "mini", defaultSize: Size(width: 160, height: 40), resizable: false,
                   floating: true, titleBarHidden: true, windowButtonsHidden: true) {
                WindowCheckMini()
            },
        ]
    }
}

/// RGBA of the pixel at the middle of a frame.
private func middle(_ fb: FrameBuffer) -> [UInt8] {
    let i = ((fb.height / 2) * fb.width + fb.width / 2) * 4
    return fb.pixels.count >= i + 4 ? Array(fb.pixels[i..<i + 4]) : []
}

/// Asks for its window's shape and glass as it first appears.
private struct GlassWindowView: View {
    let blur: WindowBlur?
    @Environment(\.windowControl) private var window
    var body: some View {
        Color(hex: 0xFF0000).frame(width: 10, height: 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: blur, initial: true) { _, b in window.setBlurBehind(b) }
            .onChange(of: 12.0, initial: true) { _, r in window.setCornerStyle(.rounded(r)) }
    }
}

@MainActor let windowChecks: [Check] = [
    Check("app.windows.glass") { c in
        for supported in [true, false] {
            let server = HeadlessWindowServer()
            server.blursBehindWindows = supported
            let manager = WindowManager(runner: server, framesFile: nil)
            manager.declare(id: "main") { env in
                WindowHost(windowConfig: WindowConfig(initialSize: Size(width: 100, height: 60)), environment: env) { GlassWindowView(blur: .dark) }
            }
            c.expect(manager.open("main"), "opens")
            guard let w = server.window(id: "main") else { return c.fail("no window") }
            c.expectEqual(w.cornerStyle, .rounded(12), "a shape asked for before the window was up applies")
            c.expectEqual(w.blurBehind, supported ? .dark : nil, "blur only where the system has it")
            let middle = Array(w.render().pixels[(30 * 100 + 50) * 4..<(30 * 100 + 50) * 4 + 4])
            c.expectEqual(middle[3], supported ? 0 : 255, "glass draws no background; a window without it does")
        }
    },
    Check("app.windows.open-close") { c in
        let app = WindowCheckApp()
        let server = HeadlessWindowServer()
        let manager = app.makeWindowManager(runner: server, framesFile: nil)
        c.expectEqual(manager.windowIDs, ["main", "equalizer", "mini"], "main first, then declared windows")
        c.expect(manager.open("main"), "main opens")
        guard let main = manager.hosts["main"] else { return c.fail("no main host") }
        c.expect(main.tree.click(id: "open-eq"), "open button runs")
        c.expectEqual(server.windows.map(\.id), ["main", "equalizer"], "openWindow(id:) opened a second window")
        c.expectEqual(manager.focusedID, "equalizer", "the new window is key")
        c.expect(!main.isFocused && manager.hosts["equalizer"]?.isFocused == true, "focus moved")

        // Each window renders its own image at its own size.
        let mainImage = server.window(id: "main")!.render()
        let eqImage = server.window(id: "equalizer")!.render()
        c.expectEqual([mainImage.width, mainImage.height], [300, 200], "main renders at its size")
        c.expectEqual([eqImage.width, eqImage.height], [200, 120], "equalizer renders at its size")
        c.expectEqual(middle(eqImage), [0xC0, 0x30, 0x30, 0xFF], "equalizer image shows its own view")
        c.expectEqual(middle(mainImage), [0x20, 0x20, 0x20, 0xFF], "main image shows its own view")

        // Opening an open window focuses it instead of opening another.
        c.expect(manager.open("main"), "reopen main")
        c.expectEqual(server.windows.count, 2, "still two windows")
        c.expectEqual(manager.focusedID, "main", "openWindow on an open window focuses it")

        c.expect(manager.hosts["equalizer"]!.tree.click(id: "eq-close"), "close button runs")
        c.expectEqual(server.windows.map(\.id), ["main"], "dismissWindow() closed the window it is in")
        c.expect(!manager.isOpen("equalizer"), "manager forgot the closed window")
        c.expectEqual(manager.focusedID, "main")

        c.expect(!manager.open("nope"), "unknown id refused")
        c.expect(manager.lastError?.contains("Windows: main, equalizer, mini") == true, "error lists the ids: \(manager.lastError ?? "")")
        c.expectEqual(app.quits.count, 0, "closing one of several windows does not end the app")
        manager.dismiss("main")
        c.expect(server.windows.isEmpty && manager.hosts.isEmpty, "all closed")
        c.expectEqual(app.quits.count, 1, "willQuit runs once, after the last window")
        c.expectEqual(server.log, ["open main", "focus main", "open equalizer", "focus equalizer", "focus main",
                                   "close equalizer", "close main"], "window operations in order")
    },

    Check("app.windows.frame-persist") { c in
        let savedFiles = Platform.files, savedProcess = Platform.process
        let memory = InMemoryFileSystem()
        Platform.install(files: memory, process: savedProcess)
        defer { Platform.install(files: savedFiles, process: savedProcess) }
        let file = "/data/WindowCheck/windows.json"
        let app = WindowCheckApp()

        let first = HeadlessWindowServer()
        let m1 = app.makeWindowManager(runner: first, framesFile: file)
        m1.open("equalizer")
        m1.open("mini")
        let moved = Rect(x: 100, y: 80, width: 260, height: 150)
        first.window(id: "equalizer")!.userMove(to: moved)
        first.window(id: "mini")!.userMove(to: Rect(x: 40, y: 900, width: 160, height: 40))
        m1.dismiss("equalizer")
        m1.dismiss("mini")
        c.expect(memory.exists(file), "frames written under app data")
        c.expectEqual(m1.savedFrame("equalizer"), moved, "frame kept by id")

        // A new run reopens each window where it was.
        let second = HeadlessWindowServer()
        let m2 = app.makeWindowManager(runner: second, framesFile: file)
        m2.open("equalizer")
        m2.open("mini")
        c.expectEqual(second.window(id: "equalizer")?.windowFrame, moved, "position and size restored")
        c.expectEqual(m2.hosts["equalizer"]?.tree.proposedSize, ProposedViewSize(moved.size), "the view is laid out at the restored size")
        c.expectEqual(second.window(id: "mini")?.windowFrame, Rect(x: 40, y: 900, width: 160, height: 40), "fixed-size window: position restored")

        // A frame on no display is not used: the window is centred instead.
        m2.dismiss("equalizer")
        m2.frames.set(.object(["x": .number(5000), "y": .number(5000), "width": .number(200), "height": .number(120)]), forKey: "equalizer")
        m2.open("equalizer")
        c.expectEqual(second.window(id: "equalizer")?.windowFrame, Rect(x: 860, y: 480, width: 200, height: 120), "off-screen frame ignored")
    },

    Check("app.windows.controls") { c in
        let app = WindowCheckApp()
        let server = HeadlessWindowServer()
        let manager = app.makeWindowManager(runner: server, framesFile: nil)
        manager.open("main")
        c.expect(manager.hosts["main"]!.tree.click(id: "open-mini"), "open mini")
        guard let mini = server.window(id: "mini"), let host = manager.hosts["mini"] else { return c.fail("mini did not open") }
        let o = mini.options
        c.expect(o.floating && o.titleBarHidden && o.windowButtonsHidden && !o.resizable, "window options reach the backend: \(o)")
        c.expect(host.tree.click(id: "mini-inner-min"), "a button inside the drag area")
        c.expect(mini.isMinimized, "a button inside the drag area is clicked")
        c.expect(!server.log.contains("drag mini"), "a press on a button inside the drag area does not drag the window")
        manager.focus("mini")
        c.expect(host.tree.click(id: "mini-min"), "minimise square")
        c.expect(mini.isMinimized, "minimised")
        manager.focus("mini")
        c.expect(!mini.isMinimized && manager.focusedID == "mini", "focus un-minimises")
        c.expect(host.tree.click(id: "mini-zoom"), "zoom square")
        c.expect(mini.isZoomed, "zoomed")
        c.expect(host.tree.click(id: "mini-full"), "full-screen square")
        c.expect(mini.isFullScreen, "full screen")
        c.expect(mini.isFloating, "a floating window starts on top")
        host.session?.setFloating(false)
        c.expect(!mini.isFloating && server.log.contains("floating mini false"), "setFloating(false) reaches the window")
        c.expect(host.tree.click(id: "mini-drag"), "drag area takes the press")
        c.expect(server.log.contains("drag mini"), "a press in WindowDragArea starts a window drag")
        c.expect(host.tree.click(id: "mini-close"), "close square")
        c.expect(mini.isClosed && !manager.isOpen("mini"), "closed")
        c.expect(manager.isOpen("main"), "main stays open")
    },

    Check("app.windows.pointer-extras") { c in
        let app = WindowCheckApp()
        let server = HeadlessWindowServer()
        let manager = app.makeWindowManager(runner: server, framesFile: nil)
        manager.open("main")
        let host = manager.hosts["main"]!
        host.handle(.pointerDown(Point(x: 150, y: 150), .back))
        host.handle(.pointerUp(Point(x: 150, y: 150), .back))
        host.handle(.pointerDown(Point(x: 150, y: 150), .forward))
        c.expectEqual([app.probe.back, app.probe.forward], [1, 1], "side buttons run go.back / go.forward")
        host.handle(.modifiersChanged([.shift, .command]))
        c.expectEqual(host.modifiers, [.shift, .command], "modifiers kept")
        c.expectEqual(host.eventModifiers, [.shift, .command], "and handed to views as EventModifiers")
        c.expectEqual(host.tree.modifierFlags, [.shift, .command], "the view tree sees them (scroll-wheel handlers)")
        host.handle(.modifiersChanged([]))
        c.expect(host.eventModifiers.isEmpty && host.tree.modifierFlags.isEmpty, "released")
        let window = server.window(id: "main")!
        host.handle(.pointerMoved(Point(x: window.windowFrame.width / 2, y: 20)))
        c.expectEqual(window.cursor, .pointingHand, "the window shows the pointer shape the view asks for")
        host.handle(.pointerMoved(Point(x: 150, y: 150)))
        c.expectEqual(window.cursor, .arrow, "and the arrow elsewhere")
    },

    Check("app.commandline.window") { c in
        let cl = try AppCommandLine.parse(["--window", "equalizer", "--tree"])
        c.expectEqual(cl.window, "equalizer")
        do {
            _ = try AppCommandLine.parse(["--window", "equalizer", "--screen", "x", "--tree"])
            c.fail("--window with --screen accepted")
        } catch {
            c.expect("\(error)".hasPrefix("--screen and --window"), "says which options clash")
        }
        do {
            _ = try AppCommandLine.parse(["--window", "equalizer"])
            c.fail("--window without a headless output accepted")
        } catch {
            c.expect("\(error)".contains("--window"), "says --window needs a headless run")
        }
        let tree = WindowCheckApp.runHeadless(cl)
        c.expectEqual(tree.status, 0, tree.text)
        c.expect(tree.text.contains("eq-close") && !tree.text.contains("open-eq"), "the equalizer window's tree, not main's")
        let bad = WindowCheckApp.runHeadless(try AppCommandLine.parse(["--window", "nope", "--tree"]))
        c.expectEqual(bad.status, 2)
        c.expect(bad.text.contains("Windows: main, equalizer, mini"), "lists the windows: \(bad.text)")
        let list = WindowCheckApp.runHeadless(try AppCommandLine.parse(["--list-screens"]))
        c.expect(list.text.contains("windows:\n  main  300x200  WindowCheck\n  equalizer  200x120  Equalizer\n  mini  160x40  Mini Player\n"),
                 "--list-screens lists windows:\n\(list.text)")
    },
]
