// Deterministic 64-bit IDs. Swift's `Hasher` is seeded per process, so it
// can't name things across runs or OSes; StableID can.

public struct StableID: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: UInt64
    @inlinable public init(rawValue: UInt64) { self.rawValue = rawValue }

    /// FNV-1a over the UTF-8 bytes of `name`.
    @inlinable public init(_ name: String) {
        var h = StableHasher()
        h.combine(name)
        rawValue = h.value
    }

    /// The ID of `component` inside `self` (a path step).
    @inlinable public func appending(_ component: String) -> StableID {
        var h = StableHasher(seed: rawValue)
        h.combine(component)
        return StableID(rawValue: h.value)
    }

    @inlinable public static func < (a: StableID, b: StableID) -> Bool { a.rawValue < b.rawValue }

    public var description: String {
        let s = String(rawValue, radix: 16)
        return String(repeating: "0", count: 16 - s.count) + s
    }
}

/// FNV-1a 64-bit hasher with a final avalanche, deterministic everywhere.
public struct StableHasher: Sendable {
    @usableFromInline var state: UInt64

    @inlinable public init(seed: UInt64 = 0xcbf29ce484222325) { state = seed }

    @inlinable public mutating func combine(byte: UInt8) {
        state = (state ^ UInt64(byte)) &* 0x100000001b3
    }
    @inlinable public mutating func combine(_ s: String) {
        for b in s.utf8 { combine(byte: b) }
        combine(byte: 0xFF)   // terminator so ("ab","c") != ("a","bc")
    }
    @inlinable public mutating func combine(_ v: UInt64) {
        var v = v
        for _ in 0..<8 { combine(byte: UInt8(truncatingIfNeeded: v)); v >>= 8 }
    }
    @inlinable public mutating func combine(_ bytes: some Sequence<UInt8>) {
        for b in bytes { combine(byte: b) }
    }

    /// Mixed value (splitmix64 finaliser).
    @inlinable public var value: UInt64 {
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

// RFC 4122 identifiers, read and written as Foundation's `UUID`: 36
// characters, uppercase on output, either case on input; Codable as that string.

public struct UUID: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    /// The 16 bytes as two big-endian halves.
    let high: UInt64, low: UInt64

    /// A random (version 4) identifier from the system's secure generator.
    public init() {
        var g = SystemRandomNumberGenerator()
        self.init(using: &g)
    }

    /// A version 4 identifier from `generator` (seed one for reproducible ids).
    public init<G: RandomNumberGenerator>(using generator: inout G) {
        let h = generator.next() as UInt64, l = generator.next() as UInt64
        high = (h & ~0xF000) | 0x4000                          // version 4
        low = (l & 0x3FFF_FFFF_FFFF_FFFF) | 0x8000_0000_0000_0000 // RFC 4122 variant
    }

    public init(bytes: [UInt8]) {
        precondition(bytes.count == 16, "UUID(bytes:) needs exactly 16 bytes, got \(bytes.count)")
        var h: UInt64 = 0, l: UInt64 = 0
        for k in 0..<8 { h = h << 8 | UInt64(bytes[k]); l = l << 8 | UInt64(bytes[k + 8]) }
        high = h; low = l
    }

    /// Parses `E621E1F8-C36C-495A-93FC-0C247A3E6E5F` in either case; nil otherwise.
    public init?(uuidString: String) {
        let s = Array(uuidString.utf8)
        guard s.count == 36 else { return nil }
        var h: UInt64 = 0, l: UInt64 = 0, n = 0
        for (i, c) in s.enumerated() {
            if i == 8 || i == 13 || i == 18 || i == 23 {
                guard c == 0x2D else { return nil }
                continue
            }
            let d: UInt64
            switch c {
            case 0x30...0x39: d = UInt64(c - 0x30)
            case 0x41...0x46: d = UInt64(c - 0x41 + 10)
            case 0x61...0x66: d = UInt64(c - 0x61 + 10)
            default: return nil
            }
            if n < 16 { h = h << 4 | d } else { l = l << 4 | d }
            n += 1
        }
        high = h; low = l
    }

    public var bytes: [UInt8] {
        (0..<16).map { k in UInt8(truncatingIfNeeded: (k < 8 ? high >> (56 - 8 * k) : low >> (56 - 8 * (k - 8)))) }
    }

    /// Uppercase, as Foundation writes it.
    public var uuidString: String {
        let hex = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(36)
        for n in 0..<32 {
            if n == 8 || n == 12 || n == 16 || n == 20 { out.append(0x2D) }
            let word = n < 16 ? high : low
            out.append(hex[Int(word >> (60 - 4 * UInt64(n % 16)) & 15)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    public var description: String { uuidString }

    /// Byte order, as Foundation (macOS 14+).
    public static func < (a: UUID, b: UUID) -> Bool { (a.high, a.low) < (b.high, b.low) }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let u = UUID(uuidString: s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Attempted to decode UUID from invalid UUID string \"\(s)\".")
        }
        self = u
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(uuidString)
    }
}
