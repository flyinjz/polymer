import Polymer

/// Bundled faces live in `Resources/Fonts`, found through `Platform.resource(named:)`
/// (beside `Package.swift` under SwiftPM, in the app bundle or app folder otherwise), from any folder.
/// Each file is read once; Customize looks faces up by family and weight, and back.
@MainActor
enum Fonts {
    private static var cache: [String: FontFace] = [:]
    private static var names: [ObjectIdentifier: String] = [:]

    static func face(_ name: String) -> FontFace {
        if let f = cache[name] { return f }
        if let path = Platform.resource(named: Path.join("Fonts", name)),
           let bytes = try? Platform.files.read(path), let face = try? FontFace(data: bytes) {
            cache[name] = face
            names[ObjectIdentifier(face)] = name
            return face
        }
        Platform.process.writeStandardError("I2S: cannot find Fonts/\(name) in \(Platform.resourcesPath).\n")
        Platform.process.exit(1)
    }

    static func face(_ family: AppFontFamily, _ weight: TextWeight) -> FontFace { face(family.file(weight)) }

    /// The family and weight of a bundled face (nil for the symbol font).
    static func style(of face: FontFace) -> (AppFontFamily, TextWeight)? {
        guard let name = names[ObjectIdentifier(face)] else { return nil }
        for family in AppFontFamily.allCases {
            for weight in TextWeight.allCases where family.file(weight) == name { return (family, weight) }
        }
        return nil
    }
}
