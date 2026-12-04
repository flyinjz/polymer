import PolymerBase

// Golden values captured from Foundation on macOS 26 with an English locale:
// `localizedStandardCompare` for the order and
// `folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])` for the folds.
// Never edit them to make a check pass; if Collation disagrees, fix Collation.

private let sortedGolden: [String] = [
    "", "  a", "_x", "-1", "(a)", "#1", "1", "01", "1.5", "1.10", "2 Foo", "9", "10", "10 Foo", "a", "a b", "a_b",
    "a-b", "a,b", "a.b", "a1", "a01", "a1b", "ab", "abc", "ABC", "aeon", "Aeon", "\u{C6}on", "Apfel", "\u{C4}pfel",
    "apple", "Apple", "Dvorak", "Dvo\u{159}\u{E1}k", "dz", "\u{1C4}", "e\u{301}", "\u{E9}", "eclair", "\u{C9}clair",
    "ij", "\u{133}", "l", "\u{141}", "m", "nu", "\u{F1}u", "nz", "Oeuvre", "\u{152}uvre", "ore", "Ore", "\u{D8}re",
    "Oslo", "resume", "Resume", "RESUME", "r\u{E9}sum\u{E9}", "R\u{E9}sum\u{E9}", "Strasse", "STRASSE",
    "Stra\u{DF}e", "the beatles", "The Beatles", "Track 1", "track 2", "Track 2", "Track 02", "Track 2a", "Track 10",
    "Track 100", "zebra", "Zebra", "Zoe", "Zo\u{EB}", "Zz", "\u{DE}or", "\u{4E2D}\u{6587}", "\u{65E5}\u{672C}",
]
private let pairGolden: [(String, String, Int)] = [
    ("Track 2", "Track 10", -1),
    ("a", "A", -1),
    ("A", "a", 1),
    ("\u{E9}", "e", 1),
    ("E", "\u{E9}", -1),
    ("Stra\u{DF}e", "STRASSE", 1),
    ("\u{C6}on", "aeon", 1),
    ("x", "", 1),
    ("", "x", -1),
    ("", "", 0),
    ("a  b", "a b", -1),
    ("1", "01", -1),
    ("01", "001", -1),
    ("A1", "a01", 1),
    ("\u{E9}", "e\u{301}", 1),
    ("e\u{301}", "\u{E9}", -1),
    ("\u{FF41}", "a", 1),
    ("\u{FF41}", "A", -1),
    ("\u{FF71}", "\u{30A2}", 1),
    ("\u{1C4}", "dz", 1),
    ("\u{1C4}", "\u{1C6}", 1),
    ("\u{FF21}\u{FF22}\u{FF23}", "abc", 1),
    ("\u{FF21}\u{FF22}\u{FF23}", "aeon", -1),
]
private let foldGolden: [(String, String)] = [
    ("\u{C9}clair", "eclair"),
    ("ECLAIR", "eclair"),
    ("Stra\u{DF}e", "strasse"),
    ("\u{C6}r\u{F8}", "\u{E6}r\u{F8}"),
    ("\u{D8}re", "\u{F8}re"),
    ("\u{FB01}sh", "fish"),
    ("\u{FF21}\u{FF22}\u{FF23}\u{FF11}\u{FF12}\u{FF13}", "abc123"),
    ("\u{FF71}\u{FF72}\u{FF73}", "\u{30A2}\u{30A4}\u{30A6}"),
    ("\u{1C4}", "\u{1C6}"),
    ("\u{130}stanbul", "istanbul"),
    ("\u{133}", "\u{133}"),
    ("\u{C5}ngstr\u{F6}m", "angstrom"),
    ("\u{1D8}", "u"),
    ("\u{1E4D}", "o"),
    ("\u{1EAD}", "a"),
    ("\u{B5}", "\u{3BC}"),
    ("", ""),
    ("Hello World", "hello world"),
    ("TRACK 10", "track 10"),
    ("\u{142}", "\u{142}"),
    ("\u{141}", "\u{142}"),
    ("\u{65E5}\u{672C}\u{8A9E}", "\u{65E5}\u{672C}\u{8A9E}"),
    ("\u{1C5}", "\u{1C6}"),
]

@MainActor let collationChecks: [Check] = [
    Check("collation.foundation") { c in
        // The same list in three different input orders must all sort to Foundation's order.
        let inputs = [sortedGolden.reversed() as [String],
                      Array(sortedGolden[20...] + sortedGolden[..<20]),
                      sortedGolden.enumerated().sorted { ($0.offset * 37) % 97 < ($1.offset * 37) % 97 }.map(\.element)]
        for input in inputs {
            let sorted = input.sorted { Collation.compare($0, $1) == .less }
            if sorted != sortedGolden {
                let first = zip(sorted, sortedGolden).enumerated().first { $0.element.0 != $0.element.1 }
                c.fail("order differs from Foundation at index \(first?.offset ?? -1): got \(first.map { "\($0.element.0)" } ?? "?"), "
                       + "expected \(first.map { "\($0.element.1)" } ?? "?")")
            }
        }
    },
    Check("collation.pairs") { c in
        for (a, b, expected) in pairGolden {
            c.expectEqual(Collation.compare(a, b).rawValue, expected, "compare(\(a.debugDescription), \(b.debugDescription))")
        }
    },
    Check("collation.order") { c in
        // A total order: reflexive, antisymmetric and agreeing with the golden positions.
        for (i, a) in sortedGolden.enumerated() {
            c.expectEqual(Collation.compare(a, a), .equal, "compare(\(a.debugDescription)) with itself")
            for (j, b) in sortedGolden.enumerated() where i != j {
                let expected: Ordering = i < j ? .less : .greater
                c.expectEqual(Collation.compare(a, b), expected, "compare(\(a.debugDescription), \(b.debugDescription))")
            }
        }
    },
    Check("collation.fold") { c in
        for (input, expected) in foldGolden {
            c.expectEqual(Collation.fold(input), expected, "fold(\(input.debugDescription))")
        }
        c.expectEqual(Collation.fold("Mixed ASCII 123"), "mixed ascii 123")
    },
]
