// Settings, command palette and icon self-tests (`I2S --self-test settings-*`, `palette-*`,
// `icons-*`) and the screens `settings-<page>-1`, `palette-overlay`, `icons-icons`. All in memory:
// no real folder is read or written, no window opens.
import Polymer

enum SettingsScreens {
    @MainActor static func register(in screens: ScreenRegistry, fonts: UIFonts) {
        CustomizeScreens.registerStudio(in: screens, fonts: fonts)
        for section in SettingsSection.allCases {
            screens.register(name: "settings-\(section.rawValue)-1", description: "Settings window on \(section.label)",
                             defaultSize: SettingsView.size) {
                let m = models()
                m.ui.settingsSection = section
                return WindowRoot(customize: m.customize, fonts: fonts, themes: m.themes) { SettingsView(models: m) }
            }
        }
        screens.register(name: "settings-cover", description: "Settings on General over the playing cover (subwindows share the main window's glass)",
                         defaultSize: SettingsView.size) {
            let m = models()
            m.ui.settingsSection = .general
            m.themes.ingestNow(key: ScratchLibrary.musicLibrary(ScratchLibrary.library()).ambientCoverKey)
            return WindowRoot(customize: m.customize, fonts: fonts, themes: m.themes) { SettingsView(models: m) }
        }
        screens.register(name: "palette-overlay", description: "Library of 72 songs, the command palette open (15 commands)",
                         defaultSize: Size(width: 930, height: 585)) {
            let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
            let ui = AppUI()
            ui.palette.synchronous = true
            ui.paletteOpen = true
            return MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts, ui: ui)
        }
        screens.register(name: "icons-icons", description: "Icon packs, icon size, individual icons; three badge glyphs",
                         defaultSize: Size(width: 600, height: 452)) {
            let settings = AppSettings()
            return WindowRoot(customize: CustomizeStore(), fonts: fonts) {
                VStack(alignment: .leading, spacing: 20) {
                    IconsEditor(settings: settings, ui: InspectorUI(fonts: fonts, theme: Theme.i2s)).frame(width: LookPanel.contentWidth - 2 * InspectorUI.inset)
                    HStack(spacing: 14) {
                        ForEach(["badge.lossless", "badge.hires", "music.note"], id: \.self) { role in
                            VStack {
                                Text(Glyph.role(role)).font(SettingsType.icon(22))
                                Text(IconRoles.name(role)).styledFont(SettingsType.font(10))
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(white: 0))
                .environment(\.appSettings, settings)
            }
        }
    }

    /// In-memory models with the default settings and theme, a 72-song library.
    @MainActor static func models(settings: AppSettings = AppSettings(), customize: CustomizeStore = CustomizeStore(),
                                  themes given: ThemeManager? = nil) -> SettingsModels {
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        let player = Player(library: library, outputEnabled: false)
        let themes = given ?? ThemeManager(theme: AppTheme())
        if given == nil { themes.ingestNow(key: nil) }
        let commands = CommandRegistry(), ui = AppUI()
        PlayerCommands.register(in: commands, player: player)
        let browser = Browser(library: library)
        LibraryCommands.register(in: commands, browser: browser, ui: ui)
        ui.register(in: commands)
        return SettingsModels(settings: settings, themes: themes, customize: customize, equalizer: Equalizer(player: player),
                              player: player, ui: ui, commands: commands, manager: LibraryManager(library: library, dataFolder: nil), history: ListenHistory(),
                              services: ServiceHub(library: library, player: player, browser: browser))
    }
}

enum SettingsSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [
            AppSelfTest("settings-pages", description: "Every Settings page draws with ids; the rail switches pages; Reset to Defaults") { pages(fonts) },
            AppSelfTest("settings-live", description: "Settings controls change the open main window at once and round-trip through settings.json") { live(fonts) },
            AppSelfTest("icons-packs", description: "Icon roles and packs (meimei core checks); the pack and overrides reach the glyph lookup") { icons() },
            AppSelfTest("palette-search", description: "Palette scores, grouping, limits and commands as meimei; built off the main actor") { search() },
            AppSelfTest("palette-keys", description: "⌘K opens the palette; typing, ↑↓, ↩ and esc; typing never re-evaluates the main window") { keys(fonts) },
            AppSelfTest("color-picker", description: "HSB round trip, hex parsing, saved colours cap at 32") { colors() },
        ]
    }

    @MainActor static func tree<V: View>(_ view: V, _ size: Size) -> ViewTree {
        var env = EnvironmentValues()
        env.displayScale = 2
        let tree = ViewTree(view, environment: env)
        tree.proposedSize = ProposedViewSize(size)
        tree.update()
        return tree
    }

    @MainActor static func pages(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let m = SettingsScreens.models()
        let tree = tree(WindowRoot(customize: m.customize, fonts: fonts, themes: m.themes) { SettingsView(models: m) }, SettingsView.size)
        // Each page: a known row is on screen after clicking its rail row.
        let marks: [(SettingsSection, String)] = [(.playback, "settings-crossfade"), (.sound, "settings-play-through"),
            (.shortcuts, "settings-shortcut-playback.shuffle"), (.library, "settings-ignore-the-when-sorting"), (.services, "settings-service-connect-spotify"), (.privacy, "settings-privacy"), (.about, "settings-about-version"), (.general, "settings-play-on-single-click")]
        p.expect(Set(marks.map(\.0)) == Set(SettingsSection.allCases), "a page is not checked")
        for (section, id) in marks {
            p.expect(tree.click(id: "settings-nav-\(section.rawValue)"), "rail row \(section.rawValue) cannot be clicked")
            tree.update()
            p.expect(m.ui.settingsSection == section, "\(section.rawValue): page did not switch")
            p.expect(tree.point(ofID: id) != nil, "\(section.rawValue): \(id) not drawn")
        }
        p.expect(tree.point(ofID: "settings-close") != nil, "no close square")
        // Every bundled license can be read, and the way back works.
        for a in Attribution.typefaces + Attribution.icons { p.expect((a.text?.count ?? 0) > 500, "\(a.name): no license text") }
        let faces = Set(AppFontFamily.allCases.filter { $0 != .satoshi }.map(\.label))
        p.expect(Set(Attribution.typefaces.map(\.name)).isSuperset(of: faces), "typefaces without a license: \(faces.subtracting(Attribution.typefaces.map(\.name)))")
        m.ui.settingsSection = .about
        let tall = Self.tree(WindowRoot(customize: m.customize, fonts: fonts, themes: m.themes) { SettingsView(models: m) }, Size(width: 900, height: 2400))
        p.expect(tall.click(id: "settings-license-Inter"), "a license cannot be opened")
        tall.update()
        p.expect(tall.point(ofID: "settings-license-text") != nil && tall.click(id: "settings-license-back"), "the license is not shown, or has no way back")
        tall.update()
        p.expect(tall.point(ofID: "settings-license-Inter") != nil, "Back does not return to About")
        // Erasing asks first; Cancel leaves everything.
        m.ui.settingsSection = .privacy
        tall.update()
        guard let library = m.player?.library, let song = library.tracks.first?.id else { return p.list + ["no library"] }
        library.recordPlay(song); library.setLiked([song], true)
        p.expect(tall.click(id: "settings-clear-plays"), "Reset Plays cannot be clicked")
        tall.update()
        p.expect(tall.click(text: "Cancel") && library.track(id: song)?.plays == 1, "Cancel erased the plays")
        tall.update()
        _ = tall.click(id: "settings-clear-plays")
        tall.update()
        p.expect(tall.click(text: "Reset All Plays"), "the question has no button that resets")
        p.expect(library.track(id: song)?.plays == 0 && library.track(id: song)?.liked == true && library.track(id: song)?.lastPlayed == nil, "plays not reset, or likes lost")
        tree.update()
        // How the app looks is Customize's: the rail row opens it rather than a page.
        p.expect(tree.click(id: "settings-nav-customize") && m.customize.isCustomizing, "the Customize row does not open Customize")
        m.customize.isCustomizing = false
        // Reset to Defaults puts back the preferences here and leaves what Customize set.
        m.settings.data.density = .spacious
        m.settings.data.playOnSingleClick = true
        p.expect(tree.click(id: "settings-reset-all"), "Reset to Defaults cannot be clicked")
        p.expect(!m.settings.data.playOnSingleClick, "Reset to Defaults left play on single click")
        p.expect(m.settings.data.density == .spacious, "Reset to Defaults in Settings undid Customize's density")
        // A row's right-click menu resets just that setting.
        m.ui.settingsSection = .general
        m.settings.data.playOnSingleClick = true
        tree.update()
        if let at = tree.point(ofID: "settings-play-on-single-click") {
            _ = tree.rightClick(at: at)
            tree.update()
            p.expect(tree.click(text: "Reset to Default"), "row menu has no Reset to Default")
            p.expect(!m.settings.data.playOnSingleClick, "row reset left play on single click")
        } else {
            p.expect(false, "play on single click row not drawn")
        }
        return p.list
    }

    @MainActor static func live(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let fs = InMemoryFileSystem()
        let settings = AppSettings(folder: "/d", files: fs)
        let customize = CustomizeStore()
        let m = SettingsScreens.models(settings: settings, customize: customize)
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        let main = tree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts,
                                   customize: customize, themes: m.themes, settings: settings, ui: m.ui), Size(width: 1240, height: 1400))
        // Tall, so every row of the longest page is on screen.
        let window = tree(WindowRoot(customize: customize, fonts: fonts, themes: m.themes) { SettingsView(models: m) }, Size(width: 900, height: 3600))

        // Settings' Customize row opens the panel in the main window, which edits what that window draws.
        p.expect(window.click(id: "settings-nav-customize") && customize.isCustomizing, "the Customize row does not open Customize")
        main.update()
        func section(_ tab: InspectorTab) {
            p.expect(main.click(id: "tab-\(tab.rawValue)"), "no \(tab.title) section")
            main.update()
        }
        // Layout: the status bar's switch hides it, the lyrics switch shows the pane.
        p.expect(main.point(ofText: "72 tracks") != nil, "main window shows no status bar to start with")
        section(.layout)
        p.expect(main.click(id: "toggle-status-bar") && !settings.data.showStatusBar, "status bar switch did not change the setting")
        main.update()
        p.expect(main.point(ofText: "72 tracks") == nil, "status bar still drawn after switching it off")
        let lyricsBefore = customize.layout.hidden.contains(.lyrics)
        p.expect(main.click(id: "toggle-pane-lyrics") && customize.layout.hidden.contains(.lyrics) != lyricsBefore, "lyrics switch did not toggle the pane")
        // Player: shuffle and repeat leave the bar; it moves below the panes.
        section(.player)
        p.expect(main.point(ofID: "shuffle") != nil, "no shuffle button to start with")
        p.expect(main.click(id: "player-button-shuffle-and-repeat"), "Shuffle and repeat cannot be clicked")
        main.update()
        p.expect(main.point(ofID: "shuffle") == nil && main.point(ofID: "repeat") == nil, "shuffle / repeat still in the player bar")
        let top = main.point(ofID: "play-pause")?.y ?? 0
        p.expect(main.click(id: "player-position-bottom"), "no Bottom position")
        main.update()
        p.expect((main.point(ofID: "play-pause")?.y ?? 0) > top + 300, "player bar did not move to the bottom")
        // Library: a column's chip.
        section(.library)
        p.expect(main.click(id: "shows-column-genre"), "Genre column cannot be clicked")
        p.expect(!settings.data.visibleColumns.contains(.genre), "Genre column still visible")
        // Color and Controls.
        section(.color)
        p.expect(main.click(id: "surface-solid") && m.themes.theme.backdrop == .solid, "backdrop is \(m.themes.theme.backdrop)")
        section(.controls)
        p.expect(main.click(id: "icon-pack-menu") && main.click(id: "icon-pack-codicons"), "Codicons cannot be picked")
        p.expect(settings.data.iconPack == .codicons, "icon pack is \(settings.data.iconPack)")
        // Round trip: settings.json holds every change.
        settings.saveNow()
        let back = AppSettings(folder: "/d", files: fs).data
        p.expect(back == settings.data, "settings.json does not read back the changes")
        p.expect(!back.showStatusBar && !back.showShuffleRepeat && back.playerBarPosition == .bottom && back.iconPack == .codicons,
                 "settings.json lost a change")
        return p.list
    }

    @MainActor static func icons() -> [String] {
        var p = MusicSelfTests.Problems()
        // meimei CoreChecks "interface: icon roles and packs".
        p.expect(IconPack.allCases.count == 19 && IconTheme.roles.count > 50, "\(IconPack.allCases.count) packs, \(IconTheme.roles.count) roles")
        let missing = IconRoles.info.keys.filter { IconPackTables.material[$0] == nil }
        p.expect(missing.isEmpty, "roles without a Material code: \(missing.sorted())")
        for pack in IconPack.allCases where pack.table.isEmpty { p.expect(false, "\(pack.label) has no codes") }
        // One family and one weight on a screen: every pack draws every role itself, from its own part
        // of the symbol font. Octicons has no player controls, note or undo: those come as whole sets.
        let families: [(IconPack, [ClosedRange<UInt32>], Set<String>)] = [
            (.codicons, [0xEA60...0xECFF], []), (.fontAwesome, [0xED00...0xF2FF], []),
            (.octicons, [0xF400...0xF533, 0x2665...0x2665, 0x26A1...0x26A1],
             ["play.fill", "pause.fill", "playpause.fill", "backward.fill", "forward.fill", "music.note", "arrow.uturn.backward", "arrow.uturn.forward"]),
            (.materialOutline, [0xF0001...0xF1AF0], []), (.materialFilled, [0xF0001...0xF1AF0], []),
            (.materialCircle, [0xF0001...0xF1AF0], []), (.materialBox, [0xF0001...0xF1AF0], []),
        ]
        let face = Fonts.face("SymbolsNerdFont-Regular.ttf")
        for (pack, ranges, borrowed) in families {
            let lacks = IconTheme.roles.filter { pack.table[$0] == nil }
            p.expect(lacks.isEmpty, "\(pack.label) lacks \(lacks)")
            let foreign = pack.table.filter { e in !ranges.contains { $0.contains(e.value) } && !borrowed.contains(e.key) }.map(\.key).sorted()
            p.expect(foreign.isEmpty, "\(pack.label) takes \(foreign) from another family")
            let blank = pack.table.filter { Unicode.Scalar($0.value).map { face.glyph(for: $0) == 0 } ?? true }.map(\.key).sorted()
            p.expect(blank.isEmpty, "\(pack.label) has no glyph for \(blank)")
        }
        p.expect(IconRoles.name("play.fill") == "Play" && IconRoles.usedFor("gearshape") == "Playlists rail, palette" && IconRoles.name("x") == "x",
                 "role names")
        // The packs of the second icon font: every role drawn, each in its own block.
        let drawn = Fonts.icons[0]
        p.expect(Set(IconPackCodes.order) == Set(IconTheme.roles) && IconPackCodes.order.count == IconTheme.roles.count, "IconPackCodes and the roles differ: run Tools/Icons/make_icons.py")
        for (pack, base) in IconPackCodes.bases {
            let bad = IconTheme.roles.filter { r in pack.table[r].map { !(base..<base + 0x200).contains($0) || Unicode.Scalar($0).map { drawn.outline(drawn.glyph(for: $0)).isEmpty } ?? true } ?? true }
            p.expect(bad.isEmpty, "\(pack.label) does not draw \(bad)")
            p.expect(Unicode.Scalar(base).map { face.glyph(for: $0) == 0 } ?? false, "\(pack.label) meets the other icon font")
        }
        // The lookup: Material Design keeps the stock glyphs; another pack and an override replace them.
        let theme = IconTheme.shared, saved = (theme.pack, theme.scale, theme.overrides)
        defer {
            var d = AppSettingsData()
            d.iconPack = saved.0; d.iconScale = saved.1; d.iconOverrides = saved.2
            theme.apply(d)
        }
        var d = AppSettingsData()
        d.iconPack = .material
        theme.apply(d)
        p.expect(Glyph.play == "\u{F040A}" && Glyph.previous == "\u{F048}", "default pack changed the stock glyphs")
        p.expect(PanelGlyph.note == "\u{F0387}" && PageGlyph.person == "\u{F0004}" && EQGlyph.power == "\u{F0425}", "default pack changed the panels' glyphs")
        d.iconPack = .codicons
        theme.apply(d)
        p.expect(Glyph.play == IconPackTables.codicons["play.fill"]!.glyphString, "Codicons did not reach Glyph.play")
        // The panels take the pack too, and draw as they always did in the default one.
        p.expect(PanelGlyph.note == IconPackTables.codicons["music.note"]!.glyphString && EQGlyph.power == IconPackTables.codicons["power"]!.glyphString,
                 "the panels' icons do not follow the pack")
        p.expect(theme.code(for: "badge.hires") == IconPackTables.codicons["badge.hires"] ?? IconPackTables.material["badge.hires"],
                 "a role a pack lacks falls back to Material")
        d.iconOverrides = ["play.fill": 0xF0F1B]
        theme.apply(d)
        p.expect(Glyph.play == UInt32(0xF0F1B).glyphString, "override did not reach Glyph.play")
        // Settings → IconTheme: the app wires `onChange`.
        let s = AppSettings()
        s.onChange = { theme.apply($0) }
        s.data.iconPack = .octicons
        p.expect(theme.pack == .octicons, "settings change did not reach the icon theme")
        return p.list
    }

    @MainActor static func search() -> [String] {
        var p = MusicSelfTests.Problems()
        p.expect(PaletteIndex.score("radiohead", "radiohead") == 100 && PaletteIndex.score("radiohead", "radio") == 88
                 && PaletteIndex.score("the radio dept", "radio") == 74 && PaletteIndex.score("stereolab", "reo") == 48
                 && PaletteIndex.score("abc", "x") == 0 && PaletteIndex.score("", "a") == 0, "scores")
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let index = PaletteIndex(tracks: library.tracks, albums: library.albums)
        // "artist 1": artists lead (exact match beats the song and album prefixes), then the rest.
        let hits = index.search(PaletteIndex.normalize("Artist 1"))
        p.expect(hits.first.map { if case .artist(let n, _, _, _) = $0 { n == "Artist 1" } else { false } } ?? false, "artist does not lead: \(hits.prefix(2))")
        let artists = hits.filter { if case .artist = $0 { true } else { false } }.count
        let albums = hits.filter { if case .album = $0 { true } else { false } }.count
        let songs = hits.filter { if case .song = $0 { true } else { false } }.count
        p.expect(artists <= 5 && albums <= 8 && songs <= 12, "limits: \(artists) artists, \(albums) albums, \(songs) songs")
        // Accents and case fold.
        p.expect(!index.search(PaletteIndex.normalize("ÉCHO")).isEmpty, "folded search found nothing")
        // Rows: the empty query lists the 16 commands (with nothing playing); a query adds the matching ones after the hits.
        let model = PaletteModel()
        model.synchronous = true
        model.prepare(library)
        let player = Player(library: library, outputEnabled: false), browser = Browser(library: library)
        p.expect(CommandPaletteView.items(model, player: player, browser: browser) { _ in }.count == 16, "empty query rows")
        model.query = "equal"
        let rows = CommandPaletteView.items(model, player: player, browser: browser) { _ in }
        p.expect(rows.map(\.title) == ["Equalizer"], "\"equal\" rows: \(rows.map(\.title))")
        model.query = "echo 1 1"
        let songRows = CommandPaletteView.items(model, player: player, browser: browser) { _ in }
        p.expect(songRows.first?.section == .songs && songRows.first?.subtitle?.hasSuffix("· 3:07") == true,
                 "song row: \(songRows.first.map { "\($0.title) \($0.subtitle ?? "")" } ?? "none")")
        songRows.first?.run()
        p.expect(player.current?.title == songRows.first?.title, "running a song row did not play it")
        // 20 000 songs: index and search times (printed; built off the main actor in the app).
        let big = ScratchLibrary.musicLibrary(ScratchLibrary.library(songs: 20_000))
        let t0 = Platform.clock.uptime
        let bigIndex = PaletteIndex(tracks: big.tracks, albums: big.albums)
        let t1 = Platform.clock.uptime
        _ = bigIndex.search("echo 4")
        let t2 = Platform.clock.uptime
        func ms(_ d: Duration) -> String { Format.decimal(Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15, places: 1) }
        Platform.process.writeStandardError("palette 20k songs: index \(ms(t1 - t0)) ms, search \(ms(t2 - t1)) ms (both off the main actor)\n")
        return p.list
    }

    @MainActor static func keys(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let library = ScratchLibrary.musicLibrary(ScratchLibrary.library())
        let player = Player(library: library, outputEnabled: false), browser = Browser(library: library)
        let ui = AppUI()
        ui.palette.synchronous = true
        let registry = CommandRegistry()
        ui.register(in: registry)
        p.expect(KeyPress("cmd+k").flatMap(registry.command(matching:))?.id == AppUI.paletteCommand, "⌘K is not the palette")
        p.expect(KeyPress("cmd+,").flatMap(registry.command(matching:))?.id == AppUI.settingsCommand, "⌘, is not Settings")
        let tree = tree(MainWindow(player: player, browser: browser, fonts: fonts, ui: ui), Size(width: 1240, height: 780))
        _ = registry.execute(AppUI.paletteCommand)
        tree.update()
        p.expect(ui.paletteOpen && tree.point(ofID: "palette-field") != nil, "⌘K did not open the palette")
        p.expect(tree.point(ofText: "16 results") != nil, "footer does not say 16 results")
        // Typing: only the palette re-evaluates.
        tree.bodyLog = []
        for c in "echo 2" { _ = tree.key(c == " " ? "space" : String(c)) }
        tree.update()
        let names = tree.bodyLog ?? []
        tree.bodyLog = nil
        let mainParts = ["MainWindow", "PaneArea", "PlayerBar", "PlayerTransport", "PlayerSide", "TopBar", "StatusBar", "LibraryPanel",
                         "TrackTable", "PolymerTable", "NowPlaying", "RightPanel", "Sidebar", "LibraryList", "LyricsPanel", "WindowBackdrop"]
        let outside = names.filter { n in mainParts.contains { n.hasPrefix($0) } }
        p.expect(ui.palette.query == "echo 2", "typed query is \"\(ui.palette.query)\"")
        p.expect(outside.isEmpty, "typing re-evaluated views outside the palette: \(Array(Set(outside)).sorted().prefix(6))")
        // ↓ ↓ ↩ runs the third row; esc closes.
        let rows = CommandPaletteView.items(ui.palette, player: player, browser: browser) { _ in }
        p.expect(rows.count > 3, "\(rows.count) rows for \"echo 2\"")
        _ = tree.key("down"); _ = tree.key("down")
        tree.update()
        p.expect(ui.palette.highlight == 2, "highlight \(ui.palette.highlight) after ↓↓")
        _ = tree.key("return")
        tree.update()
        p.expect(!ui.paletteOpen, "↩ did not close the palette")
        if rows.count > 2, rows[2].section == .songs { p.expect(player.current?.title == rows[2].title, "↩ did not play the third row") }
        _ = registry.execute(AppUI.paletteCommand)
        tree.update()
        p.expect(ui.palette.query.isEmpty, "the palette did not open empty")
        _ = tree.key("escape")
        tree.update()
        p.expect(!ui.paletteOpen, "esc did not close the palette")
        return p.list
    }

    @MainActor static func colors() -> [String] {
        var p = MusicSelfTests.Problems()
        for hex: UInt32 in [0x7961DE, 0xFF0000, 0x00FF00, 0x0000FF, 0x123456, 0xFFFFFF, 0x000000, 0x808080] {
            let c = HSB.hsb(hex)
            p.expect(HSB.rgb(c.h, c.s, c.b) == hex, "HSB round trip of \(ColorField.hexString(hex))")
        }
        p.expect(ColorField.parse("#7961de") == 0x7961DE && ColorField.parse("76D") == 0x7766DD && ColorField.parse("xyz") == nil, "hex parsing")
        var saved: [UInt32] = []
        for i in 0..<40 { SavedColors.save(UInt32(i), in: &saved) }
        p.expect(saved.count == 32 && saved.first == 31, "saved colours: \(saved.count), first \(saved.first ?? 0)")
        p.expect(SavedColors.save(5, in: &saved) && saved.first == 5 && saved.count == 32, "saving a kept colour moves it to the front")
        return p.list
    }
}
