// High-level application protocol and window runtime hosting a live ViewTree.
import PolymerBase
import PolymerPlatform
import PolymerRender
import PolymerGPU
import PolymerUI
import Synchronization

/// Top-level application contract for launching a native or headless Polymer window.
@MainActor
public protocol PolymerApplication {
    associatedtype Body: View
    /// Called once by `main()` (from `@main`), after the backends are installed.
    init()
    var windowConfig: WindowConfig { get }
    var commands: CommandRegistry { get }
    var settings: SettingsStore { get }
    var backgroundColor: Color { get }
    @ViewBuilder func makeBody() -> Body
    /// Named screens for headless runs (`--screen <name>`); called once after `init()`. Default: none.
    func registerScreens(in screens: ScreenRegistry)
    /// App checks run by `--self-test <name>`. Default: none.
    var selfTests: [AppSelfTest] { get }
    /// Windows besides the main one (equalizer, mini player, settings), opened with
    /// `@Environment(\.openWindow)`. Default: none.
    var windows: [Window] { get }
    /// Called when the last window has closed, before the app ends: finish saving here, synchronously. Default: nothing.
    func willQuit()
}

extension PolymerApplication {
    public var windowConfig: WindowConfig { WindowConfig() }
    public var commands: CommandRegistry { CommandRegistry() }
    public var settings: SettingsStore { SettingsStore() }
    public var backgroundColor: Color { Color(hex: 0x0A0A0B) }
    public var windows: [Window] { [] }
    public func willQuit() {}

    /// Creates a `WindowHost` bound to this application's body, commands, and settings.
    public func makeHost(environment: EnvironmentValues = EnvironmentValues()) -> WindowHost {
        WindowHost(application: self, environment: environment)
    }

    /// Launches this application using `runner` (or `Platform.windowRunner` when nil).
    @discardableResult
    public func run(
        environment: EnvironmentValues = EnvironmentValues(),
        runner: (any WindowRunner)? = nil
    ) throws -> WindowHost {
        let host = makeHost(environment: environment)
        try host.run(using: runner)
        return host
    }

    /// Static convenience entry point for launching a `PolymerApplication` instance.
    @discardableResult
    public static func run(
        _ application: Self,
        environment: EnvironmentValues = EnvironmentValues(),
        runner: (any WindowRunner)? = nil
    ) throws -> WindowHost {
        try application.run(environment: environment, runner: runner)
    }
}

/// Hosts a live `ViewTree`, routes platform `WindowEvent`s, dispatches `CommandRegistry`
/// shortcuts, and renders RGBA `FrameBuffer`s through any `WindowRunner`.
@MainActor
public final class WindowHost {
    public let tree: ViewTree
    public var windowConfig: WindowConfig
    public let commands: CommandRegistry
    public let settings: SettingsStore
    public var backgroundColor: Color
    /// The corner shape and the blur behind the window; kept so they can be set before it is up.
    var cornerStyle: WindowCornerStyle? { didSet { if let cornerStyle { session?.setCornerStyle(cornerStyle) } } }
    var blurBehind: WindowBlur? {
        didSet {
            guard blurBehind != oldValue else { return }
            session?.setBlurBehind(blurBehind)
            session?.requestRedraw()
        }
    }
    /// What frames are drawn on: nothing when the window is glass.
    var frameBackground: Color { blurBehind == nil ? backgroundColor : .clear }

    public private(set) var isClosed: Bool = false
    public private(set) var frameCount: Int = 0
    public private(set) var lastEvent: WindowEvent? = nil
    /// Sees every media key first (seek arrives only here); return true to
    /// stop it reaching the `CommandID.media…` commands.
    public var mediaCommandHandler: (@MainActor (MediaCommand) -> Bool)?
    /// `commands.revision` when the system menu was last sent.
    var publishedMenuRevision = -1
    /// The open window, while it is open.
    public private(set) weak var session: (any WindowSession)?
    /// Modifier keys held, as the window last reported them (`.modifiersChanged`).
    public private(set) var modifiers: WindowModifiers = []
    /// True while this window is the key window.
    public private(set) var isFocused = false
    /// Set by `WindowManager`: the user moved or resized the window; the window closed.
    var onFrameChanged: (@MainActor (Rect) -> Void)?
    var onFocusChanged: (@MainActor (Bool) -> Void)?
    var onClosed: (@MainActor () -> Void)?
    private var gpuDevice: (any GPUDevice)?
    private var gpuCompiler: DisplayListCompiler?
    private var gpuSurface: (any GPUSurface)?
    private var gpuDisabled = false

    public var needsAnimation: Bool { tree.hasActiveAnimations || touch.needsTicks }

    /// Turns touch-screen fingers into presses, scrolls, flings, drags and long presses.
    public let touch = TouchTracker()

    public var windowOptions: WindowOptions {
        let width = max(1, Int(windowConfig.initialSize.width.rounded()))
        let height = max(1, Int(windowConfig.initialSize.height.rounded()))
        let minWidth = windowConfig.minSize.map { max(1, Int($0.width.rounded())) } ?? min(320, width)
        let minHeight = windowConfig.minSize.map { max(1, Int($0.height.rounded())) } ?? min(240, height)
        let darkGlass: Bool = switch windowConfig.backdrop {
        case .darkGlass, .mica, .vibrancy: true
        case .none, .lightGlass: false
        }
        return WindowOptions(
            title: windowConfig.title,
            width: width,
            height: height,
            resizable: windowConfig.resizable,
            darkGlass: darkGlass,
            minWidth: minWidth,
            minHeight: minHeight,
            id: windowConfig.id,
            titleBarHidden: windowConfig.titleBarHidden,
            windowButtonsHidden: windowConfig.windowButtonsHidden,
            floating: windowConfig.floating,
            cornerStyle: windowConfig.cornerStyle
        )
    }

    /// `modifiers` as PolymerUI's `EventModifiers`.
    public var eventModifiers: EventModifiers {
        var m: EventModifiers = []
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.control) { m.insert(.control) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.command) { m.insert(.command) }
        return m
    }

    /// Events in and frames out, for `WindowRunner.openWindow`.
    public var handlers: WindowHandlers {
        WindowHandlers(
            onEvent: { [weak self] in self?.handle($0) },
            renderFrame: { [weak self] in self?.renderFrame() ?? .empty },
            needsAnimation: { [weak self] in self?.needsAnimation ?? false },
            renderGPU: { [weak self] w, h, s in self?.renderGPUFrame(width: w, height: h, scale: s) ?? false }
        )
    }

    public init<Root: View>(
        windowConfig: WindowConfig = WindowConfig(),
        commands: CommandRegistry = CommandRegistry(),
        settings: SettingsStore = SettingsStore(),
        backgroundColor: Color = Color(hex: 0x0A0A0B),
        environment: EnvironmentValues = EnvironmentValues(),
        @ViewBuilder content: () -> Root
    ) {
        var env = environment
        if env.displayScale == 1 && windowConfig.scale != 1 {
            env.displayScale = windowConfig.scale
        }
        env.commandRegistry = commands
        env.textClipboard = PlatformTextClipboard()
        env.settingsStore = settings

        let tree = ViewTree(content(), environment: env)
        tree.proposedSize = ProposedViewSize(windowConfig.initialSize)

        self.tree = tree
        commands.registerTextEditing(tree)
        self.windowConfig = windowConfig
        self.commands = commands
        self.settings = settings
        self.backgroundColor = backgroundColor
    }

    public convenience init<App: PolymerApplication>(
        application: App,
        environment: EnvironmentValues = EnvironmentValues()
    ) {
        self.init(
            windowConfig: application.windowConfig,
            commands: application.commands,
            settings: application.settings,
            backgroundColor: application.backgroundColor,
            environment: environment,
            content: { application.makeBody() }
        )
    }

    public init(
        tree: ViewTree,
        windowConfig: WindowConfig = WindowConfig(),
        commands: CommandRegistry = CommandRegistry(),
        settings: SettingsStore = SettingsStore(),
        backgroundColor: Color = Color(hex: 0x0A0A0B)
    ) {
        var env = tree.environment
        if env.displayScale == 1 && windowConfig.scale != 1 {
            env.displayScale = windowConfig.scale
        }
        env.commandRegistry = commands
        env.textClipboard = PlatformTextClipboard()
        env.settingsStore = settings
        tree.environment = env
        if tree.proposedSize == .unspecified {
            tree.proposedSize = ProposedViewSize(windowConfig.initialSize)
        }

        self.tree = tree
        commands.registerTextEditing(tree)
        self.windowConfig = windowConfig
        self.commands = commands
        self.settings = settings
        self.backgroundColor = backgroundColor
    }

    /// Converts a platform `WindowKeyEvent` into a `PolymerUI.KeyPress`.
    public static func keyPress(from event: WindowKeyEvent) -> KeyPress? {
        let phase: KeyPress.Phases = !event.isDown ? .up : (event.isRepeat ? .repeat : .down)
        if var press = KeyPress(event.keyPressText) {
            press.phase = phase
            if !event.characters.isEmpty {
                press.characters = event.characters
            }
            return press
        }
        guard let ch = event.characters.first else { return nil }
        var mods: EventModifiers = []
        if event.shift { mods.insert(.shift) }
        if event.control { mods.insert(.control) }
        if event.option { mods.insert(.option) }
        if event.command { mods.insert(.command) }
        return KeyPress(
            key: KeyEquivalent(Character(String(ch).lowercased())),
            characters: event.characters,
            modifiers: mods,
            phase: phase
        )
    }

    /// Routes a single platform `WindowEvent` to `CommandRegistry` and `ViewTree`.
    public func handle(_ event: WindowEvent) {
        defer { updateTextInput() }
        lastEvent = event
        switch event {
        case .pointerMoved, .pointerDown, .pointerUp, .scroll, .key, .focusChanged, .touch: UserActivity.touched()
        default: break
        }
        if publishedMenuRevision >= 0, publishedMenuRevision != commands.revision { updateSystemMenu() }
        switch event {
        case .resized(let size, let scale):
            tree.proposedSize = ProposedViewSize(size)
            if scale > 0 && tree.environment.displayScale != scale {
                tree.environment.displayScale = scale
            }
            tree.update()

        case .pointerMoved(let point):
            tree.pointerMoved(to: point)
            updateCursor()

        case .pointerDown(let point, let button, let clickCount):
            switch button {
            case .left:
                _ = tree.pointerDown(at: point, modifiers: eventModifiers, clickCount: clickCount)
            case .right:
                _ = tree.secondaryClick(at: point)
            case .middle:
                break
            case .back:
                _ = commands.execute(.goBack)
            case .forward:
                _ = commands.execute(.goForward)
            }
            updateCursor()

        case .pointerUp(let point, let button):
            switch button {
            case .left:
                _ = tree.pointerUp(at: point)
            case .right, .middle, .back, .forward:
                break
            }
            updateCursor()

        case .modifiersChanged(let mods):
            modifiers = mods
            tree.modifierFlags = eventModifiers

        case .frameChanged(let frame):
            onFrameChanged?(frame)

        case .focusChanged(let focused):
            isFocused = focused
            onFocusChanged?(focused)

        case .pointerExited:
            tree.pointerExited()
            updateCursor()

        case .scroll(let point, let dx, let dy):
            _ = tree.scroll(at: point, dx: dx, dy: dy)

        case .key(let keyEvent):
            guard let press = Self.keyPress(from: keyEvent) else { return }
            let hasShortcutModifier = !press.modifiers.intersection([.command, .control, .option]).isEmpty
            if hasShortcutModifier && press.phase == .down {
                if commands.handleKeyPress(press) {
                    return
                }
            }
            let handledByTree = tree.key(press)
            if !handledByTree && !hasShortcutModifier && press.phase == .down {
                _ = commands.handleKeyPress(press)
            }

        case .filesDropped(let paths, let point):
            _ = tree.dropFiles(paths, at: point)

        case .tick(let dt):
            touch.tick(dt, tree: tree)
            _ = tree.tick(dt)

        case .touch(let phase, let point, let time):
            touch.handle(phase, at: point, time: time, tree: tree)

        case .safeAreaChanged(let insets):
            if tree.environment.safeAreaInsets != insets {
                tree.environment.safeAreaInsets = insets
                tree.update()
            }

        case .closed:
            isClosed = true
            tree.dismissAllContextMenus()
            tree.pointerExited()
            onClosed?()
            session = nil
        }
    }

    /// Tells the window when a text field gains or loses focus, only when that changes, so a
    /// phone raises its keyboard for search and lowers it when the field lets go.
    private var textInputActive = false
    private func updateTextInput() {
        guard let session else { return }
        let editing = tree.isEditingText
        if editing != textInputActive { textInputActive = editing; session.setTextInputActive(editing) }
    }

    /// Gives the window the pointer shape the views ask for (`pointerStyle`), only when it changes.
    private func updateCursor() {
        let shape: CursorShape = switch tree.pointerStyle {
        case .default: .arrow
        case .horizontalText: .iBeam
        case .link: .pointingHand
        case .grabIdle: .openHand
        case .grabActive: .closedHand
        case .columnResize: .resizeLeftRight
        case .rowResize: .resizeUpDown
        }
        if let session, session.cursor != shape { session.cursor = shape }
    }

    /// Renders the current `ViewTree` into a straight-alpha RGBA `FrameBuffer`.
    public func renderFrame() -> FrameBuffer {
        let bitmap = tree.render(background: frameBackground)
        frameCount += 1
        // A scroll blit moved pixels without drawing them: the window must copy its rect too.
        var damage = tree.damage
        for b in tree.scrollBlits { damage.append(b.rect) }
        return FrameBuffer(width: bitmap.width, height: bitmap.height, pixels: bitmap.pixels, damage: damage)
    }

    /// Renders the current `ViewTree` directly to the window's GPU surface when available.
    /// Returns false to fall back cleanly to CPU `renderFrame()` (e.g. headless or `POLYMER_RENDER=cpu`).
    public func renderGPUFrame(width: Int, height: Int, scale: Double) -> Bool {
        guard !gpuDisabled, width > 0, height > 0 else { return false }
        if gpuSurface == nil, Platform.process.environment("POLYMER_RENDER") == "cpu" {
            gpuDisabled = true
            return false
        }
        if gpuSurface == nil {
            guard let handle = session?.nativeSurfaceHandle,
                  let device = gpuDevice ?? GPUBackends.makeDevice(),
                  let surface = GPUBackends.makeSurface(device: device, nativeHandle: handle.pointer, width: width, height: height) else {
                gpuDisabled = true
                return false
            }
            gpuDevice = device
            gpuCompiler = gpuCompiler ?? DisplayListCompiler()
            gpuSurface = surface
        }
        guard let surface = gpuSurface, let compiler = gpuCompiler else { return false }
        let list = tree.recordDisplayList()
        let ok = surface.present(list: list, background: frameBackground, compiler: compiler)
        if ok { frameCount += 1 }
        return ok
    }

    /// Runs the window event/render loop using `runner` (or `Platform.windowRunner` when nil).
    public func run(using runner: (any WindowRunner)? = nil) throws {
        guard let activeRunner = runner ?? Platform.windowRunner else {
            throw WindowError(
                "No WindowRunner is installed. Pass a runner (for example HeadlessWindowRunner) or call Platform.installDesktop(windowRunner:)."
            )
        }
        isClosed = false
        connectSystemServices()
        try activeRunner.runWindow(
            options: windowOptions,
            onEvent: { [weak self] event in
                self?.handle(event)
            },
            renderFrame: { [weak self] in
                self?.renderFrame() ?? .empty
            },
            needsAnimation: { [weak self] in
                self?.needsAnimation ?? false
            },
            onOpen: { [weak self] session in self?.attach(session) }
        )
    }

    /// Binds the open window: state changed off an event (a playback timer, a task) draws
    /// again. Coalesced: one request in flight at a time; the frame evaluates whatever is
    /// queued by then.
    public func attach(_ session: any WindowSession) {
        self.session = session
        isClosed = false
        if let cornerStyle { session.setCornerStyle(cornerStyle) }
        if let blurBehind { session.setBlurBehind(blurBehind) }
        guard !invalidateHooked else { return }
        invalidateHooked = true
        let pending = Mutex(false)
        tree.onInvalidate { [weak self] in
            guard pending.withLock({ p in defer { p = true }; return !p }) else { return }
            Task { @MainActor [weak self] in
                pending.withLock { $0 = false }
                self?.session?.requestRedraw()
            }
        }
    }
    private var invalidateHooked = false
}

extension CommandID {
    /// Run by the mouse's back side button (bind ⌘[ to it too).
    public static let goBack: CommandID = "go.back"
    /// Run by the mouse's forward side button (bind ⌘] to it too).
    public static let goForward: CommandID = "go.forward"
}

/// When someone last moved the pointer, clicked, scrolled, typed or brought a window forward, in
/// `Platform.clock.uptime` seconds, across every window. Read it to tell when the app is left alone
/// (i2s's idle fade); nothing is pushed, so it costs one store per event.
@MainActor
public enum UserActivity {
    public private(set) static var lastInput = 0.0

    /// Called on every input, after `lastInput` is set: keep it cheap (i2s's idle fade only checks a flag).
    public static var onInput: (@MainActor () -> Void)?

    static func touched() {
        lastInput = now
        onInput?()
    }

    /// Seconds since the last input.
    public static var idleSeconds: Double { now - lastInput }

    private static var now: Double { let d = Platform.clock.uptime; return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
}
