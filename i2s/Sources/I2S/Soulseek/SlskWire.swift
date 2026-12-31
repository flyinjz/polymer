// The Soulseek wire format. Numbers are little-endian; a string is its length, then its bytes. A message is
//   server, peer:            u32 length, u32 code, payload
//   first on a peer socket:  u32 length, u8 code,  payload   (also every message of the search network)
// and a file connection carries bare values: the sender's u32 token, the receiver's u64 offset, the file.
import Polymer

enum SlskError: Error, Equatable { case short, malformed(String) }

struct SlskWriter {
    private(set) var bytes: [UInt8] = []

    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }
    mutating func u32(_ v: UInt32) { for k in 0..<4 { bytes.append(UInt8(truncatingIfNeeded: v >> (8 * UInt32(k)))) } }
    mutating func u32(_ v: Int) { u32(UInt32(clamping: v)) }
    mutating func u64(_ v: UInt64) { for k in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: v >> (8 * UInt64(k)))) } }
    mutating func raw(_ b: some Collection<UInt8>) { bytes.append(contentsOf: b) }
    mutating func string(_ s: String) { u32(s.utf8.count); raw(Array(s.utf8)) }
    mutating func path(_ p: SlskPath) { let b = p.wire; u32(b.count); raw(b) }

    static func message(_ code: UInt32, _ build: (inout SlskWriter) -> Void = { _ in }) -> [UInt8] {
        var w = SlskWriter()
        w.u32(0); w.u32(code)
        build(&w)
        return w.framed
    }

    static func small(_ code: UInt8, _ build: (inout SlskWriter) -> Void = { _ in }) -> [UInt8] {
        var w = SlskWriter()
        w.u32(0); w.u8(code)
        build(&w)
        return w.framed
    }

    /// The bytes with the length written over the first four.
    private var framed: [UInt8] {
        var out = bytes
        let n = UInt32(out.count - 4)
        for k in 0..<4 { out[k] = UInt8(truncatingIfNeeded: n >> (8 * UInt32(k))) }
        return out
    }
}

/// A file's or folder's name on somebody's computer, parts split by "\". Old programs send Latin-1; the same
/// bytes have to go back, or they don't know the file.
struct SlskPath: Hashable, Codable, Sendable {
    var text: String
    var latin1 = false

    init(_ text: String, latin1: Bool = false) { self.text = text; self.latin1 = latin1 }

    var wire: [UInt8] { latin1 ? text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) } : Array(text.utf8) }
    /// The last part, fit to be shown.
    var name: String { Self.plain(text.utf8.lastIndex(of: 0x5C).map { text[text.index(after: $0)...] } ?? text[...]) }
    var folder: String { text.utf8.lastIndex(of: 0x5C).map { String(text[..<$0]) } ?? "" }

    /// Without what could disguise a name or upset a line: control characters, marks that turn or hide text.
    static func plain(_ s: some StringProtocol) -> String {
        if s.utf8.allSatisfy({ (32..<127).contains($0) }) { return String(s) }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars where !isHidden(u) { out.append(u) }
        return String(out)
    }
    static func isHidden(_ u: Unicode.Scalar) -> Bool {
        switch u.value { case 0..<32, 127...159, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x2069, 0xFEFF: true; default: false }
    }
}

struct SlskReader {
    private let bytes: [UInt8]
    private var at: Int

    init(_ bytes: [UInt8], from: Int = 0) { self.bytes = bytes; at = from }

    var left: Int { bytes.count - at }

    private mutating func take(_ n: Int) throws(SlskError) -> ArraySlice<UInt8> {
        guard n >= 0, n <= left else { throw .short }
        defer { at += n }
        return bytes[at..<at + n]
    }

    mutating func u8() throws(SlskError) -> UInt8 { try take(1).first! }
    mutating func bool() throws(SlskError) -> Bool { try u8() != 0 }
    mutating func u32() throws(SlskError) -> UInt32 { try take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func u64() throws(SlskError) -> UInt64 { try take(8).reversed().reduce(0) { $0 << 8 | UInt64($1) } }
    mutating func int() throws(SlskError) -> Int { Int(try u32()) }
    mutating func string() throws(SlskError) -> String { try path().text }
    mutating func path() throws(SlskError) -> SlskPath {
        let b = try take(try int())
        if let s = String(validating: b, as: UTF8.self) { return SlskPath(s) }
        var s = ""
        for x in b { s.unicodeScalars.append(Unicode.Scalar(x)) }
        return SlskPath(s, latin1: true)
    }
    /// The first number of an address is the high byte.
    mutating func address() throws(SlskError) -> String {
        let v = try u32()
        return "\(v >> 24).\(v >> 16 & 255).\(v >> 8 & 255).\(v & 255)"
    }
    mutating func rest() -> [UInt8] { defer { at = bytes.count }; return Array(bytes[at...]) }
}

/// Reads whole messages, or an exact number of bytes, from a socket, on whichever actor asks.
struct SlskStream {
    let socket: any Socket
    private var buffer: [UInt8] = []
    private var start = 0

    init(_ socket: any Socket) { self.socket = socket }

    /// The next message without its length; nil when the other side has finished. `allow` says from a message's code how long it
    /// may be, before any of it is kept. `onPart` hears how a long one gets on.
    nonisolated(nonsending) mutating func message(limit: Int = 64 << 20, allow: ((_ code: UInt32) -> Int)? = nil, onPart: ((_ code: UInt32, _ have: Int, _ of: Int) -> Void)? = nil) async throws -> [UInt8]? {
        guard try await fill(4, orEnd: true) else { return nil }
        let n = (0..<4).reversed().reduce(0) { $0 << 8 | Int(buffer[start + $1]) }
        guard n > 0, n <= limit else { throw SlskError.malformed("a message of \(n) bytes") }
        if let allow, n >= 4 {
            _ = try await fill(8)
            let code = (4..<8).reversed().reduce(0) { $0 << 8 | UInt32(buffer[start + $1]) }
            guard n <= allow(code) else { throw SlskError.malformed("\(n) bytes for message \(code)") }
        }
        while buffer.count - start < 4 + n {
            if let onPart, n > 64 << 10, buffer.count - start >= 8 {
                onPart((4..<8).reversed().reduce(0) { $0 << 8 | UInt32(buffer[start + $1]) }, buffer.count - start - 4, n)
            }
            _ = try await fill(min(4 + n, buffer.count - start + 1))
        }
        start += 4
        return take(n)
    }

    nonisolated(nonsending) mutating func exactly(_ n: Int) async throws -> [UInt8] {
        _ = try await fill(n)
        return take(n)
    }

    /// Whatever comes next, at most `n` bytes; empty at the end.
    nonisolated(nonsending) mutating func some(_ n: Int) async throws -> [UInt8] {
        buffer.count > start ? take(min(n, buffer.count - start)) : try await socket.receive(atMost: n)
    }

    private mutating func take(_ n: Int) -> [UInt8] {
        defer {
            start += n
            if start == buffer.count { buffer.removeAll(keepingCapacity: buffer.capacity < 1 << 20); start = 0 }
        }
        return Array(buffer[start..<start + n])
    }

    nonisolated(nonsending) private mutating func fill(_ n: Int, orEnd: Bool = false) async throws -> Bool {
        while buffer.count - start < n {
            if start > 256 << 10 { buffer.removeFirst(start); start = 0 }
            let more = try await socket.receive(atMost: 256 << 10)
            if more.isEmpty {
                if orEnd, buffer.count == start { return false }
                throw SocketError.closed
            }
            buffer.append(contentsOf: more)
        }
        return true
    }
}

// MARK: - Files

/// A file somebody shares.
struct SlskFile: Hashable, Codable, Sendable {
    var path: SlskPath
    var size: UInt64
    var bitrate: Int?
    var seconds: Int?
    var variable = false
    var sampleRate: Int?
    var bitDepth: Int?

    var name: String { path.name }
    /// The extension, lowercase.
    var kind: String { name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? "" }

    init(path: SlskPath, size: UInt64, bitrate: Int? = nil, seconds: Int? = nil, variable: Bool = false, sampleRate: Int? = nil, bitDepth: Int? = nil) {
        self.path = path; self.size = size; self.bitrate = bitrate; self.seconds = seconds
        self.variable = variable; self.sampleRate = sampleRate; self.bitDepth = bitDepth
    }

    /// `folder`: file lists name files without it.
    init(_ r: inout SlskReader, in folder: SlskPath? = nil) throws(SlskError) {
        _ = try r.u8()
        var p = try r.path()
        guard p.text.utf8.count <= 4096 else { throw .malformed("a name of \(p.text.utf8.count) bytes") }
        if let folder { p = SlskPath(folder.text + "\\" + p.text, latin1: folder.latin1 || p.latin1) }
        self.init(path: p, size: try r.u64())
        _ = try r.string()                       // the extension, often left empty
        let n = try r.int()
        guard n <= 64 else { throw .malformed("\(n) attributes") }
        for _ in 0..<n {
            let code = try r.u32(), v = try r.int()
            switch code {
            case 0: bitrate = v
            case 1: seconds = v
            case 2: variable = v != 0
            case 4: sampleRate = v
            case 5: bitDepth = v
            default: break
            }
        }
    }

    func write(_ w: inout SlskWriter, short: Bool = false) {
        w.u8(1)
        if short { w.path(SlskPath(name, latin1: path.latin1)) } else { w.path(path) }
        w.u64(size)
        w.string(kind)
        let all: [(UInt32, Int?)] = [(0, bitrate), (1, seconds), (2, bitrate == nil ? nil : variable ? 1 : 0), (4, sampleRate), (5, bitDepth)]
        let attributes = all.compactMap { a in a.1.map { (a.0, $0) } }
        w.u32(attributes.count)
        for (code, value) in attributes { w.u32(code); w.u32(value) }
    }
}

struct SlskFolder: Equatable, Sendable {
    var path: SlskPath
    var files: [SlskFile]

    static func readAll(_ r: inout SlskReader) throws(SlskError) -> [SlskFolder] {
        var out: [SlskFolder] = [], count = 0
        for _ in 0..<(try r.int()) {
            let path = try r.path()
            var files: [SlskFile] = []
            guard path.text.utf8.count <= 4096, count <= 1_000_000 else { throw .malformed("a list past any real one") }
            for _ in 0..<(try r.int()) { files.append(try SlskFile(&r, in: path)) }
            count += files.count + 1
            out.append(SlskFolder(path: path, files: files))
        }
        return out
    }

    static func write(_ folders: [SlskFolder], _ w: inout SlskWriter) {
        w.u32(folders.count)
        for f in folders {
            w.path(f.path)
            w.u32(f.files.count)
            for file in f.files { file.write(&w, short: true) }
        }
    }
}

/// One person's answer to a search.
struct SlskReply: Equatable, Sendable {
    var user: String
    var token: UInt32
    var files: [SlskFile]
    var free: Bool
    /// Bytes a second, as they last measured it.
    var speed: Int
    var queue: Int
}

// MARK: - Messages

/// What a message says once unpacked. Lists come compressed; a small message can't unpack to more than `limit`.
enum SlskIn {
    static let limit = 128 << 20

    static func reply(_ packed: [UInt8]) throws -> SlskReply {
        var r = SlskReader(try Zlib.decompress(packed, limit: 16 << 20))
        let user = try r.string(), token = try r.u32()
        var files: [SlskFile] = []
        for _ in 0..<(try r.int()) { files.append(try SlskFile(&r)) }
        return SlskReply(user: user, token: token, files: files, free: try r.bool(), speed: try r.int(), queue: try r.int())
    }

    static func shares(_ packed: [UInt8]) throws -> [SlskFolder] {
        var r = SlskReader(try Zlib.decompress(packed, limit: limit))
        return try SlskFolder.readAll(&r)
    }

    static func folder(_ packed: [UInt8]) throws -> (folder: String, contents: [SlskFolder]) {
        var r = SlskReader(try Zlib.decompress(packed, limit: 16 << 20))
        _ = try r.u32()
        return (try r.string(), try SlskFolder.readAll(&r))
    }
}

enum SlskServer {
    static let login: UInt32 = 1, setWaitPort: UInt32 = 2, getPeerAddress: UInt32 = 3, watchUser: UInt32 = 5, unwatchUser: UInt32 = 6, userStatus: UInt32 = 7
    static let connectToPeer: UInt32 = 18, fileSearch: UInt32 = 26, setStatus: UInt32 = 28, ping: UInt32 = 32, sharedCounts: UInt32 = 35
    static let relogged: UInt32 = 41, userSearch: UInt32 = 42, haveNoParent: UInt32 = 71, embedded: UInt32 = 93, acceptChildren: UInt32 = 100
    static let possibleParents: UInt32 = 102, branchLevel: UInt32 = 126, branchRoot: UInt32 = 127, excludedPhrases: UInt32 = 160, uploadSpeed: UInt32 = 121, cantConnect: UInt32 = 1001

    static func login(_ user: String, _ password: String) -> [UInt8] {
        SlskWriter.message(login) { w in
            w.string(user); w.string(password); w.u32(160)
            w.string(MD5.hex(Array((user + password).utf8))); w.u32(3)
        }
    }
    static func number(_ code: UInt32, _ v: Int) -> [UInt8] { SlskWriter.message(code) { $0.u32(v) } }
    static func flag(_ code: UInt32, _ v: Bool) -> [UInt8] { SlskWriter.message(code) { $0.bool(v) } }
    static func text(_ code: UInt32, _ s: String) -> [UInt8] { SlskWriter.message(code) { $0.string(s) } }
    static func counts(folders: Int, files: Int) -> [UInt8] { SlskWriter.message(sharedCounts) { $0.u32(folders); $0.u32(files) } }
    static func search(_ query: String, token: UInt32) -> [UInt8] { SlskWriter.message(fileSearch) { $0.u32(token); $0.string(query) } }
    static func reach(_ user: String, _ type: String, token: UInt32) -> [UInt8] {
        SlskWriter.message(connectToPeer) { $0.u32(token); $0.string(user); $0.string(type) }
    }
    static func cantReach(_ user: String, token: UInt32) -> [UInt8] { SlskWriter.message(cantConnect) { $0.u32(token); $0.string(user) } }
}

enum SlskPeer {
    static let pierce: UInt8 = 0, hello: UInt8 = 1
    static let sharesRequest: UInt32 = 4, shares: UInt32 = 5, reply: UInt32 = 9, infoRequest: UInt32 = 15, info: UInt32 = 16
    static let folderRequest: UInt32 = 36, folder: UInt32 = 37, transferRequest: UInt32 = 40, transferResponse: UInt32 = 41
    static let queueUpload: UInt32 = 43, place: UInt32 = 44, uploadFailed: UInt32 = 46, uploadDenied: UInt32 = 50, placeRequest: UInt32 = 51

    static func hello(_ me: String, _ type: String) -> [UInt8] { SlskWriter.small(hello) { $0.string(me); $0.string(type); $0.u32(0) } }
    static func pierce(_ token: UInt32) -> [UInt8] { SlskWriter.small(pierce) { $0.u32(token) } }
    static func file(_ code: UInt32, _ p: SlskPath) -> [UInt8] { SlskWriter.message(code) { $0.path(p) } }
    static func denied(_ p: SlskPath, _ reason: String) -> [UInt8] { SlskWriter.message(uploadDenied) { $0.path(p); $0.string(reason) } }
    static func place(_ p: SlskPath, _ n: Int) -> [UInt8] { SlskWriter.message(place) { $0.path(p); $0.u32(n) } }
    static func offer(_ p: SlskPath, size: UInt64, token: UInt32) -> [UInt8] {
        SlskWriter.message(transferRequest) { $0.u32(1); $0.u32(token); $0.path(p); $0.u64(size) }
    }
    static func answer(token: UInt32, refused: String? = nil) -> [UInt8] {
        SlskWriter.message(transferResponse) { $0.u32(token); $0.bool(refused == nil); if let refused { $0.string(refused) } }
    }
    static func folder(_ path: SlskPath, token: UInt32) -> [UInt8] { SlskWriter.message(folderRequest) { $0.u32(token); $0.path(path) } }
    static func info(slots: Int, queue: Int, free: Bool) -> [UInt8] {
        SlskWriter.message(info) { $0.string(""); $0.bool(false); $0.u32(slots); $0.u32(queue); $0.bool(free) }
    }
    static func reply(_ reply: SlskReply) -> [UInt8] {
        var w = SlskWriter()
        w.string(reply.user); w.u32(reply.token); w.u32(reply.files.count)
        for f in reply.files { f.write(&w) }
        w.bool(reply.free); w.u32(reply.speed); w.u32(reply.queue); w.u32(0); w.u32(0)
        return SlskWriter.message(SlskPeer.reply) { $0.raw(Zlib.compress(w.bytes)) }
    }
    static func shares(_ folders: [SlskFolder]) -> [UInt8] {
        var w = SlskWriter()
        SlskFolder.write(folders, &w)
        w.u32(0); w.u32(0)
        return SlskWriter.message(shares) { $0.raw(Zlib.compress(w.bytes)) }
    }
    static func folder(_ path: SlskPath, token: UInt32, _ contents: [SlskFolder]) -> [UInt8] {
        var w = SlskWriter()
        w.u32(token); w.path(path)
        SlskFolder.write(contents, &w)
        return SlskWriter.message(folder) { $0.raw(Zlib.compress(w.bytes)) }
    }
}

/// MD5, which the sign-in message asks for (it protects nothing).
enum MD5 {
    static func hex(_ message: [UInt8]) -> String {
        let turns: [[UInt32]] = [[7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]]
        let k = (0..<64).map { UInt32(abs(Math.sin(Double($0 + 1))) * 4_294_967_296) }
        var h: (UInt32, UInt32, UInt32, UInt32) = (0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476)
        var m = message + [0x80]
        while m.count % 64 != 56 { m.append(0) }
        for i in 0..<8 { m.append(UInt8(truncatingIfNeeded: (UInt64(message.count) * 8) >> (8 * UInt64(i)))) }
        for block in stride(from: 0, to: m.count, by: 64) {
            let w = (0..<16).map { i in (0..<4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32(m[block + i * 4 + $1]) } }
            var (a, b, c, d) = h
            for i in 0..<64 {
                let f: UInt32, g: Int
                switch i / 16 {
                case 0: f = b & c | ~b & d; g = i
                case 1: f = d & b | ~d & c; g = (5 * i + 1) % 16
                case 2: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = 7 * i % 16
                }
                let x = f &+ a &+ k[i] &+ w[g], s = turns[i / 16][i % 4]
                (a, d, c, b) = (d, c, b, b &+ (x << s | x >> (32 - s)))
            }
            h = (h.0 &+ a, h.1 &+ b, h.2 &+ c, h.3 &+ d)
        }
        return [h.0, h.1, h.2, h.3].map { v in (0..<4).map { Format.hex(UInt64(v >> (8 * UInt32($0)) & 255), width: 2).lowercased() }.joined() }.joined()
    }
}
