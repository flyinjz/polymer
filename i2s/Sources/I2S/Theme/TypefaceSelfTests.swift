import Polymer

// Self-tests of the typefaces (`I2S --self-test type-*`): every style of every typeface loads and differs, the engine
// draws variable fonts as fontTools does, and the Variant control changes the window and single parts.

enum TypefaceSelfTests {
    @MainActor static func all(fonts: UIFonts) -> [AppSelfTest] {
        [AppSelfTest("type-styles", description: "Every version, weight and italic of every typeface loads, and heavier ones are heavier") { styles() },
         AppSelfTest("type-variable", description: "Variable fonts: outlines and advances at chosen axes match fontTools") { variable() },
         AppSelfTest("type-variants", description: "The Variant control: shown when there is one, edits the window and a part, resets with the typeface, saves") { control(fonts) }]
    }

    /// The ink of "Hamburg" at 100 pt: how much of the page a style covers.
    @MainActor private static func ink(_ face: FontFace) -> Double {
        let tree = ViewTree(Text("Hamburg").font(Font(face, size: 40)).foregroundStyle(.white), environment: EnvironmentValues())
        tree.proposedSize = ProposedViewSize(Size(width: 320, height: 70))
        let b = tree.render(background: .black)
        var sum = 0
        for i in stride(from: 0, to: b.pixels.count, by: 4) { sum += Int(b.pixels[i]) }
        return Double(sum)
    }

    @MainActor static func styles() -> [String] {
        var p = MusicSelfTests.Problems()
        let plex = Fonts.face(.plexSans, .regular)
        for family in AppFontFamily.available {
            p.expect(family.hasVariants, "\(family.label) has no variants")
            for cut in family.cuts {
                var last = 0.0
                for w in cut.weights {
                    let v = FontVariant(cut: cut.id, weight: w)
                    let face = Fonts.face(family, .regular, v), name = "\(family.label) \(family.describe(v))"
                    p.expect(family == .plexSans || face !== plex, "\(name) did not load")
                    p.expect(Fonts.style(of: face).map { $0.0 == family && $0.1 == .regular } ?? false, "\(name): its role is lost")
                    let now = ink(face)
                    p.expect(now > last, "\(name) is not heavier than the weight before it (\(Int(last)), \(Int(now)))")
                    last = now
                    if cut.italics {
                        let italic = Fonts.face(family, .regular, FontVariant(cut: cut.id, weight: w, italic: true))
                        p.expect(italic.outline(italic.glyph(for: "n")) != face.outline(face.glyph(for: "n")), "\(name) has no italic")
                    }
                }
                // Bold stands out from regular, whatever regular is.
                for w in [0, cut.weights[0], cut.nearest(500)] {
                    p.expect(cut.weight(for: .bold, regular: w) >= cut.weight(for: .regular, regular: w) + 200, "\(family.label) \(cut.label): bold is not bold beside \(w)")
                }
            }
        }
        // Bold is the heaviest offered; a heavier one saved before draws as Bold.
        p.expect(AppFontFamily.allCases.allSatisfy { $0.cuts.allSatisfy { $0.weights.last == 700 } }, "a typeface offers more than Bold")
        p.expect(AppFontFamily.inter.describe(FontVariant(weight: 900)) == "Bold", "an old Black reads as \(AppFontFamily.inter.describe(FontVariant(weight: 900)))")
        p.expect(AppFontFamily.plexSans.describe(FontVariant()) == "Regular" && AppFontFamily.plexSans.describe(FontVariant(cut: "condensed", weight: 500, italic: true)) == "Condensed Medium Italic"
                 && AppFontFamily.geist.describe(FontVariant(italic: true)) == "Italic", "names of styles")
        return p.list
    }

    /// file, axes, character, advance, control box (x0 y0 x1 y1): `fontTools.varLib.instancer`, rounded to units.
    static let reference = """
    Geist wght=650 97 587 38 -12 573 547
    Geist wght=650 103 627 38 -162 559 547
    Geist wght=650 87 1003 37 0 966 710
    Geist wght=650 233 598 38 -12 560 734.5
    Geist wght=650 38 692 35 -16 676.5 726
    Geist wght=650 56 654 35 -16 619 726
    Inter wght=700,opsz=32 97 1132 63.8 -17.6 1028.0 1078.2
    Inter wght=700,opsz=32 103 1224 58.0 -432 1119.5 1078.2
    Inter wght=700,opsz=32 87 2041 9.2 0 2032.0 1490
    Inter wght=700,opsz=32 233 1150 58.0 -24 1095.9 1499.2
    Inter wght=700,opsz=32 38 1325 58.0 -22.2 1340.0 1508.3
    Inter wght=700,opsz=32 56 1258 63.0 -24 1194.9 1514
    Inter-Italic wght=350,opsz=14 97 1246 79.7 -24 1173.3 1132.3
    Inter-Italic wght=350,opsz=14 103 1245 29.5 -442 1173.3 1132.3
    Inter-Italic wght=350,opsz=14 87 1999 208.3 0 2098.3 1490
    Inter-Italic wght=350,opsz=14 233 1171 98.2 -22.7 1055.2 1557.8
    Inter-Italic wght=350,opsz=14 38 1391 62.8 -20 1197.5 1505.0
    Inter-Italic wght=350,opsz=14 56 1257 78.2 -20 1187.5 1510
    MonaspiceNeon wght=500,wdth=125,slnt=-11 97 1555 73 -24 1353.5 1065
    MonaspiceNeon wght=500,wdth=125,slnt=-11 103 1555 41.5 -412 1452 1064
    MonaspiceNeon wght=500,wdth=125,slnt=-11 87 1555 242.5 0 1678.5 1460
    MonaspiceNeon wght=500,wdth=125,slnt=-11 233 1555 98.5 -24 1435 1620
    MonaspiceNeon wght=500,wdth=125,slnt=-11 38 1555 60 -24 1538.5 1483
    MonaspiceNeon wght=500,wdth=125,slnt=-11 56 1555 56 -24.5 1533.5 1484
    IBMPlexSans wght=600,wdth=85 97 506 32.7 -12 478.6 534.1
    IBMPlexSans wght=600,wdth=85 103 493 23.6 -212 493.3 609.8
    IBMPlexSans wght=600,wdth=85 87 862 24.6 0 836.9 698
    IBMPlexSans wght=600,wdth=85 233 504 33.9 -12 469.9 805.1
    IBMPlexSans wght=600,wdth=85 38 644 49.2 -12 637.1 710
    IBMPlexSans wght=600,wdth=85 56 540 39.0 -12 501.0 710
    IBMPlexSerif wght=200 97 528 57.7 -12 494.1 520.3
    IBMPlexSerif wght=200 103 536 44.5 -212 502.8 573.4
    IBMPlexSerif wght=200 87 969 24.5 0 944.2 698
    IBMPlexSerif wght=200 233 532 56.6 -12 475.6 756.7
    IBMPlexSerif wght=200 38 712 66.6 -12 685.0 710
    IBMPlexSerif wght=200 56 600 69.2 -12 530.8 710
    """

    @MainActor static func variable() -> [String] {
        var p = MusicSelfTests.Problems()
        var faces: [String: FontFace] = [:]
        for line in reference.split(separator: "\n") {
            let f = line.split(separator: " ").map(String.init), key = f[0] + " " + f[1]
            if faces[key] == nil {
                guard let path = Platform.resource(named: "Fonts/Families/\(f[0]).ttf"), let data = try? Platform.files.read(path) else { p.expect(false, "no \(f[0])"); continue }
                var axes: [String: Double] = [:]
                for a in f[1].split(separator: ",") { let kv = a.split(separator: "="); axes[String(kv[0])] = Double(kv[1]) }
                faces[key] = try? FontFace(data: data, variations: axes)
            }
            guard let face = faces[key], let scalar = UInt32(f[2]).flatMap(Unicode.Scalar.init) else { p.expect(false, "\(key) does not load"); continue }
            let g = face.glyph(for: scalar), b = face.outline(g).controlBounds, want = f[3...].compactMap(Double.init)
            let got = [Double(face.advance(g)), b.minX, b.minY, b.maxX, b.maxY]
            p.expect(zip(got, want).allSatisfy { abs($0 - $1) <= 1.01 }, "\(key) \(scalar): \(got), want \(want)")
        }
        return p.list
    }

    @MainActor static func control(_ fonts: UIFonts) -> [String] {
        var p = MusicSelfTests.Problems()
        let store = CustomizeScreens.store(selected: false), library = ScratchLibrary.musicLibrary(ScratchLibrary.tracks(artists: 4, albumsPerArtist: 3, tracksPerAlbum: 6))
        let tree = SettingsSelfTests.tree(MainWindow(player: Player(library: library, outputEnabled: false), browser: Browser(library: library), fonts: fonts, customize: store),
                                          Size(width: 1240, height: 1400))
        p.expect(tree.click(id: "tab-type"), "no Type section")
        tree.update()
        p.expect(tree.click(id: "variant-menu"), "no Variant control for IBM Plex Sans")
        tree.update()
        p.expect(tree.click(id: "variant-version-condensed"), "no Condensed")
        tree.update()
        p.expect(tree.click(id: "variant-weight-500") && tree.point(ofID: "variant-weight-600") != nil, "no Medium, or the list closed after one pick")
        p.expect(store.tokens.variant == FontVariant(cut: "condensed", weight: 500), "the window's variant is \(store.tokens.variant)")
        // Text on screen takes it; a heading stays bolder.
        let look = TextLook(typeface: store.tokens.typeface, variant: store.tokens.variant), base = Font(Fonts.face("IBMPlexSans-Regular.otf"), size: 13)
        p.expect(StyledText<EmptyView>.font(base, look).face === Fonts.face(.plexSans, .regular, store.tokens.variant), "text does not draw in the variant")
        // Another typeface starts from its regular; choosing the same one again changes nothing.
        _ = tree.key("escape")
        tree.update()
        p.expect(tree.click(id: "typeface-snPro") && store.tokens.typeface == .snPro && store.tokens.variant.isDefault, "SN Pro starts as \(store.tokens.variant)")
        store.setTokens { $0.variant.weight = 600 }
        tree.update()
        p.expect(tree.click(id: "typeface-snPro") && store.tokens.variant.weight == 600, "choosing the typeface in use reset its variant")
        // A part: its own exact weight, over the window's; a font of its own does not take the window's variant.
        var part = ElementStyle()
        part.variant = FontVariant(weight: 300)
        let bold = Font(Fonts.face("IBMPlexSans-Bold.otf"), size: 13)
        var l = TextLook(style: part, typeface: .snPro, variant: FontVariant(weight: 600))
        p.expect(StyledText<EmptyView>.font(bold, l).face === Fonts.face(.snPro, .regular, FontVariant(weight: 300)), "a part's weight is not exact")
        part.variant = nil; part.font = .geist; l.style = part
        p.expect(StyledText<EmptyView>.font(base, l).face === Fonts.face(.geist, .regular), "a part's own font took the window's variant")
        // Saved and read back; older files without a variant read as the regular one.
        let tokens = store.tokens
        let back = (try? JSONEncoder().encodeJSON(tokens)).flatMap { try? JSONDecoder().decode(DesignTokens.self, from: $0) }
        p.expect(back == tokens, "tokens do not read back")
        let old = (try? JSON.parse(Array(#"{"typeface":"geist"}"#.utf8))).flatMap { try? JSONDecoder().decode(DesignTokens.self, from: $0) }
        p.expect(old?.typeface == .geist && old?.variant.isDefault == true, "an older file")
        return p.list
    }
}
