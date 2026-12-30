// The command line every Polymer app understands (`PolymerApplication.main()`),
// and the headless runs behind it: named screens rendered to PNGs or printed
// as element trees after scripted input, app self-tests, and a scratch data
// folder in place of the real one. Runs in-process, so checks call it directly.
import PolymerBase
import PolymerPlatform
import PolymerRender
import PolymerUI

/// One scripted input step (`--click "Add"`, `--key tab`, ...), applied before rendering or printing.
public struct HeadlessStep: Equatable, Sendable {
    /// The option as typed: `--click`, `--click-id`, `--right-click`, `--right-click-id`, `--key`, `--scroll`, `--hover`, `--press`.
    public var option: String
    public var value: String
    public init(_ option: String, _ value: String) { self.option = option; self.value = value }

    /// Every step option, in the order the help lists them.
    public static let options = ["--click", "--click-id", "--right-click", "--right-click-id", "--key", "--scroll", "--hover", "--press"]
}

/// A step that could not be applied: what went wrong, how to fix it, and the exit status (2 bad value, 1 nothing matched).
public struct HeadlessStepError: Error, Sendable, CustomStringConvertible {
    public let message: String
    public let status: Int32
    public var description: String { message }
}

extension ViewTree {
    /// Applies one scripted input step. `inspect` is the command that lists the
    /// screen's texts and ids, quoted in errors (for example `polymer tree albums`).
    public func apply(_ step: HeadlessStep, inspect: String) throws(HeadlessStepError) {
        update()
        let v = step.value
        func fail(_ m: String, _ status: Int32 = 1) -> HeadlessStepError { HeadlessStepError(message: m, status: status) }
        switch step.option {
        case "--click":
            if !click(text: v) {
                throw fail("--click \"\(v)\": no visible, clickable text reads exactly that. `\(inspect)` lists the texts on the screen; scroll first if it is outside its scroll view.")
            }
        case "--click-id":
            if !click(id: v) {
                throw fail("--click-id \"\(v)\": no element has accessibilityIdentifier \"\(v)\". `\(inspect)` lists #ids on the screen.")
            }
        case "--right-click":
            if !(v.hasPrefix("#") ? rightClick(id: String(v.dropFirst())) : rightClick(text: v)) {
                throw fail("--right-click \"\(v)\": no element with a .contextMenu matched \"\(v)\". `\(inspect)` lists texts and #ids on the screen.")
            }
        case "--right-click-id":
            if !rightClick(id: v) {
                throw fail("--right-click-id \"\(v)\": no element with accessibilityIdentifier \"\(v)\" has a .contextMenu.")
            }
        case "--hover", "--press":
            guard let p = point(ofText: v) else {
                throw fail("\(step.option) \"\(v)\": no visible text reads exactly that. `\(inspect)` lists the texts on the screen.")
            }
            if step.option == "--hover" { pointerMoved(to: p) } else { pointerDown(at: p) }
        case "--key":
            guard KeyPress(v) != nil else {
                throw fail("--key \"\(v)\" is not a key. Use a character or tab, space, return, escape, delete, up, down, left, right, home, end, pageup, pagedown; add shift+, ctrl+, alt+ or cmd+ in front.", 2)
            }
            if !key(v) {
                throw fail("--key \"\(v)\": nothing on the screen handled it. `\(inspect)` shows which element is focused.")
            }
        case "--scroll":
            guard let dy = Double(v) else { throw fail("--scroll needs a number of points, got \"\(v)\".", 2) }
            if !scroll(at: Point(x: size.width / 2, y: size.height / 2), dy: dy) {
                throw fail("--scroll \(v): nothing under the middle of the screen can scroll that way.")
            }
        default:
            throw fail("\(step.option) is not an input step. Steps: \(HeadlessStep.options.joined(separator: ", ")).", 2)
        }
    }
}

/// An app-defined check run by `MyApp --self-test <name>`. `run` returns the
/// failures (empty when it passes); a thrown error is a failure too.
public struct AppSelfTest {
    public let name: String
    public let description: String
    public let run: @MainActor () throws -> [String]
    public init(_ name: String, description: String = "", run: @escaping @MainActor () throws -> [String]) {
        self.name = name; self.description = description; self.run = run
    }
}

extension PolymerApplication {
    public func registerScreens(in screens: ScreenRegistry) {}
    public var selfTests: [AppSelfTest] { [] }
}

extension AppPaths {
    /// Every folder under `dir` (`--data <dir>`): app data is `dir` itself, so the
    /// app's own folder is `dir/<app name>`; cache, music, documents and temp are subfolders.
    public static func scratch(_ dir: String) -> AppPaths {
        AppPaths(appData: dir, cache: PolymerPlatform.Path.join(dir, "Cache"), music: PolymerPlatform.Path.join(dir, "Music"),
                 documents: PolymerPlatform.Path.join(dir, "Documents"), temp: PolymerPlatform.Path.join(dir, "Temp"))
    }
}

/// A bad command line: what is wrong and how to write it instead.
public struct AppCommandLineError: Error, Sendable, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// The parsed command line of a Polymer app.
public struct AppCommandLine: Equatable, Sendable {
    /// `--screen <name>`: a screen from `registerScreens(in:)` instead of the window body.
    public var screen: String?
    /// `--window <id>`: one of the app's `windows` (opened headless) instead of the main window.
    public var window: String?
    /// `--size WxH` in points.
    public var size: Size?
    /// `--scale N` (pixels per point).
    public var scale: Double?
    /// `--data <dir>`: `Platform.paths` all point under this folder (`AppPaths.scratch`).
    public var dataDirectory: String?
    /// `--music <dir>`: the folder a music app scans instead of the user's Music folder.
    public var musicDirectory: String?
    /// `--headless-render <out.png>`.
    public var renderPath: String?
    /// `--tree`: print the element tree.
    public var printTree = false
    /// `--list-screens`: print the screens and self-tests.
    public var listScreens = false
    /// `--self-test <name>`.
    public var selfTest: String?
    /// Input steps, in the order given.
    public var steps: [HeadlessStep] = []

    public init() {}

    /// True when the run opens no window.
    public var isHeadless: Bool { renderPath != nil || printTree || listScreens || selfTest != nil }

    // Options that take a value. Another option is added here and in `parse`.
    static let valueOptions: Set<String> = Set(["--screen", "--window", "--size", "--scale", "--data", "--music", "--headless-render", "--self-test"] + HeadlessStep.options)
    static let flagOptions: Set<String> = ["--tree", "--list-screens"]

    public static let usage = """
        Headless options (no window opens):
          --headless-render <out.png>   Render a frame to a PNG.
          --tree                        Print the element tree.
          --list-screens                List the app's named screens and self-tests.
          --self-test <name>            Run one of the app's self-tests.
          --screen <name>               Use a named screen instead of the window body.
          --window <id>                 Use one of the app's windows (equalizer, mini player, ...).
          --size WxH --scale N          Size in points and pixels per point.
          --data <dir>                  Keep all app data under <dir>, never the real folders (also for a window run).
          --music <dir>                 Scan <dir> instead of the user's Music folder (music apps).
          --click "text"  --click-id id  --right-click "text"  --right-click-id id
          --key K  --scroll N  --hover "text"  --press "text"
                                        Input steps, applied in order before rendering or printing.
        """

    /// Parses the arguments after the program name. Single-dash arguments the OS adds are ignored.
    public static func parse(_ args: [String]) throws(AppCommandLineError) -> AppCommandLine {
        var cl = AppCommandLine()
        func bad(_ m: String) -> AppCommandLineError { AppCommandLineError(message: m + "\n\n" + usage) }
        var i = 0
        while i < args.count {
            let a = args[i]
            i += 1
            guard a.hasPrefix("--") else { continue }
            if flagOptions.contains(a) {
                if a == "--tree" { cl.printTree = true } else { cl.listScreens = true }
                continue
            }
            guard valueOptions.contains(a) else { throw bad("Unknown option \(a).") }
            guard i < args.count else { throw bad("\(a) needs a value.") }
            let v = args[i]
            i += 1
            switch a {
            case "--screen": cl.screen = v
            case "--window": cl.window = v
            case "--data": cl.dataDirectory = v
            case "--music": cl.musicDirectory = v
            case "--headless-render": cl.renderPath = v
            case "--self-test": cl.selfTest = v
            case "--scale":
                guard let s = Double(v), s > 0 else { throw bad("--scale needs a positive number, got \"\(v)\".") }
                cl.scale = s
            case "--size":
                let parts = v.split(separator: "x")
                guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0 else {
                    throw bad("--size needs WIDTHxHEIGHT in points, for example --size 1240x780; got \"\(v)\".")
                }
                cl.size = Size(width: w, height: h)
            default: cl.steps.append(HeadlessStep(a, v))
            }
        }
        if cl.screen != nil && cl.window != nil {
            throw bad("--screen and --window both pick what to show; give one.")
        }
        if !cl.isHeadless && (cl.screen != nil || cl.window != nil || cl.size != nil || cl.scale != nil || !cl.steps.isEmpty) {
            throw bad("--screen, --window, --size, --scale and input steps apply to headless runs; add --headless-render out.png or --tree.")
        }
        return cl
    }
}

/// What a headless run printed and its exit status (0 ok, 1 failed, 2 bad arguments).
public struct AppRunOutput: Equatable, Sendable {
    public var text: String
    public var status: Int32
    public init(text: String, status: Int32) { self.text = text; self.status = status }
}

extension PolymerApplication {
    /// Runs a headless command line in-process: installs headless OS services
    /// (paths from `--data`, or the fixed `/headless` ones), makes the app, and
    /// renders, prints or self-tests. The previous services are put back after.
    public static func runHeadless(_ cl: AppCommandLine) -> AppRunOutput {
        let saved = (Platform.paths, Platform.fileDialogs, Platform.mediaControls, Platform.systemMenu, Platform.notifications, Platform.power)
        // Nothing a headless run does reaches the user's desktop: no Finder window, no clipboard, no sound, no request.
        let desktop = (Platform.workspace, Platform.http, Platform.clipboard, Platform.audioOutput)
        let accounts = (Platform.secrets, Platform.webSignIn, Platform.systemMusic)
        Platform.installServices(workspace: HeadlessWorkspace(), http: HeadlessHTTPClient(),
                                 secrets: HeadlessSecretStore(), webSignIn: HeadlessWebSignIn(), systemMusic: HeadlessSystemMusic())
        Platform.installDesktop(clipboard: InMemoryClipboard(), audioOutput: HeadlessAudioOutputBackend())
        Platform.installServices(
            paths: cl.dataDirectory.map(AppPaths.scratch) ?? .headless, fileDialogs: HeadlessFileDialogs(),
            mediaControls: HeadlessMediaControls(), systemMenu: HeadlessSystemMenu(),
            notifications: HeadlessNotifications(), power: HeadlessPowerAssertion())
        defer {
            Platform.installServices(paths: saved.0, fileDialogs: saved.1, mediaControls: saved.2,
                                     systemMenu: saved.3, notifications: saved.4, power: saved.5, workspace: desktop.0, http: desktop.1,
                                     secrets: accounts.0, webSignIn: accounts.1, systemMusic: accounts.2)
            Platform.installDesktop(clipboard: desktop.2, audioOutput: desktop.3)
        }

        let app = Self()
        let screens = ScreenRegistry()
        app.registerScreens(in: screens)
        let tests = app.selfTests
        let screenList = screens.names.isEmpty ? "(none)" : screens.names.joined(separator: ", ")

        if cl.listScreens {
            var out = "screens:\n"
            for s in screens.allScreens {
                out += "  \(s.name)  \(fmt(s.defaultSize.width))x\(fmt(s.defaultSize.height)) @\(fmt(s.defaultScale))x"
                out += s.description.isEmpty ? "\n" : "  \(s.description)\n"
            }
            out += "windows:\n"
            out += "  \(app.windowConfig.id)  \(fmt(app.windowConfig.initialSize.width))x\(fmt(app.windowConfig.initialSize.height))  \(app.windowConfig.title)\n"
            for w in app.windows {
                let c = w.windowConfig
                out += "  \(c.id)  \(fmt(c.initialSize.width))x\(fmt(c.initialSize.height))  \(c.title)\n"
            }
            out += "self-tests:\n"
            for t in tests { out += "  \(t.name)" + (t.description.isEmpty ? "\n" : "  \(t.description)\n") }
            return AppRunOutput(text: out, status: 0)
        }

        if let name = cl.selfTest {
            guard let test = tests.first(where: { $0.name == name }) else {
                let names = tests.isEmpty ? "(none; the app's `selfTests` is empty)" : tests.map(\.name).joined(separator: ", ")
                return AppRunOutput(text: "No self-test named \"\(name)\". Self-tests: \(names).\n", status: 2)
            }
            var failures: [String]
            do { failures = try test.run() } catch { failures = ["threw: \(error)"] }
            var out = failures.map { "FAIL \(name): \($0)\n" }.joined()
            out += failures.isEmpty ? "self-test \(name): passed\n" : "self-test \(name): \(failures.count) failures\n"
            return AppRunOutput(text: out, status: failures.isEmpty ? 0 : 1)
        }

        let host: WindowHost
        let inspect: String
        var manager: WindowManager?  // kept for the run: windows' environment actions reach it weakly
        if let name = cl.screen {
            guard let d = screens.screen(named: name) else {
                return AppRunOutput(text: "No screen named \"\(name)\". Screens: \(screenList). Apps add screens in `registerScreens(in:)`.\n", status: 2)
            }
            host = WindowHost(tree: d.makeTree(cl.size ?? d.defaultSize, cl.scale ?? d.defaultScale),
                              commands: app.commands, settings: app.settings, backgroundColor: app.backgroundColor)
            inspect = "--screen \(name) --tree"
        } else if let id = cl.window {
            // Opened through a headless window server, as a real run would open it.
            let m = app.makeWindowManager(runner: HeadlessWindowServer(scale: cl.scale ?? 1),
                                          framesFile: cl.dataDirectory != nil ? app.windowFramesFile : nil)
            manager = m
            guard m.open(id), let opened = m.hosts[id] else {
                return AppRunOutput(text: (m.lastError ?? "Cannot open window \"\(id)\".") + "\n", status: 2)
            }
            host = opened
            if let size = cl.size { host.tree.proposedSize = ProposedViewSize(size) }
            if let scale = cl.scale { host.tree.environment.displayScale = scale }
            inspect = "--window \(id) --tree"
        } else {
            host = app.makeHost()
            if let size = cl.size { host.tree.proposedSize = ProposedViewSize(size) }
            if let scale = cl.scale { host.tree.environment.displayScale = scale }
            inspect = "--tree"
        }
        for step in cl.steps {
            do { try host.tree.apply(step, inspect: inspect) } catch {
                return AppRunOutput(text: error.message + "\n", status: error.status)
            }
        }
        host.tree.update()
        // A frame shows the settled state: animations started by the steps (a menu fading in,
        // a hover) run to their end first.
        if !cl.steps.isEmpty {
            for _ in 0..<60 where host.tree.tick(1.0 / 30) {}
            host.tree.update()
        }
        var out = ""
        if let path = cl.renderPath {
            do { try Platform.files.write(PNG.encode(host.tree.render(background: host.backgroundColor)), to: path) } catch {
                return AppRunOutput(text: "Cannot write \(path): \(error). Check the folder exists.\n", status: 1)
            }
        }
        if cl.printTree { out += host.tree.elementTree }
        withExtendedLifetime(manager) {}
        return AppRunOutput(text: out, status: 0)
    }
}

/// 1240 rather than 1240.0 in listings.
private func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }
