// The entry point every Polymer app gets from `@main struct MyApp: PolymerApplication`.
import PolymerBackends
import PolymerPlatform
import PolymerUI

extension PolymerApplication {
    /// Installs this OS's backends, makes the app and runs its window.
    ///
    /// Headless flags, for agents and checks (no window opens; see `AppCommandLine.usage`):
    /// `--headless-render <out.png>`, `--tree`, `--list-screens`, `--self-test <name>`,
    /// with `--screen <name> --size WxH --scale N --data <dir>` and input steps
    /// (`--click`, `--click-id`, `--right-click-id`, `--key`, `--scroll`, `--hover`, ...).
    /// `--window <id>` renders one of the app's `windows` instead of the main one.
    /// `--data <dir>` also works for a window run.
    public static func main() {
        PolymerBackends.installDefault()
        ViewTree.parallelWork = Platform.parallel
        let cl: AppCommandLine
        do { cl = try AppCommandLine.parse(Array(Platform.process.arguments.dropFirst())) } catch {
            Platform.process.writeStandardError("\(error)\n")
            Platform.process.exit(2)
        }
        if cl.isHeadless {
            let result = runHeadless(cl)
            if result.status == 0 { print(result.text, terminator: "") } else { Platform.process.writeStandardError(result.text) }
            Platform.process.exit(result.status)
        }
        if let dir = cl.dataDirectory { Platform.installServices(paths: .scratch(dir)) }
        do {
            guard let runner = Platform.windowRunner else {
                throw WindowError("No WindowRunner is installed for this OS; run headless (see --help options) instead.")
            }
            let app = Self()
            try app.makeWindowManager(runner: runner, framesFile: app.windowFramesFile).run()
        } catch {
            Platform.process.writeStandardError("\(error)\n")
            Platform.process.exit(1)
        }
    }
}
