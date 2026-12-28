import PolymerBase

@MainActor let baseChecks: [Check] = [
    Check("base.geometry") { c in
        let r = Rect(x: 10, y: 20, width: 100, height: 50)
        c.expectEqual(r.intersection(Rect(x: 50, y: 0, width: 100, height: 40)), Rect(x: 50, y: 20, width: 60, height: 20))
        c.expectEqual(r.union(.zero), r)
        c.expect(r.contains(Point(x: 10, y: 20)) && !r.contains(Point(x: 110, y: 20)), "contains is half-open")
        let t = AffineTransform.scale(x: 2, y: 3).concatenating(.translation(x: 1, y: 1))
        c.expectEqual(t.apply(Point(x: 1, y: 1)), Point(x: 3, y: 4))
    },
    Check("base.math") { c in
        for (x, expected) in [(2.0, 0.6931471805599453), (10.0, 2.302585092994046), (0.001, -6.907755278982137)] {
            c.expectClose(Math.log(x), expected, tolerance: 1e-15, "log(\(x))")
        }
        for (x, expected) in [(1.0, 2.718281828459045), (-3.5, 0.0301973834223185), (20.0, 485165195.4097903)] {
            c.expectClose(Math.exp(x) / expected, 1, tolerance: 4e-16, "exp(\(x))")
        }
        c.expectClose(pow(base: 2, 10), 1024, tolerance: 1e-12, "2^10")
        for (x, s, co) in [(0.0, 0.0, 1.0), (Double.pi / 6, 0.5, 0.8660254037844386),
                           (Double.pi / 2, 1.0, 0.0), (Double.pi, 0.0, -1.0), (-2.3, -0.7457052121767203, -0.6662760212798241)] {
            c.expectClose(Math.sin(x), s, tolerance: 1e-14, "sin(\(x))")
            c.expectClose(Math.cos(x), co, tolerance: 1e-14, "cos(\(x))")
        }
    },
    Check("base.color") { c in
        for v in 0..<256 {
            let lin = SRGB.decode8[v]
            c.expectEqual(SRGB.encode8(lin), UInt8(v), "sRGB round trip of \(v)")
        }
        c.expectEqual(Color(hex: 0x1A2B3C).description, "#1A2B3C")
        c.expectClose(Double(Color(white: 0.5).linear.r), 0.21404114048223255, tolerance: 1e-6, "linear 0.5")
    },
    Check("base.stableID") { c in
        // Fixed values: these must never change, on any OS.
        c.expectEqual(StableID("albums").description, StableID("albums").description)
        c.expect(StableID("a").appending("bc") != StableID("ab").appending("c"), "path steps are separated")
        c.note("StableID(\"albums\") = \(StableID("albums"))")
        c.expectEqual(StableID("albums").description, "63f024519d5b97d5", "fixed value")
    },
    Check("base.json") { c in
        let text = #"{"b": [1, 2.5, -0.001, 1e300], "a": "x\"\n\u00e9\ud83d\ude00", "c": null, "d": true}"#
        let v = try JSON.parse(text)
        c.expectEqual(v["a"]?.string, "x\"\né😀")
        c.expectEqual(v["b"]?[2]?.double, -0.001)
        c.expectEqual(v.serialized, #"{"a":"x\"\né😀","b":[1,2.5,-0.001,1e+300],"c":null,"d":true}"#)
        c.expectEqual(try JSON.parse(v.pretty), v, "pretty output parses back")
        do {
            _ = try JSON.parse("{\n  \"a\": 1,\n  \"b\" 2\n}")
            c.fail("missing ':' was accepted")
        } catch let error as JSON.ParseError {
            c.expectEqual(error.line, 3, "error line")
            c.expect(error.message.contains("':'"), "error says what is missing: \(error.message)")
        }
        for bad in ["[1,]", "01", "\"\\x\"", "{\"a\":1,\"a\":2}", "[1] 2", "nul"] {
            c.expect((try? JSON.parse(bad)) == nil, "rejects \(bad)")
        }
    },
    Check("base.zlib") { c in
        var data: [UInt8] = []
        var seed: UInt32 = 12345
        for k in 0..<200_000 {
            seed = seed &* 1103515245 &+ 12345
            data.append(k % 3000 < 1500 ? UInt8(k % 7) : UInt8(truncatingIfNeeded: seed >> 16))
        }
        let packed = Zlib.compress(data)
        c.expectEqual(try Zlib.decompress(packed), data, "round trip")
        c.note("zlib: \(data.count) -> \(packed.count) bytes")
        c.expectEqual(try Zlib.decompress(Zlib.compress([])), [], "empty")
        c.expectEqual(Checksum.crc32(Array("123456789".utf8)), 0xCBF43926, "CRC-32 check value")
        c.expectEqual(Checksum.adler32(Array("Wikipedia".utf8)), 0x11E60398, "Adler-32 check value")
    },
    Check("base.sha256") { c in
        // FIPS 180-4 / NIST example vectors; 55, 56 and 64 bytes straddle the padding block boundary.
        func h(_ s: String) -> String { Hex.string(SHA256.hash(Array(s.utf8))) }
        c.expectEqual(h(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "empty")
        c.expectEqual(h("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "abc")
        c.expectEqual(h("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
                      "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "448 bits")
        c.expectEqual(Hex.string(SHA256.hash([UInt8](repeating: 0x61, count: 1_000_000))),
                      "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0", "a x 1,000,000")
        for n in [55, 56, 63, 64, 65] {
            c.expectEqual(SHA256.hash([UInt8](repeating: 0x61, count: n)).count, 32, "length at \(n)")
        }
        c.expectEqual(h(String(repeating: "a", count: 64)), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb", "64 bytes")
    },
    Check("base.uuid") { c in
        let s = "E621E1F8-C36C-495A-93FC-0C247A3E6E5F"
        let u = UUID(uuidString: s)
        c.expectEqual(u?.uuidString, s, "round trip")
        c.expectEqual(UUID(uuidString: s.lowercased()), u, "lowercase input")
        c.expectEqual(u?.bytes.first, 0xE6, "first byte")
        c.expect(UUID(uuidString: "E621E1F8C36C495A93FC0C247A3E6E5F") == nil, "no dashes is invalid")
        c.expect(UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5G") == nil, "bad digit")
        c.expectEqual(UUID(uuidString: "00000000-0000-0000-0000-000000000001")! < UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, true, "order")
        let r = UUID()
        c.expectEqual(r.uuidString.count, 36)
        c.expectEqual(Array(r.uuidString.utf8)[14], UInt8(ascii: "4"), "version 4")
        c.expect("89AB".contains(Character(String(r.uuidString.dropFirst(19).prefix(1)))), "RFC 4122 variant")
        c.expectEqual(try JSONDecoder().decode([UUID].self, from: Array("[\"\(s)\"]".utf8)), [u!], "Codable string")
    },
    Check("base.format") { c in
        // Golden values come from Foundation on a Mac (String(format:), ByteCountFormatter .file).
        let ds: [Double] = [0, 0.5, 1.5, 2.5, 1.005, 0.285, 12.345, -0.04, -1.25, 123456.789, 44.1, 0.05, 0.15, 0.25]
        let want: [Int: [String]] = [
            0: ["0", "0", "2", "2", "1", "0", "12", "-0", "-1", "123457", "44", "0", "0", "0"],
            1: ["0.0", "0.5", "1.5", "2.5", "1.0", "0.3", "12.3", "-0.0", "-1.2", "123456.8", "44.1", "0.1", "0.1", "0.2"],
            2: ["0.00", "0.50", "1.50", "2.50", "1.00", "0.28", "12.35", "-0.04", "-1.25", "123456.79", "44.10", "0.05", "0.15", "0.25"],
        ]
        for (p, expected) in want { c.expectEqual(ds.map { Format.decimal($0, places: p) }, expected, "decimal places \(p)") }
        let bytes: [(Int64, String)] = [(0, "Zero KB"), (1, "1 byte"), (2, "2 bytes"), (999, "999 bytes"), (1000, "1 KB"), (1234, "1 KB"),
            (12345, "12 KB"), (999499, "999 KB"), (999500, "1 MB"), (999999, "1 MB"), (1000000, "1 MB"), (1234567, "1.2 MB"),
            (9949999, "9.9 MB"), (9950000, "10 MB"), (12345678, "12.3 MB"), (999_499_999, "999.5 MB"), (1_000_000_000, "1 GB"),
            (1_234_567_890, "1.23 GB"), (12_345_678_901, "12.35 GB"), (1_500_000_000_000, "1.5 TB"), (999_999_999_999_999, "1 PB")]
        for (n, text) in bytes { c.expectEqual(Format.bytes(n), text, "bytes \(n)") }
        c.expectEqual(Format.grouped(1234567), "1,234,567")
        c.expectEqual(Format.grouped(-999), "-999")
        c.expectEqual(Format.grouped(1000), "1,000")
        c.expectEqual([0, 5, 59, 60, 61, 3599, 3600, 3661, 86399].map(Format.clock),
                      ["0:00", "0:05", "0:59", "1:00", "1:01", "59:59", "1:00:00", "1:01:01", "23:59:59"])
        c.expectEqual(Format.hex(0x1A2B, width: 6), "001A2B")
        c.expectEqual(Format.pad(42, 12), "000000000042")
    },
    Check("base.jsonCoder") { c in
        // Golden text is Foundation's JSONEncoder (prettyPrinted + sortedKeys) on a Mac.
        struct Inner: Codable, Equatable { var a: Int; var b: [Double] }
        struct Rec: Codable, Equatable {
            var name: String; var count: Int; var ratio: Double; var tags: [String]; var when: Date
            var id: UUID; var opt: String?; var path: String; var text: String; var inner: Inner; var flag: Bool; var map: [String: Int]
        }
        let r = Rec(name: "Echo 1 1 1", count: 42, ratio: 0.1, tags: ["x", "y"], when: Date(timeIntervalSinceReferenceDate: 786_000_000.5),
                    id: UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!, opt: nil, path: "a/b", text: "é\n\"q\"\t\u{1}",
                    inner: Inner(a: -3, b: [1, 2.5, 1e21, 1e-7]), flag: true, map: ["z": 1, "a": 2])
        var e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let compact = #"{"count":42,"flag":true,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","inner":{"a":-3,"b":[1,2.5,1e+21,1e-07]},"map":{"a":2,"z":1},"name":"Echo 1 1 1","path":"a\/b","ratio":0.1,"tags":["x","y"],"text":"é\n\"q\"\t\u0001","when":786000000.5}"#
        c.expectEqual(String(decoding: (try? e.encode(r)) ?? [], as: UTF8.self), compact, "compact")
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        let pretty = (try? e.encode(r)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        c.expect(pretty.hasPrefix("{\n  \"count\" : 42,\n  \"flag\" : true,") && pretty.contains("    \"b\" : [\n      1,\n      2.5,\n      1e+21,\n      1e-07\n    ]"), "pretty layout")
        c.expectEqual(try? JSONDecoder().decode(Rec.self, from: Array(compact.utf8)), r, "decodes Foundation output")
    },
    Check("base.date") { c in
        // Golden values are Foundation (Gregorian, UTC) and DateFormatter en_US_POSIX on a Mac.
        let rows: [(Double, [Int], String, String)] = [
            (0, [2001, 1, 1, 0, 0, 0, 2], "Jan 1, 2001", "2001-01-01T00:00:00Z"),
            (786_000_000.5, [2025, 11, 28, 5, 20, 0, 6], "Nov 28, 2025", "2025-11-28T05:20:00Z"),
            (-86400, [2000, 12, 31, 0, 0, 0, 1], "Dec 31, 2000", "2000-12-31T00:00:00Z"),
            (1_000_000_000, [2032, 9, 9, 1, 46, 40, 5], "Sep 9, 2032", "2032-09-09T01:46:40Z"),
            (825_000_000, [2027, 2, 22, 14, 40, 0, 2], "Feb 22, 2027", "2027-02-22T14:40:00Z"),
        ]
        for (t, parts, medium, iso) in rows {
            let d = Date(timeIntervalSinceReferenceDate: t), k = Calendar.utc.dateComponents(from: d)
            c.expectEqual([k.year!, k.month!, k.day!, k.hour!, k.minute!, k.second!, k.weekday!], parts, "components of \(t)")
            c.expectEqual(DateFormat.mediumDate.string(from: d, in: .utc), medium, "medium date of \(t)")
            c.expectEqual(ISO8601.string(from: d), iso, "ISO 8601 of \(t)")
            c.expectEqual(ISO8601.date(from: iso), Date(timeIntervalSinceReferenceDate: t.rounded(.down)), "ISO 8601 parse of \(iso)")
        }
        c.expectEqual(DateFormat("EEEE, MMMM d, yyyy h:mm a").string(from: Date(timeIntervalSinceReferenceDate: 825_000_000), in: .utc),
                      "Monday, February 22, 2027 2:40 PM", "long pattern")
        let d = Date(timeIntervalSinceReferenceDate: 786_000_000)
        c.expectEqual(Calendar.utc.dateComponents(from: Calendar.utc.date(byAdding: .month, value: 3, to: d)).month, 2, "adds months")
        c.expectEqual(Calendar.utc.dateComponents(from: Calendar.utc.startOfDay(for: d)).hour, 0, "start of day")
        c.expect(Calendar.isLeapYear(2000) && !Calendar.isLeapYear(1900) && Calendar.daysInMonth(year: 2024, month: 2) == 29, "leap years")
    },
    Check("base.propertyList") { c in
        // Bytes written by Foundation's PropertyListSerialization (.binary) on a Mac.
        let hex = "62706c6973743030dc0102030405060708090a0b0c0d0e0f1011121314151b202154626c6f62546e616d65536e656755726174696f516e53626967526e6f547768656e546c697374566e6573746564546c6f6e675379657344000102ff69004500630068006f002000e9002065e5672c13fffffffffffffff9233fd0000000000000102a137fffffffffffffff083341c76cb440000000a316171851611001a2191a2340040000000000005178d11c1d516bd11e1f546465657051765f101e6162636465666768696a6162636465666768696a6162636465666768696a090821262b2f35373b3e43484f54585d707982848d8e979b9d9fa2abadb0b2b5babcdd00000000000001010000000000000022000000000000000000000000000000de"
        var bytes: [UInt8] = []
        var it = hex.utf8.makeIterator()
        func nib(_ v: UInt8) -> UInt8 { v >= 97 ? v - 87 : v - 48 }
        while let a = it.next(), let b = it.next() { bytes.append(nib(a) << 4 | nib(b)) }
        guard case .dictionary(let d)? = try? PropertyList.parse(bytes) else { c.expect(false, "parses"); return }
        c.expectEqual(d["name"], .string("Echo é 日本"), "UTF-16 string")
        c.expectEqual(d["n"], .int(42)); c.expectEqual(d["neg"], .int(-7)); c.expectEqual(d["big"], .int(Int64.max))
        c.expectEqual(d["ratio"], .real(0.25)); c.expectEqual(d["yes"], .bool(true)); c.expectEqual(d["no"], .bool(false))
        c.expectEqual(d["when"], .date(Date(timeIntervalSinceReferenceDate: 786_000_000)), "date")
        c.expectEqual(d["blob"], .data([0, 1, 2, 255]), "data")
        c.expectEqual(d["list"], .array([.string("a"), .int(1), .array([.real(2.5), .string("x")])]), "array")
        c.expectEqual(d["nested"], .dictionary(["k": .dictionary(["deep": .string("v")])]), "nested dictionary")
        c.expectEqual(d["long"], .string(String(repeating: "abcdefghij", count: 3)), "string over 14 bytes")
        c.expectEqual(d.count, 12)
        // Corrupt input never traps: every truncation and a few bit flips throw or parse.
        for n in 0..<bytes.count { _ = try? PropertyList.parse(Array(bytes[0..<n])) }
        for i in stride(from: 8, to: bytes.count, by: 7) { var m = bytes; m[i] ^= 0xFF; _ = try? PropertyList.parse(m) }
        c.expect((try? PropertyList.parse(Array("{\"a\":1}".utf8 + [UInt8](repeating: 0, count: 40)))) == nil, "rejects non-bplist")
    },
]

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
