// Scenes, window configuration, and the named screen registry used by apps and headless tools.
import PolymerBase
import PolymerPlatform
import PolymerRender
import PolymerUI

/// Native or composited window backdrop material.
public enum WindowBackdrop: String, CaseIterable, Equatable, Hashable, Sendable {
    case none
    case darkGlass
    case lightGlass
    case mica
    case vibrancy
}

/// Declarative configuration for an application window.
public struct WindowConfig: Equatable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var initialSize: Size
    public var minSize: Size?
    public var maxSize: Size?
    public var resizable: Bool
    public var titleBarHidden: Bool
    /// No OS close/minimise/zoom buttons; the app draws its own with `WindowControl`.
    public var windowButtonsHidden: Bool
    /// Stays above other apps' windows (a mini player).
    public var floating: Bool
    public var backdrop: WindowBackdrop
    public var scale: Double
    /// Window corner shape.
    public var cornerStyle: WindowCornerStyle

    public init(
        id: String = "main",
        title: String = "Polymer",
        initialSize: Size = Size(width: 960, height: 640),
        minSize: Size? = nil,
        maxSize: Size? = nil,
        resizable: Bool = true,
        titleBarHidden: Bool = false,
        backdrop: WindowBackdrop = .darkGlass,
        scale: Double = 1,
        windowButtonsHidden: Bool = false,
        floating: Bool = false,
        cornerStyle: WindowCornerStyle = .system
    ) {
        self.id = id
        self.title = title
        self.initialSize = initialSize
        self.minSize = minSize
        self.maxSize = maxSize
        self.resizable = resizable
        self.titleBarHidden = titleBarHidden
        self.windowButtonsHidden = windowButtonsHidden
        self.floating = floating
        self.backdrop = backdrop
        self.scale = max(1, scale)
        self.cornerStyle = cornerStyle
    }

    public func toJSON() -> JSON {
        var obj: [String: JSON] = [
            "id": .string(id),
            "title": .string(title),
            "initialSize": .object(["width": .number(initialSize.width), "height": .number(initialSize.height)]),
            "resizable": .bool(resizable),
            "titleBarHidden": .bool(titleBarHidden),
            "windowButtonsHidden": .bool(windowButtonsHidden),
            "floating": .bool(floating),
            "backdrop": .string(backdrop.rawValue),
            "scale": .number(scale),
        ]
        if let minSize {
            obj["minSize"] = .object(["width": .number(minSize.width), "height": .number(minSize.height)])
        }
        if let maxSize {
            obj["maxSize"] = .object(["width": .number(maxSize.width), "height": .number(maxSize.height)])
        }
        return .object(obj)
    }
}

/// A top-level scene describing a window, its commands, and how to build its live view tree.
@MainActor
public protocol Scene {
    var windowConfig: WindowConfig { get }
    var commands: CommandRegistry { get }
    func makeTree(environment: EnvironmentValues) -> ViewTree
}

/// A standard single- or multi-instance application window scene.
@MainActor
public struct WindowGroup<Content: View>: Scene {
    public let windowConfig: WindowConfig
    public let commands: CommandRegistry
    private let rootBuilder: @MainActor () -> Content

    public init(
        id: String = "main",
        title: String,
        initialSize: Size = Size(width: 960, height: 640),
        minSize: Size? = nil,
        maxSize: Size? = nil,
        resizable: Bool = true,
        titleBarHidden: Bool = false,
        backdrop: WindowBackdrop = .darkGlass,
        scale: Double = 1,
        commands: CommandRegistry = CommandRegistry(),
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) {
        self.windowConfig = WindowConfig(
            id: id,
            title: title,
            initialSize: initialSize,
            minSize: minSize,
            maxSize: maxSize,
            resizable: resizable,
            titleBarHidden: titleBarHidden,
            backdrop: backdrop,
            scale: scale
        )
        self.commands = commands
        self.rootBuilder = content
    }

    public init(
        config: WindowConfig,
        commands: CommandRegistry = CommandRegistry(),
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) {
        self.windowConfig = config
        self.commands = commands
        self.rootBuilder = content
    }

    /// Builds a live `ViewTree` configured with the scene's scale, size, and `CommandRegistry`.
    public func makeTree(environment: EnvironmentValues = EnvironmentValues()) -> ViewTree {
        var env = environment
        if env.displayScale == 1 && windowConfig.scale != 1 {
            env.displayScale = windowConfig.scale
        }
        if env.commandRegistry == nil {
            env.commandRegistry = commands
        }
        let tree = ViewTree(rootBuilder(), environment: env)
        tree.proposedSize = ProposedViewSize(windowConfig.initialSize)
        return tree
    }

    /// Builds a live `ViewTree` overriding size and/or display scale.
    public func makeTree(
        size: Size?,
        scale: Double?,
        environment: EnvironmentValues = EnvironmentValues()
    ) -> ViewTree {
        var env = environment
        if let scale { env.displayScale = scale }
        else if env.displayScale == 1 && windowConfig.scale != 1 { env.displayScale = windowConfig.scale }
        if env.commandRegistry == nil { env.commandRegistry = commands }
        let tree = ViewTree(rootBuilder(), environment: env)
        tree.proposedSize = ProposedViewSize(size ?? windowConfig.initialSize)
        return tree
    }
}

/// A window an app declares besides its main one (SwiftUI's `Window(_:id:)`), listed in
/// `PolymerApplication.windows` and opened with `@Environment(\.openWindow)`. It shares the
/// app's commands, settings and `@Observable` models; each open window renders on its own.
@MainActor
public struct Window: Scene {
    public let windowConfig: WindowConfig
    public let commands = CommandRegistry()
    private let build: @MainActor (EnvironmentValues) -> ViewTree

    public init<Content: View>(
        _ title: String,
        id: String,
        defaultSize: Size = Size(width: 640, height: 480),
        minSize: Size? = nil,
        resizable: Bool = true,
        floating: Bool = false,
        titleBarHidden: Bool = false,
        windowButtonsHidden: Bool = false,
        backdrop: WindowBackdrop = .darkGlass,
        cornerStyle: WindowCornerStyle = .system,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) {
        windowConfig = WindowConfig(
            id: id, title: title, initialSize: defaultSize, minSize: minSize, resizable: resizable,
            titleBarHidden: titleBarHidden, backdrop: backdrop,
            windowButtonsHidden: windowButtonsHidden, floating: floating, cornerStyle: cornerStyle
        )
        build = { env in ViewTree(content(), environment: env) }
    }

    public func makeTree(environment: EnvironmentValues = EnvironmentValues()) -> ViewTree {
        let tree = build(environment)
        tree.proposedSize = ProposedViewSize(windowConfig.initialSize)
        return tree
    }
}

/// What `WindowControl` and `WindowManager.perform` do to a window.
public enum WindowAction: String, CaseIterable, Sendable {
    case close, minimize, zoom, fullScreen, drag
}

/// Opens, closes and focuses an app's windows (the main one and `PolymerApplication.windows`),
/// each with its own `WindowHost` and render/damage pipeline, and keeps each window's frame
/// in `frames` (saved under app data as `windows.json`) so it reopens where it was.
@MainActor
public final class WindowManager {
    public let runner: any WindowRunner
    /// Last frame of each window by id (`{"x","y","width","height"}` in points).
    public let frames: SettingsStore
    var onLastWindowClosed: (@MainActor () -> Void)?
    public let mainID: String
    /// Open windows by id.
    public private(set) var hosts: [String: WindowHost] = [:]
    /// The key window's id, if one of ours is key.
    public private(set) var focusedID: String?
    /// Why the last `open` failed, if it did.
    public private(set) var lastError: String?
    private var factories: [String: @MainActor (EnvironmentValues) -> WindowHost] = [:]
    private var declaredOrder: [String] = []

    public init(runner: any WindowRunner, framesFile: String?, mainID: String = "main") {
        self.runner = runner
        self.mainID = mainID
        frames = SettingsStore(filePath: framesFile)
        try? frames.load()
    }

    /// Ids of the windows that can be opened, main first.
    public var windowIDs: [String] { declaredOrder }

    /// Adds a window that `open(id)` can make; `make` builds its host from the environment
    /// carrying `openWindow`, `dismissWindow` and `windowControl`.
    public func declare(id: String, make: @escaping @MainActor (EnvironmentValues) -> WindowHost) {
        if factories[id] == nil { declaredOrder.append(id) }
        factories[id] = make
    }

    public func isOpen(_ id: String) -> Bool { hosts[id] != nil }

    var blursBehindWindows: Bool { runner.blursBehindWindows }

    /// Opens the window, or brings it to the front when it is already open. False (with
    /// `lastError`) when no window has that id or the OS refused.
    @discardableResult
    public func open(_ id: String) -> Bool {
        if let host = hosts[id] {
            host.session?.focus()
            return true
        }
        guard let make = factories[id] else {
            lastError = "No window with id \"\(id)\". Windows: \(declaredOrder.joined(separator: ", ")). Apps declare them in `windows`."
            return false
        }
        var env = EnvironmentValues()
        env.openWindow = OpenWindowAction(manager: self)
        env.dismissWindow = DismissWindowAction(manager: self, windowID: id)
        env.windowControl = WindowControl(manager: self, id: id)
        let host = make(env)
        var options = host.windowOptions
        if let saved = savedFrame(id) {
            options.origin = saved.origin
            if host.windowConfig.resizable {
                options.width = max(options.minWidth, Int(saved.size.width.rounded()))
                options.height = max(options.minHeight, Int(saved.size.height.rounded()))
            }
        }
        host.onFrameChanged = { [weak self] frame in self?.saveFrame(frame, for: id) }
        host.onFocusChanged = { [weak self] focused in
            if focused { self?.focusedID = id } else if self?.focusedID == id { self?.focusedID = nil }
        }
        host.onClosed = { [weak self, weak host] in
            guard let self else { return }
            if let frame = host?.session?.windowFrame, !frame.isEmpty { self.saveFrame(frame, for: id) }
            self.hosts.removeValue(forKey: id)
            if self.focusedID == id { self.focusedID = nil }
            if self.hosts.isEmpty { self.onLastWindowClosed?() }
        }
        hosts[id] = host
        do {
            host.attach(try runner.openWindow(options: options, handlers: host.handlers))
        } catch {
            hosts.removeValue(forKey: id)
            lastError = "\(error)"
            return false
        }
        if id == mainID { host.connectSystemServices() }
        lastError = nil
        return true
    }

    /// Closes the window (its frame is saved first). Nothing when it is not open.
    public func dismiss(_ id: String) {
        hosts[id]?.session?.close()
    }

    /// Brings an open window to the front; opens it when closed.
    public func focus(_ id: String) { open(id) }

    /// Does `action` to an open window (custom window-control squares, drag areas).
    public func perform(_ action: WindowAction, on id: String) {
        guard let session = hosts[id]?.session else { return }
        switch action {
        case .close: session.close()
        case .minimize: session.minimize()
        case .zoom: session.zoom()
        case .fullScreen: session.toggleFullScreen()
        case .drag: session.beginDrag()
        }
    }

    /// The frame the window had when last moved, resized or closed.
    public func savedFrame(_ id: String) -> Rect? {
        guard case .object(let o)? = frames.json(forKey: id),
              case .number(let x)? = o["x"], case .number(let y)? = o["y"],
              case .number(let w)? = o["width"], case .number(let h)? = o["height"], w > 0, h > 0 else { return nil }
        return Rect(x: x, y: y, width: w, height: h)
    }

    func saveFrame(_ frame: Rect, for id: String) {
        frames.set(.object(["x": .number(frame.minX), "y": .number(frame.minY),
                            "width": .number(frame.width), "height": .number(frame.height)]), forKey: id)
        try? frames.save()
    }

    /// Opens the main window and runs the OS event loop until the last window closes.
    public func run() throws {
        guard open(mainID) else { throw WindowError(lastError ?? "cannot open the main window") }
        try runner.runEventLoop()
    }
}

extension PolymerApplication {
    /// The app's windows on `runner`: the main window (`windowConfig`, `makeBody`) and
    /// `windows`. Frames are kept in `framesFile` (nil: in memory only).
    public func makeWindowManager(runner: any WindowRunner, framesFile: String?) -> WindowManager {
        let manager = WindowManager(runner: runner, framesFile: framesFile, mainID: windowConfig.id)
        manager.declare(id: windowConfig.id) { env in WindowHost(application: self, environment: env) }
        manager.onLastWindowClosed = { willQuit() }
        let (commands, settings, background) = (commands, settings, backgroundColor)
        for window in windows {
            manager.declare(id: window.windowConfig.id) { env in
                WindowHost(tree: window.makeTree(environment: env), windowConfig: window.windowConfig,
                           commands: commands, settings: settings, backgroundColor: background)
            }
        }
        return manager
    }

    /// Where window frames are kept: `<appData>/<main window title>/windows.json`.
    public var windowFramesFile: String {
        PolymerPlatform.Path.join(Platform.paths.appData, windowConfig.title, "windows.json")
    }
}

// MARK: - Window environment actions

/// Opens a window by id, or brings it to the front (SwiftUI's `OpenWindowAction`):
/// `@Environment(\.openWindow) var openWindow` … `openWindow(id: "equalizer")`.
public struct OpenWindowAction: Equatable {
    weak var manager: WindowManager?
    @MainActor public func callAsFunction(id: String) { manager?.open(id) }
    public static func == (a: Self, b: Self) -> Bool { a.manager === b.manager }
}

/// Closes the window the view is in, or one by id (SwiftUI's `DismissWindowAction`).
public struct DismissWindowAction: Equatable {
    weak var manager: WindowManager?
    let windowID: String?
    @MainActor public func callAsFunction() { if let windowID { manager?.dismiss(windowID) } }
    @MainActor public func callAsFunction(id: String) { manager?.dismiss(id) }
    public static func == (a: Self, b: Self) -> Bool { a.manager === b.manager && a.windowID == b.windowID }
}

/// The window the view is in, for app-drawn window buttons: `@Environment(\.windowControl) var window`
/// … `window.minimize()`. Does nothing outside a `WindowManager` window (named screens, previews).
public struct WindowControl: Equatable {
    weak var manager: WindowManager?
    /// The window's id; empty outside a managed window.
    public let id: String
    @MainActor public func close() { manager?.perform(.close, on: id) }
    @MainActor public func minimize() { manager?.perform(.minimize, on: id) }
    @MainActor public func zoom() { manager?.perform(.zoom, on: id) }
    @MainActor public func toggleFullScreen() { manager?.perform(.fullScreen, on: id) }
    /// Starts moving the window; `WindowDragArea` calls it on pointer down.
    @MainActor public func beginDrag() { manager?.perform(.drag, on: id) }
    @MainActor public var isFullScreen: Bool { manager?.hosts[id]?.session?.isFullScreen ?? false }
    /// Always on top: keeps the window above other apps' windows (`Window(floating:)` starts it on).
    @MainActor public func setFloating(_ floating: Bool) { manager?.hosts[id]?.session?.setFloating(floating) }
    @MainActor public var isFloating: Bool { manager?.hosts[id]?.session?.isFloating ?? false }
    /// Window corner shape; asked for before the window is up (a first `onChange`), it applies as it opens.
    @MainActor public func setCornerStyle(_ style: WindowCornerStyle) { manager?.hosts[id]?.cornerStyle = style }
    @MainActor public var cornerStyle: WindowCornerStyle { manager?.hosts[id]?.session?.cornerStyle ?? .system }
    /// Whether `setBlurBehind` does anything here; without it a window draws its own background.
    @MainActor public var canBlurBehind: Bool { manager?.blursBehindWindows ?? false }
    /// Glass: the window shows what is behind it, blurred, wherever the app draws nothing or
    /// something translucent. Nil makes it opaque again.
    @MainActor public func setBlurBehind(_ blur: WindowBlur?) {
        guard canBlurBehind || blur == nil else { return }
        manager?.hosts[id]?.blurBehind = blur
    }
    public static func == (a: Self, b: Self) -> Bool { a.manager === b.manager && a.id == b.id }
}

private struct OpenWindowKey: EnvironmentKey { static var defaultValue: OpenWindowAction { OpenWindowAction() } }
private struct DismissWindowKey: EnvironmentKey { static var defaultValue: DismissWindowAction { DismissWindowAction(windowID: nil) } }
private struct WindowControlKey: EnvironmentKey { static var defaultValue: WindowControl { WindowControl(id: "") } }

extension EnvironmentValues {
    public var openWindow: OpenWindowAction {
        get { self[OpenWindowKey.self] }
        set { self[OpenWindowKey.self] = newValue }
    }
    public var dismissWindow: DismissWindowAction {
        get { self[DismissWindowKey.self] }
        set { self[DismissWindowKey.self] = newValue }
    }
    public var windowControl: WindowControl {
        get { self[WindowControlKey.self] }
        set { self[WindowControlKey.self] = newValue }
    }
}

/// An area that moves the window when dragged: a custom title band in a window with
/// `titleBarHidden`. Its whole frame takes the press, not only what it draws.
public struct WindowDragArea<Content: View>: View {
    @Environment(\.windowControl) private var window
    private let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        content.gesture(DragGesture(minimumDistance: 0).onChanged { [window] value in
            if value.location == value.startLocation { window.beginDrag() }
        })
    }
}

/// Metadata and factory for a named screen registered for headless rendering, inspection, and tooling.
@MainActor
public struct ScreenDescriptor {
    public let name: String
    public let description: String
    public let defaultSize: Size
    public let defaultScale: Double
    public let makeTree: @MainActor (Size, Double) -> ViewTree

    public init(
        name: String,
        description: String = "",
        defaultSize: Size = Size(width: 640, height: 480),
        defaultScale: Double = 1,
        makeTree: @escaping @MainActor (Size, Double) -> ViewTree
    ) {
        self.name = name
        self.description = description
        self.defaultSize = defaultSize
        self.defaultScale = max(1, defaultScale)
        self.makeTree = makeTree
    }

    public init<V: View>(
        name: String,
        description: String = "",
        defaultSize: Size = Size(width: 640, height: 480),
        defaultScale: Double = 1,
        @ViewBuilder content: @escaping @MainActor () -> V
    ) {
        self.init(
            name: name,
            description: description,
            defaultSize: defaultSize,
            defaultScale: defaultScale
        ) { size, scale in
            var env = EnvironmentValues()
            env.displayScale = scale
            let tree = ViewTree(content(), environment: env)
            tree.proposedSize = ProposedViewSize(size)
            return tree
        }
    }

    public func metadataJSON() -> JSON {
        .object([
            "name": .string(name),
            "description": .string(description),
            "defaultSize": .object(["width": .number(defaultSize.width), "height": .number(defaultSize.height)]),
            "defaultScale": .number(defaultScale),
        ])
    }
}

/// Registry of named screens for headless rendering, inspection, and `polymer` CLI tooling.
@MainActor
public final class ScreenRegistry {
    private var screens: [String: ScreenDescriptor] = [:]

    public init() {}

    public func register(_ descriptor: ScreenDescriptor) {
        screens[descriptor.name] = descriptor
    }

    public func register<V: View>(
        name: String,
        description: String = "",
        defaultSize: Size = Size(width: 640, height: 480),
        defaultScale: Double = 1,
        @ViewBuilder content: @escaping @MainActor () -> V
    ) {
        register(ScreenDescriptor(
            name: name,
            description: description,
            defaultSize: defaultSize,
            defaultScale: defaultScale,
            content: content
        ))
    }

    public func unregister(_ name: String) {
        screens.removeValue(forKey: name)
    }

    public func screen(named name: String) -> ScreenDescriptor? {
        screens[name]
    }

    /// All registered screen names, sorted deterministically.
    public var names: [String] {
        screens.keys.sorted()
    }

    /// All registered screens, sorted deterministically by name.
    public var allScreens: [ScreenDescriptor] {
        names.compactMap { screens[$0] }
    }

    /// Builds a live `ViewTree` for the named screen using its defaults unless overridden.
    public func makeTree(named name: String, size: Size? = nil, scale: Double? = nil) -> ViewTree? {
        guard let descriptor = screens[name] else { return nil }
        return descriptor.makeTree(size ?? descriptor.defaultSize, scale ?? descriptor.defaultScale)
    }

    /// Renders a named screen headlessly to a `Bitmap`.
    public func render(
        named name: String,
        size: Size? = nil,
        scale: Double? = nil,
        background: Color = .clear
    ) -> Bitmap? {
        guard let tree = makeTree(named: name, size: size, scale: scale) else { return nil }
        return tree.render(background: background)
    }

    /// Dumps the element tree of a named screen.
    public func elementTree(named name: String, size: Size? = nil, scale: Double? = nil) -> String? {
        guard let tree = makeTree(named: name, size: size, scale: scale) else { return nil }
        return tree.elementTree
    }

    /// Deterministic JSON description of all registered screens.
    public func describeJSON() -> JSON {
        .array(allScreens.map { $0.metadataJSON() })
    }
}
