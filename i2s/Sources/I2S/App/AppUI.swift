import Polymer

/// What the overlays and the Settings window show (meimei kept these in `SettingsNavigator` and
/// the main window's @State): whether the command palette is open, its search, the Settings page.
/// One object for every window, so ⌘K, ⌘, and the palette's commands reach them from anywhere.
@MainActor
@Observable
final class AppUI {
    var paletteOpen = false
    var settingsSection: SettingsSection = .general
    /// What the Privacy page is about to erase, while it asks.
    var erasing: ErasedData?
    /// The palette's search and results; kept between openings with its library index.
    let palette = PaletteModel()
    /// The main window's `openWindow`, for commands (they run outside any view).
    @ObservationIgnored var openWindow: OpenWindowAction?
    /// The main window's `run`, for commands that need it.
    @ObservationIgnored var run: (@MainActor (PaletteCommand) -> Void)?

    static let paletteCommand: CommandID = "app.commandPalette"
    static let settingsCommand: CommandID = "app.settings"

    /// Opens Settings, at `section` when given (meimei `SettingsNavigator.target`).
    func openSettings(_ section: SettingsSection? = nil) {
        if let section { settingsSection = section }
        openWindow?(id: AppWindows.settings)
    }

    /// ⌘K opens and closes the palette; ⌘, opens Settings (meimei's shortcuts).
    func register(in registry: CommandRegistry) {
        registry.register([
            Command(id: Self.paletteCommand, title: "Command Palette", category: "View", shortcut: KeyShortcut("k", modifiers: .command)) {
                self.paletteOpen.toggle()
            },
            Command(id: Self.settingsCommand, title: "Settings…", category: "App", shortcut: KeyShortcut(",", modifiers: .command)) {
                self.openSettings()
            },
            Command(id: "app.equalizer", title: "Equalizer", category: "View", shortcut: KeyShortcut("e", modifiers: [.command, .option])) {
                self.run?(.equalizer)
            },
            Command(id: "app.miniPlayer", title: "Mini Player", category: "View", shortcut: KeyShortcut("m", modifiers: [.command, .shift])) {
                self.run?(.miniPlayer)
            },
        ])
        registry.registerGroup(CommandGroup(id: "view", title: "View", items: [.command(Self.paletteCommand), .command("app.equalizer"), .command("app.miniPlayer"), .separator,
                                                                            .command(Self.settingsCommand)]))
    }
}

private enum AppUIKey: EnvironmentKey { static var defaultValue: AppUI? { nil } }

extension EnvironmentValues {
    var appUI: AppUI? {
        get { self[AppUIKey.self] }
        set { self[AppUIKey.self] = newValue }
    }
}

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
        // Last, the second icon font: an icon drawn anywhere finds its glyph (no text uses its codes).
        list += icons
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

    /// The family and weight of a bundled face (nil for the symbol font).
    static func style(of face: FontFace) -> (AppFontFamily, TextWeight)? {
        if let varied = variantStyle(of: face) { return varied }
        guard let name = names[ObjectIdentifier(face)] else { return nil }
        for family in AppFontFamily.allCases {
            for weight in TextWeight.allCases where family.file(weight) == name { return (family, weight) }
        }
        return nil
    }
}
