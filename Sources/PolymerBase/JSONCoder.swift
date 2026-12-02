// `JSONEncoder` / `JSONDecoder` for stdlib `Codable`, without Foundation.
// Defaults follow Foundation's so files written by Mac apps read unchanged
// and files written here read back on the Mac: `Date` as seconds since
// 2001-01-01 (a Double), `UUID` as an uppercase string, `Base64Bytes` as
// base64, nil optionals omitted, non-finite floats refused. Differences:
// output is `[UInt8]` (no `Data`), keys keep encode order unless `.sortedKeys`
// (Foundation's unsorted order is unspecified), no key strategies, and
// integers beyond ±2^53 do not decode exactly (`JSON` numbers are Double).

public struct JSONEncoder: Sendable {
    public struct OutputFormatting: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Two-space indents and `"key" : value`, as Foundation writes them.
        public static let prettyPrinted = OutputFormatting(rawValue: 1)
        public static let sortedKeys = OutputFormatting(rawValue: 2)
        /// Writes `/` as is; by default it is escaped as `\/` like Foundation.
        public static let withoutEscapingSlashes = OutputFormatting(rawValue: 4)
    }

    public enum DateEncodingStrategy: Sendable {
        /// `Date`'s own encoding: seconds since 2001-01-01 UTC (Foundation's default).
        case deferredToDate
        case secondsSince1970
        case millisecondsSince1970
        /// `2026-12-02T10:30:00Z`
        case iso8601
    }

    public var outputFormatting: OutputFormatting = []
    public var dateEncodingStrategy: DateEncodingStrategy = .deferredToDate

    public init() {}

    /// UTF-8 JSON text.
    public func encode<T: Encodable>(_ value: T) throws(EncodingError) -> [UInt8] {
        let node = try encodeNode(value)
        var out: [UInt8] = []
        node.write(to: &out, options: outputFormatting, level: 0)
        return out
    }

    /// The same value as a `JSON` tree (for merging or inspecting before writing).
    public func encodeJSON<T: Encodable>(_ value: T) throws(EncodingError) -> JSON {
        try encodeNode(value).json
    }

    private func encodeNode<T: Encodable>(_ value: T) throws(EncodingError) -> EncodedNode {
        let node = EncodedNode()
        do {
            try JSONEncoderImpl(node: node, path: [], options: dateEncodingStrategy).encodeValue(value)
        } catch let e as EncodingError {
            throw e
        } catch {
            throw EncodingError.invalidValue(value, .init(codingPath: [], debugDescription: "\(error)", underlyingError: error))
        }
        return node
    }
}

public struct JSONDecoder: Sendable {
    public enum DateDecodingStrategy: Sendable {
        case deferredToDate
        case secondsSince1970
        case millisecondsSince1970
        case iso8601
    }

    public var dateDecodingStrategy: DateDecodingStrategy = .deferredToDate

    public init() {}

    public func decode<T: Decodable>(_ type: T.Type, from bytes: [UInt8]) throws(DecodingError) -> T {
        let json: JSON
        do { json = try JSON.parse(bytes) } catch {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "The data is not valid JSON: \(error)", underlyingError: error))
        }
        return try decode(type, from: json)
    }

    public func decode<T: Decodable>(_ type: T.Type, from text: String) throws(DecodingError) -> T {
        try decode(type, from: Array(text.utf8))
    }

    /// Decodes from an already parsed tree (after a lenient merge, for example).
    public func decode<T: Decodable>(_ type: T.Type, from json: JSON) throws(DecodingError) -> T {
        do {
            return try JSONDecoderImpl(value: json, path: [], options: dateDecodingStrategy).decodeValue(type)
        } catch let e as DecodingError {
            throw e
        } catch {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "\(error)", underlyingError: error))
        }
    }
}

// MARK: - Coding keys

struct JSONKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init(stringValue: String) { self.stringValue = stringValue; intValue = nil }
    init(intValue: Int) { stringValue = "Index \(intValue)"; self.intValue = intValue }
    init(index: Int) { self.init(intValue: index) }
    static let superKey = JSONKey(stringValue: "super")
}

// MARK: - Encoding tree

/// One encoded value. Containers hold references to their children so nested
/// containers handed out earlier keep writing into the right place.
final class EncodedNode {
    enum Kind { case unset, null, bool(Bool), number(String), string(String), array, object }
    var kind: Kind = .unset
    var keys: [String] = []
    var children: [EncodedNode] = []
    var index: [String: Int] = [:]

    func makeObject() -> Bool {
        switch kind {
        case .unset: kind = .object; return true
        case .object: return true
        default: return false
        }
    }

    func makeArray() -> Bool {
        switch kind {
        case .unset: kind = .array; return true
        case .array: return true
        default: return false
        }
    }

    /// The child for `key`, replacing an earlier value under the same key (as Foundation does).
    func child(forKey key: String) -> EncodedNode {
        let n = EncodedNode()
        if let i = index[key] { children[i] = n } else {
            index[key] = children.count
            keys.append(key)
            children.append(n)
        }
        return n
    }

    func appendChild() -> EncodedNode {
        let n = EncodedNode()
        children.append(n)
        return n
    }

    var json: JSON {
        switch kind {
        case .unset: return .object([:])
        case .null: return .null
        case .bool(let b): return .bool(b)
        case .number(let s): return .number(Double(s) ?? 0)
        case .string(let s): return .string(s)
        case .array: return .array(children.map(\.json))
        case .object:
            var o: [String: JSON] = [:]
            o.reserveCapacity(keys.count)
            for (k, c) in zip(keys, children) { o[k] = c.json }
            return .object(o)
        }
    }

    func write(to out: inout [UInt8], options: JSONEncoder.OutputFormatting, level: Int) {
        let pretty = options.contains(.prettyPrinted)
        func newline(_ l: Int) {
            out.append(0x0A)
            out.append(contentsOf: repeatElement(0x20, count: 2 * l))
        }
        switch kind {
        case .unset, .object:
            out.append(0x7B)
            var order = Array(keys.indices)
            if options.contains(.sortedKeys) { order.sort { keys[$0].utf8.lexicographicallyPrecedes(keys[$1].utf8) } }
            if order.isEmpty, pretty { out.append(0x0A); newline(level) }
            for (n, i) in order.enumerated() {
                if n > 0 { out.append(0x2C) }
                if pretty { newline(level + 1) }
                EncodedNode.writeString(keys[i], to: &out, escapeSlash: !options.contains(.withoutEscapingSlashes))
                if pretty { out.append(contentsOf: [0x20, 0x3A, 0x20]) } else { out.append(0x3A) }
                children[i].write(to: &out, options: options, level: level + 1)
            }
            if !order.isEmpty, pretty { newline(level) }
            out.append(0x7D)
        case .array:
            out.append(0x5B)
            if children.isEmpty, pretty { out.append(0x0A); newline(level) }
            for (n, c) in children.enumerated() {
                if n > 0 { out.append(0x2C) }
                if pretty { newline(level + 1) }
                c.write(to: &out, options: options, level: level + 1)
            }
            if !children.isEmpty, pretty { newline(level) }
            out.append(0x5D)
        case .null: out.append(contentsOf: "null".utf8)
        case .bool(let b): out.append(contentsOf: (b ? "true" : "false").utf8)
        case .number(let s): out.append(contentsOf: s.utf8)
        case .string(let s): EncodedNode.writeString(s, to: &out, escapeSlash: !options.contains(.withoutEscapingSlashes))
        }
    }

    static func writeString(_ s: String, to out: inout [UInt8], escapeSlash: Bool) {
        out.append(0x22)
        for b in s.utf8 {
            switch b {
            case 0x22: out.append(contentsOf: [0x5C, 0x22])
            case 0x5C: out.append(contentsOf: [0x5C, 0x5C])
            case 0x2F where escapeSlash: out.append(contentsOf: [0x5C, 0x2F])
            case 0x0A: out.append(contentsOf: [0x5C, 0x6E])
            case 0x0D: out.append(contentsOf: [0x5C, 0x72])
            case 0x09: out.append(contentsOf: [0x5C, 0x74])
            case 0x08: out.append(contentsOf: [0x5C, 0x62])
            case 0x0C: out.append(contentsOf: [0x5C, 0x66])
            case 0..<0x20:
                let hex = Array("0123456789abcdef".utf8)
                out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hex[Int(b >> 4)], hex[Int(b & 15)]])
            default: out.append(b)
            }
        }
        out.append(0x22)
    }

    /// Integers exactly; other doubles in the shortest text that reads back the same.
    static func number(_ d: Double) -> String {
        if d == d.rounded(.towardZero), abs(d) < 1e15 { return String(Int64(d)) }
        return d.description
    }
}

// MARK: - Encoder

struct JSONEncoderImpl: Encoder {
    let node: EncodedNode
    let codingPath: [any CodingKey]
    let options: JSONEncoder.DateEncodingStrategy
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(node: EncodedNode, path: [any CodingKey], options: JSONEncoder.DateEncodingStrategy) {
        self.node = node; codingPath = path; self.options = options
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        // Asking twice for a keyed container (a subclass and its super) shares one object.
        precondition(node.makeObject(), "JSONEncoder: a keyed container was requested after a different value was encoded at \(pathString(codingPath))")
        return KeyedEncodingContainer(KeyedEncoder<Key>(encoder: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        precondition(node.makeArray(), "JSONEncoder: an unkeyed container was requested after a different value was encoded at \(pathString(codingPath))")
        return UnkeyedEncoder(encoder: self)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { SingleEncoder(encoder: self) }

    func child(_ node: EncodedNode, _ key: any CodingKey) -> JSONEncoderImpl {
        JSONEncoderImpl(node: node, path: codingPath + [key], options: options)
    }

    func encodeDouble(_ d: Double) throws {
        guard d.isFinite else {
            throw EncodingError.invalidValue(d, .init(codingPath: codingPath,
                debugDescription: "Unable to encode \(d) directly in JSON (Foundation refuses it too); store nil or a finite number instead."))
        }
        node.kind = .number(EncodedNode.number(d))
    }

    func encodeValue<T: Encodable>(_ value: T) throws {
        switch value {
        case let d as Date:
            switch options {
            case .deferredToDate: try encodeDouble(d.timeIntervalSinceReferenceDate)
            case .secondsSince1970: try encodeDouble(d.timeIntervalSince1970)
            case .millisecondsSince1970: try encodeDouble(d.timeIntervalSince1970 * 1000)
            case .iso8601: node.kind = .string(ISO8601.string(from: d))
            }
        case let d as Double: try encodeDouble(d)
        case let f as Float: try encodeDouble(Double(f))
        case let s as String: node.kind = .string(s)
        case let b as Bool: node.kind = .bool(b)
        default: try value.encode(to: self)
        }
    }
}

func pathString(_ path: [any CodingKey]) -> String {
    path.isEmpty ? "the top level" : path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
}

struct KeyedEncoder<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let encoder: JSONEncoderImpl
    var codingPath: [any CodingKey] { encoder.codingPath }

    func sub(_ key: Key) -> JSONEncoderImpl { encoder.child(encoder.node.child(forKey: key.stringValue), key) }

    mutating func encodeNil(forKey key: Key) throws { sub(key).node.kind = .null }
    mutating func encode(_ value: Bool, forKey key: Key) throws { sub(key).node.kind = .bool(value) }
    mutating func encode(_ value: String, forKey key: Key) throws { sub(key).node.kind = .string(value) }
    mutating func encode(_ value: Double, forKey key: Key) throws { try sub(key).encodeDouble(value) }
    mutating func encode(_ value: Float, forKey key: Key) throws { try sub(key).encodeDouble(Double(value)) }
    mutating func encode(_ value: Int, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: Int8, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: Int16, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: Int32, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: Int64, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt8, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt16, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt32, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt64, forKey key: Key) throws { sub(key).node.kind = .number(String(value)) }
    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws { try sub(key).encodeValue(value) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        sub(key).container(keyedBy: keyType)
    }
    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer { sub(key).unkeyedContainer() }
    mutating func superEncoder() -> any Encoder { encoder.child(encoder.node.child(forKey: "super"), JSONKey.superKey) }
    mutating func superEncoder(forKey key: Key) -> any Encoder { sub(key) }
}

struct UnkeyedEncoder: UnkeyedEncodingContainer {
    let encoder: JSONEncoderImpl
    var codingPath: [any CodingKey] { encoder.codingPath }
    var count: Int { encoder.node.children.count }

    func next() -> JSONEncoderImpl { encoder.child(encoder.node.appendChild(), JSONKey(index: count)) }

    mutating func encodeNil() throws { next().node.kind = .null }
    mutating func encode(_ value: Bool) throws { next().node.kind = .bool(value) }
    mutating func encode(_ value: String) throws { next().node.kind = .string(value) }
    mutating func encode(_ value: Double) throws { try next().encodeDouble(value) }
    mutating func encode(_ value: Float) throws { try next().encodeDouble(Double(value)) }
    mutating func encode(_ value: Int) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: Int8) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: Int16) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: Int32) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: Int64) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt8) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt16) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt32) throws { next().node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt64) throws { next().node.kind = .number(String(value)) }
    mutating func encode<T: Encodable>(_ value: T) throws { try next().encodeValue(value) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        next().container(keyedBy: keyType)
    }
    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { next().unkeyedContainer() }
    mutating func superEncoder() -> any Encoder { next() }
}

struct SingleEncoder: SingleValueEncodingContainer {
    let encoder: JSONEncoderImpl
    var codingPath: [any CodingKey] { encoder.codingPath }
    var node: EncodedNode { encoder.node }

    mutating func encodeNil() throws { node.kind = .null }
    mutating func encode(_ value: Bool) throws { node.kind = .bool(value) }
    mutating func encode(_ value: String) throws { node.kind = .string(value) }
    mutating func encode(_ value: Double) throws { try encoder.encodeDouble(value) }
    mutating func encode(_ value: Float) throws { try encoder.encodeDouble(Double(value)) }
    mutating func encode(_ value: Int) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: Int8) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: Int16) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: Int32) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: Int64) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt8) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt16) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt32) throws { node.kind = .number(String(value)) }
    mutating func encode(_ value: UInt64) throws { node.kind = .number(String(value)) }
    mutating func encode<T: Encodable>(_ value: T) throws { try encoder.encodeValue(value) }
}

// MARK: - Decoder

struct JSONDecoderImpl: Decoder {
    let value: JSON
    let codingPath: [any CodingKey]
    let options: JSONDecoder.DateDecodingStrategy
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(value: JSON, path: [any CodingKey], options: JSONDecoder.DateDecodingStrategy) {
        self.value = value; codingPath = path; self.options = options
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let o) = value else {
            if case .null = value {
                throw DecodingError.valueNotFound([String: JSON].self, .init(codingPath: codingPath,
                    debugDescription: "Cannot get a keyed container: found null at \(pathString(codingPath))."))
            }
            throw mismatch([String: JSON].self, "an object")
        }
        return KeyedDecodingContainer(KeyedDecoder<Key>(decoder: self, object: o))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .array(let a) = value else {
            if case .null = value {
                throw DecodingError.valueNotFound([JSON].self, .init(codingPath: codingPath,
                    debugDescription: "Cannot get an unkeyed container: found null at \(pathString(codingPath))."))
            }
            throw mismatch([JSON].self, "an array")
        }
        return UnkeyedDecoder(decoder: self, array: a)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { SingleDecoder(decoder: self) }

    func child(_ v: JSON, _ key: any CodingKey) -> JSONDecoderImpl {
        JSONDecoderImpl(value: v, path: codingPath + [key], options: options)
    }

    var kindName: String {
        switch value {
        case .null: return "null"
        case .bool: return "a bool"
        case .number: return "a number"
        case .string: return "a string"
        case .array: return "an array"
        case .object: return "an object"
        }
    }

    func mismatch(_ type: Any.Type, _ expected: String) -> DecodingError {
        if case .null = value {
            return DecodingError.valueNotFound(type, .init(codingPath: codingPath,
                debugDescription: "Expected \(expected) (\(type)) at \(pathString(codingPath)) but found null; make the property optional or give it a default."))
        }
        return DecodingError.typeMismatch(type, .init(codingPath: codingPath,
            debugDescription: "Expected \(expected) (\(type)) at \(pathString(codingPath)) but found \(kindName)."))
    }

    func corrupted(_ message: String) -> DecodingError {
        DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: message))
    }

    func bool() throws -> Bool {
        guard case .bool(let b) = value else { throw mismatch(Bool.self, "a bool") }
        return b
    }

    func string() throws -> String {
        guard case .string(let s) = value else { throw mismatch(String.self, "a string") }
        return s
    }

    func double() throws -> Double {
        guard case .number(let n) = value else { throw mismatch(Double.self, "a number") }
        return n
    }

    func float() throws -> Float {
        let d = try double()
        guard abs(d) <= Double(Float.greatestFiniteMagnitude) else {
            throw corrupted("Parsed JSON number <\(d)> at \(pathString(codingPath)) does not fit in Float.")
        }
        return Float(d)
    }

    func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        guard case .number(let n) = value else { throw mismatch(type, "a number") }
        guard n == n.rounded(.towardZero), let v = T(exactly: n) else {
            throw corrupted("Parsed JSON number <\(n)> at \(pathString(codingPath)) does not fit in \(type).")
        }
        return v
    }

    func decodeValue<T: Decodable>(_ type: T.Type) throws -> T {
        if type == Date.self {
            let date: Date
            switch options {
            case .deferredToDate: date = Date(timeIntervalSinceReferenceDate: try double())
            case .secondsSince1970: date = Date(timeIntervalSince1970: try double())
            case .millisecondsSince1970: date = Date(timeIntervalSince1970: try double() / 1000)
            case .iso8601:
                guard let d = ISO8601.date(from: try string()) else {
                    throw corrupted("Expected date string to be ISO8601-formatted at \(pathString(codingPath)).")
                }
                date = d
            }
            return date as! T
        }
        if type == Double.self { return try double() as! T }
        if type == String.self { return try string() as! T }
        if type == Bool.self { return try bool() as! T }
        if type == Int.self { return try integer(Int.self) as! T }
        return try T(from: self)
    }
}

struct KeyedDecoder<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let decoder: JSONDecoderImpl
    let object: [String: JSON]
    var codingPath: [any CodingKey] { decoder.codingPath }
    var allKeys: [Key] { object.keys.compactMap { Key(stringValue: $0) } }

    func contains(_ key: Key) -> Bool { object[key.stringValue] != nil }

    func sub(_ key: Key) throws -> JSONDecoderImpl {
        guard let v = object[key.stringValue] else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath,
                debugDescription: "No value for key \"\(key.stringValue)\" at \(pathString(codingPath)); use decodeIfPresent or a default for keys older files may lack."))
        }
        return decoder.child(v, key)
    }

    func decodeNil(forKey key: Key) throws -> Bool { try sub(key).value.isNull }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try sub(key).bool() }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try sub(key).string() }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try sub(key).double() }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try sub(key).float() }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try sub(key).integer(type) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try sub(key).integer(type) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try sub(key).integer(type) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try sub(key).integer(type) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try sub(key).integer(type) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try sub(key).integer(type) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try sub(key).integer(type) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try sub(key).integer(type) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try sub(key).integer(type) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try sub(key).integer(type) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try sub(key).decodeValue(type) }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        try sub(key).container(keyedBy: type)
    }
    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer { try sub(key).unkeyedContainer() }
    func superDecoder() throws -> any Decoder { decoder.child(object["super"] ?? .null, JSONKey.superKey) }
    func superDecoder(forKey key: Key) throws -> any Decoder { decoder.child(object[key.stringValue] ?? .null, key) }
}

struct UnkeyedDecoder: UnkeyedDecodingContainer {
    let decoder: JSONDecoderImpl
    let array: [JSON]
    var currentIndex = 0
    var codingPath: [any CodingKey] { decoder.codingPath }
    var count: Int? { array.count }
    var isAtEnd: Bool { currentIndex >= array.count }

    init(decoder: JSONDecoderImpl, array: [JSON]) { self.decoder = decoder; self.array = array }

    mutating func next(_ type: Any.Type) throws -> JSONDecoderImpl {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(type, .init(codingPath: codingPath + [JSONKey(index: currentIndex)],
                debugDescription: "Unkeyed container at \(pathString(codingPath)) is at its end (\(array.count) elements)."))
        }
        defer { currentIndex += 1 }
        return decoder.child(array[currentIndex], JSONKey(index: currentIndex))
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(JSON.self, .init(codingPath: codingPath + [JSONKey(index: currentIndex)],
                debugDescription: "Unkeyed container at \(pathString(codingPath)) is at its end."))
        }
        if array[currentIndex].isNull { currentIndex += 1; return true }
        return false
    }
    mutating func decode(_ type: Bool.Type) throws -> Bool { try next(type).bool() }
    mutating func decode(_ type: String.Type) throws -> String { try next(type).string() }
    mutating func decode(_ type: Double.Type) throws -> Double { try next(type).double() }
    mutating func decode(_ type: Float.Type) throws -> Float { try next(type).float() }
    mutating func decode(_ type: Int.Type) throws -> Int { try next(type).integer(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try next(type).integer(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try next(type).integer(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try next(type).integer(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try next(type).integer(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try next(type).integer(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try next(type).integer(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try next(type).integer(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try next(type).integer(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try next(type).integer(type) }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next(type).decodeValue(type) }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        try next(type).container(keyedBy: type)
    }
    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer { try next([JSON].self).unkeyedContainer() }
    mutating func superDecoder() throws -> any Decoder { try next(JSON.self) }
}

struct SingleDecoder: SingleValueDecodingContainer {
    let decoder: JSONDecoderImpl
    var codingPath: [any CodingKey] { decoder.codingPath }

    func decodeNil() -> Bool { decoder.value.isNull }
    func decode(_ type: Bool.Type) throws -> Bool { try decoder.bool() }
    func decode(_ type: String.Type) throws -> String { try decoder.string() }
    func decode(_ type: Double.Type) throws -> Double { try decoder.double() }
    func decode(_ type: Float.Type) throws -> Float { try decoder.float() }
    func decode(_ type: Int.Type) throws -> Int { try decoder.integer(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try decoder.integer(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try decoder.integer(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try decoder.integer(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try decoder.integer(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try decoder.integer(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try decoder.integer(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try decoder.integer(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try decoder.integer(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try decoder.integer(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decoder.decodeValue(type) }
}

// MARK: - Bytes as base64

/// Bytes that encode as a base64 string, as Foundation's `Data` does.
/// (A plain `[UInt8]` encodes as an array of numbers, also as in Foundation.)
public struct Base64Bytes: Hashable, Sendable, Codable {
    public var bytes: [UInt8]
    public init(_ bytes: [UInt8]) { self.bytes = bytes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let b = Base64.decode(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Encountered Data is not valid Base64.")
        }
        bytes = b
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Base64.encode(bytes))
    }
}

/// Standard base64 (RFC 4648 §4) with `=` padding.
public enum Base64 {
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)

    public static func encode(_ bytes: [UInt8]) -> String {
        var out: [UInt8] = []
        out.reserveCapacity((bytes.count + 2) / 3 * 4)
        var i = 0
        while i + 3 <= bytes.count {
            let v = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
            out += [alphabet[Int(v >> 18)], alphabet[Int(v >> 12 & 63)], alphabet[Int(v >> 6 & 63)], alphabet[Int(v & 63)]]
            i += 3
        }
        let rest = bytes.count - i
        if rest > 0 {
            let v = UInt32(bytes[i]) << 16 | (rest == 2 ? UInt32(bytes[i + 1]) << 8 : 0)
            out += [alphabet[Int(v >> 18)], alphabet[Int(v >> 12 & 63)], rest == 2 ? alphabet[Int(v >> 6 & 63)] : 0x3D, 0x3D]
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Strict, like Foundation's default: padded, no whitespace; nil when malformed.
    public static func decode(_ text: String) -> [UInt8]? {
        let s = Array(text.utf8)
        guard s.count % 4 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(s.count / 4 * 3)
        func value(_ c: UInt8) -> UInt32? {
            switch c {
            case 0x41...0x5A: return UInt32(c - 0x41)
            case 0x61...0x7A: return UInt32(c - 0x61 + 26)
            case 0x30...0x39: return UInt32(c - 0x30 + 52)
            case 0x2B: return 62
            case 0x2F: return 63
            default: return nil
            }
        }
        var i = 0
        while i < s.count {
            let last = i + 4 == s.count
            let pad = last ? (s[i + 3] == 0x3D ? (s[i + 2] == 0x3D ? 2 : 1) : 0) : 0
            var v: UInt32 = 0
            for k in 0..<4 {
                if k >= 4 - pad { v <<= 6; continue }
                guard let d = value(s[i + k]) else { return nil }
                v = v << 6 | d
            }
            out.append(UInt8(v >> 16))
            if pad < 2 { out.append(UInt8(v >> 8 & 255)) }
            if pad < 1 { out.append(UInt8(v & 255)) }
            i += 4
        }
        return out
    }
}
