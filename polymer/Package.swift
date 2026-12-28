// swift-tools-version: 6.2
// Polymer: module layout from Docs/DESIGN.md §3. Modules are added here as
// they get real code; the order below is the dependency order.
import PackageDescription

let package = Package(
    name: "Polymer",
    // macOS 15 and iOS 18 for the Synchronization module (Mutex, Atomic) used by view invalidation.
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "Polymer", targets: ["Polymer"]),
        // For apps built on Polymer: their own headless checks, and the per-OS backends they install at startup.
        .library(name: "PolymerChecks", targets: ["PolymerChecks"]),
        .library(name: "PolymerPlatformWindows", targets: ["PolymerPlatformWindows"]),
        .library(name: "PolymerPlatformMac", targets: ["PolymerPlatformMac"]),
        .library(name: "PolymerPlatformLinux", targets: ["PolymerPlatformLinux"]),
        .library(name: "PolymerPlatformIOS", targets: ["PolymerPlatformIOS"]),
        .executable(name: "polymer", targets: ["PolymerTools"]),
    ],
    targets: [
        // Geometry, colour, IDs, logging, bytes, compression, JSON. Standard library only.
        .target(name: "PolymerBase"),

        // Platform interfaces (files, process) and the per-OS backends.
        // Backends are the only place `#if os(...)` is allowed.
        .target(name: "PolymerPlatform", dependencies: ["PolymerBase"]),
        // uuid: the FOLDERID_*, CLSID_* and IID_* GUIDs WindowsServices uses (UNVERIFIED: may already be autolinked).
        // PolymerWindowsC: the SDK headers the WinSDK module leaves out (mmdeviceapi.h, audioclient.h).
        .target(name: "PolymerWindowsC"),
        .target(name: "PolymerPlatformWindows", dependencies: [
                    "PolymerPlatform",
                    .target(name: "PolymerWindowsC", condition: .when(platforms: [.windows])),
                ],
                linkerSettings: [.linkedLibrary("uuid", .when(platforms: [.windows]))]),
        .target(name: "PolymerPlatformMac", dependencies: ["PolymerPlatform"]),
        .target(name: "PolymerPlatformLinux", dependencies: ["PolymerPlatform"]),
        // iOS: UIKit window and touches, Metal present, RemoteIO audio; files and process from the Mac backend.
        .target(name: "PolymerPlatformIOS", dependencies: ["PolymerPlatform", "PolymerPlatformMac"]),

        // Font parsing, outlines, the analytic rasteriser, text rendering.
        .target(name: "PolymerText", dependencies: ["PolymerBase"]),

        // Images (PNG), display lists and the CPU reference renderer.
        .target(name: "PolymerRender", dependencies: ["PolymerBase", "PolymerText"]),

        // Shared GPU abstraction, glyph texture atlas, and DisplayList batch compiler.
        .target(name: "PolymerGPU", dependencies: ["PolymerBase", "PolymerText", "PolymerRender"]),
        // Metal backend for PolymerGPU. Builds everywhere; Metal code only on macOS.
        .target(name: "PolymerGPUMetal", dependencies: ["PolymerBase", "PolymerRender", "PolymerGPU"]),
        // Direct3D 12 backend for PolymerGPU. Builds everywhere; D3D12 code only on Windows.
        .target(name: "PolymerGPUD3D12", dependencies: ["PolymerBase", "PolymerRender", "PolymerGPU"],
                linkerSettings: [
                    .linkedLibrary("d3d12", .when(platforms: [.windows])),
                    .linkedLibrary("dxgi", .when(platforms: [.windows])),
                    .linkedLibrary("d3dcompiler", .when(platforms: [.windows])),
                ]),

        // Views, layout and state.
        .target(name: "PolymerUI", dependencies: ["PolymerBase", "PolymerText", "PolymerRender"]),

        // App runtime: commands, deterministic JSON settings, scenes, and screen registry.
        .target(name: "PolymerApp", dependencies: ["PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU", "PolymerUI"]),

        // Composable theme system, opt-in pgr design lint, themed controls, and Customize engine.
        .target(name: "PolymerDesign", dependencies: ["PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerUI", "PolymerApp"]),

        // 64-bit float real-time audio engine, lock-free SPSC queues, decoders, and DSP.
        .target(name: "PolymerAudio", dependencies: ["PolymerBase"]),

        // Picks this OS's backends (`PolymerBackends.installDefault()`). Like a backend,
        // the only other place `#if os(...)` and platform conditions are allowed.
        .target(name: "PolymerBackends", dependencies: [
            "PolymerBase", "PolymerPlatform",
            .target(name: "PolymerPlatformWindows", condition: .when(platforms: [.windows])),
            .target(name: "PolymerPlatformMac", condition: .when(platforms: [.macOS])),
            .target(name: "PolymerPlatformLinux", condition: .when(platforms: [.linux])),
            .target(name: "PolymerPlatformIOS", condition: .when(platforms: [.iOS])),
            .target(name: "PolymerGPUMetal", condition: .when(platforms: [.macOS, .iOS])),
            .target(name: "PolymerGPUD3D12", condition: .when(platforms: [.windows])),
        ]),

        // `import Polymer`: everything an app uses, backends included (`main()` installs them).
        .target(name: "Polymer", dependencies: [
            "PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU",
            "PolymerUI", "PolymerApp", "PolymerDesign", "PolymerAudio", "PolymerBackends",
        ]),

        // Checks run by `polymer check`, headless, the same on every OS.
        .target(name: "PolymerChecks", dependencies: [
            "PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU",
            "PolymerUI", "PolymerApp", "PolymerDesign", "PolymerAudio", "PolymerGPUMetal", "PolymerGPUD3D12",
        ]),

        // The `polymer` command.
        .executableTarget(
            name: "PolymerTools",
            dependencies: [
                "PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU",
                "PolymerUI", "PolymerApp", "PolymerDesign", "PolymerAudio", "PolymerChecks",
                "PolymerBackends",
            ]
        ),
    ]
)
