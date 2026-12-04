import Polymer

/// Bundled faces live in `Resources/Fonts`; run from the repository root.
enum Fonts {
    static func face(_ name: String) -> FontFace {
        if let bytes = try? Platform.files.read(Path.join("Resources/Fonts", name)), let face = try? FontFace(data: bytes) {
            return face
        }
        Platform.process.writeStandardError("I2S: cannot find Resources/Fonts/\(name). Run from the repository root.\n")
        Platform.process.exit(1)
    }
}
