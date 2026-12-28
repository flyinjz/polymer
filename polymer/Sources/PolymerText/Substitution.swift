// Glyph substitution (GSUB): ligatures and contextual forms, the features
// text renderers apply by default. Covers single, multiple, ligature,
// context and chaining-context lookups, through extension lookups too, with
// GDEF-driven lookup flag and mark-skipping support.
//
// Script-specific features (Arabic joining forms, Indic forms) are applied
// with per-glyph masks by the complex shapers (ComplexShaping.swift).
// Not yet: alternates, reverse chaining, language-specific forms.
import PolymerBase

/// A glyph with the index of the character it came from.
struct ShapedGlyph {
    var glyph: GlyphID
    var cluster: Int
    /// Features (bits of the shaper's feature list) whose lookups may apply to this glyph.
    var mask: UInt32 = ~0
}

enum OpenTypeLayout {
    static func tagString(_ t: UInt32) -> String {
        String(decoding: [UInt8(t >> 24), UInt8(t >> 16 & 0xFF), UInt8(t >> 8 & 0xFF), UInt8(t & 0xFF)], as: UTF8.self)
    }

    /// Lookup tables (absolute offsets) used by `features` in the default
    /// language system of 'DFLT', else 'latn', else the first script, in
    /// lookup-list order, each once.
    static func lookups(_ d: [UInt8], table g: Int, features wanted: [UInt32]) -> [Int] {
        masked(d, table: g, scripts: [], features: wanted).map(\.lookup)
    }

    /// Lookups (absolute offsets) used by `features` in the default language
    /// system of the first of `scripts` the table has (else 'DFLT', 'latn', the
    /// first script), in lookup-list order, each once, with the mask of the
    /// features that use it (bit k for `features[k]`).
    static func masked(_ d: [UInt8], table g: Int, scripts preferred: [UInt32], features wanted: [UInt32]) -> [(lookup: Int, mask: UInt32)] {
        let scripts = g + Int(d.u16(at: g + 4)), features = g + Int(d.u16(at: g + 6)), lookupList = g + Int(d.u16(at: g + 8))
        var langSys = -1
        let nScripts = Int(d.u16(at: scripts))
        var pick = -1
        var rank = Int.max
        for k in 0..<nScripts {
            let tag = d.u32(at: scripts + 2 + 6 * k)
            if let r = preferred.firstIndex(of: tag), r < rank { pick = k; rank = r }
        }
        if pick < 0 {
            for k in 0..<nScripts {
                let tag = d.u32(at: scripts + 2 + 6 * k)
                if tag == FontFace.tag("DFLT") { pick = k; break }
                if tag == FontFace.tag("latn") { pick = k }
            }
        }
        if pick < 0, nScripts > 0 { pick = 0 }
        if pick >= 0 {
            let script = scripts + Int(d.u16(at: scripts + 2 + 6 * pick + 4))
            let def = Int(d.u16(at: script))
            if def != 0 { langSys = script + def }
        }
        guard langSys >= 0 else { return [] }
        var indices: [Int: UInt32] = [:]
        let n = Int(d.u16(at: langSys + 4))
        for k in 0..<n {
            let fi = Int(d.u16(at: langSys + 6 + 2 * k))
            let rec = features + 2 + 6 * fi
            guard let bit = wanted.firstIndex(of: d.u32(at: rec)) else { continue }
            let feature = features + Int(d.u16(at: rec + 4))
            let count = Int(d.u16(at: feature + 2))
            for j in 0..<count { indices[Int(d.u16(at: feature + 4 + 2 * j)), default: 0] |= 1 << UInt32(bit) }
        }
        let lookupCount = Int(d.u16(at: lookupList))
        return indices.keys.sorted().compactMap {
            $0 < lookupCount ? (lookupList + Int(d.u16(at: lookupList + 2 + 2 * $0)), indices[$0]!) : nil
        }
    }
}

/// OpenType features to change from the defaults (`ccmp locl rlig liga clig
/// calt rclt` for horizontal text, as in CoreText and HarfBuzz).
public struct FontFeatures: Hashable, Sendable {
    /// Tags of default features turned off, such as "liga" or "calt".
    public var off: Set<String>
    /// Tags of optional features turned on, such as "tnum" (tabular figures).
    public var on: Set<String>
    public init(off: Set<String> = [], on: Set<String> = []) { self.off = off; self.on = on }
    public static let `default` = FontFeatures()
}

public struct Substitution: Sendable {
    /// A lookup (absolute offset) with the glyphs it can start at.
    struct Lookup: Sendable {
        let table: Int
        var first = GlyphDigest()

        init(_ d: [UInt8], _ table: Int) {
            self.table = table
            let type = d.u16(at: table)
            for k in 0..<Int(d.u16(at: table + 4)) {
                var s = table + Int(d.u16(at: table + 6 + 2 * k))
                var t = type
                if t == 7 { t = d.u16(at: s + 2); s += Int(d.u32(at: s + 4)) }
                // Where the subtable keeps the coverage of its first input glyph.
                let at = switch (t, d.u16(at: s)) {
                case (5, 3): s + 6
                case (6, 3): s + 6 + 2 * Int(d.u16(at: s + 2))
                default: s + 2
                }
                first.insert(d, coverage: s + Int(d.u16(at: at)))
            }
        }
    }

    /// Lookups of the default features, in the order they apply.
    let lookups: [Lookup]
    /// The same with `tnum` on (tabular figures); nil when the font has no such feature.
    let tabular: [Lookup]?
    let gsub: Int
    let lookupList: Int
    let lookupCount: Int
    let gdef: GDEFTable?

    /// Features on by default for horizontal text, as in CoreText and HarfBuzz.
    static let defaultFeatures: [UInt32] = [
        FontFace.tag("ccmp"), FontFace.tag("locl"), FontFace.tag("rlig"), FontFace.tag("liga"),
        FontFace.tag("clig"), FontFace.tag("calt"), FontFace.tag("rclt"),
    ]

    init?(data d: [UInt8], gsub g: Int?) {
        guard let g else { return nil }
        let parsedGDEF = Substitution.parseGDEF(from: d, matchingGSUB: g)
        self.init(data: d, gsub: g, gdef: parsedGDEF)
    }

    /// Initializes GSUB substitution tables with an explicit `GDEFTable` (useful for tests or custom tables).
    public init?(data d: [UInt8], gsub g: Int, gdef: GDEFTable?) {
        // A font may have no default features but still script features (Arabic forms, Indic forms).
        lookups = OpenTypeLayout.lookups(d, table: g, features: Substitution.defaultFeatures).map { Lookup(d, $0) }
        let tnum = FontFace.tag("tnum")
        tabular = OpenTypeLayout.lookups(d, table: g, features: [tnum]).isEmpty ? nil
            : OpenTypeLayout.lookups(d, table: g, features: Substitution.defaultFeatures + [tnum]).map { Lookup(d, $0) }
        gsub = g
        lookupList = g + Int(d.u16(at: g + 8))
        lookupCount = Int(d.u16(at: lookupList))
        self.gdef = gdef
    }

    /// Locates the `GDEF` table in the same sfnt face whose `GSUB` sits at `gsubOffset`.
    private static func parseGDEF(from d: [UInt8], matchingGSUB gsubOffset: Int) -> GDEFTable? {
        func faceGDEF(at base: Int) -> (matched: Bool, gdef: GDEFTable?) {
            guard base + 12 <= d.count else { return (false, nil) }
            let version = d.u32(at: base)
            guard version == 0x00010000 || version == FontFace.tag("OTTO") || version == FontFace.tag("true") else {
                return (false, nil)
            }
            let numTables = Int(d.u16(at: base + 4))
            var matched = false
            var gdefRange: (offset: Int, length: Int)? = nil
            for k in 0..<numTables {
                let r = base + 12 + 16 * k
                guard r + 16 <= d.count else { break }
                let tag = d.u32(at: r)
                let off = Int(d.u32(at: r + 8)), len = Int(d.u32(at: r + 12))
                if tag == FontFace.tag("GSUB"), off == gsubOffset { matched = true }
                if tag == FontFace.tag("GDEF"), off + len <= d.count { gdefRange = (off, len) }
            }
            guard matched, let gr = gdefRange else { return (matched, nil) }
            return (true, GDEFTable(data: d, offset: gr.offset, length: gr.length))
        }

        if d.u32(at: 0) == FontFace.tag("ttcf") {
            let n = Int(d.u32(at: 8))
            for idx in 0..<n {
                let base = Int(d.u32(at: 12 + 4 * idx))
                let res = faceGDEF(at: base)
                if res.matched { return res.gdef }
            }
            return nil
        }
        return faceGDEF(at: 0).gdef
    }

    func shouldSkip(_ glyph: GlyphID, flag: UInt16, markSet: UInt16?) -> Bool {
        guard flag != 0, let gdef else { return false }
        return gdef.shouldSkip(glyph: glyph, lookupFlag: flag, markFilteringSet: markSet)
    }

    /// Collects `count` non-skipped glyph indices forward starting at `start` (inclusive of `start` if `includeStart`).
    func collectForward(
        _ g: [ShapedGlyph], from start: Int, count: Int, flag: UInt16, markSet: UInt16?
    ) -> [Int]? {
        guard count >= 0 else { return nil }
        if count == 0 { return [] }
        var indices: [Int] = []
        indices.reserveCapacity(count)
        var pos = start
        while pos < g.count, indices.count < count {
            if !shouldSkip(g[pos].glyph, flag: flag, markSet: markSet) {
                indices.append(pos)
            }
            pos += 1
        }
        return indices.count == count ? indices : nil
    }

    /// Collects `count` non-skipped glyph indices backward starting before `before`.
    func collectBackward(
        _ g: [ShapedGlyph], before: Int, count: Int, flag: UInt16, markSet: UInt16?
    ) -> [Int]? {
        guard count >= 0 else { return nil }
        if count == 0 { return [] }
        var indices: [Int] = []
        indices.reserveCapacity(count)
        var pos = before - 1
        while pos >= 0, indices.count < count {
            if !shouldSkip(g[pos].glyph, flag: flag, markSet: markSet) {
                indices.append(pos)
            }
            pos -= 1
        }
        return indices.count == count ? indices : nil
    }

    /// Lookups of the default features except the tags in `off`, plus the features in `on`.
    func lookups(_ d: [UInt8], without off: Set<String>, adding on: Set<String> = []) -> [Lookup] {
        if off.isEmpty, on == ["tnum"] { return tabular ?? lookups }
        var tags = Substitution.defaultFeatures.filter { !off.contains(OpenTypeLayout.tagString($0)) }
        for t in on.sorted() where t.utf8.count == 4 {
            tags.append(t.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        }
        return OpenTypeLayout.lookups(d, table: gsub, features: tags).map { Lookup(d, $0) }
    }

    func apply(_ d: [UInt8], _ g: inout [ShapedGlyph]) {
        apply(d, &g, lookups: lookups)
    }

    /// Applies `stages` in order; each stage's lookups (features in `features`,
    /// script `scripts`) run in lookup-list order, at glyphs whose mask shares a
    /// bit with the lookup's features. Features in `off` are skipped.
    func apply(_ d: [UInt8], _ g: inout [ShapedGlyph], scripts: [UInt32], features: [UInt32], stages: [[Int]], off: Set<String>) {
        for stage in stages {
            let wanted = features.enumerated().map { k, t in stage.contains(k) && !off.contains(OpenTypeLayout.tagString(t)) ? t : 0 }
            for (lookup, mask) in OpenTypeLayout.masked(d, table: gsub, scripts: scripts, features: wanted) {
                var i = 0
                while i < g.count {
                    if g[i].mask & mask != 0, let advance = applyLookup(d, lookup, &g, i, depth: 0) { i += advance } else { i += 1 }
                }
            }
        }
    }

    func apply(_ d: [UInt8], _ g: inout [ShapedGlyph], lookups: [Lookup]) {
        for lookup in lookups {
            var i = 0
            while i < g.count {
                // A match moves past what it produced; a deletion stays in place.
                if lookup.first.mayContain(g[i].glyph), let advance = applyLookup(d, lookup.table, &g, i, depth: 0) {
                    i += advance
                } else { i += 1 }
            }
        }
    }

    /// Applies default GSUB lookups to a raw glyph ID array (preserving cluster order internally).
    public func apply(_ d: [UInt8], glyphs: inout [GlyphID]) {
        var shaped = glyphs.enumerated().map { ShapedGlyph(glyph: $0.element, cluster: $0.offset) }
        apply(d, &shaped)
        glyphs = shaped.map(\.glyph)
    }

    /// Tries the lookup at position `i`. Returns the number of glyphs to move past, or nil when nothing matched.
    func applyLookup(_ d: [UInt8], _ lookup: Int, _ g: inout [ShapedGlyph], _ i: Int, depth: Int) -> Int? {
        guard depth < 6, i < g.count else { return nil }
        let type = d.u16(at: lookup)
        let lookupFlag = d.u16(at: lookup + 2)
        let n = Int(d.u16(at: lookup + 4))
        let markSet: UInt16? = (lookupFlag & GDEFTable.LookupFlag.useMarkFilteringSet != 0)
            ? d.u16(at: lookup + 6 + 2 * n)
            : nil
        if shouldSkip(g[i].glyph, flag: lookupFlag, markSet: markSet) { return nil }
        for k in 0..<n {
            var sub = lookup + Int(d.u16(at: lookup + 6 + 2 * k))
            var t = type
            if t == 7 { t = d.u16(at: sub + 2); sub += Int(d.u32(at: sub + 4)) }
            let r: Int? = switch t {
            case 1: single(d, sub, &g, i)
            case 2: multiple(d, sub, &g, i)
            case 4: ligature(d, sub, &g, i, flag: lookupFlag, markSet: markSet)
            case 5, 6: context(d, sub, chaining: t == 6, &g, i, flag: lookupFlag, markSet: markSet, depth: depth)
            default: nil
            }
            if let r { return r }
        }
        return nil
    }

    func single(_ d: [UInt8], _ s: Int, _ g: inout [ShapedGlyph], _ i: Int) -> Int? {
        guard let ci = Kerning.coverage(d, s + Int(d.u16(at: s + 2)), g[i].glyph) else { return nil }
        switch d.u16(at: s) {
        case 1: g[i].glyph = g[i].glyph &+ d.u16(at: s + 4)
        case 2:
            guard ci < Int(d.u16(at: s + 4)) else { return nil }
            g[i].glyph = d.u16(at: s + 6 + 2 * ci)
        default: return nil
        }
        return 1
    }

    func multiple(_ d: [UInt8], _ s: Int, _ g: inout [ShapedGlyph], _ i: Int) -> Int? {
        guard d.u16(at: s) == 1, let ci = Kerning.coverage(d, s + Int(d.u16(at: s + 2)), g[i].glyph),
              ci < Int(d.u16(at: s + 4)) else { return nil }
        let seq = s + Int(d.u16(at: s + 6 + 2 * ci))
        let n = Int(d.u16(at: seq))
        let cluster = g[i].cluster, mask = g[i].mask
        g.replaceSubrange(i...i, with: (0..<n).map { ShapedGlyph(glyph: d.u16(at: seq + 2 + 2 * $0), cluster: cluster, mask: mask) })
        return n
    }

    func ligature(
        _ d: [UInt8], _ s: Int, _ g: inout [ShapedGlyph], _ i: Int, flag: UInt16, markSet: UInt16?
    ) -> Int? {
        guard d.u16(at: s) == 1, let ci = Kerning.coverage(d, s + Int(d.u16(at: s + 2)), g[i].glyph),
              ci < Int(d.u16(at: s + 4)) else { return nil }
        let set = s + Int(d.u16(at: s + 6 + 2 * ci))
        let n = Int(d.u16(at: set))
        next: for j in 0..<n {
            let l = set + Int(d.u16(at: set + 2 + 2 * j))
            let count = Int(d.u16(at: l + 2))
            guard count >= 1 else { continue }
            var matched: [Int] = []
            matched.reserveCapacity(count)
            matched.append(i)
            var pos = i + 1
            for m in 1..<count {
                let expected = d.u16(at: l + 4 + 2 * (m - 1))
                while pos < g.count, shouldSkip(g[pos].glyph, flag: flag, markSet: markSet) {
                    pos += 1
                }
                guard pos < g.count, g[pos].glyph == expected else { continue next }
                matched.append(pos)
                pos += 1
            }
            g[i].glyph = d.u16(at: l)
            for idx in matched.dropFirst().reversed() {
                g.remove(at: idx)
            }
            return 1
        }
        return nil
    }

    /// Context (type 5) and chaining context (type 6) substitution, formats 1 to 3.
    func context(
        _ d: [UInt8], _ s: Int, chaining: Bool, _ g: inout [ShapedGlyph], _ i: Int,
        flag: UInt16, markSet: UInt16?, depth: Int
    ) -> Int? {
        let format = d.u16(at: s)
        if format == 3 {
            // One rule, each position described by a coverage table.
            var p = s + 2
            var backCount = 0, back = 0
            if chaining { backCount = Int(d.u16(at: p)); back = p + 2; p += 2 + 2 * backCount }
            let inputCount = Int(d.u16(at: p))
            var substCount = 0
            if !chaining { substCount = Int(d.u16(at: p + 2)); p += 2 }
            let input = p + 2
            p += 2 + 2 * inputCount
            var aheadCount = 0, ahead = 0
            if chaining {
                aheadCount = Int(d.u16(at: p)); ahead = p + 2; p += 2 + 2 * aheadCount
                substCount = Int(d.u16(at: p)); p += 2
            }
            guard inputCount >= 1,
                  let inputIdx = collectForward(g, from: i, count: inputCount, flag: flag, markSet: markSet),
                  let backIdx = collectBackward(g, before: i, count: backCount, flag: flag, markSet: markSet),
                  let aheadIdx = collectForward(g, from: inputIdx.last! + 1, count: aheadCount, flag: flag, markSet: markSet)
            else { return nil }
            func covers(_ table: Int, _ k: Int, _ glyph: GlyphID) -> Bool {
                Kerning.coverage(d, s + Int(d.u16(at: table + 2 * k)), glyph) != nil
            }
            for k in 0..<inputCount where !covers(input, k, g[inputIdx[k]].glyph) { return nil }
            for k in 0..<backCount where !covers(back, k, g[backIdx[k]].glyph) { return nil }
            for k in 0..<aheadCount where !covers(ahead, k, g[aheadIdx[k]].glyph) { return nil }
            return substitute(d, records: p, count: substCount, inputIndices: inputIdx, &g, i, depth: depth)
        }
        guard format == 1 || format == 2 else { return nil }
        // Rule sets chosen by the first glyph (format 1) or its class (format 2).
        guard let ci = Kerning.coverage(d, s + Int(d.u16(at: s + 2)), g[i].glyph) else { return nil }
        var backClasses = 0, inputClasses = 0, aheadClasses = 0
        let setCount: Int, sets: Int, setIndex: Int
        if format == 1 {
            setCount = Int(d.u16(at: s + 4)); sets = s + 6; setIndex = ci
        } else if chaining {
            backClasses = s + Int(d.u16(at: s + 4)); inputClasses = s + Int(d.u16(at: s + 6)); aheadClasses = s + Int(d.u16(at: s + 8))
            setCount = Int(d.u16(at: s + 10)); sets = s + 12
            setIndex = Kerning.classOf(d, inputClasses, g[i].glyph)
        } else {
            inputClasses = s + Int(d.u16(at: s + 4))
            setCount = Int(d.u16(at: s + 6)); sets = s + 8
            setIndex = Kerning.classOf(d, inputClasses, g[i].glyph)
        }
        guard setIndex < setCount else { return nil }
        let setOffset = Int(d.u16(at: sets + 2 * setIndex))
        guard setOffset != 0 else { return nil }
        let set = s + setOffset
        func matches(_ classes: Int, _ value: UInt16, _ glyph: GlyphID) -> Bool {
            format == 1 ? glyph == value : Kerning.classOf(d, classes, glyph) == Int(value)
        }
        let ruleCount = Int(d.u16(at: set))
        next: for r in 0..<ruleCount {
            var p = set + Int(d.u16(at: set + 2 + 2 * r))
            var backCount = 0, back = 0, aheadCount = 0, ahead = 0, substCount = 0
            if chaining { backCount = Int(d.u16(at: p)); back = p + 2; p += 2 + 2 * backCount }
            let inputCount = Int(d.u16(at: p))
            if !chaining { substCount = Int(d.u16(at: p + 2)); p += 2 }
            let input = p + 2   // values for positions 1..<inputCount
            p += 2 + 2 * max(0, inputCount - 1)
            if chaining {
                aheadCount = Int(d.u16(at: p)); ahead = p + 2; p += 2 + 2 * aheadCount
                substCount = Int(d.u16(at: p)); p += 2
            }
            guard inputCount >= 1,
                  let inputIdx = collectForward(g, from: i, count: inputCount, flag: flag, markSet: markSet),
                  let backIdx = collectBackward(g, before: i, count: backCount, flag: flag, markSet: markSet),
                  let aheadIdx = collectForward(g, from: inputIdx.last! + 1, count: aheadCount, flag: flag, markSet: markSet)
            else { continue }
            for k in 1..<max(1, inputCount) where !matches(inputClasses, d.u16(at: input + 2 * (k - 1)), g[inputIdx[k]].glyph) { continue next }
            for k in 0..<backCount where !matches(backClasses, d.u16(at: back + 2 * k), g[backIdx[k]].glyph) { continue next }
            for k in 0..<aheadCount where !matches(aheadClasses, d.u16(at: ahead + 2 * k), g[aheadIdx[k]].glyph) { continue next }
            return substitute(d, records: p, count: substCount, inputIndices: inputIdx, &g, i, depth: depth)
        }
        return nil
    }

    /// Applies a matched rule's nested lookups; returns how far to move past the matched input.
    func substitute(
        _ d: [UInt8], records: Int, count: Int, inputIndices: [Int], _ g: inout [ShapedGlyph], _ i: Int, depth: Int
    ) -> Int {
        var positions = inputIndices
        let spanEndBefore = (positions.last ?? i) + 1
        let before = g.count
        for k in 0..<count {
            let seqIndex = Int(d.u16(at: records + 4 * k))
            let index = Int(d.u16(at: records + 4 * k + 2))
            guard seqIndex < positions.count, index < lookupCount else { continue }
            let at = positions[seqIndex]
            guard at < g.count else { continue }
            let countBefore = g.count
            _ = applyLookup(d, lookupList + Int(d.u16(at: lookupList + 2 + 2 * index)), &g, at, depth: depth + 1)
            let delta = g.count - countBefore
            if delta != 0 {
                for p in (seqIndex + 1)..<positions.count { positions[p] += delta }
            }
        }
        return max(1, (spanEndBefore - i) + (g.count - before))
    }
}
