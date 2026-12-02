// Checks for CFF2 variable outlines, bitmap colour glyphs (sbix, CBDT/CBLC),
// COLR v1 paint graphs and complex-script shaping. The repository's fonts have
// none of these, so each check builds a small font in memory.
import PolymerBase
import PolymerText
import PolymerRender

/// Builds minimal OpenType fonts for checks.
enum TestFont {
    /// Concatenation (long `+` chains of array literals are slow to type-check).
    static func cat(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }
    static func tag(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    /// An sfnt from tables (tag, bytes); `glyphs` sets maxp/hmtx; `cmap` maps characters to glyphs.
    static func sfnt(glyphs: Int, cmap: [UInt32: GlyphID], tables extra: [(String, [UInt8])],
                     outlines: [GlyphID: Rect] = [:], upem: Int = 1000) -> [UInt8] {
        var head: [UInt8] = []
        head.append(u32: 0x0001_0000); head.append(u32: 0x0001_0000); head.append(u32: 0); head.append(u32: 0x5F0F_3CF5)
        head.append(u16: 0); head.append(u16: UInt16(upem))
        head += [UInt8](repeating: 0, count: 16)
        head.append(u16: 0); head.append(u16: UInt16(bitPattern: -200)); head.append(u16: 1000); head.append(u16: 1000)
        head.append(u16: 0); head.append(u16: 0); head.append(u16: 2); head.append(u16: 1); head.append(u16: 0)
        var hhea: [UInt8] = []
        hhea.append(u32: 0x0001_0000); hhea.append(u16: 800); hhea.append(u16: UInt16(bitPattern: -200)); hhea.append(u16: 0)
        hhea += [UInt8](repeating: 0, count: 24); hhea.append(u16: UInt16(glyphs))
        var maxp: [UInt8] = []
        maxp.append(u32: 0x0000_5000); maxp.append(u16: UInt16(glyphs))
        var hmtx: [UInt8] = []
        for _ in 0..<glyphs { hmtx.append(u16: 500); hmtx.append(u16: 0) }
        // cmap format 4, one segment per character.
        let chars = cmap.keys.sorted()
        let segs = chars.count + 1
        var sub: [UInt8] = []
        sub.append(u16: 4); sub.append(u16: UInt16(16 + 8 * segs)); sub.append(u16: 0)
        sub.append(u16: UInt16(segs * 2)); sub.append(u16: 0); sub.append(u16: 0); sub.append(u16: 0)
        for c in chars { sub.append(u16: UInt16(c)) }
        sub.append(u16: 0xFFFF); sub.append(u16: 0)
        for c in chars { sub.append(u16: UInt16(c)) }
        sub.append(u16: 0xFFFF)
        for c in chars { sub.append(u16: cmap[c]! &- UInt16(c)) }
        sub.append(u16: 1)
        for _ in 0..<segs { sub.append(u16: 0) }
        var cmapTable: [UInt8] = []
        cmapTable.append(u16: 0); cmapTable.append(u16: 1); cmapTable.append(u16: 3); cmapTable.append(u16: 1); cmapTable.append(u32: 12)
        cmapTable += sub
        var tables: [(String, [UInt8])] = [("head", head), ("hhea", hhea), ("maxp", maxp), ("hmtx", hmtx), ("cmap", cmapTable)]
        if !extra.contains(where: { $0.0 == "CFF2" || $0.0 == "CFF " }) {
            // glyf with rectangles for `outlines`, long loca.
            var glyf: [UInt8] = [], loca: [UInt8] = []
            for g in 0..<glyphs {
                loca.append(u32: UInt32(glyf.count))
                guard let r = outlines[GlyphID(g)] else { continue }
                let x0 = Int16(r.minX), y0 = Int16(r.minY), x1 = Int16(r.maxX), y1 = Int16(r.maxY)
                glyf.append(u16: 1)
                for v in [x0, y0, x1, y1] { glyf.append(u16: UInt16(bitPattern: v)) }
                glyf.append(u16: 3); glyf.append(u16: 0)
                glyf += [1, 1, 1, 1]
                // Counter-clockwise in y-up: (x0,y0) (x1,y0) (x1,y1) (x0,y1).
                for dx in [x0, x1 - x0, 0, x0 - x1] { glyf.append(u16: UInt16(bitPattern: dx)) }
                for dy in [y0, 0, y1 - y0, 0] { glyf.append(u16: UInt16(bitPattern: dy)) }
                while glyf.count % 4 != 0 { glyf.append(0) }
            }
            loca.append(u32: UInt32(glyf.count))
            tables += [("glyf", glyf), ("loca", loca)]
        }
        tables += extra
        tables.sort { $0.0 < $1.0 }
        var out: [UInt8] = []
        out.append(u32: 0x0001_0000); out.append(u16: UInt16(tables.count))
        out.append(u16: 0); out.append(u16: 0); out.append(u16: 0)
        var offset = 12 + 16 * tables.count
        var body: [UInt8] = []
        for (t, bytes) in tables {
            out.append(u32: tag(t)); out.append(u32: 0); out.append(u32: UInt32(offset)); out.append(u32: UInt32(bytes.count))
            body += bytes
            while body.count % 4 != 0 { body.append(0) }
            offset = 12 + 16 * tables.count + body.count
        }
        return out + body
    }

    // MARK: GSUB

    static func coverage(_ glyphs: [GlyphID]) -> [UInt8] {
        var b: [UInt8] = []
        b.append(u16: 1); b.append(u16: UInt16(glyphs.count))
        for g in glyphs { b.append(u16: g) }
        return b
    }

    /// Single substitution format 2.
    static func single(_ map: [GlyphID: GlyphID]) -> [UInt8] {
        let keys = map.keys.sorted()
        var b: [UInt8] = []
        b.append(u16: 2); b.append(u16: UInt16(6 + 2 * keys.count)); b.append(u16: UInt16(keys.count))
        for k in keys { b.append(u16: map[k]!) }
        return b + coverage(keys)
    }

    /// Ligature substitution: (components, ligature); components start with the first glyph.
    static func ligature(_ ligs: [([GlyphID], GlyphID)]) -> [UInt8] {
        let firsts = Array(Set(ligs.map { $0.0[0] })).sorted()
        var sets: [[UInt8]] = []
        for f in firsts {
            let mine = ligs.filter { $0.0[0] == f }
            var set: [UInt8] = []
            set.append(u16: UInt16(mine.count))
            var off = 2 + 2 * mine.count
            var tables: [UInt8] = []
            for (comps, lig) in mine {
                set.append(u16: UInt16(off))
                tables.append(u16: lig); tables.append(u16: UInt16(comps.count))
                for c in comps.dropFirst() { tables.append(u16: c) }
                off = 2 + 2 * mine.count + tables.count
            }
            sets.append(set + tables)
        }
        var b: [UInt8] = []
        let head = 6 + 2 * firsts.count
        b.append(u16: 1)
        var off = head
        var setOffsets: [Int] = []
        for s in sets { setOffsets.append(off); off += s.count }
        b.append(u16: UInt16(off)); b.append(u16: UInt16(firsts.count))
        for o in setOffsets { b.append(u16: UInt16(o)) }
        for s in sets { b += s }
        return b + coverage(firsts)
    }

    /// GSUB with one script whose default language system uses every feature;
    /// `features` are (tag, lookup indices); `lookups` are (type, subtable).
    static func gsub(script: String, features: [(String, [Int])], lookups: [(UInt16, [UInt8])]) -> [UInt8] {
        var scriptList: [UInt8] = []
        scriptList.append(u16: 1); scriptList.append(u32: tag(script)); scriptList.append(u16: 8)
        scriptList.append(u16: 4); scriptList.append(u16: 0)     // Script: defaultLangSys at 4, no others
        scriptList.append(u16: 0); scriptList.append(u16: 0xFFFF); scriptList.append(u16: UInt16(features.count))
        for k in features.indices { scriptList.append(u16: UInt16(k)) }
        var featureList: [UInt8] = []
        featureList.append(u16: UInt16(features.count))
        var tables: [UInt8] = []
        let fhead = 2 + 6 * features.count
        for (t, ls) in features {
            featureList.append(u32: tag(t)); featureList.append(u16: UInt16(fhead + tables.count))
            tables.append(u16: 0); tables.append(u16: UInt16(ls.count))
            for l in ls { tables.append(u16: UInt16(l)) }
        }
        featureList += tables
        var lookupList: [UInt8] = []
        lookupList.append(u16: UInt16(lookups.count))
        var bodies: [UInt8] = []
        let lhead = 2 + 2 * lookups.count
        for (type, sub) in lookups {
            lookupList.append(u16: UInt16(lhead + bodies.count))
            bodies.append(u16: type); bodies.append(u16: 0); bodies.append(u16: 1); bodies.append(u16: 8)
            bodies += sub
            while bodies.count % 2 != 0 { bodies.append(0) }
        }
        lookupList += bodies
        var out: [UInt8] = []
        out.append(u16: 1); out.append(u16: 0)
        out.append(u16: 10); out.append(u16: UInt16(10 + scriptList.count))
        out.append(u16: UInt16(10 + scriptList.count + featureList.count))
        return out + scriptList + featureList + lookupList
    }

    // MARK: CFF2

    static func dictInt(_ v: Int) -> [UInt8] {
        var b: [UInt8] = [29]
        b.append(u32: UInt32(bitPattern: Int32(v)))
        return b
    }
    /// Type 2 charstring number (16-bit form).
    static func n(_ v: Int) -> [UInt8] { [28, UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
    static func index2(_ items: [[UInt8]]) -> [UInt8] {
        var b: [UInt8] = []
        b.append(u32: UInt32(items.count))
        guard !items.isEmpty else { return b }
        b.append(4)
        var off = 1
        b.append(u32: UInt32(off))
        for i in items { off += i.count; b.append(u32: UInt32(off)) }
        for i in items { b += i }
        return b
    }

    /// A CFF2 table: glyph 1 is a square from (100, 100), 400 units high, whose
    /// width is 400 + 200 * (scalar of a wght region peaking at 1), drawn through a global subroutine.
    static func cff2() -> [UInt8] {
        let subr = cat(n(400), n(200), n(1), [16, 6], n(400), [7], n(-400), n(-200), n(1), [16, 6])
        let glyph1 = cat(n(100), n(100), [21], n(-107), [29])
        let gsubrs = index2([subr])
        let charstrings = index2([[], glyph1])
        // Layout: header 5, top DICT 19, gsubrs, charstrings, FDArray, Private (empty), VariationStore.
        let top = 5 + 19
        let csOff = top + gsubrs.count
        let fdOff = csOff + charstrings.count
        let fontDict = cat(dictInt(0), dictInt(0), [18])
        let fdArray = index2([fontDict])
        let vsOff = fdOff + fdArray.count
        var store: [UInt8] = []
        store.append(u16: 1); store.append(u32: 12); store.append(u16: 1); store.append(u32: 22)
        // RegionList at 12: 1 axis, 1 region (0, 1, 1).
        store.append(u16: 1); store.append(u16: 1); store.append(u16: 0); store.append(u16: 0x4000); store.append(u16: 0x4000)
        // ItemVariationData at 22: no items, region 0.
        store.append(u16: 0); store.append(u16: 0); store.append(u16: 1); store.append(u16: 0)
        var vstore: [UInt8] = []
        vstore.append(u16: UInt16(store.count)); vstore += store
        let topDict = cat(dictInt(csOff), [17], dictInt(fdOff), [12, 36], dictInt(vsOff), [24])
        var out: [UInt8] = [2, 0, 5]
        out.append(u16: UInt16(topDict.count))
        return cat(out, topDict, gsubrs, charstrings, fdArray, vstore)
    }
}

@MainActor let textScriptChecks: [Check] = [
    Check("text.cff2") { c in
        let data = TestFont.sfnt(glyphs: 2, cmap: [0x41: 1], tables: [("CFF2", TestFont.cff2())])
        let font = try FontFace(data: data)
        c.expect(font.hasCFF, "a CFF2 font has CFF outlines")
        for (coord, width) in [(0.0, 400.0), (1.0, 600.0), (0.5, 500.0), (-0.5, 400.0)] {
            let b = font.outline(1, coordinates: [coord]).controlBounds
            c.expectClose(b.width, width, tolerance: 1e-6, "width at wght \(coord)")
            c.expectClose(b.height, 400, tolerance: 1e-6, "height at wght \(coord)")
            c.expectClose(b.minX, 100, tolerance: 1e-6, "left edge at wght \(coord)")
        }
        c.expectClose(font.outline(1).controlBounds.width, 400, tolerance: 1e-6, "default instance without coordinates")
    },

    Check("text.bitmap-glyphs") { c in
        func png(_ w: Int, _ h: Int, _ rgb: (UInt8, UInt8, UInt8)) -> [UInt8] {
            PNG.encode(Bitmap(width: w, height: h, fill: (rgb.0, rgb.1, rgb.2, 255)))
        }
        let red = png(4, 4, (255, 0, 0)), blue = png(8, 8, (0, 0, 255))
        // sbix: strikes at 20 and 40 ppem; glyph 1 an image, glyph 2 a `dupe` of glyph 1.
        func strike(_ ppem: Int, _ image: [UInt8], _ ox: Int16, _ oy: Int16) -> [UInt8] {
            var g1: [UInt8] = []
            g1.append(u16: UInt16(bitPattern: ox)); g1.append(u16: UInt16(bitPattern: oy)); g1.append(u32: TestFont.tag("png ")); g1 += image
            var g2: [UInt8] = []
            g2.append(u16: 0); g2.append(u16: 0); g2.append(u32: TestFont.tag("dupe")); g2.append(u16: 1)
            var s: [UInt8] = []
            s.append(u16: UInt16(ppem)); s.append(u16: 72)
            let base = 4 + 4 * 4
            for o in [base, base, base + g1.count, base + g1.count + g2.count] { s.append(u32: UInt32(o)) }
            return s + g1 + g2
        }
        let s20 = strike(20, red, 1, -1), s40 = strike(40, blue, 2, -2)
        var sbix: [UInt8] = []
        sbix.append(u16: 1); sbix.append(u16: 1); sbix.append(u32: 2)
        sbix.append(u32: 16); sbix.append(u32: UInt32(16 + s20.count))
        sbix += s20 + s40
        let font = try FontFace(data: TestFont.sfnt(glyphs: 3, cmap: [0x41: 1], tables: [("sbix", sbix)]))
        c.expect(font.hasBitmapGlyphs, "sbix font has bitmap glyphs")
        c.expectEqual(font.bitmapGlyph(1, pixelSize: 18)?.ppem, 20, "smallest strike at least as large")
        c.expectEqual(font.bitmapGlyph(1, pixelSize: 30)?.ppem, 40, "next strike up")
        c.expectEqual(font.bitmapGlyph(1, pixelSize: 80)?.ppem, 40, "largest strike when none is large enough")
        c.expectEqual(font.bitmapGlyph(2, pixelSize: 18)?.data, red, "dupe follows to glyph 1")
        let g = font.bitmapGlyph(1, pixelSize: 18)
        c.expectEqual(g.map { [$0.width, $0.height, $0.left, $0.top] }, [4, 4, 1, 3], "size and position from the PNG and origin offset")
        c.expect(font.bitmapGlyph(0, pixelSize: 18) == nil, "glyph without data has no bitmap")
        // Drawn: 20 points per em at scale 1 uses the 20 ppem red strike, 4x4 pixels.
        var canvas = Canvas(width: 20, height: 20, scale: 1, background: .black)
        c.expect(canvas.drawColorGlyph(1, font: font, size: 20, at: Point(x: 5, y: 10)), "bitmap glyph drawn")
        let px = canvas.bitmap[7, 8]
        c.expectEqual([px.r, px.g, px.b], [255, 0, 0], "inside the image")
        c.expectEqual(canvas.bitmap[2, 2].r, 0, "outside the image")

        // CBDT/CBLC: one 20 ppem strike; glyph 1 by index format 1 and image format 17,
        // glyph 2 by index format 5 and image format 19.
        var cbdt: [UInt8] = []
        cbdt.append(u16: 3); cbdt.append(u16: 0)
        let img17 = cbdt.count
        cbdt += [4, 4, 0, 4, 5]; cbdt.append(u32: UInt32(red.count)); cbdt += red
        let img19 = cbdt.count
        cbdt.append(u32: UInt32(blue.count)); cbdt += blue
        var sub1: [UInt8] = []
        sub1.append(u16: 1); sub1.append(u16: 17); sub1.append(u32: UInt32(img17))
        sub1.append(u32: 0); sub1.append(u32: UInt32(img19 - img17))
        var sub2: [UInt8] = []
        sub2.append(u16: 5); sub2.append(u16: 19); sub2.append(u32: UInt32(img19))
        sub2.append(u32: UInt32(4 + blue.count)); sub2 += [8, 8, 0, 8, 9, 0, 0, 0]
        sub2.append(u32: 1); sub2.append(u16: 2); sub2.append(u16: 0)
        var array: [UInt8] = []
        array.append(u16: 1); array.append(u16: 1); array.append(u32: 16)
        array.append(u16: 2); array.append(u16: 2); array.append(u32: UInt32(16 + sub1.count))
        var cblc: [UInt8] = []
        cblc.append(u16: 3); cblc.append(u16: 0); cblc.append(u32: 1)
        cblc.append(u32: 56); cblc.append(u32: UInt32(array.count + sub1.count + sub2.count)); cblc.append(u32: 2); cblc.append(u32: 0)
        cblc += [UInt8](repeating: 0, count: 24)
        cblc.append(u16: 1); cblc.append(u16: 2); cblc += [20, 20, 32, 1]
        cblc += array + sub1 + sub2
        let cb = try FontFace(data: TestFont.sfnt(glyphs: 3, cmap: [0x41: 1], tables: [("CBDT", cbdt), ("CBLC", cblc)]))
        let a = cb.bitmapGlyph(1, pixelSize: 20), b = cb.bitmapGlyph(2, pixelSize: 20)
        c.expectEqual(a?.data, red, "CBDT image format 17 through index format 1")
        c.expectEqual(a.map { [$0.ppem, $0.width, $0.left, $0.top] }, [20, 4, 0, 4], "small metrics")
        c.expectEqual(b?.data, blue, "CBDT image format 19 through index format 5")
        c.expectEqual(b.map { [$0.width, $0.top] }, [8, 8], "big metrics from the index subtable")
    },

    Check("text.colr-v1") { c in
        // Glyph 1: square 0...1000; glyph 2: left half 0...500.
        // Base glyphs: 10 layers (solid red square, then a linear gradient over the left half),
        // 11 multiply composite, 12 radial gradient, 13 sweep gradient, 14 a rotated copy of 10's square.
        let red = Color(red: 1, green: 0, blue: 0), green = Color(red: 0, green: 1, blue: 0)
        let blue = Color(red: 0, green: 0, blue: 1), yellow = Color(red: 1, green: 1, blue: 0)
        let cpal = ColorGlyphTable.buildSyntheticCPAL(palettes: [[red, green, blue, yellow]])
        func u24(_ v: Int) -> [UInt8] { [UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        func i16(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
        let cat = TestFont.cat
        func solid(_ entry: Int) -> [UInt8] { cat([2], i16(entry), i16(0x4000)) }
        func line(_ a: Int, _ b: Int) -> [UInt8] { cat([0], i16(2), i16(0), i16(a), i16(0x4000), i16(0x4000), i16(b), i16(0x4000)) }
        /// PaintGlyph with its child right after it.
        func paintGlyph(_ g: Int, _ child: [UInt8]) -> [UInt8] { cat([10], u24(6), i16(g), child) }
        // Gradient paints, colour line right after the paint.
        let linear = cat([4], u24(16), i16(0), i16(0), i16(500), i16(0), i16(0), i16(500), line(0, 2))
        let radial = cat([6], u24(16), i16(500), i16(500), i16(0), i16(500), i16(500), i16(500), line(0, 2))
        let sweep = cat([8], u24(12), i16(500), i16(500), i16(-0x4000), i16(0x4000), line(0, 2))
        let layerA = paintGlyph(1, solid(0)), layerB = paintGlyph(2, linear)
        let src = paintGlyph(2, solid(2)), dst = paintGlyph(1, solid(3))
        let composite = cat([32], u24(8), [23], u24(8 + src.count), src, dst)
        let rotate = cat([26], u24(10), i16(0x1000), i16(500), i16(500), paintGlyph(1, solid(1)))
        let paints: [[UInt8]] = [[1, 2, 0, 0, 0, 0], composite, paintGlyph(1, radial), paintGlyph(1, sweep), rotate]
        let bases: [Int] = [10, 11, 12, 13, 14]
        var baseList: [UInt8] = []
        baseList.append(u32: UInt32(bases.count))
        var off = 4 + 6 * bases.count
        for (k, p) in paints.enumerated() { baseList.append(u16: UInt16(bases[k])); baseList.append(u32: UInt32(off)); off += p.count }
        for p in paints { baseList += p }
        var layerList: [UInt8] = []
        layerList.append(u32: 2); layerList.append(u32: 12); layerList.append(u32: UInt32(12 + layerA.count))
        layerList += layerA + layerB
        var colr: [UInt8] = []
        colr.append(u16: 1); colr.append(u16: 0); colr.append(u32: 0); colr.append(u32: 0); colr.append(u16: 0)
        colr.append(u32: 34); colr.append(u32: UInt32(34 + baseList.count)); colr.append(u32: 0); colr.append(u32: 0); colr.append(u32: 0)
        colr += baseList + layerList
        let font = try FontFace(data: TestFont.sfnt(glyphs: 15, cmap: [0x41: 10], tables: [("COLR", colr), ("CPAL", cpal)],
                                                     outlines: [1: Rect(x: 0, y: 0, width: 1000, height: 1000),
                                                                2: Rect(x: 0, y: 0, width: 500, height: 1000)]))
        // 100 px per em: one font unit is 0.1 px; the origin at (0, 100) puts the square on 0...100.
        func image(_ g: GlyphID) -> ColorGlyphImage? { font.renderColorGlyph(g, pixelSize: 100, x: 0, y: 100) }
        func at(_ m: ColorGlyphImage, _ x: Int, _ y: Int) -> [Int] {
            let p = m[x - m.left, y - m.top]
            return [p.r, p.g, p.b, p.a].map { Int(($0 * 255).rounded()) }
        }
        c.expect(font.hasColorPaint(10) && !font.hasColorPaint(1), "COLR v1 base glyphs are colour glyphs")
        guard let layers = image(10), let comp = image(11), let rad = image(12), let sw = image(13), let rot = image(14) else {
            c.fail("COLR v1 glyphs did not render"); return
        }
        c.expectEqual(at(layers, 80, 50), [255, 0, 0, 255], "solid layer")
        c.expectEqual(at(layers, 0, 50).prefix(3).map { $0 > 245 ? 1 : 0 }, [1, 0, 0], "linear gradient starts red")
        c.expect(at(layers, 49, 50)[2] > 240 && at(layers, 49, 50)[0] < 15, "linear gradient ends blue: \(at(layers, 49, 50))")
        let mid = at(layers, 25, 50)
        c.expect(abs(mid[0] - 125) < 8 && abs(mid[2] - 130) < 8, "linear gradient halfway \(mid)")
        c.expectEqual(at(comp, 25, 50), [0, 0, 0, 255], "multiply: blue on yellow is black")
        c.expectEqual(at(comp, 75, 50), [255, 255, 0, 255], "multiply: yellow where there is no source")
        c.expect(at(rad, 50, 50)[0] > 245 && at(rad, 50, 5)[2] > 200, "radial gradient red at the centre, blue at the edge")
        // Sweep from 0 to 360 degrees counter-clockwise (y up): just above the +x axis is red, just below blue.
        c.expect(at(sw, 95, 49)[0] > 200 && at(sw, 95, 51)[2] > 200, "sweep gradient around the centre \(at(sw, 95, 49)) \(at(sw, 95, 51))")
        // Rotated 45 degrees about the centre: the corner of the box is empty, the centre green.
        c.expectEqual(at(rot, 50, 50), [0, 255, 0, 255], "rotated square covers the centre")
        c.expectEqual(at(rot, 2, 2)[3], 0, "rotated square leaves the corner empty")
        // Composite modes on single pixels.
        var dstPx: [Float] = [0.5, 0.5, 0, 0.5]
        dstPx = ColorCompositeMode.sourceOver.apply([0.25, 0, 0, 0.5], onto: dstPx)
        c.expectEqual(dstPx.map { ($0 * 1000).rounded() }, [500, 250, 0, 750], "source over")
        // Drawn on the canvas.
        var canvas = Canvas(width: 100, height: 100, scale: 1, background: .black)
        c.expect(canvas.drawColorGlyph(10, font: font, size: 100, at: Point(x: 0, y: 100)), "colour glyph drawn")
        c.expectEqual([canvas.bitmap[80, 50].r, canvas.bitmap[80, 50].g], [255, 0], "canvas pixel of the solid layer")
    },

    Check("text.complex-shaping") { c in
        // Arabic: beh 1 (init 5, medi 6, fina 7), alef 2 (fina 8), lam 3 (init 9, medi 10, fina 11), lam-alef 12, space 4.
        let arabicGSUB = TestFont.gsub(script: "arab",
            features: [("fina", [0]), ("medi", [1]), ("init", [2]), ("rlig", [3])],
            lookups: [(1, TestFont.single([1: 7, 2: 8, 3: 11])), (1, TestFont.single([1: 6, 3: 10])),
                      (1, TestFont.single([1: 5, 3: 9])), (4, TestFont.ligature([([9, 8], 12), ([10, 8], 13)]))])
        let arabic = try FontFace(data: TestFont.sfnt(glyphs: 14, cmap: [0x628: 1, 0x627: 2, 0x644: 3, 0x20: 4, 0x64E: 4],
                                                       tables: [("GSUB", arabicGSUB)]))
        func glyphs(_ s: String, _ f: FontFace) -> [GlyphID] { TextLayout.line(s, font: f, pixelSize: 10).map(\.glyph) }
        c.expectEqual(glyphs("\u{628}\u{628}\u{628}", arabic), [7, 6, 5], "beh beh beh: init, medi, fina, shown right to left")
        c.expectEqual(glyphs("\u{628}", arabic), [1], "isolated beh")
        c.expectEqual(glyphs("\u{644}\u{627}", arabic), [12], "lam + alef: required ligature")
        c.expectEqual(glyphs("\u{628}\u{644}\u{627}", arabic), [13, 5], "beh + lam-alef: medial lam ligates")
        c.expectEqual(glyphs("\u{627}\u{628}", arabic), [1, 2], "alef doesn't join forward")
        c.expectEqual(glyphs("\u{628}\u{64E}\u{628}", arabic), [7, 4, 5], "a mark between letters doesn't break joining")
        c.expectEqual(glyphs("\u{628} \u{628}", arabic), [1, 4, 1], "a space breaks joining")
        let line = TextLayout.line("\u{628}\u{628}", font: arabic, pixelSize: 10)
        c.expectEqual(line.map(\.cluster), [1, 0], "visual order keeps each glyph's character")
        c.expectEqual(line.map(\.x), [0, 5], "positions follow display order")

        // Devanagari: KA 20, I-matra 21, RA 22, virama 23, SSA 24, II-matra 25; reph 30, half KA 31, rakaar 32.
        let devaGSUB = TestFont.gsub(script: "dev2",
            features: [("rphf", [0]), ("blwf", [1]), ("half", [2])],
            lookups: [(4, TestFont.ligature([([22, 23], 30)])), (4, TestFont.ligature([([23, 22], 32)])),
                      (4, TestFont.ligature([([20, 23], 31)]))])
        let deva = try FontFace(data: TestFont.sfnt(glyphs: 33, cmap: [0x915: 20, 0x93F: 21, 0x930: 22, 0x94D: 23, 0x937: 24, 0x940: 25],
                                                     tables: [("GSUB", devaGSUB)]))
        c.expectEqual(glyphs("\u{915}\u{93F}", deva), [21, 20], "pre-base matra moves before the consonant")
        c.expectEqual(glyphs("\u{930}\u{94D}\u{915}", deva), [20, 30], "reph forms and moves after the base")
        c.expectEqual(glyphs("\u{930}\u{94D}\u{915}\u{940}", deva), [20, 30, 25], "reph goes before a post-base matra")
        c.expectEqual(glyphs("\u{930}\u{94D}\u{915}\u{93F}", deva), [21, 20, 30], "matra first, reph after the base")
        c.expectEqual(glyphs("\u{915}\u{94D}\u{937}", deva), [31, 24], "pre-base consonant takes its half form")
        c.expectEqual(glyphs("\u{915}\u{94D}\u{930}", deva), [20, 32], "RA after virama takes the below-base form")
        c.expectEqual(glyphs("\u{915}\u{94D}", deva), [20, 23], "a final virama stays (no half form)")

        // Thai: KO KAI 40, MAI EK 41, SARA AM 42, NIKHAHIT 43, SARA AA 44.
        let thai = try FontFace(data: TestFont.sfnt(glyphs: 45, cmap: [0xE01: 40, 0xE48: 41, 0xE33: 42, 0xE4D: 43, 0xE32: 44], tables: []))
        c.expectEqual(glyphs("\u{E01}\u{E33}", thai), [40, 43, 44], "SARA AM decomposes")
        c.expectEqual(glyphs("\u{E01}\u{E48}\u{E33}", thai), [40, 43, 41, 44], "NIKHAHIT moves before the tone mark")
        // Latin text is untouched by the complex path.
        let mono = try TextReference.font(root: c.root, "GeistMono-Regular.otf")
        c.expectEqual(glyphs("Tracks 12", mono), "Tracks 12".unicodeScalars.map { mono.glyph(for: $0) }, "Latin unchanged")
    },
]
