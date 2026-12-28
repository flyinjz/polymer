import Polymer

/// Nerd Symbols codepoints for the window chrome and the player bar, through the icon pack
/// (Settings → Appearance → Icons): each is an icon role of meimei's `IconRoles`. With the
/// default pack and no override a role keeps the code drawn here since wave 1 (the look the
/// references were made with); another pack or a per-icon choice replaces it (`IconTheme`).
@MainActor
enum Glyph {
    static var play: String { IconTheme.shared.glyph("play.fill", 0xF040A) }
    static var pause: String { IconTheme.shared.glyph("pause.fill", 0xF03E4) }
    static var previous: String { IconTheme.shared.glyph("backward.fill", 0xF048) }
    static var next: String { IconTheme.shared.glyph("forward.fill", 0xF051) }
    static var shuffle: String { IconTheme.shared.glyph("shuffle", 0xF049D) }
    static var repeatAll: String { IconTheme.shared.glyph("repeat", 0xF0456) }
    static var repeatOne: String { IconTheme.shared.glyph("repeat.1", 0xF0458) }
    static var lyrics: String { IconTheme.shared.glyph("quote.bubble", 0xF1022) }
    static var queue: String { IconTheme.shared.glyph("list.bullet", 0xF0279) }
    static var equalizer: String { IconTheme.shared.glyph("slider.vertical.3", 0xF1543) }
    static var volume: String { IconTheme.shared.glyph("speaker.wave.3.fill", 0xF057E) }
    static var volumeOff: String { IconTheme.shared.glyph("speaker.slash.fill", 0xF0581) }
    static var search: String { IconTheme.shared.glyph("magnifyingglass", 0xF0349) }
    static var library: String { IconTheme.shared.glyph("music.note.house", 0xF0333) }
    static var brush: String { IconTheme.shared.glyph("paintbrush.pointed", 0xF00E3) }
    static var settings: String { IconTheme.shared.glyph("gearshape", 0xF08BB) }

    /// Any icon role (`IconRoles`) as a character in the symbol font.
    static func role(_ name: String) -> String { IconTheme.shared.glyph(name) }

    /// The tooltip of an icon button showing `glyph`.
    static func help(_ glyph: String) -> String {
        switch glyph {
        case play: "Play"
        case pause: "Pause"
        case previous: "Previous"
        case next: "Next"
        case shuffle: "Shuffle"
        case repeatAll: "Repeat"
        case repeatOne: "Repeat One"
        case lyrics: "Lyrics"
        case queue: "Up Next"
        case equalizer: "Equalizer"
        case volume, volumeOff: "Mute"
        case library: "Library Manager"
        case brush: "Customize"
        case settings: "Settings"
        default: ""
        }
    }
}

/// The icon pack, icon size and per-icon choices in force (meimei `IconTheme`), fed from the
/// settings (`apply`). Views read glyphs through it, so a change redraws only icon users.
@MainActor
@Observable
final class IconTheme {
    static let shared = IconTheme()

    private(set) var pack = AppSettingsData().iconPack
    private(set) var scale = 1.0
    private(set) var overrides: [String: UInt32] = [:]

    func apply(_ d: AppSettingsData) {
        if pack != d.iconPack { pack = d.iconPack }
        if scale != d.iconScale { scale = d.iconScale }
        if overrides != d.iconOverrides { overrides = d.iconOverrides }
    }

    /// How large icons draw against the design's size: the setting, times what evens out the packs
    /// (Font Awesome and Octicons fill more of their box than Material).
    var drawnScale: Double { scale * pack.opticalScale }

    /// meimei: the override, else the pack's code, else Material's.
    func code(for role: String) -> UInt32? {
        overrides[role] ?? pack.table[role] ?? IconPackTables.material[role]
    }

    /// The role's glyph; `stock` is what the default pack draws when unchanged (see `Glyph`).
    func glyph(_ role: String, _ stock: UInt32? = nil) -> String {
        (overrides[role] ?? (pack == .material ? stock : nil) ?? code(for: role) ?? 0x25A1).glyphString
    }

    /// Every icon role, for the icon editor.
    static var roles: [String] { IconPackTables.material.keys.sorted() }
}

extension IconPack {
    /// The pack's codes, one for every role.
    var table: [String: UInt32] {
        switch self {
        case .material: IconPackTables.material
        case .materialOutline: IconPackTables.materialOutline
        case .materialFilled: IconPackTables.materialFilled
        case .materialCircle: IconPackTables.materialCircle
        case .materialBox: IconPackTables.materialBox
        case .codicons: IconPackTables.codicons
        case .fontAwesome: IconPackTables.fontAwesome
        case .octicons: IconPackTables.octicons
        default: Self.drawn[self] ?? [:]
        }
    }
}

extension IconPack {
    /// The tables of the packs in I2SIcons.ttf.
    private static let drawn: [IconPack: [String: UInt32]] = IconPackCodes.bases.mapValues { base in
        Dictionary(uniqueKeysWithValues: IconPackCodes.order.enumerated().map { ($1, base + UInt32($0)) })
    }
}

extension IconPack {
    var opticalScale: Double {
        switch self {
        case .fontAwesome: 0.84
        case .octicons: 0.88
        case .codicons: 0.96
        default: 1
        }
    }
}

extension Fonts {
    /// The second icon font (Phosphor, Tabler, Material Symbols, Remix, Carbon), behind the first wherever icons are drawn:
    /// their codes never meet.
    static let icons = [face("I2SIcons.ttf")]
}

extension Font {
    /// The icon font at `size`, in the pack's and the setting's scale.
    @MainActor static func icon(_ size: Double) -> Font {
        Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: size * IconTheme.shared.drawnScale, fallbacks: Fonts.icons)
    }
}

extension UInt32 {
    /// A code point as a one-character string ("□" when it is not one).
    var glyphString: String { Unicode.Scalar(self).map { String(Character($0)) } ?? "\u{25A1}" }
}
