// The entry point every Polymer app gets from `@main struct MyApp: PolymerApplication`.
import PolymerBackends

extension PolymerApplication {
    /// Installs this OS's backends, makes the app and runs its window.
    ///
    /// Headless flags, for agents and checks (no window opens; see `AppCommandLine.usage`):
    /// `--headless-render <out.png>`, `--tree`, `--list-screens`, `--self-test <name>`,
    /// with `--screen <name> --size WxH --scale N --data <dir>` and input steps
    /// (`--click`, `--click-id`, `--right-click-id`, `--key`, `--scroll`, `--hover`, ...).
    /// `--data <dir>` also works for a window run.
    public static func main() {
        PolymerBackends.installDefault()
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
            try Self().makeHost().run()
        } catch {
            Platform.process.writeStandardError("\(error)\n")
            Platform.process.exit(1)
        }
    }
}
