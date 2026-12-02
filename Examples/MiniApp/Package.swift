// swift-tools-version: 6.2
// The whole manifest of a Polymer app: one file, the same on every OS.
import PackageDescription

let package = Package(
    name: "MiniApp",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Polymer", path: "../..")],
    targets: [
        .executableTarget(name: "MiniApp", dependencies: [.product(name: "Polymer", package: "Polymer")]),
    ]
)
