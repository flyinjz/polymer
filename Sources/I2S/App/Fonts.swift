import Polymer

/// Bundled faces live in `Resources/Fonts`, found through `Platform.resource(named:)`
/// (beside `Package.swift` under SwiftPM, in the app bundle or app folder otherwise), from any folder.
enum Fonts {
    static func face(_ name: String) -> FontFace {
        if let path = Platform.resource(named: Path.join("Fonts", name)),
           let bytes = try? Platform.files.read(path), let face = try? FontFace(data: bytes) {
            return face
        }
        Platform.process.writeStandardError("I2S: cannot find Fonts/\(name) in \(Platform.resourcesPath).\n")
        Platform.process.exit(1)
    }
}
