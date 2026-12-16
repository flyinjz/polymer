// swift-tools-version: 6.2
// The whole manifest: one file, the same on every OS. Depends only on Polymer.
import PackageDescription

let package = Package(
    name: "I2S",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Polymer", path: "../polymer")],
    targets: [
        .target(
            name: "I2SCore",
            dependencies: [.product(name: "Polymer", package: "Polymer")]
        ),
        .executableTarget(
            name: "I2S",
            dependencies: ["I2SCore", .product(name: "Polymer", package: "Polymer")],
            // Windows gives the main thread 1 MB of stack (macOS 8 MB); a debug build's
            // view-tree update recurses deeper than that. Same 8 MB as macOS.
            linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]
        ),
    ]
)
