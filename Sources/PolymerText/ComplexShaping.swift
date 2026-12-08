// Complex-script shaping, our own: Arabic joining forms, Devanagari
// syllables (reph, pre-base matra, half and below-base forms) and Thai/Lao
// SARA AM. Each script's shaper picks the font's GSUB lookups for its script
// and applies them in stages with per-glyph feature masks, as OpenType's
// script specifications describe. What is and isn't covered: Docs/DECISIONS.md.
import PolymerBase

/// A script's shaping: from characters to glyphs, in logical order.
/// `FontFace.shape` splits text into script runs and gives each complex run
/// to its shaper; other text takes the default features.
protocol ComplexShaper {
    /// OpenType script tags to look for in GSUB, most preferred first.
    var scriptTags: [UInt32] { get }
    /// Glyphs for `scalars` (clusters are indices into `scalars`).
    func shape(_ font: FontFace, _ scalars: ArraySlice<Unicode.Scalar>, features: FontFeatures) -> [ShapedGlyph]
}

enum ShapingScript: Equatable {
    case arabic, devanagari, thai, other, inherited

    static func of(_ s: Unicode.Scalar) -> ShapingScript {
        switch s.value {
        case 0x0300...0x036F, 0x200C, 0x200D, 0x1AB0...0x1AFF, 0x20D0...0x20FF: return .inherited
        case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return .arabic
        case 0x0900...0x097F, 0xA8E0...0xA8FF: return .devanagari
        case 0x0E00...0x0EFF: return .thai
        default: return .other
        }
    }

    var shaper: ComplexShaper? {
        switch self {
        case .arabic: ArabicShaper()
        case .devanagari: DevanagariShaper()
        case .thai: ThaiShaper()
        default: nil
        }
    }

    /// Right-to-left characters (Hebrew, Arabic, Syriac, Thaana, NKo and Arabic presentation forms).
    static func isRightToLeft(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0590...0x05FF, 0x0600...0x065F, 0x066A...0x06EF, 0x06FA...0x07FF, 0x0800...0x08FF,
             0xFB1D...0xFDFF, 0xFE70...0xFEFF: true
        default: false
        }
    }
}

extension FontFace {
    /// Glyphs for a run of text: complex-script runs go to their shaper, the
    /// rest takes the character map and the default substitutions.
    func shapeRuns(_ scalars: ArraySlice<Unicode.Scalar>, features: FontFeatures) -> [ShapedGlyph]? {
        // Fast path: nothing complex (the common case allocates nothing extra).
        guard scalars.contains(where: { let s = ShapingScript.of($0); return s != .other && s != .inherited }) else { return nil }
        var out: [ShapedGlyph] = []
        out.reserveCapacity(scalars.count)
        var start = scalars.startIndex
        while start < scalars.endIndex {
            var script = ShapingScript.of(scalars[start])
            var end = start + 1
            while end < scalars.endIndex {
                let s = ShapingScript.of(scalars[end])
                if script == .inherited { script = s }
                if s != script && s != .inherited { break }
                end += 1
            }
            let run = scalars[start..<end]
            var glyphs = script.shaper.map { $0.shape(self, run, features: features) } ?? shapeDefault(run, features: features)
            let base = start - scalars.startIndex
            for k in glyphs.indices { glyphs[k].cluster += base }
            out += glyphs
            start = end
        }
        return out
    }

    /// The character map, then the default features.
    func shapeDefault(_ scalars: ArraySlice<Unicode.Scalar>, features: FontFeatures) -> [ShapedGlyph] {
        var glyphs: [ShapedGlyph] = []
        glyphs.reserveCapacity(scalars.count)
        for (k, s) in scalars.enumerated() { glyphs.append(ShapedGlyph(glyph: glyph(for: s), cluster: k)) }
        if let substitution {
            if features.off.isEmpty && features.on.isEmpty {
                substitution.apply(data, &glyphs)
            } else {
                substitution.apply(data, &glyphs, lookups: substitution.lookups(data, without: features.off, adding: features.on))
            }
        }
        return glyphs
    }

    /// Character-map glyphs with clusters 0..<n and all masks set.
    func mapped(_ scalars: ArraySlice<Unicode.Scalar>) -> [ShapedGlyph] {
        scalars.enumerated().map { ShapedGlyph(glyph: glyph(for: $0.element), cluster: $0.offset) }
    }
}

private func tags(_ s: [StaticString]) -> [UInt32] { s.map { FontFace.tag($0) } }

// MARK: - Arabic

/// Arabic joining: each letter takes its isolated, initial, medial or final
/// form from its neighbours' joining types (transparent marks skipped), then
/// required ligatures (lam-alef) and contextual forms apply.
struct ArabicShaper: ComplexShaper {
    let scriptTags = tags(["arab"])
    /// Feature list; positions are mask bits.
    static let features = tags(["ccmp", "locl", "isol", "fina", "medi", "init", "rlig", "calt", "liga", "clig", "mset"])
    static let stages: [[Int]] = [[0, 1], [2], [3], [4], [5], [6], [7, 8, 9, 10]]

    enum Joining { case none, right, dual, causing, transparent }

    static func joining(_ s: Unicode.Scalar) -> Joining {
        let v = s.value
        switch v {
        case 0x0610...0x061A, 0x064B...0x065F, 0x0670, 0x06D6...0x06DC, 0x06DF...0x06E4, 0x06E7, 0x06E8,
             0x06EA...0x06ED, 0x08D3...0x08E1, 0x08E3...0x08FF, 0x0300...0x036F:
            return .transparent
        case 0x0640, 0x07FA, 0x200D: return .causing
        case 0x0622...0x0625, 0x0627, 0x0629, 0x062F...0x0632, 0x0648, 0x0671...0x0673, 0x0675...0x0677,
             0x0688...0x0699, 0x06C0, 0x06C3...0x06CB, 0x06CD, 0x06CF, 0x06D2, 0x06D3, 0x06D5, 0x06EE, 0x06EF,
             0x0759...0x075B, 0x076B, 0x076C, 0x0771, 0x0773, 0x0774, 0x0778, 0x0779, 0x08AA...0x08AC, 0x08AE,
             0x08B1, 0x08B2, 0x08B9:
            return .right
        case 0x0620, 0x0626, 0x0628, 0x062A...0x062E, 0x0633...0x063F, 0x0641...0x0647, 0x0649, 0x064A,
             0x066E, 0x066F, 0x0678...0x0687, 0x069A...0x06BF, 0x06C1, 0x06C2, 0x06CC, 0x06CE, 0x06D0, 0x06D1,
             0x06FA...0x06FC, 0x06FF, 0x0750...0x077F, 0x08A0...0x08C9:
            return .dual
        default: return .none
        }
    }

    func shape(_ font: FontFace, _ scalars: ArraySlice<Unicode.Scalar>, features: FontFeatures) -> [ShapedGlyph] {
        var g = font.mapped(scalars)
        let types = scalars.map(ArabicShaper.joining)
        let general: UInt32 = 0b111_1100_0011   // every feature but the four positional ones
        // Previous and next non-transparent characters.
        var prev = -1
        for i in 0..<types.count where types[i] != .transparent {
            var next = i + 1
            while next < types.count, types[next] == .transparent { next += 1 }
            let t = types[i]
            let joinsPrev = (t == .dual || t == .right || t == .causing) && prev >= 0 && (types[prev] == .dual || types[prev] == .causing)
            let joinsNext = (t == .dual || t == .causing) && next < types.count && types[next] != .none && types[next] != .transparent
            var form = 2   // isol
            if t == .dual || t == .right {
                if joinsPrev && joinsNext { form = 4 } else if joinsPrev { form = 3 } else if joinsNext { form = 5 }
            }
            g[i].mask = general | (t == .none || t == .causing ? 0 : 1 << UInt32(form))
            prev = i
        }
        for i in 0..<types.count where types[i] == .transparent { g[i].mask = general }
        font.substitution?.apply(font.data, &g, scripts: scriptTags, features: ArabicShaper.features,
                                 stages: ArabicShaper.stages, off: features.off)
        return g
    }
}

// MARK: - Devanagari

/// Devanagari syllables, after the OpenType Devanagari specification ('dev2',
/// else 'deva'): the pre-base matra moves before the consonants, reph (RA +
/// virama starting a cluster) forms with `rphf` and moves after the base,
/// pre-base consonants take `half`, a final RA after virama takes `blwf`
/// (rakaar); then the presentation features apply.
struct DevanagariShaper: ComplexShaper {
    let scriptTags = tags(["dev2", "deva"])
    static let features = tags(["ccmp", "locl", "nukt", "akhn", "rphf", "rkrf", "pref", "blwf", "abvf", "half", "pstf",
                                "vatu", "cjct", "init", "pres", "abvs", "blws", "psts", "haln", "calt", "clig", "liga", "rlig"])
    static let rphf: UInt32 = 1 << 4, blwf: UInt32 = 1 << 7, half: UInt32 = 1 << 9, pref: UInt32 = 1 << 6, pstf: UInt32 = 1 << 10
    static let positional = rphf | blwf | half | pref | pstf

    static func isConsonant(_ v: UInt32) -> Bool { (0x0915...0x0939).contains(v) || (0x0958...0x095F).contains(v) || (0x0978...0x097F).contains(v) }
    static func isVowel(_ v: UInt32) -> Bool { (0x0904...0x0914).contains(v) || v == 0x0960 || v == 0x0961 || (0x0972...0x0977).contains(v) }
    static func isMatra(_ v: UInt32) -> Bool { (0x093A...0x094C).contains(v) && v != 0x093C && v != 0x093D || v == 0x094E || v == 0x094F || (0x0955...0x0957).contains(v) || v == 0x0962 || v == 0x0963 }
    static func isPostBase(_ v: UInt32) -> Bool { v == 0x093E || v == 0x0940 || (0x0949...0x094C).contains(v) || v == 0x093B || v == 0x094F }
    static func isModifier(_ v: UInt32) -> Bool { (0x0900...0x0903).contains(v) }
    static let nukta: UInt32 = 0x093C, virama: UInt32 = 0x094D, ra: UInt32 = 0x0930, preBaseMatra: UInt32 = 0x093F

    /// Syllable ranges (indices into `v`): consonant clusters joined by virama, or an independent vowel,
    /// then matras, nukta, a final virama and modifiers.
    static func syllables(_ v: [UInt32]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var i = 0
        while i < v.count {
            let s = i
            if isConsonant(v[i]) {
                while i < v.count, isConsonant(v[i]) {
                    i += 1
                    if i < v.count, v[i] == nukta { i += 1 }
                    guard i < v.count, v[i] == virama else { break }
                    var j = i + 1
                    if j < v.count, v[j] == 0x200D || v[j] == 0x200C { j += 1 }
                    if j < v.count, isConsonant(v[j]) { i = j } else { i += 1; break }   // final virama
                }
            } else {
                i += 1
            }
            if s < i, isConsonant(v[s]) || isVowel(v[s]) {
                while i < v.count, isMatra(v[i]) || v[i] == nukta || isModifier(v[i]) || v[i] == virama { i += 1 }
            }
            out.append(s..<max(i, s + 1))
            i = max(i, s + 1)
        }
        return out
    }

    func shape(_ font: FontFace, _ scalars: ArraySlice<Unicode.Scalar>, features: FontFeatures) -> [ShapedGlyph] {
        let v = scalars.map(\.value)
        let all = ~DevanagariShaper.positional
        var g = font.mapped(scalars).map { ShapedGlyph(glyph: $0.glyph, cluster: $0.cluster, mask: all) }
        var rephs: [(range: Range<Int>, base: Int)] = []
        for syl in DevanagariShaper.syllables(v) where DevanagariShaper.isConsonant(v[syl.lowerBound]) {
            let hasReph = syl.count > 2 && v[syl.lowerBound] == DevanagariShaper.ra && v[syl.lowerBound + 1] == DevanagariShaper.virama
                && DevanagariShaper.isConsonant(v[syl.lowerBound + 2])
            let first = hasReph ? syl.lowerBound + 2 : syl.lowerBound
            // Base: the last consonant, unless it is a RA after virama (rakaar), then the one before.
            var base = first
            for k in first..<syl.upperBound where DevanagariShaper.isConsonant(v[k]) { base = k }
            if base > first, v[base] == DevanagariShaper.ra, v[base - 1] == DevanagariShaper.virama {
                var b = base - 2
                while b > first, !DevanagariShaper.isConsonant(v[b]) { b -= 1 }
                g[base - 1].mask |= DevanagariShaper.blwf; g[base].mask |= DevanagariShaper.blwf
                base = b
            }
            if hasReph { g[syl.lowerBound].mask |= DevanagariShaper.rphf; g[syl.lowerBound + 1].mask |= DevanagariShaper.rphf }
            for k in first..<base { g[k].mask |= DevanagariShaper.half }
            if hasReph { rephs.append((syl, base)) }
        }
        // Initial reordering: a pre-base matra goes before the syllable's first consonant (after a reph).
        for syl in DevanagariShaper.syllables(v) where DevanagariShaper.isConsonant(v[syl.lowerBound]) {
            guard let m = syl.first(where: { v[$0] == DevanagariShaper.preBaseMatra }) else { continue }
            let hasReph = rephs.contains { $0.range == syl }
            let to = hasReph ? syl.lowerBound + 2 : syl.lowerBound
            let matra = g.remove(at: m)
            g.insert(matra, at: to)
        }
        guard let sub = font.substitution else { return g }
        let basic = (2...12).map { [$0] }
        sub.apply(font.data, &g, scripts: scriptTags, features: DevanagariShaper.features, stages: [[0, 1]] + basic, off: features.off)
        // Final reordering: a formed reph (RA and virama became one glyph) moves after the base
        // and its below-base forms, before post-base matras and modifiers.
        for (syl, base) in rephs {
            guard let at = g.firstIndex(where: { $0.cluster == syl.lowerBound }),
                  at + 1 == g.count || g[at + 1].cluster != syl.lowerBound + 1 else { continue }
            var to = at + 1
            while to < g.count, syl.contains(g[to].cluster) {
                let c = g[to].cluster
                if c > base, DevanagariShaper.isPostBase(v[c]) || DevanagariShaper.isModifier(v[c]) { break }
                to += 1
            }
            let reph = g.remove(at: at)
            g.insert(reph, at: to - 1)
        }
        sub.apply(font.data, &g, scripts: scriptTags, features: DevanagariShaper.features, stages: [Array(13...22)], off: features.off)
        return g
    }
}

// MARK: - Thai and Lao

/// Thai and Lao: SARA AM decomposes into NIKHAHIT + SARA AA, and the
/// NIKHAHIT moves before tone marks that precede it (as the fonts expect);
/// then the default features under the 'thai' or 'lao ' script.
struct ThaiShaper: ComplexShaper {
    let scriptTags = tags(["thai", "lao "])
    static let features = tags(["ccmp", "locl", "rlig", "liga", "clig", "calt", "rclt"])

    func shape(_ font: FontFace, _ scalars: ArraySlice<Unicode.Scalar>, features: FontFeatures) -> [ShapedGlyph] {
        var g: [ShapedGlyph] = []
        g.reserveCapacity(scalars.count + 2)
        for (k, s) in scalars.enumerated() {
            let v = s.value
            let lao = v == 0x0EB3
            if v == 0x0E33 || lao {
                let nikhahit = font.glyph(for: Unicode.Scalar(lao ? 0x0ECD : 0x0E4D)!)
                let aa = font.glyph(for: Unicode.Scalar(lao ? 0x0EB2 : 0x0E32)!)
                if nikhahit != 0, aa != 0 {
                    // Before any tone marks (and other above marks) that precede it.
                    var at = g.count
                    while at > 0, ThaiShaper.isAboveMark(scalars[scalars.startIndex + g[at - 1].cluster].value) { at -= 1 }
                    g.insert(ShapedGlyph(glyph: nikhahit, cluster: k), at: at)
                    g.append(ShapedGlyph(glyph: aa, cluster: k))
                    continue
                }
            }
            g.append(ShapedGlyph(glyph: font.glyph(for: s), cluster: k))
        }
        font.substitution?.apply(font.data, &g, scripts: scriptTags, features: ThaiShaper.features,
                                 stages: [Array(0..<ThaiShaper.features.count)], off: features.off)
        return g
    }

    static func isAboveMark(_ v: UInt32) -> Bool { (0x0E48...0x0E4B).contains(v) || (0x0EC8...0x0ECB).contains(v) }
}

// MARK: - Visual order

enum VisualOrder {
    /// Glyphs of a line in display order: runs of right-to-left characters (with
    /// the spaces and punctuation between them) are reversed, digit runs inside
    /// them keep left-to-right order. A left-to-right paragraph with embedded
    /// right-to-left runs; not the full Unicode bidirectional algorithm.
    static func reorder(_ g: [PositionedGlyph], _ text: [Unicode.Scalar], clusterBase: Int = 0) -> [PositionedGlyph] {
        func scalar(_ k: Int) -> Unicode.Scalar? {
            let c = g[k].cluster - clusterBase
            return c >= 0 && c < text.count ? text[c] : nil
        }
        func rtl(_ k: Int) -> Bool { scalar(k).map(ShapingScript.isRightToLeft) ?? false }
        func strongLTR(_ k: Int) -> Bool {
            guard let s = scalar(k) else { return false }
            return s.properties.isAlphabetic && !ShapingScript.isRightToLeft(s)
        }
        func digit(_ k: Int) -> Bool { scalar(k).map { $0.properties.numericType != nil } ?? false }
        guard g.indices.contains(where: rtl) else { return g }
        var order = Array(g.indices)
        var i = 0
        while i < g.count {
            guard rtl(i) else { i += 1; continue }
            // The run ends at the last RTL glyph before a strong left-to-right one.
            var end = i, j = i + 1
            while j < g.count, !strongLTR(j) { if rtl(j) { end = j }; j += 1 }
            var run = Array(order[i...end].reversed())
            // Digit runs read left to right again.
            var k = 0
            while k < run.count {
                guard digit(run[k]) else { k += 1; continue }
                var e = k
                while e + 1 < run.count, digit(run[e + 1]) { e += 1 }
                run[k...e].reverse()
                k = e + 1
            }
            order.replaceSubrange(i...end, with: run)
            i = end + 1
        }
        // Positions again from advances, keeping each logical pair's kerning gap with that pair.
        var gapAfter = [Double](repeating: 0, count: g.count)
        for k in 0..<max(0, g.count - 1) { gapAfter[k] = g[k + 1].x - (g[k].x + g[k].advance) }
        var out: [PositionedGlyph] = []
        out.reserveCapacity(g.count)
        var x = g.first?.x ?? 0
        for (n, k) in order.enumerated() {
            if n > 0 {
                let p = order[n - 1]
                if p + 1 == k { x += gapAfter[p] } else if k + 1 == p { x += gapAfter[k] }
            }
            var q = g[k]
            q.x = x
            out.append(q)
            x += q.advance
        }
        return out
    }
}
