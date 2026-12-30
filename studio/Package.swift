// swift-tools-version: 6.2
// The whole manifest: one file, the same on every OS. Depends only on Polymer.
import PackageDescription

let package = Package(
    name: "PolymerStudio",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Polymer", path: "../polymer")],
    targets: [.executableTarget(name: "PolymerStudio", dependencies: [.product(name: "Polymer", package: "Polymer")])]
)
