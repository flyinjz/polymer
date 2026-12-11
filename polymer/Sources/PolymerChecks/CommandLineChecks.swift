// The app command line's `--music <dir>` option: parsed, needs a value, and
// does not by itself make a run headless.
import PolymerApp

@MainActor let commandLineChecks: [Check] = [
    Check("app.commandline.music") { c in
        let cl = try AppCommandLine.parse(["--music", "/scratch/Music", "--data", "/scratch/Data", "--tree"])
        c.expectEqual(cl.musicDirectory, "/scratch/Music", "--music sets musicDirectory")
        c.expectEqual(cl.dataDirectory, "/scratch/Data", "--data beside --music")
        c.expect(cl.isHeadless, "--tree run is headless")
        let window = try AppCommandLine.parse(["--music", "/m"])
        c.expectEqual(window.musicDirectory, "/m", "--music alone")
        c.expect(!window.isHeadless, "--music alone opens the window")
        c.expectEqual(try AppCommandLine.parse([]).musicDirectory, nil, "no --music, no folder")
        do {
            _ = try AppCommandLine.parse(["--music"])
            c.fail("--music without a folder is accepted")
        } catch {
            c.expect("\(error)".hasPrefix("--music needs a value."), "error says what is wrong: \("\(error)".prefix(40))")
            c.expect("\(error)".contains("--music <dir>"), "error shows the usage line for --music")
        }
    },
]
