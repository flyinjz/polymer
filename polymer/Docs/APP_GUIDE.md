# Writing an app on Polymer

A Polymer app is the same source and the same `Package.swift` on every OS.
`Examples/MiniApp` is the working reference; `polymer check app.purity`
holds it (and every package under `Examples/`) to the rules below. Check
an app elsewhere with `polymer check app.purity --path ~/MyApp`.

## Package.swift

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MyApp",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Polymer", path: "../polymer")], // or a git URL
    targets: [
        .executableTarget(name: "MyApp", dependencies: [.product(name: "Polymer", package: "Polymer")]),
    ]
)
```

More targets (for example a shared `Core`) are fine; each depends on
`Polymer` and nothing per OS.

## Entry point

```swift
import Polymer

@main
struct MyApp: PolymerApplication {
    let font = Font(/* a FontFace */, size: 13)
    var windowConfig: WindowConfig { WindowConfig(title: "MyApp") }
    func makeBody() -> some View {
        Text("Hello").font(font)
    }
}
```

`main()` comes from Polymer: it installs the OS backends, calls `init()`
and runs the window. `commands`, `settings`, `windowConfig`,
`backgroundColor`, `registerScreens(in:)` and `selfTests` have defaults.

## Headless runs (verify every screen without a window)

Register named states of the app as screens, and app checks as self-tests:

```swift
func registerScreens(in screens: ScreenRegistry) {
    screens.register(name: "main-empty", defaultSize: Size(width: 1240, height: 780), defaultScale: 2) {
        MainWindow(model: .empty)
    }
}
var selfTests: [AppSelfTest] {
    [AppSelfTest("core") { CoreChecks.run() }]   // returns the failures; [] passes
}
```

Flags (no window opens; `MyApp --nope` prints them all):

- `--headless-render out.png` renders a frame; `--tree` prints the element
  tree (both may be given).
- `--screen <name>` uses a registered screen instead of the window body;
  `--size WxH` (points) and `--scale N` override its size and scale.
- Input steps, applied in order first, as in `polymer tree`: `--click
  "text"`, `--click-id id`, `--right-click "text"`, `--right-click-id id`,
  `--key K`, `--scroll N`, `--hover "text"`, `--press "text"`.
- `--list-screens` lists screens (default size and scale) and self-tests.
- `--self-test <name>` runs one; exit status 1 and a `FAIL` line per failure.
- `--data <dir>` points `Platform.paths` under `dir` (`appData` = `dir`,
  so the app's folder is `dir/<app name>`). Headless runs never see the
  real folders: without `--data` they get `AppPaths.headless`. `--data`
  also works when opening the window.

Exit status: 0 ok, 1 failed (step matched nothing, self-test failed),
2 bad arguments (unknown screen or option).

Compare a render with a reference:

```
MyApp --screen main-empty --size 1240x780 --scale 2 --data /tmp/x --headless-render out.png
polymer diff out.png Reference/main-empty.png --mask main-empty.mask.png --ignore-color #FFFF00 --max-mean 2 --heat heat.png
polymer diff --dir out/ Reference/ --max-mean 2      # by file name; <name>.mask.png used as the mask
```

`polymer diff` prints the mean and largest error per channel (0-255); the
headline is the mean over R, G and B, and `--max-mean` fails above it.
Mask pixels with any nonzero R, G or B are left out, as are pixels of an
`--ignore-color` in either image; `--region x,y,w,h` limits the
comparison. `polymer zoom` then crops a region to look at.

## Rules

- Import only `Polymer` (it re-exports Observation and everything else).
- No `#if os`, `#if canImport`, `#if arch`, and no `.when(platforms:)`.
- Need something from the OS that Polymer lacks? Add it to Polymer behind
  an interface (a backend per OS), not to the app.
- No Foundation, no SwiftUI, no AppKit, no Win32, no third-party packages
  (the manifest's only `.package` is Polymer).
- Polymer has no bundled default font yet; load a `FontFace` from the
  app's own files.
