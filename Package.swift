// swift-tools-version: 6.2
// Polymer: module layout from Docs/DESIGN.md §3. Modules are added here as
// they get real code; the order below is the dependency order.
import PackageDescription

let package = Package(
    name: "Polymer",
    // macOS 15 for the Synchronization module (Mutex, Atomic) used by view invalidation.
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Polymer", targets: ["Polymer"]),
        // For apps built on Polymer: their own headless checks, and the per-OS backends they install at startup.
        .library(name: "PolymerChecks", targets: ["PolymerChecks"]),
        .library(name: "PolymerPlatformWindows", targets: ["PolymerPlatformWindows"]),
        .library(name: "PolymerPlatformMac", targets: ["PolymerPlatformMac"]),
        .library(name: "PolymerPlatformLinux", targets: ["PolymerPlatformLinux"]),
        .executable(name: "polymer", targets: ["PolymerTools"]),
    ],
    targets: [
        // Geometry, colour, IDs, logging, bytes, compression, JSON. Standard library only.
        .target(name: "PolymerBase"),

        // Platform interfaces (files, process) and the per-OS backends.
        // Backends are the only place `#if os(...)` is allowed.
        .target(name: "PolymerPlatform", dependencies: ["PolymerBase"]),
        .target(name: "PolymerPlatformWindows", dependencies: ["PolymerPlatform"]),
        .target(name: "PolymerPlatformMac", dependencies: ["PolymerPlatform"]),
        .target(name: "PolymerPlatformLinux", dependencies: ["PolymerPlatform"]),

        // Font parsing, outlines, the analytic rasteriser, text rendering.
        .target(name: "PolymerText", dependencies: ["PolymerBase"]),

        // Images (PNG), display lists and the CPU reference renderer.
        .target(name: "PolymerRender", dependencies: ["PolymerBase", "PolymerText"]),

        // Shared GPU abstraction, glyph texture atlas, and DisplayList batch compiler.
        .target(name: "PolymerGPU", dependencies: ["PolymerBase", "PolymerText", "PolymerRender"]),

        // Views, layout and state.
        .target(name: "PolymerUI", dependencies: ["PolymerBase", "PolymerText", "PolymerRender"]),

        // App runtime: commands, deterministic JSON settings, scenes, and screen registry.
        .target(name: "PolymerApp", dependencies: ["PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerUI"]),

        // Composable theme system, opt-in pgr design lint, themed controls, and Customize engine.
        .target(name: "PolymerDesign", dependencies: ["PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerUI", "PolymerApp"]),

        // 64-bit float real-time audio engine, lock-free SPSC queues, decoders, and DSP.
        .target(name: "PolymerAudio", dependencies: ["PolymerBase"]),

        // `import Polymer`: everything an app uses.
        .target(name: "Polymer", dependencies: [
            "PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU",
            "PolymerUI", "PolymerApp", "PolymerDesign", "PolymerAudio",
        ]),

        // Checks run by `polymer check`, headless, the same on every OS.
        .target(name: "PolymerChecks", dependencies: [
            "PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU",
            "PolymerUI", "PolymerApp", "PolymerDesign", "PolymerAudio",
        ]),

        // The `polymer` command.
        .executableTarget(
            name: "PolymerTools",
            dependencies: [
                "PolymerBase", "PolymerPlatform", "PolymerText", "PolymerRender", "PolymerGPU",
                "PolymerUI", "PolymerApp", "PolymerDesign", "PolymerAudio", "PolymerChecks",
                .target(name: "PolymerPlatformWindows", condition: .when(platforms: [.windows])),
                .target(name: "PolymerPlatformMac", condition: .when(platforms: [.macOS])),
                .target(name: "PolymerPlatformLinux", condition: .when(platforms: [.linux])),
            ]
        ),
    ]
)
