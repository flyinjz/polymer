// macOS desktop backend: native AppKit NSWindow + NSPasteboard. Frames are presented by
// `MacSurfacePresenter` (MacPresent.swift: display link + IOSurface layer contents, status
// there) or, with POLYMER_PRESENT=legacy, by the old Timer + CGImage path kept below.
#if os(macOS)
import AppKit
import CoreGraphics
import PolymerBase
import PolymerPlatform

// MARK: - macOS Clipboard

public struct MacClipboard: Clipboard {
    public init() {}

    public func getString() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    public func setString(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public func setSecret(_ text: String) {
        setString(text)
        NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }
}

// MARK: - macOS Native Window Runner

public struct MacWindowRunner: WindowRunner {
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

    @MainActor
    /// Borderless windows cannot become key/main by default on macOS; this keeps them
    /// interactive: every corner style but `.system` is borderless, its corners cut here.
    private final class MacPolymerWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    public var blursBehindWindows: Bool { !MacPresentMode.legacy }

    public func openWindow(options: WindowOptions, handlers: WindowHandlers) throws -> any WindowSession {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        var styleMask: NSWindow.StyleMask = options.cornerStyle != .system
            ? [.borderless, .closable, .miniaturizable]
            : [.titled, .closable, .miniaturizable]
        if options.resizable {
            styleMask.insert(.resizable)
        }
        if options.darkGlass || options.titleBarHidden {
            styleMask.insert(.fullSizeContentView)
        }

        let contentRect = NSRect(x: 0, y: 0, width: options.width, height: options.height)
        let window = MacPolymerWindow(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = options.title
        window.minSize = NSSize(width: options.minWidth, height: options.minHeight)
        window.acceptsMouseMovedEvents = true
        if options.resizable { window.collectionBehavior.insert(.fullScreenPrimary) }
        if options.floating { window.level = .floating }
        if options.titleBarHidden {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        if options.windowButtonsHidden {
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(b)?.isHidden = true
            }
        }
        if let origin = options.origin {
            let frame = window.frameRect(forContentRect: MacWindowGeometry.contentRect(
                Rect(origin: origin, size: Size(width: Double(options.width), height: Double(options.height)))))
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
                window.setFrame(frame, display: false)
            } else {
                window.center()
            }
        } else {
            window.center()
        }

        if options.darkGlass {
            window.appearance = NSAppearance(named: .darkAqua)
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 0.96)
        }

        let hostView = MacPolymerView(frame: contentRect, handlers: handlers)
        hostView.currentCornerStyle = options.cornerStyle
        hostView.windowButtonsHidden = options.windowButtonsHidden
        hostView.titleBarHidden = options.titleBarHidden
        hostView.isResizableWindow = options.resizable
        let delegate = MacWindowDelegate(hostView: hostView)
        hostView.delegate = delegate
        window.delegate = delegate
        window.contentView = hostView
        hostView.cutCorners()
        window.makeFirstResponder(hostView)
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        MacWindowGeometry.open.append(hostView)

        let bounds = hostView.bounds
        handlers.onEvent(.resized(size: Size(width: Double(bounds.width), height: Double(bounds.height)), scale: Double(window.backingScaleFactor)))
        hostView.startPresenting()
        return hostView
    }

    /// Runs the AppKit event loop until the last Polymer window closes.
    @MainActor
    public func runEventLoop() throws {
        guard !MacWindowGeometry.open.isEmpty else { return }
        NSApplication.shared.run()
    }
}

/// Converts between Polymer window frames (points, top-left of the main display, y down)
/// and AppKit screen rects (bottom-left of the main display, y up), and tracks open windows.
@MainActor
enum MacWindowGeometry {
    static var open: [MacPolymerView] = []

    static var mainScreenHeight: Double { Double(NSScreen.screens.first?.frame.height ?? 0) }

    static func contentRect(_ r: Rect) -> NSRect {
        flip(r, mainHeight: mainScreenHeight)
    }

    static func polymerRect(_ r: NSRect) -> Rect {
        let f = flip(Rect(x: Double(r.minX), y: Double(r.minY), width: Double(r.width), height: Double(r.height)), mainHeight: mainScreenHeight)
        return Rect(x: Double(f.minX), y: Double(f.minY), width: Double(f.width), height: Double(f.height))
    }

    /// Flipping is its own inverse: y' = H - (y + h).
    nonisolated static func flip(_ r: Rect, mainHeight: Double) -> NSRect {
        NSRect(x: r.minX, y: mainHeight - (r.minY + r.height), width: r.width, height: r.height)
    }
}

@MainActor
private final class MacWindowDelegate: NSObject, NSWindowDelegate {
    // Weak: the view owns this delegate, and AppKit can still send it notifications
    // (resign key, backing changes) after the view is gone; unowned would crash there.
    private weak var hostView: MacPolymerView?

    init(hostView: MacPolymerView) {
        self.hostView = hostView
    }

    func windowDidResize(_ notification: Notification) {
        hostView?.emitResize()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        hostView?.emitResize()
    }

    func windowDidEnterFullScreen(_ notification: Notification) { hostView?.cutCorners() }
    func windowDidExitFullScreen(_ notification: Notification) { hostView?.cutCorners() }

    func windowDidEndLiveResize(_ notification: Notification) {
        hostView?.cutCorners()
        hostView?.emitFrameChanged()
    }

    func windowDidMove(_ notification: Notification) {
        hostView?.emitFrameChanged()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        hostView?.emit(.focusChanged(true))
    }

    func windowDidResignKey(_ notification: Notification) {
        hostView?.emit(.focusChanged(false))
    }

    func windowWillClose(_ notification: Notification) {
        guard let hostView else { return }
        hostView.shutdown()
        MacWindowGeometry.open.removeAll { $0 === hostView }
        if MacWindowGeometry.open.isEmpty {
            let app = NSApplication.shared
            app.stop(nil)
            // stop() only takes effect after the next event; post one so run() returns now.
            if let wake = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
            ) {
                app.postEvent(wake, atStart: false)
            }
        }
    }
}

/// What is behind the window, blurred by the OS, in the window's shape. Takes no clicks.
final class MacBehindWindowBlur: NSVisualEffectView {
    private var radius = -1.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func cut(_ r: Double) {
        guard r != radius else { return }
        radius = r
        guard r > 0 else { maskImage = nil; return }
        let side = 2 * r + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        maskImage = image
    }
}

@MainActor
final class MacPolymerView: NSView, WindowSession {
    private let onEvent: @MainActor (WindowEvent) -> Void
    private let renderFrame: @MainActor () -> FrameBuffer
    private let needsAnimation: @MainActor () -> Bool
    private let renderGPU: (@MainActor (Int, Int, Double) -> Bool)?
    var currentCornerStyle: WindowCornerStyle = .system
    var windowButtonsHidden = false
    var titleBarHidden = false
    var isResizableWindow = true
    private var preZoomFrame: NSRect?
    /// Kept here: `NSWindow.delegate` is weak.
    fileprivate var delegate: MacWindowDelegate?
    private var modifiers: WindowModifiers = []
    /// Set by `beginDrag`: AppKit took the mouse-up, so `mouseDown` sends it.
    private var dragTookMouseUp = false

    private var animationTimer: Timer?
    private var lastTickTimestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var closedDispatched = false
    /// Frames are sRGB; made once rather than per draw.
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// Legacy path: the last rendered frame, drawn from in `draw(_:)`; nil when it must be rendered again.
    private var frameBuffer: FrameBuffer?
    private var renderScheduled = false

    // Display-link path (nil presenter: legacy). One frame per vsync at most, only when
    // something changed or an animation runs; the link pauses when idle.
    private let presenter: MacSurfacePresenter? = MacPresentMode.legacy ? nil : MacSurfacePresenter()
    private let metalLayer: CAMetalLayer?
    private var displayLink: CADisplayLink?
    private var frameDirty = false
    private var pendingResize = false
    /// The previous animated frame's target time; 0 when the last frame did not animate.
    private var lastTargetTime: CFTimeInterval = 0
    private let stats: MacPresentStats? = MacPresentMode.stats ? MacPresentStats() : nil

    var title: String {
        get { window?.title ?? "" }
        set { window?.title = newValue }
    }

    var cursor: CursorShape = .arrow {
        didSet { applyCursor() }
    }

    private func applyCursor() {
        switch cursor {
        case .arrow: NSCursor.arrow.set()
        case .iBeam: NSCursor.iBeam.set()
        case .pointingHand: NSCursor.pointingHand.set()
        case .resizeLeftRight: NSCursor.resizeLeftRight.set()
        case .resizeUpDown: NSCursor.resizeUpDown.set()
        case .openHand: NSCursor.openHand.set()
        case .closedHand: NSCursor.closedHand.set()
        }
    }

    /// AppKit asks when the pointer comes in or the window becomes key; without an answer it
    /// puts the arrow back.
    override func cursorUpdate(with event: NSEvent) { applyCursor() }

    init(frame: NSRect, handlers: WindowHandlers) {
        self.onEvent = handlers.onEvent
        self.renderFrame = handlers.renderFrame
        self.needsAnimation = handlers.needsAnimation
        self.renderGPU = handlers.renderGPU
        self.metalLayer = (handlers.renderGPU != nil && !MacPresentMode.legacy) ? CAMetalLayer() : nil
        super.init(frame: frame)
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
        registerForDraggedTypes([.fileURL])
        if let presenter {
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            layer?.addSublayer(presenter.layer)
            presenter.layer.frame = bounds
            if let metalLayer {
                metalLayer.isHidden = true
                metalLayer.frame = bounds
                layer?.addSublayer(metalLayer)
            }
        }
    }

    var nativeSurfaceHandle: WindowSurfaceHandle? {
        guard let metalLayer else { return nil }
        return WindowSurfaceHandle(Unmanaged.passUnretained(metalLayer).toOpaque())
    }

    var cornerStyle: WindowCornerStyle { currentCornerStyle }

    func setCornerStyle(_ style: WindowCornerStyle) {
        guard style != currentCornerStyle, let window else { return }
        currentCornerStyle = style
        // Only to or from the OS's own frame does the window itself change.
        guard (style == .system) != window.styleMask.contains(.titled) else { cutCorners(); return }
        var mask: NSWindow.StyleMask = style != .system
            ? [.borderless, .closable, .miniaturizable]
            : [.titled, .closable, .miniaturizable]
        if isResizableWindow { mask.insert(.resizable) }
        if titleBarHidden || !window.isOpaque { mask.insert(.fullSizeContentView) }
        let savedFrame = window.frame
        window.styleMask = mask
        if style == .system {
            if titleBarHidden {
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
            }
            if windowButtonsHidden {
                for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    window.standardWindowButton(b)?.isHidden = true
                }
            }
        }
        window.setFrame(savedFrame, display: true)
        cutCorners()
        window.makeKeyAndOrderFront(nil)
    }

    /// The blurred desktop under a glass window (`setBlurBehind`).
    private var glass: MacBehindWindowBlur?

    func setBlurBehind(_ blur: WindowBlur?) {
        guard let blur, presenter != nil else {
            glass?.removeFromSuperview()
            glass = nil
            cutCorners()
            return
        }
        let view = glass ?? MacBehindWindowBlur(frame: bounds)
        view.appearance = NSAppearance(named: blur == .dark ? .darkAqua : .aqua)
        if glass == nil {
            glass = view
            addSubview(view)
            // The frames are layers beside the view's: keep them over it.
            presenter?.layer.zPosition = 1
            metalLayer?.zPosition = 1
            metalLayer?.isOpaque = false
        }
        cutCorners()
    }

    /// Rounds what the window shows to its corner style. The window is clear outside it, so the
    /// shadow follows. Square in full screen; the OS's own frame cuts its own corners.
    func cutCorners() {
        guard let window else { return }
        let r = isFullScreen ? 0 : currentCornerStyle.radius
        for l in [presenter?.layer, metalLayer].compactMap({ $0 }) where l.cornerRadius != r {
            l.cornerRadius = r
            l.masksToBounds = r > 0
        }
        if r > 0 { metalLayer?.isOpaque = false }
        glass?.cut(r)
        if currentCornerStyle != .system {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
        }
        window.invalidateShadow()
    }

    override var wantsUpdateLayer: Bool { presenter != nil }
    /// The presenter sets the layer's contents; AppKit never asks the view to draw.
    override func updateLayer() {}

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let presenter else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        presenter.layer.frame = bounds
        metalLayer?.frame = bounds
        CATransaction.commit()
        glass?.frame = bounds
    }

    /// Starts showing frames once the view is in its window.
    func startPresenting() {
        guard presenter != nil else {
            needsDisplay = true
            syncAnimationTimer()
            return
        }
        let link = displayLink(target: self, selector: #selector(frameTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        markDirty()
    }

    /// Something changed: draw at the next vsync.
    private func markDirty() {
        frameDirty = true
        displayLink?.isPaused = false
    }

    /// One display frame: apply the latest size, advance animations by the frame clock,
    /// render and present if anything changed, pause when there is nothing to do.
    @objc private func frameTick(_ link: CADisplayLink) {
        if pendingResize {
            pendingResize = false
            onEvent(.resized(size: Size(width: Double(bounds.width), height: Double(bounds.height)),
                             scale: Double(window?.backingScaleFactor ?? 1)))
            frameDirty = true
        }
        if needsAnimation() {
            // Time between the frames' display times (vsync-aligned); the first frame of an
            // animation advances one frame interval.
            let dt = lastTargetTime > 0 ? link.targetTimestamp - lastTargetTime : link.targetTimestamp - link.timestamp
            lastTargetTime = link.targetTimestamp
            onEvent(.tick(dt: min(max(dt, 1e-4), 0.1)))
            frameDirty = true
        } else {
            lastTargetTime = 0
        }
        guard frameDirty, let presenter else {
            link.isPaused = true
            return
        }
        frameDirty = false
        let t0 = CACurrentMediaTime()
        if let renderGPU, let metalLayer {
            let scale = Double(window?.backingScaleFactor ?? 1)
            let pw = Int((Double(bounds.width) * scale).rounded())
            let ph = Int((Double(bounds.height) * scale).rounded())
            if pw > 0, ph > 0, renderGPU(pw, ph, scale) {
                if !presenter.layer.isHidden { presenter.layer.isHidden = true }
                if metalLayer.isHidden { metalLayer.isHidden = false }
                stats?.record(render: CACurrentMediaTime() - t0, copy: 0, bytes: 0, presented: true)
                return
            }
            if !metalLayer.isHidden { metalLayer.isHidden = true }
            if presenter.layer.isHidden { presenter.layer.isHidden = false }
        }
        let fb = renderFrame()
        let t1 = CACurrentMediaTime()
        let presented = presenter.present(fb, scale: fb.width > 0 && bounds.width > 0 ? Double(fb.width) / Double(bounds.width) : 1)
        stats?.record(render: t1 - t0, copy: CACurrentMediaTime() - t1, bytes: presented ? presenter.lastBytesCopied : 0, presented: presented)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MacPolymerView does not support nib decoding")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// A window that draws its own close, minimise and zoom buttons takes the click that brings it
    /// forward, as the system buttons do: otherwise the first press on them only activates it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { windowButtonsHidden }

    func requestRedraw() {
        if presenter != nil { markDirty() } else { scheduleRender() }
    }

    /// Renders once after the events already queued are handled, then marks only
    /// the pixels that changed for display (nothing when nothing changed).
    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.renderNow() }
        }
    }

    private func renderNow() {
        renderScheduled = false
        let old = frameBuffer
        let t0 = CACurrentMediaTime()
        let fb = renderFrame()
        stats?.record(render: CACurrentMediaTime() - t0, copy: 0, bytes: 0, presented: true)
        frameBuffer = fb
        guard let old, old.width == fb.width, old.height == fb.height, let damage = fb.damage else {
            needsDisplay = true
            return
        }
        let s = pixelScale(fb)
        for r in damage {
            setNeedsDisplay(NSRect(x: Double(r.x) / s, y: Double(r.y) / s, width: Double(r.width) / s, height: Double(r.height) / s))
        }
    }

    private func pixelScale(_ fb: FrameBuffer) -> Double {
        bounds.width > 0 ? Double(fb.width) / Double(bounds.width) : 1
    }

    func close() {
        window?.close()
    }

    var windowFrame: Rect {
        guard let window else { return .zero }
        return MacWindowGeometry.polymerRect(window.contentRect(forFrameRect: window.frame))
    }

    func setWindowFrame(_ frame: Rect) {
        guard let window else { return }
        window.setFrame(window.frameRect(forContentRect: MacWindowGeometry.contentRect(frame)), display: true)
    }

    func minimize() { window?.miniaturize(nil) }
    func zoom() {
        guard let window else { return }
        if window.styleMask.contains(.titled) {
            window.zoom(nil)
            return
        }
        // Borderless (.square) windows ignore NSWindow.zoom(_:); toggle visibleFrame manually.
        guard let visible = window.screen?.visibleFrame else { return }
        if let saved = preZoomFrame, abs(window.frame.width - visible.width) < 4, abs(window.frame.height - visible.height) < 4 {
            preZoomFrame = nil
            window.setFrame(saved, display: true, animate: true)
        } else {
            preZoomFrame = window.frame
            window.setFrame(visible, display: true, animate: true)
        }
    }
    func toggleFullScreen() { window?.toggleFullScreen(nil) }
    var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) ?? false }
    func setFloating(_ floating: Bool) { window?.level = floating ? .floating : .normal }
    var isFloating: Bool { window?.level == .floating }

    func focus() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func beginDrag() {
        guard let window, let event = NSApplication.shared.currentEvent, event.type == .leftMouseDown else { return }
        window.performDrag(with: event)
        dragTookMouseUp = true
    }

    func emit(_ event: WindowEvent) {
        dispatchAndRefresh(event)
    }

    func emitFrameChanged() {
        guard window != nil else { return }
        onEvent(.frameChanged(windowFrame))
    }

    private func syncModifiers(_ flags: NSEvent.ModifierFlags) {
        var m: WindowModifiers = []
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.command) { m.insert(.command) }
        guard m != modifiers else { return }
        modifiers = m
        onEvent(.modifiersChanged(m))
    }

    override func flagsChanged(with event: NSEvent) {
        syncModifiers(event.modifierFlags)
        requestRedraw()
    }

    func emitResize() {
        if presenter != nil {
            // Coalesced: the next frame lays out at the latest size, once.
            pendingResize = true
            markDirty()
            return
        }
        let scale = Double(window?.backingScaleFactor ?? 1.0)
        onEvent(.resized(size: Size(width: Double(bounds.width), height: Double(bounds.height)), scale: scale))
        frameBuffer = nil
        needsDisplay = true
        syncAnimationTimer()
    }

    func syncAnimationTimer() {
        let want = needsAnimation()
        if presenter != nil {
            if want { displayLink?.isPaused = false }
            return
        }
        if want && animationTimer == nil {
            lastTickTimestamp = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                // Added to the main run loop, so this fires on the main thread; hop there
                // rather than trap if that ever changes.
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.handleTick() }
                } else {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleTick() } }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        } else if !want, let timer = animationTimer {
            timer.invalidate()
            animationTimer = nil
        }
    }

    private func handleTick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(max(now - lastTickTimestamp, 1e-4), 0.1)
        lastTickTimestamp = now
        onEvent(.tick(dt: dt))
        scheduleRender()
        syncAnimationTimer()
    }

    func shutdown() {
        animationTimer?.invalidate()
        animationTimer = nil
        displayLink?.invalidate()
        displayLink = nil
        if !closedDispatched {
            closedDispatched = true
            onEvent(.closed)
        }
    }

    /// Copies only the dirty pixels of the last frame into a small image and draws that.
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if frameBuffer == nil { renderNow() }
        guard let fb = frameBuffer, !fb.isEmpty else { return }
        let s = pixelScale(fb)
        let x0 = max(0, Int((Double(dirtyRect.minX) * s).rounded(.down))), y0 = max(0, Int((Double(dirtyRect.minY) * s).rounded(.down)))
        let x1 = min(fb.width, Int((Double(dirtyRect.maxX) * s).rounded(.up))), y1 = min(fb.height, Int((Double(dirtyRect.maxY) * s).rounded(.up)))
        guard x0 < x1, y0 < y1 else { return }
        let w = x1 - x0, h = y1 - y0
        guard fb.pixels.count >= fb.width * fb.height * 4 else { return }
        // CoreGraphics composites premultiplied alpha natively; straight alpha makes it
        // convert (and log) on every draw. Premultiply while copying the dirty rows.
        var data = Data(count: w * h * 4)
        data.withUnsafeMutableBytes { dstRaw in
            fb.pixels.withUnsafeBytes { srcRaw in
                let dst = dstRaw.bindMemory(to: UInt8.self), src = srcRaw.bindMemory(to: UInt8.self)
                for row in 0..<h {
                    var s = ((y0 + row) * fb.width + x0) * 4, d = row * w * 4
                    for _ in 0..<w {
                        let a = UInt32(src[s + 3])
                        if a == 255 {
                            dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]
                        } else {
                            dst[d] = UInt8((UInt32(src[s]) * a + 127) / 255)
                            dst[d + 1] = UInt8((UInt32(src[s + 1]) * a + 127) / 255)
                            dst[d + 2] = UInt8((UInt32(src[s + 2]) * a + 127) / 255)
                        }
                        dst[d + 3] = UInt8(a)
                        s += 4; d += 4
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue).union(.byteOrder32Big)
        guard let image = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: Self.srgb,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else { return }

        let rect = CGRect(x: Double(x0) / s, y: Double(y0) / s, width: Double(w) / s, height: Double(h) / s)
        ctx.saveGState()
        // Compensate for isFlipped = true so the top-down RGBA rows render upright.
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    private func localPoint(from event: NSEvent) -> Point {
        syncModifiers(event.modifierFlags)
        let p = convert(event.locationInWindow, from: nil)
        return Point(x: Double(p.x), y: Double(p.y))
    }

    private func dispatchAndRefresh(_ event: WindowEvent) {
        onEvent(event)
        requestRedraw()
        syncAnimationTimer()
    }

    // Files dragged in from Finder arrive as one `.filesDropped` event.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        dispatchAndRefresh(.filesDropped(paths: urls.map(\.path), at: Point(x: Double(p.x), y: Double(p.y))))
        return true
    }

    override func mouseMoved(with event: NSEvent) {
        dispatchAndRefresh(.pointerMoved(localPoint(from: event)))
    }

    override func mouseDragged(with event: NSEvent) {
        dispatchAndRefresh(.pointerMoved(localPoint(from: event)))
    }

    override func rightMouseDragged(with event: NSEvent) {
        dispatchAndRefresh(.pointerMoved(localPoint(from: event)))
    }

    override func mouseExited(with event: NSEvent) {
        dispatchAndRefresh(.pointerExited)
    }

    override func mouseDown(with event: NSEvent) {
        let p = localPoint(from: event)
        dragTookMouseUp = false
        dispatchAndRefresh(.pointerDown(p, .left, clickCount: max(1, event.clickCount)))
        if dragTookMouseUp {
            dragTookMouseUp = false
            let now = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? NSPoint(x: p.x, y: p.y)
            dispatchAndRefresh(.pointerUp(Point(x: Double(now.x), y: Double(now.y)), .left))
        }
    }

    override func mouseUp(with event: NSEvent) {
        dispatchAndRefresh(.pointerUp(localPoint(from: event), .left))
    }

    override func rightMouseDown(with event: NSEvent) {
        dispatchAndRefresh(.pointerDown(localPoint(from: event), .right))
    }

    override func rightMouseUp(with event: NSEvent) {
        dispatchAndRefresh(.pointerUp(localPoint(from: event), .right))
    }

    override func otherMouseDown(with event: NSEvent) {
        dispatchAndRefresh(.pointerDown(localPoint(from: event), Self.otherButton(event)))
    }

    override func otherMouseUp(with event: NSEvent) {
        dispatchAndRefresh(.pointerUp(localPoint(from: event), Self.otherButton(event)))
    }

    /// Button 2 is the middle button; 3 and 4 are the side buttons (back, forward).
    private static func otherButton(_ event: NSEvent) -> WindowMouseButton {
        switch event.buttonNumber {
        case 3: .back
        case 4: .forward
        default: .middle
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let mul: Double = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
        dispatchAndRefresh(.scroll(
            at: localPoint(from: event),
            dx: -Double(event.scrollingDeltaX) * mul,
            dy: -Double(event.scrollingDeltaY) * mul
        ))
    }

    override func keyDown(with event: NSEvent) {
        if let keyEvent = Self.translateKeyEvent(event, isDown: true) {
            dispatchAndRefresh(.key(keyEvent))
        }
    }

    override func keyUp(with event: NSEvent) {
        if let keyEvent = Self.translateKeyEvent(event, isDown: false) {
            dispatchAndRefresh(.key(keyEvent))
        }
    }

    private static func translateKeyEvent(_ event: NSEvent, isDown: Bool) -> WindowKeyEvent? {
        let mods = event.modifierFlags
        let keyName: String
        switch event.keyCode {
        case 48: keyName = "tab"
        case 36, 76: keyName = "return"
        case 53: keyName = "escape"
        case 51: keyName = "delete"
        case 117: keyName = "deleteforward"
        case 126: keyName = "up"
        case 125: keyName = "down"
        case 123: keyName = "left"
        case 124: keyName = "right"
        case 115: keyName = "home"
        case 119: keyName = "end"
        case 116: keyName = "pageup"
        case 121: keyName = "pagedown"
        case 49: keyName = "space"
        case 122: keyName = "f1"
        case 120: keyName = "f2"
        case 99: keyName = "f3"
        case 118: keyName = "f4"
        case 96: keyName = "f5"
        case 97: keyName = "f6"
        case 98: keyName = "f7"
        case 100: keyName = "f8"
        case 101: keyName = "f9"
        case 109: keyName = "f10"
        case 103: keyName = "f11"
        case 111: keyName = "f12"
        default:
            // Dead keys give an empty string (composition needs NSTextInputClient). Other
            // function keys are private-use characters (U+F700–U+F8FF) with no name: dropped.
            guard let raw = event.charactersIgnoringModifiers, raw.count == 1,
                  let scalar = raw.unicodeScalars.first,
                  !(0xF700...0xF8FF).contains(scalar.value) else { return nil }
            // lowercased() can turn one character into several ("İ" → "i̇"): keep one.
            let lower = raw.lowercased()
            keyName = lower.count == 1 ? lower : raw
        }
        return WindowKeyEvent(
            key: keyName,
            characters: event.characters ?? "",
            shift: mods.contains(.shift),
            control: mods.contains(.control),
            option: mods.contains(.option),
            command: mods.contains(.command),
            isRepeat: isDown && event.isARepeat,
            isDown: isDown
        )
    }
}
#endif
