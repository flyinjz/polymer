import Polymer

/// Bundled faces live in `Resources/Fonts`, found through `Platform.resource(named:)`
/// (beside `Package.swift` under SwiftPM, in the app bundle or app folder otherwise), from any folder.
/// Each file is read once; Customize looks faces up by family and weight, and back.
@MainActor
enum Fonts {
    private static var cache: [String: FontFace] = [:]
    private static var names: [ObjectIdentifier: String] = [:]
    private static var cachedFallbacks: [FontFace]?

    /// Ordered fallback faces for glyphs missing from the primary face (Cyrillic/Greek via
    /// bundled Inter, then OS CJK/Unicode system faces when running outside headless tests).
    static var fallbacks: [FontFace] {
        if let cachedFallbacks { return cachedFallbacks }
        var list: [FontFace] = [face("Inter-Regular.otf")]
        for path in Platform.paths.fallbackFontPaths {
            if let bytes = try? Platform.files.read(path), let f = try? FontFace(data: bytes) {
                list.append(f)
            }
        }
        cachedFallbacks = list
        // Every Font made anywhere in the app (components, tables, lyrics, panel types) inherits
        // this chain, so foreign scripts never fall back to "?" because a helper forgot to pass it.
        Font.defaultFallbacks = list
        return list
    }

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
