import Polymer

/// `I2S --self-test theme-*`: the theme model, the cover accent, settings and the window look.
/// Ports meimei Core/CoreChecks.swift `sharedData` (minus the dropped skins) and adds the theme's.
enum ThemeSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("theme-model", description: "Theme JSON round trip, lenient read, the default look's measured values") { model() },
         AppSelfTest("theme-accent", description: "Cover accent: deterministic on the fixture covers, monochrome and empty covers, modes, token override") { accent() },
         AppSelfTest("theme-settings", description: "settings.json round trip, lenient decode, meimei settings import") { settings() },
         AppSelfTest("theme-window", description: "Cover change derives the backdrop once; the main window draws the default look") { window(fonts) }]
    }

    static func model() -> [String] {
        var p: [String] = []
        let t = AppTheme()
        let back = (try? JSONEncoder().encode(t)).flatMap { try? JSONDecoder().decode(AppTheme.self, from: $0) }
        if back != t { p.append("the default theme does not round-trip through JSON") }
        var edited = t
        edited.colors.rowAlt = ThemeColor(0x123456, alpha: 0.5); edited.accentMode = .fixed; edited.backdrop = .solid
        edited.glass.backdropVeil = 0.3; edited.radius = 2
        if AppTheme.decodeLeniently(from: (try? JSONEncoder().encode(edited)) ?? []) != edited { p.append("an edited theme does not round-trip") }
        let json = (try? JSONEncoder().encodeJSON(t)) ?? .null
        if json["colors"]?["accent"]?.string != "#7961DE" || json["colors"]?["rowAlt"]?.string != "#FFFFFF06" {
            p.append("theme colours are not written as #RRGGBB / #RRGGBBAA: \(String(describing: json["colors"]))")
        }
        let partial = ##"{"backdrop":"neon","accentMode":"fixed","colors":{"accent":"#FF0000","line":"bad"},"glass":{"panelOpacity":0.4}}"##
        let read = AppTheme.decodeLeniently(from: Array(partial.utf8))
        if read.backdrop != .art || read.accentMode != .fixed || read.colors.accent != ThemeColor(0xFF0000)
            || read.glass.panelOpacity != 0.4 || read.glass.contentOpacity != 0.64 {
            p.append("lenient theme read keeps good keys and defaults the rest: got \(read)")
        }
        if AppTheme.decodeLeniently(from: Array("not json".utf8)) != AppTheme() { p.append("an unreadable theme file is the default") }
        // The default look, measured from Tests/Reference/main-default.png.
        let s = Skin.stock
        let want: [(String, Color, UInt32)] = [("background", s.bgVoid, 0x0A0A0A), ("line", s.hairline, 0xFFFFFF), ("accent", s.accent, 0x7961DE),
                                               ("text", s.textPrimary, 0xEBEBEB), ("tick", s.tick, 0x919191)]
        for (name, c, hex) in want where c.toHex() != hex { p.append("default \(name) is \(c.toHex().hexString), want \(hex.hexString)") }
        if s.panelOpacity != 0.52 || s.contentOpacity != 0.64 || s.backdrop != .art { p.append("default glass or backdrop changed") }
        if abs(s.hairline.opacity - 0.08) > 0.01 { p.append("default hairline opacity is \(s.hairline.opacity), want 0.08") }
        if s.glassTint != .black { p.append("default glass tint is not black: \(s.glassTint)") }
        return p
    }

    static func accent() -> [String] {
        var p: [String] = []
        guard let cover = BackdropArtwork.fixtureCover("rec:0") else { return ["no fixture cover"] }
        let a = AlbumColorExtractor.accentHex(from: cover), b = AlbumColorExtractor.accentHex(from: BackdropArtwork.fixtureCover("rec:7")!)
        // The fixture: violet field 0x2C1737 and a green disc 0x566739; the violet is the vivid hue.
        if a == nil || a != b || a != AlbumColorExtractor.accentHex(from: cover) { p.append("fixture accent not deterministic: \(String(describing: a)) \(String(describing: b))") }
        if a != 0xB581CF { p.append("fixture accent is \(a?.hexString ?? "nil"), want B581CF (meimei's rule on the fixture)") }
        let gray = Bitmap(width: 64, height: 64, fill: (0x80, 0x80, 0x80, 0xFF))
        if AlbumColorExtractor.accentHex(from: gray) != 0xEDEDF2 { p.append("a monochrome cover gives the white accent") }
        if AlbumColorExtractor.accentHex(from: Bitmap(width: 64, height: 64)) != nil { p.append("a transparent cover gives no accent") }
        let blue = Bitmap(width: 64, height: 64, fill: (0x10, 0x30, 0xC0, 0xFF))
        if let h = AlbumColorExtractor.accentHex(from: blue), !(h & 0xFF > (h >> 16) & 0xFF) { p.append("a blue cover gives a blue accent, got \(h.hexString)") }
        // The full From Cover palette: accent plus tinted dark surfaces, lines and text.
        if let pal = AlbumColorExtractor.palette(from: cover) {
            if pal.accent.toHex() != 0xB581CF { p.append("palette accent is \(pal.accent.toHex().hexString), want B581CF") }
            let bg = pal.background, surf = pal.surface, raised = pal.surfaceElevated
            // The fixture cover is violet (blue > green): the surfaces are dark and tinted violet.
            if bg.blue <= bg.green || surf.blue <= surf.green || raised.blue <= raised.green {
                p.append("surfaces are not tinted from the cover: \(bg) \(surf) \(raised)")
            }
            if bg.red > 0.25 || surf.red > 0.30 || raised.red > 0.35 { p.append("surfaces are too light for dark glass") }
            if !(raised.red > surf.red && surf.red > bg.red) { p.append("surface layers do not step up: \(bg) \(surf) \(raised)") }
            if let mono = AlbumColorExtractor.palette(from: gray) {
                if abs(mono.background.red - mono.background.blue) > 0.03 { p.append("a monochrome cover gives neutral surfaces") }
            }
            // Full cover tint: the resolved skin takes the palette's surfaces, layers and accent.
            var coverTheme = AppTheme()
            coverTheme.glass.coverTint = 1
            let skin = coverTheme.resolved(coverPalette: pal, tokens: DesignTokens())
            if skin.bgVoid.toHex() != pal.background.toHex() || skin.bgPanel.toHex() != pal.surface.toHex()
                || skin.bgRaised.toHex() != pal.surfaceElevated.toHex() || skin.accent.toHex() != 0xB581CF {
                p.append("cover palette skin: bg \(skin.bgVoid.toHex().hexString) panel \(skin.bgPanel.toHex().hexString) accent \(skin.accent.toHex().hexString)")
            }
            // Fixed mode keeps the theme's own colours and ignores the cover palette.
            coverTheme.accentMode = .fixed
            let fixed = coverTheme.resolved(coverPalette: pal, tokens: DesignTokens())
            if fixed.bgVoid.toHex() != 0x0A0A0A || fixed.accent.toHex() != 0x7961DE { p.append("fixed mode used the cover palette") }
            if let bluePal = AlbumColorExtractor.palette(from: blue), bluePal.dominantHex != 0x1030C0 {
                p.append("a flat blue cover's dominant is \(bluePal.dominantHex.hexString), want 1030C0")
            }
        } else {
            p.append("the fixture cover gave no palette")
        }
        let coverAccent = Color(hex: 0xB581CF)
        var theme = AppTheme()
        if theme.resolved(coverAccent: coverAccent, tokens: DesignTokens()).accent.toHex() != 0xB581CF { p.append("cover mode takes the cover accent") }
        if theme.resolved(coverAccent: nil, tokens: DesignTokens()).accent.toHex() != 0x7961DE { p.append("no cover: the theme accent") }
        theme.accentMode = .fixed
        if theme.resolved(coverAccent: coverAccent, tokens: DesignTokens()).accent.toHex() != 0x7961DE { p.append("fixed mode ignores the cover") }
        // The theme's accent is the one accent: legacy token overrides are not drawn from.
        var light = theme; light.colors.accent = ThemeColor(0xF0F0A0); light.colors.accentText = ThemeColor(0x000000)
        var legacy = DesignTokens(); legacy.accent = 0x202060
        let l = light.resolved(coverAccent: nil, tokens: legacy)
        if l.accent.toHex() != 0xF0F0A0 || l.accentDim.opacity != 0.45 { p.append("a legacy token accent overrides the theme's") }
        // Unreadable picks are pulled apart from the background.
        var murky = theme; murky.backdrop = .solid; murky.colors.textPrimary = murky.colors.background
        let m = murky.resolved(coverAccent: nil, tokens: DesignTokens())
        func lumaOf(_ x: Color) -> Double { 0.2126 * x.red + 0.7152 * x.green + 0.0722 * x.blue }
        if abs(lumaOf(m.textPrimary) - lumaOf(m.bgVoid)) < 0.49 { p.append("primary text the colour of the background stays unreadable") }
        // Selected rows stay a dark accent tint even for a near-white accent from a bright or
        // monochrome cover, so light text remains readable; the tint is still visibly the accent.
        func luma(_ c: Color) -> Double { 0.2126 * c.red + 0.7152 * c.green + 0.0722 * c.blue }
        let base = Color(hex: 0x121212)
        let brightSel = AppTheme.selectionTint(accent: Color(hex: 0xEDEDF2), base: base, strength: 0.30)
        let purpleSel = AppTheme.selectionTint(accent: Color(hex: 0xB581CF), base: base, strength: 0.30)
        if luma(brightSel) > 0.24 || luma(purpleSel) > 0.24 {
            p.append("selection tint is too bright: bright \(brightSel.toHex().hexString) purple \(purpleSel.toHex().hexString)")
        }
        if brightSel.toHex() == 0x121212 || purpleSel.toHex() == 0x121212 {
            p.append("selection tint is indistinguishable from the surface")
        }
        if luma(brightSel) <= luma(base) || luma(purpleSel) <= luma(base) {
            p.append("selection tint does not lift off the surface")
        }
        // Ink on the accent is the higher-contrast choice: dark on a bright cover accent, white on
        // the default purple, so buttons and selected pills stay readable on bright album art.
        if AlbumColorExtractor.textOnAccent(Color(hex: 0xB581CF)) != Color.black.opacity(0.85) {
            p.append("a bright cover accent should use dark ink")
        }
        if AlbumColorExtractor.textOnAccent(Color(hex: 0x7961DE)) != .white {
            p.append("the default purple accent should keep white ink")
        }
        if AlbumColorExtractor.textOnAccent(Color(hex: 0xEDEDF2)) != Color.black.opacity(0.85) {
            p.append("a white accent should use dark ink")
        }
        return p
    }

    @MainActor static func settings() -> [String] {
        var p: [String] = []
        // meimei CoreChecks.sharedData: lenient settings decode.
        let stored = #"{"density":"spacious","iconPack":"neon","crossfadeSeconds":2.5,"layoutPreset":"old"}"#
        let decoded = AppSettingsData.decodeLeniently(from: Array(stored.utf8))
        if !(decoded.density == .spacious && decoded.crossfadeSeconds == 2.5 && decoded.iconPack == AppSettingsData().iconPack) {
            p.append("lenient settings decode keeps good keys, drops bad ones")
        }
        if AppSettingsData.decodeLeniently(from: Array("{}".utf8)) != AppSettingsData() { p.append("empty settings are the defaults") }
        var changed = AppSettingsData()
        changed.visibleColumns = [.genre, .plays]; changed.iconOverrides = ["play": 0xF04B]; changed.cleanupRules.caseStyle = nil
        changed.playerBarPosition = .bottom; changed.localAccountName = "Ü x"
        if AppSettingsData.decodeLeniently(from: (try? JSONEncoder().encode(changed)) ?? []) != changed { p.append("settings round-trip through JSON") }
        // meimei's own blob, skin fields included: settings keep theirs, the backdrop goes to the theme.
        let meimei = #"{"showSidebar":false,"surfaceStyle":"solid","backdropStyle":"themeColor","glassTintStrength":0.7,"density":"compact","cleanupRules":{"feat":"inline"}}"#
        let imported = AppSettings.importMeimei(Array(meimei.utf8))
        if imported.showSidebar || imported.density != .compact || imported.cleanupRules.feat != .inline || imported.cleanupRules.caseStyle != .title {
            p.append("meimei settings import: got \(imported.showSidebar) \(imported.density) \(imported.cleanupRules)")
        }
        if AppTheme.importMeimei(settings: Array(meimei.utf8)).backdrop != .solid
            || AppTheme.importMeimei(settings: Array(#"{"backdropStyle":"artwork"}"#.utf8)).backdrop != .art {
            p.append("meimei backdrop import")
        }
        // Files: settings.json and theme.json written and read back.
        let fs = InMemoryFileSystem()
        let a = AppSettings(folder: "/d", files: fs)
        a.data = changed
        a.saveNow()
        if AppSettings(folder: "/d", files: fs).data != changed { p.append("settings.json does not read back") }
        let m = ThemeManager(folder: "/d", files: fs)
        m.theme.backdrop = .solid
        m.saveNow()
        if ThemeManager(folder: "/d", files: fs).theme.backdrop != .solid { p.append("theme.json does not read back") }
        // meimei sharedData: Customize payloads round-trip.
        var style = ElementStyle(); style.tone = .muted; style.borderSides = [.top, .leading]
        let styles: [String: ElementStyle] = [CustomElement.allCases[0].rawValue: style]
        if (try? JSONEncoder().encode(styles)).flatMap({ try? JSONDecoder().decode([String: ElementStyle].self, from: $0) }) != styles {
            p.append("element styles round-trip through JSON")
        }
        if (try? JSONEncoder().encode(PaneLayout.standard)).flatMap({ try? JSONDecoder().decode(PaneLayout.self, from: $0) }) != PaneLayout.standard {
            p.append("the standard layout round-trips through JSON")
        }
        return p
    }

    @MainActor static func window(_ fonts: UIFonts) -> [String] {
        var p: [String] = []
        let m = ThemeManager()
        let counter = Counter()
        m.coverSource = { key in counter.bump(); return BackdropArtwork.fixtureCover(key) }
        m.ingestNow(key: "rec:0")
        guard let art = m.artworkImage, m.coverAccent?.toHex() == 0xB581CF else { return ["no backdrop or accent from the fixture cover"] }
        if max(art.width, art.height) != 72 { p.append("the backdrop is blurred at 72 px, got \(art.width)x\(art.height)") }
        let reads = counter.value
        m.ingestArtwork(key: "rec:0")                       // same cover: no work
        if counter.value != reads { p.append("the same cover was derived again") }
        var off = AppTheme(); off.accentMode = .fixed; off.backdrop = .solid
        let solid = ThemeManager(theme: off)
        solid.coverSource = { key in counter.bump(); return BackdropArtwork.fixtureCover(key) }
        solid.ingestNow(key: "rec:1")
        if solid.artworkImage != nil || solid.coverAccent != nil || counter.value != reads { p.append("a fixed, solid theme reads no cover") }
        // The main window draws the default look: window background and a glass pane's fill.
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        let tree = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts),
                            environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        let image = tree.render(background: Theme.i2s.colors.background)
        func px(_ x: Int, _ y: Int) -> UInt32 {
            let c = image[x, y]; return UInt32(c.r) << 16 | UInt32(c.g) << 8 | UInt32(c.b)
        }
        if px(3, 650) != 0x0A0A0A { p.append("window background at (3, 650) is \(px(3, 650).hexString), want 0A0A0A") }
        if px(320, 650) != 0x040404 && px(320, 650) != 0x050505 { p.append("library pane fill is \(px(320, 650).hexString)") }
        // With a cover, the window, backdrop and panes take the cover palette (never a plain black window).
        let coverTheme = ThemeManager()
        coverTheme.coverSource = { key in BackdropArtwork.fixtureCover(key) }
        coverTheme.ingestNow(key: "rec:0")
        let covered = ViewTree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library),
                                          fonts: fonts, themes: coverTheme), environment: EnvironmentValues())
        covered.proposedSize = ProposedViewSize(Size(width: 1240, height: 780))
        let ci = covered.render(background: Theme.i2s.colors.background)
        func cpx(_ x: Int, _ y: Int) -> UInt32 {
            let c = ci[x, y]; return UInt32(c.r) << 16 | UInt32(c.g) << 8 | UInt32(c.b)
        }
        let bg = cpx(3, 650), pane = cpx(320, 650)
        if bg == 0x0A0A0A { p.append("a cover theme left the window black") }
        // The fixture cover is violet: the backdrop and glass are tinted violet (blue > green).
        if !((bg & 0xFF) > (bg >> 8) & 0xFF) { p.append("cover backdrop is not tinted from the violet cover: \(bg.hexString)") }
        if pane == 0x040404 || pane == 0x050505 || pane == bg { p.append("library pane did not take the cover-tinted glass: \(pane.hexString)") }
        if coverTheme.coverPalette == nil { p.append("the cover theme kept no palette") }
        return p
    }

    private final class Counter: @unchecked Sendable {
        var value = 0
        func bump() { value += 1 }
    }
}

extension UInt32 {
    /// 6-digit uppercase RRGGBB, no leading `#`.
    var hexString: String { Format.hex(UInt64(self & 0xFFFFFF), width: 6) }
}
