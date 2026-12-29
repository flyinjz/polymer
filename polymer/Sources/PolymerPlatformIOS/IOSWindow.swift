// The iOS window: one full-screen UIKit view per scene, drawn through Metal, paced by a
// display link (up to 120 Hz on ProMotion), with touches, safe areas and the lifecycle
// sent to the app as `WindowEvent`s.
//
// Frames: the GPU path (`WindowHandlers.renderGPU`, Metal into the view's `CAMetalLayer`)
// first, as on the Mac; when it declines, the CPU canvas's frame is copied into one of three
// Metal textures (only the damaged rectangles) and blitted to the drawable.
#if os(iOS)
import Metal
import PolymerBase
import PolymerPlatform
import QuartzCore
import UIKit

/// Windows the app opened before UIKit started (`openWindow` runs before `runEventLoop`).
/// The first is the one the scene shows; iOS has one window per scene.
@MainActor enum IOSWindows {
    static var sessions: [IOSWindowSession] = []
}

public struct IOSWindowRunner: WindowRunner {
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
        let session = try openWindow(options: options,
                                     handlers: WindowHandlers(onEvent: onEvent, renderFrame: renderFrame, needsAnimation: needsAnimation))
        onOpen(session)
        try runEventLoop()
    }

    @MainActor
    public func openWindow(options: WindowOptions, handlers: WindowHandlers) throws -> any WindowSession {
        let session = IOSWindowSession(options: options, handlers: handlers)
        IOSWindows.sessions.append(session)
        return session
    }

    /// Hands the process to UIKit; never returns.
    @MainActor
    public func runEventLoop() throws {
        _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(IOSAppDelegate.self))
    }
}

/// One window the app opened. Its view exists once the scene connects.
@MainActor
final class IOSWindowSession: WindowSession {
    let options: WindowOptions
    let handlers: WindowHandlers
    weak var view: IOSPolymerView?

    init(options: WindowOptions, handlers: WindowHandlers) {
        self.options = options
        self.handlers = handlers
    }

    var title: String {
        get { options.title }
        set {}
    }
    /// No pointer on a touch screen.
    var cursor: CursorShape = .arrow
    func requestRedraw() { view?.markDirty() }
    /// iOS apps are not closed by the app.
    func close() {}
    var windowFrame: Rect {
        guard let view else { return .zero }
        return Rect(x: 0, y: 0, width: Double(view.bounds.width), height: Double(view.bounds.height))
    }
    var isFullScreen: Bool { true }
    var nativeSurfaceHandle: WindowSurfaceHandle? {
        guard let view else { return nil }
        return WindowSurfaceHandle(Unmanaged.passUnretained(view.metalLayer).toOpaque())
    }
    /// A field took focus: the keyboard comes up; it let go: the keyboard goes down.
    func setTextInputActive(_ active: Bool) { view?.setKeyboard(active) }
}

@objc(PolymerAppDelegate)
final class IOSAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = IOSSceneDelegate.self
        return config
    }
}

@objc(PolymerSceneDelegate)
final class IOSSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene, let main = IOSWindows.sessions.first else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = IOSPolymerViewController(session: main)
        self.window = window
        window.makeKeyAndVisible()
    }

    func sceneDidBecomeActive(_ scene: UIScene) { IOSWindows.sessions.first?.view?.emit(.focusChanged(true)) }
    func sceneWillResignActive(_ scene: UIScene) { IOSWindows.sessions.first?.view?.emit(.focusChanged(false)) }
}

final class IOSPolymerViewController: UIViewController {
    let session: IOSWindowSession

    init(session: IOSWindowSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("IOSPolymerViewController is made in code") }

    override func loadView() {
        let v = IOSPolymerView(session: session)
        session.view = v
        view = v
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (view as? IOSPolymerView)?.startPresenting()
    }

    /// i2s draws dark; the light themes will need a way to say so.
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { false }
}

final class IOSPolymerView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    private let session: IOSWindowSession
    private var displayLink: CADisplayLink?
    private var frameDirty = true
    private var pendingResize = true
    private var lastTargetTime: CFTimeInterval = 0
    /// The finger being followed; others are ignored (`isMultipleTouchEnabled` is off).
    private var finger: UITouch?
    private lazy var presenter = IOSFramePresenter(layer: metalLayer)
    /// True while a Polymer text field has focus: the view is then first responder and takes the keyboard.
    private var wantsKeyboard = false
    /// How much of the view the on-screen keyboard covers, in points.
    private var keyboardHeight = 0.0
    /// The keyboard frame observer, made the first time a field asks for the keyboard.
    var keyboardObserver: NSObjectProtocol?
    /// What frames cost, logged every couple of seconds while frames are drawn.
    private var stats = IOSFrameStats()

    init(session: IOSWindowSession) {
        self.session = session
        super.init(frame: .zero)
        isOpaque = true
        isMultipleTouchEnabled = false
        backgroundColor = .black
        metalLayer.isOpaque = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("IOSPolymerView is made in code") }

    private var scale: Double { Double(window?.windowScene?.screen.scale ?? traitCollection.displayScale) }

    func emit(_ event: WindowEvent) { session.handlers.onEvent(event) }

    func markDirty() {
        frameDirty = true
        displayLink?.isPaused = false
    }

    func startPresenting() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frameTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        sendSafeArea()
        pendingResize = true
        markDirty()
        if ProcessInfo.processInfo.environment["POLYMER_TOUCH_DEMO"] != nil { IOSTouchDemo(view: self).start() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pendingResize = true
        markDirty()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        sendSafeArea()
        markDirty()
    }

    func sendSafeAreaForKeyboard() { sendSafeArea(); markDirty() }

    private func sendSafeArea() {
        let i = safeAreaInsets
        // The keyboard is part of the bottom inset while it is up, so the dock and a
        // focused field rise above it.
        let bottom = max(Double(i.bottom), keyboardHeight)
        emit(.safeAreaChanged(EdgeInsets(top: Double(i.top), leading: Double(i.left), bottom: bottom, trailing: Double(i.right))))
    }

    /// One display frame: the latest size, animations stepped by the frame clock, then a
    /// render and present when anything changed; the link pauses when idle.
    @objc private func frameTick(_ link: CADisplayLink) {
        let s = scale
        if pendingResize {
            pendingResize = false
            metalLayer.contentsScale = CGFloat(s)
            emit(.resized(size: Size(width: Double(bounds.width), height: Double(bounds.height)), scale: s))
            frameDirty = true
        }
        if session.handlers.needsAnimation() {
            let dt = lastTargetTime > 0 ? link.targetTimestamp - lastTargetTime : link.targetTimestamp - link.timestamp
            lastTargetTime = link.targetTimestamp
            emit(.tick(dt: min(max(dt, 1e-4), 0.1)))
            frameDirty = true
        } else {
            lastTargetTime = 0
        }
        guard frameDirty else {
            link.isPaused = true
            return
        }
        frameDirty = false
        let pw = Int((Double(bounds.width) * s).rounded()), ph = Int((Double(bounds.height) * s).rounded())
        guard pw > 0, ph > 0 else { return }
        let t0 = CACurrentMediaTime()
        var gpu = false
        if let renderGPU = session.handlers.renderGPU, renderGPU(pw, ph, s) { gpu = true } else {
            presenter.present(session.handlers.renderFrame())
        }
        stats.record(ms: (CACurrentMediaTime() - t0) * 1000, gpu: gpu, at: t0)
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let t = touches.first else { return }
        finger = t
        send(.began, t)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        // Every sample since the last event, for a smooth scroll and a true release speed.
        for c in event?.coalescedTouches(for: t) ?? [t] { send(.moved, c) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        finger = nil
        send(.ended, t)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        finger = nil
        send(.cancelled, t)
    }

    private func send(_ phase: TouchPhase, _ t: UITouch) {
        let p = t.location(in: self)
        emit(.touch(phase, Point(x: Double(p.x), y: Double(p.y)), time: Double(t.timestamp)))
        markDirty()
    }

    /// A made-up touch, as a finger would send it (the touch demo).
    func sendSynthetic(_ phase: TouchPhase, _ p: Point) {
        emit(.touch(phase, p, time: CACurrentMediaTime()))
        markDirty()
    }
}

/// Frame costs on the device: how many frames, how many went through Metal, the mean and the
/// worst, logged (unified log, `I2S` process) after two seconds of drawing.
struct IOSFrameStats {
    private var count = 0, gpu = 0, total = 0.0, worst = 0.0, start = 0.0

    mutating func record(ms: Double, gpu used: Bool, at now: Double) {
        if count == 0 { start = now }
        count += 1; total += ms; worst = max(worst, ms)
        if used { gpu += 1 }
        guard now - start >= 2 else { return }
        NSLog("polymer frames: %d in %.1f s, %d on the GPU, %d on the CPU, mean %.2f ms, worst %.2f ms",
              count, now - start, gpu, count - gpu, total / Double(count), worst)
        self = IOSFrameStats()
    }
}

/// `POLYMER_TOUCH_DEMO=1`: three seconds after launch, a finger swipes up, then down, three
/// times, then taps the middle of the screen, so a run with no hands (the Simulator in CI)
/// draws scrolls, flings and a page change and logs what they cost.
@MainActor
final class IOSTouchDemo {
    private weak var view: IOSPolymerView?
    private var steps: [(at: Double, phase: TouchPhase, point: Point)] = []
    private var begun = 0.0
    private var link: CADisplayLink?

    init(view: IOSPolymerView) { self.view = view }

    func start() {
        // Points as fractions of the view: the view may not be laid out yet.
        let w = 1.0, h = 1.0
        var t = 3.0
        func swipe(from y0: Double, to y1: Double) {
            steps.append((t, .began, Point(x: w / 2, y: y0)))
            for k in 1...12 { steps.append((t + Double(k) / 60, .moved, Point(x: w / 2, y: y0 + (y1 - y0) * Double(k) / 12))) }
            steps.append((t + 13.0 / 60, .ended, Point(x: w / 2, y: y1)))
            t += 1.6
        }
        for _ in 0..<3 { swipe(from: h * 0.7, to: h * 0.3); swipe(from: h * 0.3, to: h * 0.7) }
        steps.append((t, .began, Point(x: w / 2, y: h * 0.5)))
        steps.append((t + 0.08, .ended, Point(x: w / 2, y: h * 0.5)))
        begun = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
        NSLog("polymer touch demo: %d steps", steps.count)
    }

    @objc private func step() {
        let now = CACurrentMediaTime() - begun
        while let first = steps.first, first.at <= now {
            steps.removeFirst()
            guard let view else { break }
            let p = Point(x: first.point.x * Double(view.bounds.width), y: first.point.y * Double(view.bounds.height))
            view.sendSynthetic(first.phase, p)
        }
        if steps.isEmpty { link?.invalidate(); link = nil; NSLog("polymer touch demo: done") }
    }
}

/// Shows CPU frames: the damaged rectangles go into one of three shared textures (the GPU may
/// still read the others), then a blit to the layer's drawable.
@MainActor
final class IOSFramePresenter {
    private static let ringSize = 3
    private let layer: CAMetalLayer
    private let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var textures: [MTLTexture] = []
    private var damage = PresentDamage(buffers: ringSize)
    private var next = 0
    private var size = (w: 0, h: 0)
    /// Converted pixels of one rectangle; grows to the largest and is then reused.
    private var scratch: [UInt8] = []
    private let inFlight = DispatchSemaphore(value: ringSize)

    init(layer: CAMetalLayer) {
        self.layer = layer
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
    }

    func present(_ fb: FrameBuffer) {
        guard !fb.isEmpty, let device, let queue else { return }
        let bounds = PixelRect(x: 0, y: 0, width: fb.width, height: fb.height)
        if fb.width != size.w || fb.height != size.h {
            size = (fb.width, fb.height)
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: fb.width, height: fb.height, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            textures = (0..<Self.ringSize).compactMap { _ in device.makeTexture(descriptor: desc) }
            layer.device = device
            layer.pixelFormat = .bgra8Unorm
            layer.framebufferOnly = false
            layer.drawableSize = CGSize(width: fb.width, height: fb.height)
            damage.invalidateAll(bounds)
        } else {
            if let d = fb.damage, d.isEmpty { return }
            damage.add(fb.damage, bounds: bounds)
        }
        guard textures.count == Self.ringSize else { return }
        inFlight.wait()
        let i = next
        next = (next + 1) % Self.ringSize
        let texture = textures[i]
        let width = fb.width
        fb.pixels.withUnsafeBytes { src in
            damage.take(i) { rects in
                for r in rects { upload(r, from: src.baseAddress!, width: width, into: texture) }
            }
        }
        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder() else {
            inFlight.signal()
            return
        }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: fb.width, height: fb.height, depth: 1),
                  to: drawable.texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commands.present(drawable)
        let sem = inFlight
        commands.addCompletedHandler { @Sendable _ in sem.signal() }
        commands.commit()
    }

    /// Straight RGBA rows of `r` as BGRA into `texture` (the layer is opaque: alpha unused).
    private func upload(_ r: PixelRect, from src: UnsafeRawPointer, width: Int, into texture: MTLTexture) {
        let n = r.width * r.height * 4
        guard n > 0 else { return }
        if scratch.count < n { scratch = [UInt8](repeating: 0, count: n) }
        scratch.withUnsafeMutableBytes { dst in
            let d = dst.baseAddress!
            for y in 0..<r.height {
                let s = src + ((r.y + y) * width + r.x) * 4, o = d + y * r.width * 4
                var i = 0
                while i < r.width * 4 {
                    let p = s.load(fromByteOffset: i, as: UInt32.self)
                    o.storeBytes(of: (p & 0xFF00_FF00) | ((p & 0xFF) << 16) | ((p >> 16) & 0xFF), toByteOffset: i, as: UInt32.self)
                    i &+= 4
                }
            }
            texture.replace(region: MTLRegionMake2D(r.x, r.y, r.width, r.height), mipmapLevel: 0,
                            withBytes: d, bytesPerRow: r.width * 4)
        }
    }
}
#endif

// MARK: - The on-screen keyboard

extension IOSPolymerView: UIKeyInput {
    override var canBecomeFirstResponder: Bool { wantsKeyboard }

    func setKeyboard(_ up: Bool) {
        guard up != wantsKeyboard else { return }
        wantsKeyboard = up
        if up {
            if keyboardObserver == nil { observeKeyboard() }
            becomeFirstResponder()
        } else {
            resignFirstResponder()
        }
    }

    var hasText: Bool { true }

    /// Each typed character goes in as the key press a hardware keyboard would send, so text
    /// fields edit the same way on every platform.
    func insertText(_ text: String) {
        for ch in text {
            let s = String(ch)
            let event: WindowKeyEvent = switch s {
            case "\n", "\r": WindowKeyEvent(key: "return", characters: "\r")
            case " ": WindowKeyEvent(key: "space", characters: " ")
            default: WindowKeyEvent(key: s.lowercased().count == 1 ? s.lowercased() : s, characters: s,
                                    shift: s != s.lowercased())
            }
            press(event)
        }
    }

    func deleteBackward() { press(WindowKeyEvent(key: "delete", characters: "\u{7F}")) }

    var keyboardAppearance: UIKeyboardAppearance { get { .dark } set {} }
    var returnKeyType: UIReturnKeyType { get { .search } set {} }
    var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
    var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }

    private func press(_ event: WindowKeyEvent) {
        emit(.key(event))
        var up = event
        up.isDown = false
        emit(.key(up))
        markDirty()
    }

    private func observeKeyboard() {
        keyboardObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
        ) { [weak self] note in
            let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { self?.keyboardMoved(to: end) }
        }
    }

    private func keyboardMoved(to screenFrame: CGRect) {
        guard let window else { return }
        let local = convert(window.convert(screenFrame, from: nil), from: nil)
        let covered = max(0, Double(bounds.maxY - local.minY))
        guard covered != keyboardHeight else { return }
        keyboardHeight = covered
        sendSafeAreaForKeyboard()
    }
}
