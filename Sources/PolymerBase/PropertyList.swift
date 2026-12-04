// Binary property list (`bplist00`) reader, read-only: for the one-time import of Mac
// `UserDefaults` files. It is only bytes, so it lives here and runs on every OS.

public enum PropertyList: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case real(Double)
    case date(Date)
    case data([UInt8])
    case string(String)
    case uid(UInt64)
    case array([PropertyList])
    case dictionary([String: PropertyList])

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// Parses a `bplist00` file. Throws `ParseError` (never traps) on any malformed input.
    public static func parse(_ b: [UInt8]) throws(ParseError) -> PropertyList {
        guard b.count >= 40, Array(b[0..<8]) == Array("bplist00".utf8) else {
            throw ParseError(description: "not a binary property list (missing bplist00 header)")
        }
        var parser = BinaryParser(bytes: b)
        return try parser.parse()
    }
}

private struct BinaryParser {
    let b: [UInt8]
    var offsetSize = 0, refSize = 0, count = 0, tableStart = 0
    var depth = 0

    init(bytes: [UInt8]) { b = bytes }

    func fail(_ why: String) -> PropertyList.ParseError { PropertyList.ParseError(description: "bad binary property list: \(why)") }

    func uint(_ at: Int, _ size: Int) throws(PropertyList.ParseError) -> UInt64 {
        guard size >= 1, size <= 8, at >= 0, at + size <= b.count else { throw fail("read out of range") }
        var v: UInt64 = 0
        for i in 0..<size { v = v << 8 | UInt64(b[at + i]) }
        return v
    }

    mutating func parse() throws(PropertyList.ParseError) -> PropertyList {
        let t = b.count - 32
        offsetSize = Int(b[t + 6]); refSize = Int(b[t + 7])
        let n = try uint(t + 8, 8), top = try uint(t + 16, 8), table = try uint(t + 24, 8)
        guard offsetSize >= 1, offsetSize <= 8, refSize >= 1, refSize <= 8, n >= 1, n < UInt64(b.count),
              top < n, table >= 8, table <= UInt64(t), UInt64(offsetSize) * n <= UInt64(t) - table else { throw fail("trailer") }
        count = Int(n); tableStart = Int(table)
        return try object(Int(top))
    }

    func offset(of index: Int) throws(PropertyList.ParseError) -> Int {
        let o = try uint(tableStart + index * offsetSize, offsetSize)
        guard o >= 8, o < UInt64(b.count - 32) else { throw fail("object offset") }
        return Int(o)
    }

    /// Length from the marker's low nibble, or from a following integer object when it is 0xF.
    func length(_ nibble: Int, at p: Int) throws(PropertyList.ParseError) -> (n: Int, next: Int) {
        if nibble != 0xF { return (nibble, p + 1) }
        guard p + 1 < b.count, b[p + 1] >> 4 == 1 else { throw fail("length marker") }
        let size = 1 << Int(b[p + 1] & 15)
        let v = try uint(p + 2, size)
        guard v < UInt64(b.count) else { throw fail("length") }
        return (Int(v), p + 2 + size)
    }

    mutating func object(_ index: Int) throws(PropertyList.ParseError) -> PropertyList {
        depth += 1
        defer { depth -= 1 }
        guard depth < 200, index < count else { throw fail("nesting or reference") }
        let p = try offset(of: index)
        let marker = b[p], hi = Int(marker >> 4), lo = Int(marker & 15)
        switch hi {
        case 0:
            switch lo {
            case 0: return .null
            case 8: return .bool(false)
            case 9: return .bool(true)
            default: throw fail("marker \(marker)")
            }
        case 1:
            let size = 1 << lo
            if size == 16 { throw fail("128-bit integer") }
            let v = try uint(p + 1, size)
            return .int(size == 8 ? Int64(bitPattern: v) : Int64(v))
        case 2:
            guard lo == 2 || lo == 3 else { throw fail("real size") }
            let v = try uint(p + 1, 1 << lo)
            return .real(lo == 2 ? Double(Float(bitPattern: UInt32(v))) : Double(bitPattern: v))
        case 3:
            guard lo == 3 else { throw fail("date marker") }
            return .date(Date(timeIntervalSinceReferenceDate: Double(bitPattern: try uint(p + 1, 8))))
        case 4:
            let (n, start) = try length(lo, at: p)
            guard start + n <= b.count - 32 else { throw fail("data length") }
            return .data(Array(b[start..<start + n]))
        case 5:
            let (n, start) = try length(lo, at: p)
            guard start + n <= b.count - 32 else { throw fail("string length") }
            return .string(String(decoding: b[start..<start + n], as: UTF8.self))
        case 6:
            let (n, start) = try length(lo, at: p)
            guard n <= b.count, start + 2 * n <= b.count - 32 else { throw fail("string length") }
            var units: [UInt16] = []
            units.reserveCapacity(n)
            for i in 0..<n { units.append(UInt16(b[start + 2 * i]) << 8 | UInt16(b[start + 2 * i + 1])) }
            return .string(String(decoding: units, as: UTF16.self))
        case 8:
            return .uid(try uint(p + 1, lo + 1))
        case 0xA:
            let (n, start) = try length(lo, at: p)
            guard n <= count, start + n * refSize <= b.count - 32 else { throw fail("array length") }
            var items: [PropertyList] = []
            items.reserveCapacity(n)
            for i in 0..<n { items.append(try object(Int(try uint(start + i * refSize, refSize)))) }
            return .array(items)
        case 0xD:
            let (n, start) = try length(lo, at: p)
            guard n <= count, start + 2 * n * refSize <= b.count - 32 else { throw fail("dictionary length") }
            var out: [String: PropertyList] = [:]
            for i in 0..<n {
                let key = try object(Int(try uint(start + i * refSize, refSize)))
                guard case .string(let k) = key else { throw fail("non-string dictionary key") }
                out[k] = try object(Int(try uint(start + (n + i) * refSize, refSize)))
            }
            return .dictionary(out)
        default:
            throw fail("marker \(marker)")
        }
    }
}
