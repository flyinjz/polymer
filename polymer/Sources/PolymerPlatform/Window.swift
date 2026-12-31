// Shared windowing, clipboard, and audio-output platform interfaces.
// Standard library + PolymerBase only — OS implementations live in
// PolymerPlatformWindows, PolymerPlatformMac, and PolymerPlatformLinux.
import PolymerBase
import Synchronization

/// Pointer cursor shapes supported across desktop platforms.
public enum CursorShape: String, CaseIterable, Equatable, Hashable, Sendable {
    case arrow
    case iBeam
    case pointingHand
    case resizeLeftRight
    case resizeUpDown
    case openHand
    case closedHand
}

/// Mouse buttons reported by window pointer events.
public enum WindowMouseButton: Equatable, Hashable, Sendable {
    case left
    case right
    case middle
    /// The side buttons most mice have (X1 / X2 on Windows, buttons 3 / 4 on macOS).
    case back
    case forward
}

/// Modifier keys held down, reported with `WindowEvent.modifiersChanged` whenever they change
/// (on a modifier key, and before a pointer or scroll event that sees a different set).
public struct WindowModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = WindowModifiers(rawValue: 1 << 1)
    public static let control = WindowModifiers(rawValue: 1 << 2)
    public static let option = WindowModifiers(rawValue: 1 << 3)
    public static let command = WindowModifiers(rawValue: 1 << 4)
}

/// A keyboard event delivered by a native or headless window.
/// `key` follows PolymerUI's `KeyPress` naming ("tab", "return", "escape",
/// "delete", "up", "down", "left", "right", "a", etc.).
public struct WindowKeyEvent: Equatable, Hashable, Sendable {
    public var key: String
    public var characters: String
    public var shift: Bool
    public var control: Bool
    public var option: Bool
    public var command: Bool
    public var isRepeat: Bool
    public var isDown: Bool

    public init(
        key: String,
        characters: String = "",
        shift: Bool = false,
        control: Bool = false,
        option: Bool = false,
        command: Bool = false,
        isRepeat: Bool = false,
        isDown: Bool = true
    ) {
        self.key = key
        self.characters = characters
        self.shift = shift
        self.control = control
        self.option = option
        self.command = command
        self.isRepeat = isRepeat
        self.isDown = isDown
    }

    /// Formats the key event as a `KeyPress` shortcut string (e.g. "shift+tab", "cmd+k").
    public var keyPressText: String {
        var parts: [String] = []
        if control { parts.append("ctrl") }
        if option { parts.append("option") }
        if shift { parts.append("shift") }
        if command { parts.append("cmd") }
        parts.append(key)
        return parts.joined(separator: "+")
    }
}

/// Where a finger is in its touch: down, moved, lifted, or taken by the OS (a system gesture, a call).
public enum TouchPhase: Equatable, Hashable, Sendable {
    case began, moved, ended, cancelled
}

/// Input, resize, animation tick, and lifecycle events emitted by a window.
public enum WindowEvent: Equatable, Sendable {
    case resized(size: Size, scale: Double)
    case pointerMoved(Point)
    /// `clickCount` is 2 for the second press of a double-click (as the OS counts them).
    case pointerDown(Point, WindowMouseButton, clickCount: Int = 1)
    case pointerUp(Point, WindowMouseButton)
    case pointerExited
    case scroll(at: Point, dx: Double, dy: Double)
    case key(WindowKeyEvent)
    case tick(dt: Double)
    /// Files dragged from the OS file manager were dropped at a point (paths use '/').
    case filesDropped(paths: [String], at: Point)
    /// The held modifier keys changed; pointer and scroll events after it happen with these held.
    case modifiersChanged(WindowModifiers)
    /// The user finished moving or resizing the window: its content frame in points,
    /// origin at the top-left of the main display, y down.
    case frameChanged(Rect)
    /// The window became (true) or stopped being (false) the key window.
    case focusChanged(Bool)
    /// One finger on a touch screen, in points; `time` is the OS's timestamp in seconds.
    /// Only the first finger down is sent. `WindowHost` turns touches into presses,
    /// scrolls, flings, drags and long presses (`TouchTracker`).
    case touch(TouchPhase, Point, time: Double)
    /// The parts of the window that the OS covers (status bar, home indicator, notch), in
    /// points; sent before the first frame and whenever they change. Zero on desktops.
    case safeAreaChanged(EdgeInsets)
    case closed
}

/// Window corner shape: `.system` is the OS's own frame (rounded on macOS and Windows 11);
/// `.square` sharp corners; `.rounded` corners of that radius in points (Windows has two
/// sizes and takes the nearer). A full-screen window is always square.
public enum WindowCornerStyle: Equatable, Hashable, Sendable {
    case system
    case square
    case rounded(Double)

    /// The radius the app asked for: 0 for square and for the OS's own frame.
    public var radius: Double { if case .rounded(let r) = self { return max(0, r) }; return 0 }
}

/// What a glass window does with the desktop and windows behind it: blurs them, in the OS's
/// dark or light manner, under whatever the app draws.
public enum WindowBlur: Equatable, Hashable, Sendable { case dark, light }

/// Creation options for a native or headless window.
public struct WindowOptions: Equatable, Hashable, Sendable {
    public var title: String
    public var width: Int
    public var height: Int
    public var resizable: Bool
    public var darkGlass: Bool
    public var minWidth: Int
    public var minHeight: Int
    /// The app's id for the window (`"main"`, `"equalizer"`); backends use it only for naming.
    public var id: String
    /// No title bar: the content fills the window and draws its own title band.
    /// Resize edges stay when `resizable`.
    public var titleBarHidden: Bool
    /// No close/minimise/zoom buttons from the OS (the app draws its own).
    public var windowButtonsHidden: Bool
    /// Stays above other apps' windows (a mini player).
    public var floating: Bool
    /// Top-left of the content in points from the top-left of the main display, y down;
    /// nil centres the window. Ignored when it would put the window on no display.
    public var origin: Point?
    /// Window corner shape.
    public var cornerStyle: WindowCornerStyle

    public init(
        title: String = "Polymer",
        width: Int = 960,
        height: Int = 640,
        resizable: Bool = true,
        darkGlass: Bool = true,
        minWidth: Int = 320,
        minHeight: Int = 240,
        id: String = "main",
        titleBarHidden: Bool = false,
        windowButtonsHidden: Bool = false,
        floating: Bool = false,
        origin: Point? = nil,
        cornerStyle: WindowCornerStyle = .system
    ) {
        self.title = title
        self.width = max(1, width)
        self.height = max(1, height)
        self.resizable = resizable
        self.darkGlass = darkGlass
        self.minWidth = max(1, minWidth)
        self.minHeight = max(1, minHeight)
        self.id = id
        self.titleBarHidden = titleBarHidden
        self.windowButtonsHidden = windowButtonsHidden
        self.floating = floating
        self.origin = origin
        self.cornerStyle = cornerStyle
    }
}

/// What a window calls back into: events in, frames out.
public struct WindowHandlers {
    public var onEvent: @MainActor (WindowEvent) -> Void
    public var renderFrame: @MainActor () -> FrameBuffer
    public var needsAnimation: @MainActor () -> Bool
    /// Optional GPU present hook `(pixelWidth, pixelHeight, scale) -> presented`.
    /// When non-nil and returning true, the GPU presented the frame directly to the
    /// window's native surface and the runner skips `renderFrame()`.
    public var renderGPU: (@MainActor (Int, Int, Double) -> Bool)?

    public init(
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool,
        renderGPU: (@MainActor (Int, Int, Double) -> Bool)? = nil
    ) {
        self.onEvent = onEvent
        self.renderFrame = renderFrame
        self.needsAnimation = needsAnimation
        self.renderGPU = renderGPU
    }
}

/// Opaque handle to a window's native GPU presentation surface (`CAMetalLayer` on macOS,
/// `HWND` on Windows). Nil for headless or CPU-only windows.
public struct WindowSurfaceHandle: @unchecked Sendable {
    public let pointer: UnsafeMutableRawPointer
    public init(_ pointer: UnsafeMutableRawPointer) { self.pointer = pointer }
}

/// Lightweight 8-bit RGBA straight-alpha framebuffer (top-to-bottom rows).
/// Keeps `PolymerPlatform` independent of `PolymerRender` while converting trivially
/// to and from `PolymerRender.Bitmap`.
public struct FrameBuffer: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var pixels: [UInt8]
    /// Pixels that changed since the frame before; nil when unknown (present all of it).
    /// Empty when nothing changed, so a window can skip presenting.
    public var damage: [PixelRect]?

    public init(width: Int, height: Int, pixels: [UInt8], damage: [PixelRect]? = nil) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.pixels = pixels
        self.damage = damage
    }

    public static let empty = FrameBuffer(width: 0, height: 0, pixels: [])

    @inlinable
    public var isEmpty: Bool {
        width <= 0 || height <= 0 || pixels.count < width * height * 4
    }

    @inlinable
    public var byteCount: Int { width * height * 4 }
}

/// Error thrown when a platform window backend cannot open or present a window.
public struct WindowError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { "window: \(message)" }
}

// MARK: - Clipboard

/// System or in-memory text clipboard.
public protocol Clipboard: Sendable {
    func getString() -> String?
    func setString(_ text: String)
    /// A password: programs that keep a history of the clipboard are asked to leave it out, where the OS has a way to say so.
    func setSecret(_ text: String)
}

extension Clipboard { public func setSecret(_ text: String) { setString(text) } }

/// Thread-safe in-memory clipboard for headless tests and platforms without a display server.
public final class InMemoryClipboard: Clipboard {
    private let storage: Mutex<String?>

    public init(initial: String? = nil) {
        self.storage = Mutex(initial)
    }

    public func getString() -> String? {
        storage.withLock { $0 }
    }

    public func setString(_ text: String) {
        storage.withLock { $0 = text }
    }
}

// MARK: - Window Session & Runner

/// Handle to an active window for live property updates.
@MainActor
public protocol WindowSession: AnyObject {
    var title: String { get set }
    var cursor: CursorShape { get set }
    func requestRedraw()
    func close()
    /// Content frame in points, origin at the top-left of the main display, y down.
    var windowFrame: Rect { get }
    func setWindowFrame(_ frame: Rect)
    func minimize()
    /// Maximises, or restores when maximised (the green button; double-click on a title).
    func zoom()
    func toggleFullScreen()
    var isFullScreen: Bool { get }
    /// Brings the window to the front and makes it key (un-minimising it).
    func focus()
    /// Starts moving the window with the pointer. Call while the left button is down
    /// (from a pointer-down handler); the OS tracks the drag until it is released, and the
    /// window then sends the pointer-up itself.
    func beginDrag()
    /// Keeps the window above other apps' windows (always on top), or stops.
    func setFloating(_ floating: Bool)
    var isFloating: Bool { get }
    /// Changes the window's corner shape.
    func setCornerStyle(_ style: WindowCornerStyle)
    var cornerStyle: WindowCornerStyle { get }
    /// Blurs what is behind the window under its translucent pixels; nil stops. Only where
    /// `WindowRunner.blursBehindWindows`.
    func setBlurBehind(_ blur: WindowBlur?)
    /// Native GPU surface handle for direct GPU presentation, or nil when unavailable.
    var nativeSurfaceHandle: WindowSurfaceHandle? { get }
    /// A text field or editor took focus (true) or gave it up (false). A touch platform raises or
    /// lowers its on-screen keyboard; a desktop with a physical keyboard has nothing to do.
    func setTextInputActive(_ active: Bool)
}

extension WindowSession {
    public var windowFrame: Rect { .zero }
    public func setWindowFrame(_ frame: Rect) {}
    public func minimize() {}
    public func zoom() {}
    public func toggleFullScreen() {}
    public var isFullScreen: Bool { false }
    public func focus() {}
    public func beginDrag() {}
    public func setFloating(_ floating: Bool) {}
    public var isFloating: Bool { false }
    public func setCornerStyle(_ style: WindowCornerStyle) {}
    public var cornerStyle: WindowCornerStyle { .system }
    public func setBlurBehind(_ blur: WindowBlur?) {}
    public var nativeSurfaceHandle: WindowSurfaceHandle? { nil }
    public func setTextInputActive(_ active: Bool) {}
}

/// Opens and drives a window event/render loop until closed.
public protocol WindowRunner: Sendable {
    @MainActor
    func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool
    ) throws

    /// The same, and `onOpen` receives the open window, so the host can call
    /// `requestRedraw()` when state changes outside an event (a timer, a task).
    @MainActor
    func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool,
        onOpen: @escaping @MainActor (any WindowSession) -> Void
    ) throws

    /// Opens one of several windows; see the default below.
    @MainActor
    func openWindow(options: WindowOptions, handlers: WindowHandlers) throws -> any WindowSession

    /// Runs the event loop for windows opened with `openWindow`.
    @MainActor
    func runEventLoop() throws

    /// The present path run offscreen for checks; see the default in Present.swift.
    @MainActor
    func presentProbe(_ frames: [FrameBuffer], flippedHost: Bool) -> PresentProbeReport?

    /// Whether windows can blur what is behind them (`WindowSession.setBlurBehind`).
    @MainActor
    var blursBehindWindows: Bool { get }
}

extension WindowRunner {
    @MainActor
    public var blursBehindWindows: Bool { false }

    /// Opens a window without blocking; events arrive once `runEventLoop()` runs (or, headless,
    /// when sent). Several windows may be open at once.
    @MainActor
    public func openWindow(options: WindowOptions, handlers: WindowHandlers) throws -> any WindowSession {
        throw WindowError("\(Self.self) opens one window at a time (runWindow); use MacWindowRunner, WindowsWindowRunner or HeadlessWindowServer for several.")
    }

    /// Runs the OS event loop until the last open window closes. Headless runners return at once.
    @MainActor
    public func runEventLoop() throws {}

    /// Runners without a session to hand out redraw only after events.
    @MainActor
    public func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool,
        onOpen: @escaping @MainActor (any WindowSession) -> Void
    ) throws {
        try runWindow(options: options, onEvent: onEvent, renderFrame: renderFrame, needsAnimation: needsAnimation)
    }
}

/// Deterministic headless `WindowRunner` that replays a scripted `[WindowEvent]` sequence,
/// collects rendered `FrameBuffer`s, and returns cleanly without touching any display server.
public final class HeadlessWindowRunner: WindowRunner {
    private struct State: Sendable {
        var scriptedEvents: [WindowEvent]
        var renderOnEveryEvent: Bool
        var maxAnimationTicks: Int
        var tickInterval: Double
        var scale: Double
        var renderedFrames: [FrameBuffer] = []
        var dispatchedEvents: [WindowEvent] = []
        var lastOptions: WindowOptions?
        var animationTickCount: Int = 0
    }

    private let state: Mutex<State>

    public init(
        events: [WindowEvent] = [],
        renderOnEveryEvent: Bool = false,
        maxAnimationTicks: Int = 4,
        tickInterval: Double = 1.0 / 60.0,
        scale: Double = 1.0
    ) {
        self.state = Mutex(State(
            scriptedEvents: events,
            renderOnEveryEvent: renderOnEveryEvent,
            maxAnimationTicks: max(0, maxAnimationTicks),
            tickInterval: tickInterval > 0 ? tickInterval : (1.0 / 60.0),
            scale: scale > 0 ? scale : 1.0
        ))
    }

    public var renderedFrames: [FrameBuffer] {
        state.withLock { $0.renderedFrames }
    }

    public var dispatchedEvents: [WindowEvent] {
        state.withLock { $0.dispatchedEvents }
    }

    public var lastOptions: WindowOptions? {
        state.withLock { $0.lastOptions }
    }

    public var animationTickCount: Int {
        state.withLock { $0.animationTickCount }
    }

    public func reset(events: [WindowEvent]? = nil) {
        state.withLock { s in
            if let events { s.scriptedEvents = events }
            s.renderedFrames.removeAll(keepingCapacity: true)
            s.dispatchedEvents.removeAll(keepingCapacity: true)
            s.lastOptions = nil
            s.animationTickCount = 0
        }
    }

    @MainActor
    public func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool
    ) throws {
        let config = state.withLock { s -> (events: [WindowEvent], renderEach: Bool, maxTicks: Int, dt: Double, scale: Double) in
            s.lastOptions = options
            s.renderedFrames.removeAll(keepingCapacity: true)
            s.dispatchedEvents.removeAll(keepingCapacity: true)
            s.animationTickCount = 0
            return (s.scriptedEvents, s.renderOnEveryEvent, s.maxAnimationTicks, s.tickInterval, s.scale)
        }

        var dispatched: [WindowEvent] = []
        var frames: [FrameBuffer] = []
        var sawClose = false
        var dirty = false

        func dispatch(_ event: WindowEvent) {
            dispatched.append(event)
            onEvent(event)
            dirty = true
        }

        func captureFrame() {
            frames.append(renderFrame())
            dirty = false
        }

        let startsWithResize: Bool
        if case .resized = config.events.first {
            startsWithResize = true
        } else {
            startsWithResize = false
        }

        if !startsWithResize {
            dispatch(.resized(size: Size(width: Double(options.width), height: Double(options.height)), scale: config.scale))
            captureFrame()
        }

        for event in config.events {
            if case .closed = event {
                if dirty { captureFrame() }
                dispatch(.closed)
                sawClose = true
                break
            }
            dispatch(event)
            if config.renderEach {
                captureFrame()
            } else {
                switch event {
                case .resized, .tick:
                    captureFrame()
                default:
                    break
                }
            }
        }

        var ticks = 0
        if !sawClose {
            while ticks < config.maxTicks && needsAnimation() {
                dispatch(.tick(dt: config.dt))
                captureFrame()
                ticks += 1
            }
            if dirty || frames.isEmpty {
                captureFrame()
            }
            dispatch(.closed)
        }

        state.withLock { s in
            s.dispatchedEvents = dispatched
            s.renderedFrames = frames
            s.animationTickCount = ticks
        }
    }
}

/// One window of a `HeadlessWindowServer`: records what was done to it and renders on request.
@MainActor
public final class HeadlessWindow: WindowSession {
    public let options: WindowOptions
    let handlers: WindowHandlers
    weak var server: HeadlessWindowServer?
    public var title: String
    public var cursor: CursorShape = .arrow
    public private(set) var windowFrame: Rect
    public private(set) var isMinimized = false
    public private(set) var isZoomed = false
    public private(set) var isFullScreen = false
    public private(set) var isClosed = false
    public private(set) var redrawRequests = 0
    /// The frame `render()` made last.
    public private(set) var lastFrame: FrameBuffer?

    init(options: WindowOptions, handlers: WindowHandlers, frame: Rect, server: HeadlessWindowServer) {
        self.options = options
        self.handlers = handlers
        self.title = options.title
        self.windowFrame = frame
        self.server = server
    }

    public var id: String { options.id }

    /// Delivers an event as the OS would.
    public func send(_ event: WindowEvent) {
        guard !isClosed else { return }
        if case .closed = event { close(); return }
        handlers.onEvent(event)
    }

    /// Renders the window's current frame.
    @discardableResult
    public func render() -> FrameBuffer {
        let fb = handlers.renderFrame()
        lastFrame = fb
        return fb
    }

    public func requestRedraw() { redrawRequests += 1 }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        server?.record("close \(id)")
        handlers.onEvent(.closed)
        server?.closed(self)
    }

    public func setWindowFrame(_ frame: Rect) {
        windowFrame = frame
        server?.record("frame \(id) \(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.size.width))x\(Int(frame.size.height))")
        handlers.onEvent(.resized(size: frame.size, scale: server?.scale ?? 1))
    }

    /// Moves the window as a user drag would, then reports the new frame.
    public func userMove(to frame: Rect) {
        setWindowFrame(frame)
        handlers.onEvent(.frameChanged(frame))
    }

    public func minimize() { isMinimized = true; server?.record("minimize \(id)") }
    public func zoom() { isZoomed.toggle(); server?.record("zoom \(id)") }
    public func toggleFullScreen() { isFullScreen.toggle(); server?.record("fullscreen \(id)") }
    public func focus() { isMinimized = false; server?.makeKey(self) }
    public func beginDrag() { server?.record("drag \(id)") }
    public private(set) lazy var isFloating = options.floating
    public func setFloating(_ floating: Bool) { isFloating = floating; server?.record("floating \(id) \(floating)") }
    public private(set) lazy var cornerStyle = options.cornerStyle
    public func setCornerStyle(_ style: WindowCornerStyle) { cornerStyle = style }
    public private(set) var blurBehind: WindowBlur?
    public func setBlurBehind(_ blur: WindowBlur?) { blurBehind = blur }
}

/// Headless multi-window backend for checks and `--window` runs: windows open, close, focus
/// and render to images on request; nothing reaches a display. `log` lists every operation
/// (`open main`, `focus equalizer`, `close equalizer`, `zoom main`, `drag main`, ...).
@MainActor
public final class HeadlessWindowServer: WindowRunner {
    public let scale: Double
    /// The main display, in points.
    public var screen: Rect
    public private(set) var windows: [HeadlessWindow] = []
    public private(set) var keyWindow: HeadlessWindow?
    public private(set) var log: [String] = []
    /// False so rendered windows are opaque pictures; a check of glass windows turns it on.
    public var blursBehindWindows = false

    public init(scale: Double = 1, screen: Rect = Rect(x: 0, y: 0, width: 1920, height: 1080)) {
        self.scale = scale > 0 ? scale : 1
        self.screen = screen
    }

    public func window(id: String) -> HeadlessWindow? { windows.first { $0.id == id } }

    func record(_ s: String) { log.append(s) }

    public func openWindow(options: WindowOptions, handlers: WindowHandlers) throws -> any WindowSession {
        let size = Size(width: Double(options.width), height: Double(options.height))
        var origin = Point(x: screen.origin.x + (screen.size.width - size.width) / 2,
                           y: screen.origin.y + (screen.size.height - size.height) / 2)
        if let o = options.origin, !screen.intersection(Rect(origin: o, size: size)).isEmpty { origin = o }
        let w = HeadlessWindow(options: options, handlers: handlers, frame: Rect(origin: origin, size: size), server: self)
        windows.append(w)
        record("open \(options.id)")
        handlers.onEvent(.resized(size: size, scale: scale))
        makeKey(w)
        return w
    }

    func makeKey(_ w: HeadlessWindow) {
        guard !w.isClosed else { return }
        record("focus \(w.id)")
        guard keyWindow !== w else { return }
        keyWindow?.handlers.onEvent(.focusChanged(false))
        keyWindow = w
        w.handlers.onEvent(.focusChanged(true))
    }

    func closed(_ w: HeadlessWindow) {
        windows.removeAll { $0 === w }
        if keyWindow === w {
            keyWindow = nil
            if let next = windows.last { makeKey(next) }
        }
    }

    /// Single-window form: opens, renders one frame and closes.
    public func runWindow(
        options: WindowOptions,
        onEvent: @escaping @MainActor (WindowEvent) -> Void,
        renderFrame: @escaping @MainActor () -> FrameBuffer,
        needsAnimation: @escaping @MainActor () -> Bool
    ) throws {
        let w = try openWindow(options: options, handlers: WindowHandlers(onEvent: onEvent, renderFrame: renderFrame, needsAnimation: needsAnimation))
        (w as? HeadlessWindow)?.render()
        w.close()
    }
}

// MARK: - Audio Output Discovery

/// Audio output sharing mode requested from the OS audio backend.
public enum AudioOutputMode: String, CaseIterable, Equatable, Hashable, Sendable {
    case shared
    case exclusive
}

/// Static capabilities of an audio output endpoint.
public struct AudioDeviceInfo: Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var isDefault: Bool
    public var sampleRates: [Double]
    public var channelCount: Int

    public init(
        id: String,
        name: String,
        isDefault: Bool = false,
        sampleRates: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000],
        channelCount: Int = 2
    ) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.sampleRates = sampleRates
        self.channelCount = max(1, channelCount)
    }
}

/// Fills `frameCount` interleaved frames of `channelCount` channels (64-bit float, -1...1).
/// Runs on the real-time audio thread: no allocation, locks or I/O.
/// `GaplessPlaybackEngine.outputRenderer` is one.
public typealias AudioRenderCallback = @Sendable (
    _ samples: UnsafeMutableBufferPointer<Double>, _ frameCount: Int, _ channelCount: Int
) -> Void

/// What an output stream asks the device for. `maxFrames` is the most frames one render
/// callback is asked for; larger device buffers are rendered in several calls.
public struct AudioStreamFormat: Equatable, Hashable, Sendable {
    public var sampleRate: Double
    public var channelCount: Int
    public var maxFrames: Int
    /// The device is switched to `sampleRate` and to a format that holds `sourceBits`, and stays
    /// shared: other apps are heard and the system's volume works (macOS; elsewhere the OS decides).
    public var matchesDevice: Bool
    /// As `matchesDevice`, and only this stream reaches the device (WASAPI exclusive mode, CoreAudio
    /// hog mode): other apps are silent. When the device refuses, the stream opens shared and its
    /// `path` says so.
    public var exclusive: Bool
    /// Significant bits of the integer source (16, 24, 32), so the device format keeps them all;
    /// 0 when unknown or not integer.
    public var sourceBits: Int

    public init(sampleRate: Double, channelCount: Int = 2, maxFrames: Int = 1024, matchesDevice: Bool = false, exclusive: Bool = false, sourceBits: Int = 0) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.maxFrames = maxFrames
        self.matchesDevice = matchesDevice
        self.exclusive = exclusive
        self.sourceBits = sourceBits
    }
}

/// What an open stream's samples go through on the way to the device, as the OS backend set
/// it up: the base of an honest "bit-perfect" label.
public struct AudioOutputPath: Equatable, Hashable, Sendable {
    /// The rate the device itself runs at.
    public var deviceRate: Double
    /// How the samples are handed to the device (or to the OS mixer, when shared).
    public var encoding: AudioSampleEncoding
    /// Only this stream reaches the device: no OS mixer, effects or volume in between.
    public var exclusive: Bool
    /// Shared, but nothing else plays there now, and the OS mixer hands a lone stream on as it is (macOS).
    public var isAlone: Bool
    /// The OS converts the stream's rate to the device's.
    public var systemResamples: Bool
    /// Why exclusive output was asked for and not given (empty otherwise), for the user.
    public var refusal: String

    public init(deviceRate: Double, encoding: AudioSampleEncoding = .float32, exclusive: Bool = false, isAlone: Bool = false,
                systemResamples: Bool = false, refusal: String = "") {
        self.deviceRate = deviceRate
        self.encoding = encoding
        self.exclusive = exclusive
        self.isAlone = isAlone
        self.systemResamples = systemResamples
        self.refusal = refusal
    }

    /// A source at `rate` with `bits` significant integer bits reaches the device bit for bit
    /// through this path, provided the stream's own samples are the source's.
    public func isBitPerfect(rate: Double, bits: Int) -> Bool {
        (exclusive || isAlone) && !systemResamples && deviceRate == rate && encoding.holds(bits: bits > 0 ? bits : 24)
    }
}

/// An audio output failure, saying how to fix it.
public struct AudioOutputError: Error, Equatable, CustomStringConvertible, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Turns a 64-bit render callback into the 32-bit float interleaved samples devices take.
/// Owns a pre-allocated scratch buffer; `render(into:frameCount:)` is real-time safe.
/// Every OS backend calls it from its device callback, so the conversion is shared.
public final class AudioRenderBridge: @unchecked Sendable {
    public let channelCount: Int
    public let maxFrames: Int
    private let scratch: UnsafeMutableBufferPointer<Double>
    private let callback: AudioRenderCallback

    public init(format: AudioStreamFormat, render: @escaping AudioRenderCallback) {
        channelCount = max(1, format.channelCount)
        maxFrames = max(1, format.maxFrames)
        scratch = .allocate(capacity: channelCount * maxFrames)
        scratch.initialize(repeating: 0)
        callback = render
    }

    deinit { scratch.deallocate() }

    /// Writes `frameCount` interleaved 64-bit frames straight to `output` (no 32-bit step),
    /// calling the render callback in chunks of at most `maxFrames`. Real-time safe.
    public func render(doubles output: UnsafeMutablePointer<Double>, frameCount: Int) {
        var done = 0
        while done < frameCount {
            let n = min(maxFrames, frameCount - done)
            callback(UnsafeMutableBufferPointer(start: output + done * channelCount, count: n * channelCount), n, channelCount)
            done += n
        }
    }

    /// Writes `frameCount` interleaved frames to `output`, calling the render callback
    /// in chunks of at most `maxFrames`.
    public func render(into output: UnsafeMutablePointer<Float>, frameCount: Int) {
        var done = 0
        while done < frameCount {
            let n = min(maxFrames, frameCount - done)
            let count = n * channelCount
            let chunk = UnsafeMutableBufferPointer(rebasing: scratch[0..<count])
            callback(chunk, n, channelCount)
            let dst = output + done * channelCount
            for i in 0..<count { dst[i] = Float(chunk[i]) }
            done += n
        }
    }
}

/// An open output stream. Created stopped; `start()` begins pulling from the render callback.
public protocol AudioOutputStream: AnyObject, Sendable {
    var format: AudioStreamFormat { get }
    /// What the samples go through to reach the device.
    var path: AudioOutputPath { get }
    func start() throws(AudioOutputError)
    func stop()
}

extension AudioOutputStream {
    /// Backends that cannot tell: float32 through the OS mixer at the stream's rate.
    public var path: AudioOutputPath { AudioOutputPath(deviceRate: format.sampleRate) }
}

/// Platform audio-output interface: device enumeration and real-time output streams.
public protocol AudioOutputBackend: Sendable {
    func listDevices() -> [AudioDeviceInfo]
    func defaultDevice() -> AudioDeviceInfo?
    /// Called on the main actor (backends hop there from their OS notification
    /// thread) when the default output or the device list changes, e.g.
    /// headphones plugged in or a DAC switched off; nil stops listening.
    @MainActor func setDeviceChangeHandler(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?)
    /// Opens a stream on `device` (the default device when nil) that pulls from `render`.
    func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> any AudioOutputStream
}

extension AudioOutputBackend {
    /// Backends without device notifications never call the handler.
    @MainActor public func setDeviceChangeHandler(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) {}

    public func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> any AudioOutputStream {
        throw AudioOutputError("\(Self.self) cannot open output streams yet; use HeadlessAudioOutputBackend or a backend with streams.")
    }

    /// Checks a requested format; backends call this before opening a device.
    public func validate(_ format: AudioStreamFormat) throws(AudioOutputError) {
        guard format.sampleRate >= 8_000, format.sampleRate <= 768_000 else {
            throw AudioOutputError("sample rate \(format.sampleRate) is outside 8000...768000 Hz; pass the track or device rate")
        }
        guard format.channelCount >= 1, format.channelCount <= 32 else {
            throw AudioOutputError("channel count \(format.channelCount) is outside 1...32")
        }
        guard format.maxFrames >= 1 else {
            throw AudioOutputError("maxFrames \(format.maxFrames) must be at least 1; use the engine's maxCallbackFrames")
        }
    }
}

/// Headless output stream: nothing plays; `pull(frameCount:)` renders what a device would get.
public final class HeadlessAudioOutputStream: AudioOutputStream, @unchecked Sendable {
    public let format: AudioStreamFormat
    public let bridge: AudioRenderBridge
    private let running = Atomic<Bool>(false)

    public init(format: AudioStreamFormat, render: @escaping AudioRenderCallback) {
        self.format = format
        bridge = AudioRenderBridge(format: format, render: render)
    }

    /// The null device takes any rate and format, and an exclusive stream gets it alone.
    public var path: AudioOutputPath {
        AudioOutputPath(deviceRate: format.sampleRate, encoding: format.exclusive ? .int32(validBits: 32) : .float32, exclusive: format.exclusive)
    }

    public var isRunning: Bool { running.load(ordering: .acquiring) }
    public func start() throws(AudioOutputError) { running.store(true, ordering: .releasing) }
    public func stop() { running.store(false, ordering: .releasing) }

    /// Renders `frameCount` frames into `output` as a device callback would; silence while stopped.
    public func pull(into output: UnsafeMutablePointer<Float>, frameCount: Int) {
        if isRunning {
            bridge.render(into: output, frameCount: frameCount)
        } else {
            output.update(repeating: 0, count: frameCount * bridge.channelCount)
        }
    }
}

/// Deterministic headless audio output backend for tests and offline rendering.
/// `simulateDefaultOutputChange(to:)` stands in for the OS switching outputs.
public struct HeadlessAudioOutputBackend: AudioOutputBackend {
    private struct State {
        var devices: [AudioDeviceInfo]
        var handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?
    }
    // Mutex is ~Copyable; the struct shares one box so copies see the same devices.
    private final class Box: Sendable {
        let state: Mutex<State>
        init(_ s: State) { state = Mutex(s) }
    }
    private let box: Box

    public init(devices: [AudioDeviceInfo]? = nil) {
        box = Box(State(devices: devices ?? [
            AudioDeviceInfo(
                id: "headless-default",
                name: "Polymer Null Output (64-bit)",
                isDefault: true,
                sampleRates: [44_100, 48_000, 88_200, 96_000, 176_400, 192_000],
                channelCount: 2
            ),
        ]))
    }

    public var devices: [AudioDeviceInfo] { box.state.withLock { $0.devices } }

    public func listDevices() -> [AudioDeviceInfo] {
        devices
    }

    public func defaultDevice() -> AudioDeviceInfo? {
        let devices = devices
        return devices.first(where: \.isDefault) ?? devices.first
    }

    @MainActor public func setDeviceChangeHandler(_ handler: (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) {
        box.state.withLock { $0.handler = handler }
    }

    /// Makes the device with `id` the default and reports it, as the OS would.
    @MainActor public func simulateDefaultOutputChange(to id: String) {
        let (device, handler) = box.state.withLock { s -> (AudioDeviceInfo?, (@MainActor @Sendable (AudioDeviceEvent) -> Void)?) in
            for i in s.devices.indices { s.devices[i].isDefault = s.devices[i].id == id }
            return (s.devices.first { $0.isDefault }, s.handler)
        }
        handler?(.defaultOutputChanged(deviceID: device?.id))
    }

    public func openStream(
        device: AudioDeviceInfo?, format: AudioStreamFormat, render: @escaping AudioRenderCallback
    ) throws(AudioOutputError) -> any AudioOutputStream {
        try validate(format)
        if let device, !devices.contains(where: { $0.id == device.id }) {
            throw AudioOutputError("no headless device \"\(device.id)\"; pick one from listDevices()")
        }
        return HeadlessAudioOutputStream(format: format, render: render)
    }
}

// MARK: - Platform Desktop Registry

/// Thread-safe holder for desktop-level platform services installed alongside `Platform`.
public enum PlatformDesktop {
    private struct Storage: Sendable {
        var windowRunner: (any WindowRunner)?
        var clipboard: any Clipboard = InMemoryClipboard()
        var audioOutput: any AudioOutputBackend = HeadlessAudioOutputBackend()
    }

    private static let storage = Mutex(Storage())

    public static var windowRunner: (any WindowRunner)? {
        storage.withLock { $0.windowRunner }
    }

    public static var clipboard: any Clipboard {
        storage.withLock { $0.clipboard }
    }

    public static var audioOutput: any AudioOutputBackend {
        storage.withLock { $0.audioOutput }
    }

    public static func install(
        windowRunner: (any WindowRunner)? = nil,
        clipboard: (any Clipboard)? = nil,
        audioOutput: (any AudioOutputBackend)? = nil
    ) {
        storage.withLock { s in
            if let windowRunner { s.windowRunner = windowRunner }
            if let clipboard { s.clipboard = clipboard }
            if let audioOutput { s.audioOutput = audioOutput }
        }
    }
}

extension Platform {
    public static var windowRunner: (any WindowRunner)? {
        PlatformDesktop.windowRunner
    }

    public static var clipboard: any Clipboard {
        PlatformDesktop.clipboard
    }

    public static var audioOutput: any AudioOutputBackend {
        PlatformDesktop.audioOutput
    }

    /// Installs desktop backends (window runner, clipboard, audio output).
    /// Passing `nil` leaves the current or default headless service in place.
    public static func installDesktop(
        windowRunner: (any WindowRunner)? = nil,
        clipboard: (any Clipboard)? = nil,
        audioOutput: (any AudioOutputBackend)? = nil
    ) {
        PlatformDesktop.install(
            windowRunner: windowRunner,
            clipboard: clipboard,
            audioOutput: audioOutput
        )
    }
}
