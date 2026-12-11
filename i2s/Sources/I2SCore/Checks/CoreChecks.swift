import Polymer

/// The core's checks, run by `I2S --self-test core`. Each group lives in its
/// own file and is called from `run`; `check` records a failure instead of stopping.
public enum CoreChecks {
    nonisolated(unsafe) private static var problems: [String] = []
    nonisolated(unsafe) static var passed = 0

    static func check(_ condition: Bool, _ label: String, _ detail: @autoclosure () -> String = "") {
        if condition { passed += 1 } else { problems.append("\(label) \(detail())") }
    }

    /// Runs every group in the scratch folder `dir` and returns the failures (empty when all pass).
    public static func run(dir: String) -> [String] {
        problems = []
        passed = 0
        dataChecks(dir)
        appearanceChecks(dir)
        return problems
    }
}
