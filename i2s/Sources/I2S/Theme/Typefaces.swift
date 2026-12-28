import Polymer

// The styles inside a typeface: its versions (Condensed, Display, Argon …), weights and italics. The files are in
// `Resources/Fonts/Families` (`Tools/Fonts/make_fonts.py`): a variable font holds every weight in one file, others
// have a file a style. Bold is the heaviest offered (owner). A typeface left as it is draws from the
// light, regular and bold files it always had.

/// A choice inside a typeface. The defaults are the typeface as designed into the app.
struct FontVariant: Codable, Hashable, Sendable {
    /// `FontCut.id`; empty for the typeface's first version.
    var cut = ""
    /// 100 to 700, what regular text is set in; 0 for the typeface's own regular.
    var weight = 0
    var italic = false

    var isDefault: Bool { self == FontVariant() }

    init(cut: String = "", weight: Int = 0, italic: Bool = false) { self.cut = cut; self.weight = weight; self.italic = italic }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cut = (try? c.decodeIfPresent(String.self, forKey: .cut)) ?? ""
        weight = (try? c.decodeIfPresent(Int.self, forKey: .weight)) ?? 0
        italic = (try? c.decodeIfPresent(Bool.self, forKey: .italic)) ?? false
    }
}

/// One version of a typeface and the styles it has.
struct FontCut: Identifiable, Sendable {
    enum Source: Sendable {
        /// A variable font, and the one its italics are in. `axes` are this version's fixed axes, `slant` what italics add.
        case variable(String, italic: String?, axes: [String: Double] = [:], slant: [String: Double] = [:])
        /// `<stem>-<weight>.ttf`, italics with an `i` after the weight.
        case styles(String)
    }
    var id = ""
    let label: String
    let source: Source
    let weights: [Int]
    var italics = true

    /// The nearest weight this version has.
    func nearest(_ w: Int) -> Int { weights.min { abs($0 - w) < abs($1 - w) } ?? w }

    /// The weight a role takes when regular text is set in `regular`: bold stays clearly heavier, light a step lighter.
    func weight(for role: TextWeight, regular: Int) -> Int {
        let base = nearest(regular == 0 ? 400 : regular)
        return switch role {
        case .regular: base
        case .bold: regular == 0 ? nearest(700) : nearest(base + 300)
        case .light: regular == 0 ? nearest(300) : nearest(max(100, base - 100))
        }
    }
}

extension AppFontFamily {
    private static func steps(_ range: ClosedRange<Int>) -> [Int] { Array(stride(from: range.lowerBound, through: range.upperBound, by: 100)) }

    /// The typeface's versions, its usual one first.
    var cuts: [FontCut] {
        func variable(_ file: String, _ label: String, id: String = "", _ weights: ClosedRange<Int>, axes: [String: Double] = [:]) -> FontCut {
            FontCut(id: id, label: label, source: .variable("Families/\(file).ttf", italic: "Families/\(file)-Italic.ttf", axes: axes), weights: Self.steps(weights))
        }
        func styles(_ stem: String, _ label: String, id: String = "", _ weights: ClosedRange<Int>, italics: Bool = true) -> FontCut {
            FontCut(id: id, label: label, source: .styles("Families/" + stem), weights: Self.steps(weights), italics: italics)
        }
        switch self {
        case .plexSans: return [variable("IBMPlexSans", "Sans", 100...700), variable("IBMPlexSans", "Condensed", id: "condensed", 100...700, axes: ["wdth": 85]),
                                variable("IBMPlexSerif", "Serif", id: "serif", 100...700)]
        case .inter: return [variable("Inter", "Text", 100...700), variable("Inter", "Display", id: "display", 100...700, axes: ["opsz": 32])]
        case .iosevka: return [styles("Iosevka", "Normal", 100...700), styles("IosevkaExtended", "Extended", id: "extended", 100...700)]
        case .monaspiceNeon:
            return ["Neon", "Argon", "Xenon", "Radon", "Krypton"].map { cut in
                FontCut(id: cut == "Neon" ? "" : cut.lowercased(), label: cut,
                        source: .variable("Families/Monaspice\(cut).ttf", italic: "Families/Monaspice\(cut).ttf", slant: ["slnt": -11]), weights: Self.steps(200...700))
            }
        case .geist: return [variable("Geist", "Geist", 100...700)]
        case .geistMono: return [variable("GeistMono", "Geist Mono", 100...700)]
        case .blexMono: return [variable("IBMPlexMono", "Mono", 100...700)]
        case .jetBrainsMono: return [styles("JetBrainsMono", "JetBrains Mono", 100...700)]
        case .commitMono: return [styles("CommitMono", "Commit Mono", 200...700)]
        case .spaceGrotesk: return [styles("SpaceGrotesk", "Space Grotesk", 300...700, italics: false)]
        case .snPro: return [styles("SNPro", "SN Pro", 200...700)]
        case .satoshi: return [FontCut(label: "Satoshi", source: .variable("Families/Satoshi-Variable.ttf", italic: "Families/Satoshi-VariableItalic.ttf"),
                                       weights: Self.steps(300...700))]
        }
    }

    func cut(_ id: String) -> FontCut { let all = cuts; return all.first { $0.id == id } ?? all[0] }

    /// More than one style to choose from: what the Variant control needs to show.
    var hasVariants: Bool { cuts.count > 1 || cuts[0].weights.count > 1 || cuts[0].italics }

    /// Whether the files are here. Only Satoshi's may not be: its license keeps them out of the repository
    /// (`Tools/fetch_satoshi.sh`).
    @MainActor var isInstalled: Bool { self != .satoshi || Self.hasSatoshi }
    @MainActor private static let hasSatoshi = ["Satoshi-Variable.ttf", "Satoshi-VariableItalic.ttf"].allSatisfy { Platform.resource(named: "Fonts/Families/" + $0) != nil }

    /// The typeface that draws in this one's place while it is not installed.
    @MainActor var drawn: AppFontFamily { isInstalled ? self : .geist }

    /// Every typeface that can be chosen.
    @MainActor static var available: [AppFontFamily] { allCases.filter(\.isInstalled) }

    /// `v` as this typeface has it: "Regular", "Condensed Medium Italic".
    func describe(_ v: FontVariant) -> String {
        let c = cut(v.cut)
        var words = cuts.count > 1 && !c.id.isEmpty ? [c.label] : []
        let weight = c.weight(for: .regular, regular: v.weight), italic = v.italic && c.italics
        if weight != 400 || !(italic || !words.isEmpty) { words.append(Self.weightName(weight)) }
        if italic { words.append("Italic") }
        return words.joined(separator: " ")
    }

    static func weightName(_ w: Int) -> String {
        switch w {
        case ..<150: "Thin"
        case ..<250: "Extra Light"
        case ..<350: "Light"
        case ..<450: "Regular"
        case ..<550: "Medium"
        case ..<650: "Semibold"
        default: "Bold"
        }
    }
}

extension Fonts {
    private struct Style: Hashable { let family: AppFontFamily, role: TextWeight, variant: FontVariant }
    private static var styles: [Style: FontFace] = [:]
    private static var roles: [ObjectIdentifier: (AppFontFamily, TextWeight)] = [:]
    private static var bytes: [String: [UInt8]] = [:]

    /// `family` for a role of text (light, regular, bold) in the chosen variant. One face object for each, so
    /// `style(of:)` can tell a face's role again.
    static func face(_ family: AppFontFamily, _ role: TextWeight, _ variant: FontVariant = FontVariant()) -> FontFace {
        let family = family.drawn
        if variant.isDefault, let file = family.file(role) { return face(file) }
        let key = Style(family: family, role: role, variant: variant)
        if let f = styles[key] { return f }
        let cut = family.cut(variant.cut), weight = cut.weight(for: role, regular: variant.weight), italic = variant.italic && cut.italics
        let file: String, axes: [String: Double]
        switch cut.source {
        case .styles(let stem): file = "\(stem)-\(weight)\(italic ? "i" : "").ttf"; axes = [:]
        case .variable(let roman, let slanted, let fixed, let slant):
            file = italic ? slanted ?? roman : roman
            axes = fixed.merging(["wght": Double(weight)]) { $1 }.merging(italic ? slant : [:]) { $1 }
        }
        guard let data = data(file), let made = try? FontFace(data: data, variations: axes) else {
            Platform.process.writeStandardError("i2s: cannot read Fonts/\(file)\n")
            return face(AppFontFamily.plexSans.file(role)!)
        }
        styles[key] = made
        roles[ObjectIdentifier(made)] = (family, role)
        return made
    }

    private static var dotFace: FontFace?

    /// Doto, for dot-matrix times (`dotNumerals`): round dots at full weight (lighter ones fade out at these sizes). Geist Mono if the file is missing.
    static func dot(size: Double) -> Font {
        if dotFace == nil {
            dotFace = data("Families/Doto.ttf").flatMap { try? FontFace(data: $0, variations: ["wght": 900, "ROND": 100]) }
                ?? face(.geistMono, .regular)
        }
        return Font(dotFace ?? face(.geistMono, .regular), size: size, fallbacks: fallbacks)
    }

    /// The family and role of a face made by `face(_:_:_:)` with a variant.
    static func variantStyle(of face: FontFace) -> (AppFontFamily, TextWeight)? { roles[ObjectIdentifier(face)] }

    /// A font file's bytes, read once: every weight of a variable font shares them.
    private static func data(_ file: String) -> [UInt8]? {
        if let b = bytes[file] { return b }
        guard let path = Platform.resource(named: "Fonts/" + file), let b = try? Platform.files.read(path) else { return nil }
        bytes[file] = b
        return b
    }
}
