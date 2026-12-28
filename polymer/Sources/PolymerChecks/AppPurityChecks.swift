// Apps are pure Polymer: the same source and Package.swift on every OS,
// importing only Polymer. Scans every package under Examples/, plus any app
// package given with `polymer check app.purity --path <dir>` (for example ~/i2s).
import PolymerBase
import PolymerPlatform

/// Problems in one Swift file of an app: per-OS conditions, platform conditions, foreign imports.
/// `isManifest` is true for Package.swift, which may also import PackageDescription.
func appPurityProblems(_ text: String, file: String, isManifest: Bool) -> [String] {
    let allowed: Set<String> = isManifest ? ["PackageDescription"] : ["Polymer", "Swift"]
    let declKinds: Set<String> = ["struct", "class", "enum", "protocol", "typealias", "func", "var", "let"]
    var problems: [String] = []
    var lineNumber = 0
    for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
        lineNumber += 1
        let line = raw.trimmingPrefix(while: { $0 == " " || $0 == "\t" })
        if line.hasPrefix("//") { continue }
        let at = "\(file):\(lineNumber)"
        if line.hasPrefix("#if") || line.hasPrefix("#elseif") {
            for c in ["os(", "canImport(", "arch(", "targetEnvironment("] where line.contains(c) {
                problems.append("\(at): `\(line)` makes the app differ per OS. Remove it; per-OS code belongs in a Polymer backend (Sources/PolymerPlatform<OS>), reached through a Polymer interface.")
                break
            }
        }
        if isManifest, line.contains(".package("), !line.lowercased().contains("polymer") {
            problems.append("\(at): `\(line)` adds a package other than Polymer. An app depends only on the `Polymer` package; write the code in the app or add it to Polymer behind an interface.")
        }
        if line.contains(".when(platforms") {
            problems.append("\(at): `.when(platforms:` gives the app a different Package.swift per OS. Depend only on the `Polymer` product; Polymer picks the backends itself.")
        }
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        if let i = words.firstIndex(of: "import") {
            var j = i + 1
            if j < words.count, declKinds.contains(String(words[j])) { j += 1 }
            if j < words.count {
                let module = String(words[j].split(separator: ".").first ?? words[j])
                if !allowed.contains(module) {
                    problems.append(isManifest
                        ? "\(at): `import \(module)` in Package.swift. A manifest imports only PackageDescription."
                        : "\(at): `import \(module)`. Apps import only Polymer (it re-exports Observation and everything else an app uses). If Polymer lacks something, add it to Polymer behind its own interface instead of importing an OS or third-party module.")
                }
            }
        }
    }
    return problems
}

/// App packages to scan besides Examples/* (`polymer check app.purity --path <dir>`).
public enum AppPurity {
    @MainActor public static var extraPackages: [String] = []
}

/// Swift files under `dir`, skipping build folders and hidden entries.
func swiftFiles(in dir: String) -> [String] {
    guard let names = try? Platform.files.list(dir) else { return [] }
    var out: [String] = []
    for name in names where !name.hasPrefix(".") {
        let path = Path.join(dir, name)
        if name.hasSuffix(".swift") { out.append(path) } else { out += swiftFiles(in: path) }
    }
    return out
}

/// Checks one app package: every Swift file in it (Package.swift files as manifests).
/// `shown` is how the package's folder is named in messages.
@MainActor func checkAppPackage(_ dir: String, shown: String, _ c: inout CheckContext) throws {
    guard Platform.files.exists(Path.join(dir, "Package.swift")) else {
        c.fail("\(shown) has no Package.swift. An app is its own package depending on the `Polymer` product.")
        return
    }
    let files = swiftFiles(in: dir)
    var problems: [String] = []
    for file in files {
        let name = shown + "/" + file.dropFirst(dir.count + 1)
        problems += appPurityProblems(try Platform.files.readText(file), file: name, isManifest: Path.fileName(file) == "Package.swift")
    }
    c.expect(files.count > 1, "\(shown) has no Swift sources besides Package.swift.")
    for p in problems { c.fail(p) }
    c.note("\(shown): \(files.count) Swift files, \(problems.count) purity problems")
}

@MainActor public let appPurityChecks: [Check] = [
    Check("app.purity") { c in
        // The rule itself: a clean app passes, each kind of leak is caught.
        let clean = "import Polymer\r\n// #if os(macOS) in a comment is fine\n@main struct A: PolymerApplication {}\n"
        c.expect(appPurityProblems(clean, file: "A.swift", isManifest: false).isEmpty, "a pure app is reported as impure")
        let dirty = "import Foundation\r\nimport struct Darwin.FILE\n#if os(Windows)\n#endif\n"
        c.expectEqual(appPurityProblems(dirty, file: "B.swift", isManifest: false).count, 3, "problems in an impure app")
        let manifest = "import PackageDescription\n.target(name: \"X\", condition: .when(platforms: [.macOS]))\n"
        c.expectEqual(appPurityProblems(manifest, file: "Package.swift", isManifest: true).count, 1, "problems in an impure manifest")
        let deps = "dependencies: [.package(name: \"Polymer\", path: \"../polymer\"),\n.package(url: \"https://example.com/x.git\", from: \"1.0.0\")]\n"
        c.expectEqual(appPurityProblems(deps, file: "Package.swift", isManifest: true).count, 1, "a package other than Polymer in a manifest")

        // Every example app in the repository.
        let examples = Path.join(c.root, "Examples")
        let apps = (try? Platform.files.list(examples))?.filter { !$0.hasPrefix(".") } ?? []
        c.expect(!apps.isEmpty, "no example apps under Examples/; Examples/MiniApp proves an app needs only `import Polymer`.")
        for app in apps { try checkAppPackage(Path.join(examples, app), shown: "Examples/\(app)", &c) }
        for dir in AppPurity.extraPackages {
            let trimmed = dir.hasSuffix("/") ? String(dir.dropLast()) : dir
            try checkAppPackage(trimmed, shown: trimmed, &c)
        }
    },
]
