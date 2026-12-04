// Text folding and ordering without Foundation: the same results as Foundation's
// `folding([.caseInsensitive, .diacriticInsensitive, .widthInsensitive])` and
// `localizedStandardCompare` (Finder order) in an English locale, on every OS.
//
// Covered by tables (Tools/GenCollation.py): Latin letters in Latin-1, Extended-A, Extended-B and
// Extended Additional, full-width ASCII, half-width katakana, and the order of ASCII, Latin-1 and
// General Punctuation symbols. Other scripts are folded by simple lowercasing and ordered by code
// point after the Latin letters (Greek and Cyrillic accents are not stripped).

public enum Ordering: Int, Sendable {
    case less = -1, equal = 0, greater = 1
}

public enum Collation {
    /// Case, diacritic and width insensitive form of `s`: "Éclair" and "ECLAIR" fold to "eclair".
    public static func fold(_ s: String) -> String {
        var ascii = true
        for b in s.utf8 where b >= 0x80 || (b >= 0x41 && b <= 0x5A) { ascii = false; break }
        if ascii { return s }
        var out = ""
        for scalar in s.unicodeScalars {
            let v = scalar.value
            if v < 0x80 {
                out.unicodeScalars.append(v >= 0x41 && v <= 0x5A ? Unicode.Scalar(UInt8(v + 32)) : scalar)
            } else if let a = fullWidthASCII(v) {
                out.unicodeScalars.append(a >= 0x41 && a <= 0x5A ? Unicode.Scalar(UInt8(a + 32)) : Unicode.Scalar(UInt8(a)))
            } else if markRank(v) != nil {
                continue
            } else if let i = tableIndex(v), CollationTable.folds[i] != 0 {
                let f = CollationTable.folds[i]
                out.unicodeScalars.append(Unicode.Scalar(f & 1023)!)
                if f >> 10 != 0 { out.unicodeScalars.append(Unicode.Scalar((f >> 10) & 1023)!) }
                if f >> 20 != 0 { out.unicodeScalars.append(Unicode.Scalar(f >> 20)!) }
            } else if v >= 0xFF5F && v <= 0xFF9F {
                out.unicodeScalars.append(Unicode.Scalar(UInt32(CollationTable.halfwidth[Int(v - 0xFF5F)]))!)
            } else if v == 0xB5 {
                out.unicodeScalars.append("\u{3BC}")  // micro sign folds to Greek mu
            } else {
                out.unicodeScalars.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
            }
        }
        return out
    }

    /// Finder order: digit runs compare as numbers ("Track 2" before "Track 10"); letters compare
    /// ignoring case, diacritics and width first, then by diacritics, then lowercase before uppercase
    /// (and normal before wide); whitespace, punctuation and symbols sort before digits, digits before letters.
    public static func compare(_ a: String, _ b: String) -> Ordering {
        let va = a.unicodeScalars, vb = b.unicodeScalars
        var ca = Cursor(view: va), cb = Cursor(view: vb)
        // The first difference at each lower level, decided only when every primary weight matches.
        var secondary = 0, tertiary = 0, digits = 0
        while true {
            guard let x = ca.next() else { return cb.next() == nil ? finish(secondary, tertiary, digits, va, vb) : .less }
            guard let y = cb.next() else { return .greater }
            if x.primary != y.primary { return x.primary < y.primary ? .less : .greater }
            if x.primary == Class.number {
                let c = compareNumbers(va, x, vb, y)
                if c != 0 { return c < 0 ? .less : .greater }
                if digits == 0 && x.digitCount != y.digitCount { digits = x.digitCount < y.digitCount ? -1 : 1 }
            }
            if secondary == 0 && x.secondary != y.secondary { secondary = x.secondary < y.secondary ? -1 : 1 }
            if tertiary == 0 && x.tertiary != y.tertiary { tertiary = x.tertiary < y.tertiary ? -1 : 1 }
        }
    }

    // MARK: - Private

    private enum Class {
        static let symbol: UInt32 = 1 << 24          // listed whitespace, punctuation, symbols
        static let otherSymbol: UInt32 = 2 << 24     // unlisted ones, by code point
        static let currency: UInt32 = 3 << 24
        static let number: UInt32 = 4 << 24          // decimal digit runs (value 0), other numbers by code point
        static let letter: UInt32 = 5 << 24
        static let other: UInt32 = 6 << 24           // other scripts, by lowercased code point
        static let stray: UInt32 = 7 << 24           // another script's digit right after ASCII digits
    }

    private static func finish(_ secondary: Int, _ tertiary: Int, _ digits: Int,
                               _ a: String.UnicodeScalarView, _ b: String.UnicodeScalarView) -> Ordering {
        if secondary != 0 { return secondary < 0 ? .less : .greater }
        if tertiary != 0 { return tertiary < 0 ? .less : .greater }
        if digits != 0 { return digits < 0 ? .less : .greater }
        if a.elementsEqual(b) { return .equal }
        return a.lexicographicallyPrecedes(b) ? .less : .greater
    }

    private struct Element {
        var primary: UInt32
        var secondary: UInt32 = 0
        var marks: UInt32 = 0
        var tertiary: UInt8 = 0
        var digitCount = 0
        var from: String.UnicodeScalarView.Index
        var to: String.UnicodeScalarView.Index

        mutating func add(mark: UInt32) {
            guard mark != 0, marks < 4 else { return }
            secondary |= mark << (21 - 7 * marks)
            marks += 1
        }
    }

    /// Splits a string into weighted elements, one at a time and without allocating.
    private struct Cursor {
        let view: String.UnicodeScalarView
        var index: String.UnicodeScalarView.Index
        var pending: Element?
        /// The last element was a run of ASCII digits: another script's digit right after it is not a number.
        var afterASCIIDigits = false

        init(view: String.UnicodeScalarView) { self.view = view; index = view.startIndex }

        mutating func next() -> Element? {
            if let p = pending { pending = nil; return p }
            while index < view.endIndex {
                let from = index
                let scalar = view[index]
                index = view.index(after: index)
                var e = Element(primary: 0, from: from, to: index)
                let after = afterASCIIDigits
                afterASCIIDigits = false
                guard classify(scalar, &e, afterASCIIDigits: after) else { continue }
                while index < view.endIndex, let m = markRank(view[index].value) {  // marks go on the last element
                    if pending != nil { pending!.add(mark: UInt32(m)) } else { e.add(mark: UInt32(m)) }
                    index = view.index(after: index)
                }
                return e
            }
            return nil
        }

        /// Fills `e` (and `pending` for a two-letter expansion); false for a scalar that carries no weight.
        private mutating func classify(_ scalar: Unicode.Scalar, _ e: inout Element, afterASCIIDigits after: Bool) -> Bool {
            let v = scalar.value
            var a = v
            var wide: UInt8 = 0
            if let ascii = fullWidthASCII(v) { a = ascii; wide = 1 }
            if a < 0x80 {
                if a >= 0x61 && a <= 0x7A {
                    e.primary = Class.letter | UInt32(CollationTable.asciiLetters[Int(a - 0x61)])
                } else if a >= 0x41 && a <= 0x5A {
                    e.primary = Class.letter | UInt32(CollationTable.asciiLetters[Int(a - 0x41)])
                    e.tertiary = 2
                } else if a >= 0x30 && a <= 0x39 {
                    if after && wide == 1 {
                        e.primary = Class.stray | v
                    } else {
                        number(&e)
                    }
                    return true
                } else {
                    symbol(&e, rank: CollationTable.symbolsLow[Int(a)])
                }
                e.tertiary += wide
                return true
            }
            if let i = tableIndex(v) {
                let r = CollationTable.records[i]
                if r != 0 {
                    e.primary = Class.letter | (r & 127)
                    e.tertiary = UInt8((r >> 28) & 1) * 2
                    // The marks and the compatibility flag belong to the last letter.
                    var last = e
                    let second = (r >> 7) & 127
                    if second != 0 {
                        last = Element(primary: Class.letter | second, from: e.from, to: e.to)
                        last.tertiary = UInt8((r >> 29) & 1) * 2
                    }
                    last.add(mark: (r >> 14) & 127)
                    last.add(mark: (r >> 21) & 127)
                    last.tertiary += UInt8((r >> 30) & 1)
                    if second != 0 { pending = last } else { e = last }
                    return true
                }
            }
            if let rank = symbolRank(v) {
                symbol(&e, rank: rank)
                return true
            }
            if digitValue(scalar) != nil {
                if after { e.primary = Class.stray | v } else { number(&e) }
                return true
            }
            if v >= 0xFF5F && v <= 0xFF9F {
                kana(&e, UInt32(CollationTable.halfwidth[Int(v - 0xFF5F)]), wide: 1)
                return true
            }
            if v >= 0x30A1 && v <= 0x30F6 {
                kana(&e, v, wide: 0)
                return true
            }
            if v == 0x30FC {  // prolonged sound mark: a symbol
                e.primary = Class.otherSymbol | v
                return true
            }
            if v == 0x3000 {
                symbol(&e, rank: CollationTable.symbolsLow[0x20])
                e.tertiary = 1
                return true
            }
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark:
                return false
            case .control, .format:
                e.primary = Class.symbol
            case .otherNumber, .letterNumber:
                e.primary = Class.number | (v + 1)
            case .spaceSeparator, .lineSeparator, .paragraphSeparator, .connectorPunctuation, .dashPunctuation,
                 .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation,
                 .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
                e.primary = Class.otherSymbol | v
            default:
                if scalar.properties.changesWhenLowercased {
                    e.primary = Class.other | (scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar).value
                    e.tertiary = 2
                } else {
                    e.primary = Class.other | v
                }
            }
            return true
        }

        /// A run of decimal digits starting at `e.from`. A run that starts with an ASCII digit takes only
        /// ASCII digits; one that starts with another script's digit takes digits of any script.
        private mutating func number(_ e: inout Element) {
            let ascii = view[e.from].value < 0x80
            var count = 1
            while index < view.endIndex, ascii ? (view[index].value >= 0x30 && view[index].value <= 0x39)
                                               : digitValue(view[index]) != nil {
                count += 1
                index = view.index(after: index)
            }
            e.primary = Class.number
            e.digitCount = count
            e.to = index
            e.tertiary = ascii ? 0 : 1
            afterASCIIDigits = ascii
        }

        /// Katakana weighs as the hiragana it spells, after it (half-width after full-width).
        private func kana(_ e: inout Element, _ v: UInt32, wide: UInt8) {
            if v >= 0x30A1 && v <= 0x30F6 {
                e.primary = Class.other | (v - 0x60)
                e.tertiary = 2 + wide
            } else {
                e.primary = Class.other | v
                e.tertiary = wide
            }
        }

        private func symbol(_ e: inout Element, rank: UInt16) {
            e.primary = (rank >= CollationTable.currencyRank ? Class.currency : Class.symbol) | UInt32(rank)
        }
    }

    private static func tableIndex(_ v: UInt32) -> Int? {
        if v >= 0xC0 && v < 0x250 { return Int(v - 0xC0) }
        if v >= 0x1E00 && v < 0x1F00 { return 400 + Int(v - 0x1E00) }
        if v >= 0xFB00 && v < 0xFB07 { return 656 + Int(v - 0xFB00) }
        return nil
    }

    /// The ASCII scalar a full-width form (U+FF01-FF5E) stands for.
    private static func fullWidthASCII(_ v: UInt32) -> UInt32? {
        v >= 0xFF01 && v <= 0xFF5E ? v - 0xFEE0 : nil
    }

    private static func symbolRank(_ v: UInt32) -> UInt16? {
        let r: UInt16
        if v < 0x100 { r = CollationTable.symbolsLow[Int(v)] }
        else if v >= 0x2000 && v < 0x20D0 { r = CollationTable.symbolsGeneralPunctuation[Int(v - 0x2000)] }
        else { return nil }
        return r == 0 ? nil : r
    }

    /// Secondary rank of a combining mark, nil for any other scalar.
    private static func markRank(_ v: UInt32) -> UInt8? {
        if v >= 0x300 && v < 0x370 { return CollationTable.markRank[Int(v - 0x300)] }
        if (v >= 0x1AB0 && v < 0x1B00) || (v >= 0x1DC0 && v < 0x1E00) || (v >= 0x20D0 && v < 0x2100)
            || (v >= 0xFE20 && v < 0xFE30) { return 127 }
        return nil
    }

    private static func digitValue(_ s: Unicode.Scalar) -> Int? {
        let v = s.value
        if v >= 0x30 && v <= 0x39 { return Int(v - 0x30) }
        if v < 0x80 { return nil }
        if v >= 0xFF10 && v <= 0xFF19 { return Int(v - 0xFF10) }
        guard s.properties.numericType == .decimal, let n = s.properties.numericValue else { return nil }
        return Int(n)
    }

    /// Numeric order of two digit runs: fewer significant digits first, then digit by digit.
    private static func compareNumbers(_ va: String.UnicodeScalarView, _ x: Element,
                                       _ vb: String.UnicodeScalarView, _ y: Element) -> Int {
        var i = x.from, j = y.from
        var zerosA = 0, zerosB = 0
        while i < x.to, digitValue(va[i]) == 0 { i = va.index(after: i); zerosA += 1 }
        while j < y.to, digitValue(vb[j]) == 0 { j = vb.index(after: j); zerosB += 1 }
        let na = x.digitCount - zerosA, nb = y.digitCount - zerosB
        if na != nb { return na < nb ? -1 : 1 }
        while i < x.to && j < y.to {
            let p = digitValue(va[i])!, q = digitValue(vb[j])!
            if p != q { return p < q ? -1 : 1 }
            i = va.index(after: i); j = vb.index(after: j)
        }
        return 0
    }
}
