// JPEG decoder, our own: baseline, extended sequential and progressive Huffman JPEG,
// 8-bit samples, 1/3/4 components. Deterministic to the bit on every OS (integer
// arithmetic only: libjpeg's "islow" IDCT, fixed-point colour conversion, an exact
// integer chroma filter). ICC profiles are ignored and sRGB is assumed. See
// ARCHITECTURE "Images" for the arithmetic and DECISIONS for why.
import PolymerBase

public enum JPEG {
    /// Decodes a JPEG file to 8-bit RGBA (opaque), with its EXIF orientation applied.
    public static func decode(_ data: [UInt8]) throws(ImageError) -> Bitmap {
        var result: Result<Bitmap, ImageError> = .failure(ImageError("JPEG: not decoded"))
        data.withUnsafeBufferPointer { buf in
            var d = JPEGDecoder(data: buf)
            do throws(ImageError) { result = .success(try d.decode()) } catch { result = .failure(error) }
        }
        return try result.get()
    }

    /// True when the bytes start like a JPEG file (start-of-image marker, then a marker).
    public static func sniff(_ d: [UInt8]) -> Bool { d.count >= 3 && d[0] == 0xFF && d[1] == 0xD8 && d[2] == 0xFF }

    /// Zigzag position to natural (row-major) position in an 8x8 block.
    static let natural: [Int] = [
        0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21,
        28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61,
        54, 47, 55, 62, 63,
    ]

    // YCbCr to RGB, libjpeg's fixed point (16 fractional bits, round half up).
    static let crR: [Int] = (0..<256).map { (91881 * ($0 - 128) + 32768) >> 16 }
    static let cbB: [Int] = (0..<256).map { (116130 * ($0 - 128) + 32768) >> 16 }
    static let crG: [Int] = (0..<256).map { -46802 * ($0 - 128) }
    static let cbG: [Int] = (0..<256).map { -22554 * ($0 - 128) + 32768 }

    /// libjpeg's accurate integer IDCT (jidctint.c "islow": 13-bit constants, 2 extra bits
    /// between passes), dequantizing on the way in. Bit-identical everywhere.
    static func idct(_ coef: UnsafePointer<Int16>, _ q: UnsafePointer<UInt16>, _ out: UnsafeMutablePointer<UInt8>,
                     _ stride: Int, _ ws: UnsafeMutablePointer<Int>) {
        // Pass 1: columns into the workspace.
        var col = 0
        while col < 8 {
            let c = coef + col, qq = q + col, w = ws + col
            if c[8] == 0 && c[16] == 0 && c[24] == 0 && c[32] == 0 && c[40] == 0 && c[48] == 0 && c[56] == 0 {
                let dc = (Int(c[0]) &* Int(qq[0])) &<< 2
                var r = 0
                while r < 64 { w[r] = dc; r += 8 }
                col += 1; continue
            }
            var z2 = Int(c[16]) &* Int(qq[16]), z3 = Int(c[48]) &* Int(qq[48])
            var z1 = (z2 &+ z3) &* 4433
            var tmp2 = z1 &+ z3 &* -15137
            var tmp3 = z1 &+ z2 &* 6270
            z2 = Int(c[0]) &* Int(qq[0]); z3 = Int(c[32]) &* Int(qq[32])
            var tmp0 = (z2 &+ z3) &<< 13
            var tmp1 = (z2 &- z3) &<< 13
            let tmp10 = tmp0 &+ tmp3, tmp13 = tmp0 &- tmp3, tmp11 = tmp1 &+ tmp2, tmp12 = tmp1 &- tmp2
            tmp0 = Int(c[56]) &* Int(qq[56]); tmp1 = Int(c[40]) &* Int(qq[40])
            tmp2 = Int(c[24]) &* Int(qq[24]); tmp3 = Int(c[8]) &* Int(qq[8])
            z1 = tmp0 &+ tmp3; z2 = tmp1 &+ tmp2; z3 = tmp0 &+ tmp2
            var z4 = tmp1 &+ tmp3
            let z5 = (z3 &+ z4) &* 9633
            tmp0 = tmp0 &* 2446; tmp1 = tmp1 &* 16819; tmp2 = tmp2 &* 25172; tmp3 = tmp3 &* 12299
            z1 = z1 &* -7373; z2 = z2 &* -20995; z3 = z3 &* -16069; z4 = z4 &* -3196
            z3 = z3 &+ z5; z4 = z4 &+ z5
            tmp0 = tmp0 &+ z1 &+ z3; tmp1 = tmp1 &+ z2 &+ z4; tmp2 = tmp2 &+ z2 &+ z3; tmp3 = tmp3 &+ z1 &+ z4
            let h = 1 << 10
            w[0] = (tmp10 &+ tmp3 &+ h) >> 11; w[56] = (tmp10 &- tmp3 &+ h) >> 11
            w[8] = (tmp11 &+ tmp2 &+ h) >> 11; w[48] = (tmp11 &- tmp2 &+ h) >> 11
            w[16] = (tmp12 &+ tmp1 &+ h) >> 11; w[40] = (tmp12 &- tmp1 &+ h) >> 11
            w[24] = (tmp13 &+ tmp0 &+ h) >> 11; w[32] = (tmp13 &- tmp0 &+ h) >> 11
            col += 1
        }
        // Pass 2: rows to samples, +128 and clamped.
        @inline(__always) func clamp(_ v: Int) -> UInt8 { UInt8(truncatingIfNeeded: v < 0 ? 0 : (v > 255 ? 255 : v)) }
        var row = 0
        while row < 8 {
            let w = ws + row * 8, o = out + row * stride
            var z2 = w[2], z3 = w[6]
            var z1 = (z2 &+ z3) &* 4433
            var tmp2 = z1 &+ z3 &* -15137
            var tmp3 = z1 &+ z2 &* 6270
            var tmp0 = (w[0] &+ w[4]) &<< 13
            var tmp1 = (w[0] &- w[4]) &<< 13
            let tmp10 = tmp0 &+ tmp3, tmp13 = tmp0 &- tmp3, tmp11 = tmp1 &+ tmp2, tmp12 = tmp1 &- tmp2
            tmp0 = w[7]; tmp1 = w[5]; tmp2 = w[3]; tmp3 = w[1]
            z1 = tmp0 &+ tmp3; z2 = tmp1 &+ tmp2; z3 = tmp0 &+ tmp2
            var z4 = tmp1 &+ tmp3
            let z5 = (z3 &+ z4) &* 9633
            tmp0 = tmp0 &* 2446; tmp1 = tmp1 &* 16819; tmp2 = tmp2 &* 25172; tmp3 = tmp3 &* 12299
            z1 = z1 &* -7373; z2 = z2 &* -20995; z3 = z3 &* -16069; z4 = z4 &* -3196
            z3 = z3 &+ z5; z4 = z4 &+ z5
            tmp0 = tmp0 &+ z1 &+ z3; tmp1 = tmp1 &+ z2 &+ z4; tmp2 = tmp2 &+ z2 &+ z3; tmp3 = tmp3 &+ z1 &+ z4
            let h = (1 << 17) + (128 << 18)
            o[0] = clamp((tmp10 &+ tmp3 &+ h) >> 18); o[7] = clamp((tmp10 &- tmp3 &+ h) >> 18)
            o[1] = clamp((tmp11 &+ tmp2 &+ h) >> 18); o[6] = clamp((tmp11 &- tmp2 &+ h) >> 18)
            o[2] = clamp((tmp12 &+ tmp1 &+ h) >> 18); o[5] = clamp((tmp12 &- tmp1 &+ h) >> 18)
            o[3] = clamp((tmp13 &+ tmp0 &+ h) >> 18); o[4] = clamp((tmp13 &- tmp0 &+ h) >> 18)
            row += 1
        }
    }
}

struct JPEGComponent {
    var id: Int, h: Int, v: Int, tq: Int
    var width = 0, height = 0          // samples actually covering the image
    var blocksW = 0, blocksH = 0       // blocks allocated (whole MCUs)
    var usedBW = 0, usedBH = 0         // blocks covering width x height
    var coefOffset = 0, planeOffset = 0
    var dcTable = 0, acTable = 0
    var scanned = false
    var coefBits = [Int](repeating: -1, count: 64)  // progressive: lowest bit decoded so far, -1 = none
}

struct JPEGDecoder {
    let data: UnsafeBufferPointer<UInt8>
    var pos = 0
    // Bit reader: `bits` holds `count` valid bits at the top. Past a marker it feeds zero
    // bytes and counts them in `padBits`; using any of those means the data ended early.
    var bits: UInt64 = 0, count = 0, padBits = 0, atMarker = false
    // Huffman tables 0-3 DC, 4-7 AC: a 9-bit lookup ((length << 8) | symbol, 0 = longer code)
    // and the canonical maxcode/valoff for codes of 10 to 16 bits.
    var lookup = [UInt16](repeating: 0, count: 8 * 512)
    var maxcode = [Int](repeating: -1, count: 8 * 18)
    var valoff = [Int](repeating: 0, count: 8 * 18)
    var symbols = [UInt8](repeating: 0, count: 8 * 256)
    var tableDefined = [Bool](repeating: false, count: 8)
    var quant = [UInt16](repeating: 0, count: 4 * 64)
    var quantDefined = [Bool](repeating: false, count: 4)
    var restartInterval = 0
    var adobeTransform = -1, jfif = false, orientation = 1
    var progressive = false, frameSeen = false
    var width = 0, height = 0, hmax = 1, vmax = 1, mcusX = 0, mcusY = 0
    var comps: [JPEGComponent] = []
    var coefs: [Int16] = []
    var planes: [UInt8] = []
    var preds = [Int](repeating: 0, count: 4)
    var eobrun = 0, scanCount = 0

    init(data: UnsafeBufferPointer<UInt8>) { self.data = data }

    static func fail(_ s: String) -> ImageError { ImageError("JPEG: " + s) }

    mutating func decode() throws(ImageError) -> Bitmap {
        guard data.count >= 4, data[0] == 0xFF, data[1] == 0xD8 else { throw Self.fail("not a JPEG file (no start-of-image marker)") }
        pos = 2
        var sawEnd = false
        markers: while let m = nextMarker() {
            switch m {
            case 0xC0, 0xC1, 0xC2: try readFrame(progressive: m == 0xC2)
            case 0xC4: try readHuffmanTables()
            case 0xDB: try readQuantTables()
            case 0xDD:
                let (s, e) = try segment("restart interval")
                guard e - s == 2 else { throw Self.fail("restart interval segment has the wrong length") }
                restartInterval = Int(data[s]) << 8 | Int(data[s + 1])
            case 0xDA: try readScan()
            case 0xD9: sawEnd = true; break markers
            case 0xE0:
                let (s, e) = try segment("JFIF")
                if e - s >= 5 && data[s] == 0x4A && data[s + 1] == 0x46 && data[s + 2] == 0x49 && data[s + 3] == 0x46 && data[s + 4] == 0 { jfif = true }
            case 0xE1:
                let (s, e) = try segment("EXIF")
                orientation = Self.exifOrientation(data, s, e) ?? orientation
            case 0xEE:
                let (s, e) = try segment("Adobe")
                if e - s >= 12 && data[s] == 0x41 && data[s + 1] == 0x64 && data[s + 2] == 0x6F && data[s + 3] == 0x62 && data[s + 4] == 0x65 {
                    adobeTransform = Int(data[s + 11])
                }
            case 0xD0...0xD7, 0x01: continue
            case 0xD8: throw Self.fail("a second start-of-image marker inside the file")
            case 0xC3, 0xC7, 0xCB, 0xCF: throw Self.fail("lossless JPEG is not supported")
            case 0xC5, 0xC6, 0xCD, 0xCE: throw Self.fail("hierarchical JPEG is not supported")
            case 0xC9, 0xCA: throw Self.fail("arithmetic-coded JPEG is not supported (only Huffman)")
            default:
                let hex: [Character] = ["0","1","2","3","4","5","6","7","8","9","a","b","c","d","e","f"]
                let tag = String([hex[Int(m >> 4)], hex[Int(m & 0xF)]])
                _ = try segment("marker 0x\(tag)")
            }
        }
        guard frameSeen else { throw Self.fail("no frame header (SOF marker) before the end of the file") }
        var missing: Int? = nil
        for (i, c) in comps.enumerated() where !c.scanned { missing = i; break }
        if let i = missing {
            throw Self.fail(sawEnd ? "component \(i + 1) has no image data" : "file ends before the image data does (truncated)")
        }
        if progressive {
            if !sawEnd && comps.contains(where: { $0.coefBits.contains { $0 != 0 } }) {
                throw Self.fail("file ends after \(scanCount) progressive scans, before the image is complete (truncated)")
            }
            try idctAll()
        }
        let image = try convert()
        return orientation == 1 ? image : image.oriented(exif: orientation)
    }

    // MARK: markers and segments

    /// The next marker byte, skipping fill bytes and stray data; nil at the end of the data.
    mutating func nextMarker() -> UInt8? {
        while true {
            while pos < data.count && data[pos] != 0xFF { pos += 1 }
            while pos < data.count && data[pos] == 0xFF { pos += 1 }
            guard pos < data.count else { return nil }
            let m = data[pos]
            pos += 1
            if m != 0 { return m }
        }
    }

    /// Body range of the segment at `pos` (after its marker); moves `pos` past it.
    mutating func segment(_ what: String) throws(ImageError) -> (Int, Int) {
        guard pos + 2 <= data.count else { throw Self.fail("file ends inside the \(what) segment (truncated)") }
        let len = Int(data[pos]) << 8 | Int(data[pos + 1])
        guard len >= 2 else { throw Self.fail("\(what) segment has an invalid length \(len)") }
        guard pos + len <= data.count else { throw Self.fail("file ends inside the \(what) segment (truncated)") }
        let s = pos + 2
        pos += len
        return (s, pos)
    }

    static func exifOrientation(_ d: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) -> Int? {
        guard e - s >= 14, d[s] == 0x45, d[s + 1] == 0x78, d[s + 2] == 0x69, d[s + 3] == 0x66, d[s + 4] == 0, d[s + 5] == 0 else { return nil }
        let t = s + 6, n = e - t
        let little: Bool
        if d[t] == 0x49 && d[t + 1] == 0x49 { little = true } else if d[t] == 0x4D && d[t + 1] == 0x4D { little = false } else { return nil }
        func u16(_ o: Int) -> Int? { o >= 0 && o + 2 <= n ? (little ? Int(d[t + o]) | Int(d[t + o + 1]) << 8 : Int(d[t + o]) << 8 | Int(d[t + o + 1])) : nil }
        func u32(_ o: Int) -> Int? {
            guard let a = u16(o), let b = u16(o + 2) else { return nil }
            return little ? a | b << 16 : a << 16 | b
        }
        guard let ifd = u32(4), let entries = u16(ifd) else { return nil }
        var i = 0
        while i < entries {
            let o = ifd + 2 + i * 12
            guard let tag = u16(o) else { return nil }
            if tag == 0x0112 {
                guard let type = u16(o + 2), type == 3, let v = u16(o + 8), (1...8).contains(v) else { return nil }
                return v
            }
            i += 1
        }
        return nil
    }

    mutating func readFrame(progressive p: Bool) throws(ImageError) {
        guard !frameSeen else { throw Self.fail("more than one frame header (SOF marker)") }
        let (s, e) = try segment("frame header")
        guard e - s >= 6 else { throw Self.fail("frame header is too short") }
        let precision = Int(data[s])
        height = Int(data[s + 1]) << 8 | Int(data[s + 2])
        width = Int(data[s + 3]) << 8 | Int(data[s + 4])
        let nc = Int(data[s + 5])
        guard precision == 8 else { throw Self.fail("\(precision)-bit samples are not supported (only 8-bit)") }
        guard height > 0 else { throw Self.fail("image height is 0 (set later by a DNL marker, which is not supported)") }
        guard width > 0 else { throw Self.fail("image width is 0") }
        try ImageLimits.check(width: width, height: height, "JPEG")
        guard nc == 1 || nc == 3 || nc == 4 else { throw Self.fail("\(nc) colour components are not supported (1, 3 or 4)") }
        guard e - s == 6 + nc * 3 else { throw Self.fail("frame header length does not match its \(nc) components") }
        for i in 0..<nc {
            let o = s + 6 + i * 3
            let id = Int(data[o]), h = Int(data[o + 1]) >> 4, v = Int(data[o + 1]) & 15, tq = Int(data[o + 2])
            guard (1...4).contains(h), (1...4).contains(v) else { throw Self.fail("component \(i + 1) has sampling factors \(h)x\(v) (allowed 1 to 4)") }
            guard tq < 4 else { throw Self.fail("component \(i + 1) names quantization table \(tq) (allowed 0 to 3)") }
            guard !comps.contains(where: { $0.id == id }) else { throw Self.fail("two components share the id \(id)") }
            comps.append(JPEGComponent(id: id, h: h, v: v, tq: tq))
        }
        hmax = comps.map(\.h).max()!; vmax = comps.map(\.v).max()!
        for c in comps where hmax % c.h != 0 || vmax % c.v != 0 {
            throw Self.fail("sampling factors \(comps.map { "\($0.h)x\($0.v)" }) are not supported (each must divide the largest)")
        }
        mcusX = (width + 8 * hmax - 1) / (8 * hmax); mcusY = (height + 8 * vmax - 1) / (8 * vmax)
        var coefTotal = 0, planeTotal = 0
        for i in comps.indices {
            var c = comps[i]
            c.width = (width * c.h + hmax - 1) / hmax; c.height = (height * c.v + vmax - 1) / vmax
            c.usedBW = (c.width + 7) / 8; c.usedBH = (c.height + 7) / 8
            c.blocksW = mcusX * c.h; c.blocksH = mcusY * c.v
            c.coefOffset = coefTotal; c.planeOffset = planeTotal
            coefTotal += c.blocksW * c.blocksH * 64; planeTotal += c.blocksW * c.blocksH * 64
            comps[i] = c
        }
        progressive = p
        frameSeen = true
        planes = [UInt8](repeating: 0, count: planeTotal)
        if p { coefs = [Int16](repeating: 0, count: coefTotal) }
    }

    mutating func readHuffmanTables() throws(ImageError) {
        let (s, e) = try segment("Huffman table")
        var o = s
        while o < e {
            let tc = Int(data[o]) >> 4, th = Int(data[o]) & 15
            guard tc < 2, th < 4 else { throw Self.fail("Huffman table class \(tc) id \(th) is invalid (class 0-1, id 0-3)") }
            guard o + 17 <= e else { throw Self.fail("Huffman table segment is too short") }
            var total = 0
            for i in 1...16 { total += Int(data[o + i]) }
            guard total <= 256, o + 17 + total <= e else { throw Self.fail("Huffman table has \(total) symbols, more than its segment holds") }
            let t = tc * 4 + th
            for i in 0..<512 { lookup[t * 512 + i] = 0 }
            var code = 0, k = 0
            for len in 1...16 {
                let n = Int(data[o + len])
                valoff[t * 18 + len] = k - code
                for _ in 0..<n {
                    let sym = data[o + 17 + k]
                    symbols[t * 256 + k] = sym
                    if len <= 9 {
                        let first = code << (9 - len)
                        for j in 0..<(1 << (9 - len)) { lookup[t * 512 + first + j] = UInt16(len << 8) | UInt16(sym) }
                    }
                    code += 1; k += 1
                }
                maxcode[t * 18 + len] = n > 0 ? code - 1 : -1
                guard code <= 1 << len else { throw Self.fail("Huffman table \(th) has more codes of length \(len) than fit") }
                code <<= 1
            }
            tableDefined[t] = true
            o += 17 + total
        }
    }

    mutating func readQuantTables() throws(ImageError) {
        let (s, e) = try segment("quantization table")
        var o = s
        while o < e {
            let pq = Int(data[o]) >> 4, tq = Int(data[o]) & 15
            guard pq < 2, tq < 4 else { throw Self.fail("quantization table precision \(pq) id \(tq) is invalid") }
            let size = pq == 0 ? 64 : 128
            guard o + 1 + size <= e else { throw Self.fail("quantization table segment is too short") }
            for k in 0..<64 {
                let v = pq == 0 ? Int(data[o + 1 + k]) : Int(data[o + 1 + 2 * k]) << 8 | Int(data[o + 2 + 2 * k])
                quant[tq * 64 + JPEG.natural[k]] = UInt16(v)
            }
            quantDefined[tq] = true
            o += 1 + size
        }
    }

    // MARK: scans

    mutating func readScan() throws(ImageError) {
        guard frameSeen else { throw Self.fail("scan before the frame header") }
        let (s, e) = try segment("scan header")
        guard e > s else { throw Self.fail("scan header is empty") }
        let ns = Int(data[s])
        guard ns >= 1, ns <= comps.count, e - s == 4 + ns * 2 else { throw Self.fail("scan header names \(ns) components; the frame has \(comps.count)") }
        var list: [Int] = []
        for i in 0..<ns {
            let id = Int(data[s + 1 + i * 2]), t = Int(data[s + 2 + i * 2])
            guard let ci = comps.firstIndex(where: { $0.id == id }), !list.contains(ci) else { throw Self.fail("scan names unknown or repeated component id \(id)") }
            guard t >> 4 < 4, t & 15 < 4 else { throw Self.fail("scan names Huffman table ids \(t >> 4)/\(t & 15) (allowed 0 to 3)") }
            comps[ci].dcTable = t >> 4; comps[ci].acTable = 4 + (t & 15)
            list.append(ci)
        }
        let o = s + 1 + ns * 2
        var ss = Int(data[o]), se = Int(data[o + 1])
        let ah = Int(data[o + 2]) >> 4, al = Int(data[o + 2]) & 15
        if progressive {
            let ok = ss == 0 ? se == 0 : (ns == 1 && se >= ss && se <= 63)
            guard ok, ah <= 13, al <= 13 else { throw Self.fail("progressive scan parameters Ss=\(ss) Se=\(se) Ah=\(ah) Al=\(al) are invalid") }
        } else {
            ss = 0; se = 63
        }
        if ns > 1 {
            var blocks = 0
            for ci in list { blocks += comps[ci].h * comps[ci].v }
            guard blocks <= 10 else { throw Self.fail("scan has \(blocks) blocks per MCU (at most 10)") }
        }
        for ci in list {
            let c = comps[ci]
            if (!progressive || (ss == 0 && ah == 0)) && !tableDefined[c.dcTable] {
                throw Self.fail("scan uses DC Huffman table \(c.dcTable) that was never defined")
            }
            if (!progressive || ss > 0) && !tableDefined[c.acTable] {
                throw Self.fail("scan uses AC Huffman table \(c.acTable - 4) that was never defined")
            }
            if !progressive && !quantDefined[c.tq] {
                throw Self.fail("component \(ci + 1) uses quantization table \(c.tq) that was never defined")
            }
        }
        scanCount += 1
        var coefLocal: [Int16] = [], planeLocal: [UInt8] = []
        swap(&coefLocal, &coefs); swap(&planeLocal, &planes)
        var failure: ImageError? = nil
        coefLocal.withUnsafeMutableBufferPointer { cb in
            planeLocal.withUnsafeMutableBufferPointer { pb in
                // An empty Swift Array may still have a non-nil baseAddress pointing to read-only
                // _swiftEmptyArrayStorage; only pass coefBase when progressive coefs were allocated.
                let coefPtr: UnsafeMutablePointer<Int16>? = (progressive && cb.count > 0) ? cb.baseAddress : nil
                do throws(ImageError) { try decodeScan(list, ss, se, ah, al, coefPtr, pb.baseAddress!) } catch { failure = error }
            }
        }
        swap(&coefLocal, &coefs); swap(&planeLocal, &planes)
        if let f = failure { throw f }
        for ci in list {
            comps[ci].scanned = true
            if progressive { for k in ss...se { comps[ci].coefBits[k] = al } }
        }
    }

    mutating func resetBits() { bits = 0; count = 0; padBits = 0; atMarker = false }

    mutating func decodeScan(_ list: [Int], _ ss: Int, _ se: Int, _ ah: Int, _ al: Int,
                             _ coefBase: UnsafeMutablePointer<Int16>?, _ planeBase: UnsafeMutablePointer<UInt8>) throws(ImageError) {
        resetBits(); eobrun = 0
        for i in 0..<4 { preds[i] = 0 }
        let scratch = UnsafeMutablePointer<Int16>.allocate(capacity: 64)
        let ws = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        defer { scratch.deallocate(); ws.deallocate() }
        let single = list.count == 1
        let first = comps[list[0]]
        let mcuW = single ? first.usedBW : mcusX
        let total = single ? first.usedBW * first.usedBH : mcusX * mcusY
        var expected = 0, mcu = 0
        while mcu < total {
            if restartInterval > 0 && mcu > 0 && mcu % restartInterval == 0 { try restart(&expected) }
            let mx = mcu % mcuW, my = mcu / mcuW
            if single {
                try block(list[0], mx, my, ss, se, ah, al, coefBase, planeBase, scratch, ws)
            } else {
                for ci in list {
                    let h = comps[ci].h, v = comps[ci].v
                    var by = 0
                    while by < v {
                        var bx = 0
                        while bx < h { try block(ci, mx * h + bx, my * v + by, ss, se, ah, al, coefBase, planeBase, scratch, ws); bx += 1 }
                        by += 1
                    }
                }
            }
            if count < padBits { throw truncated(mcu, total) }
            mcu += 1
        }
        if count < padBits { throw truncated(mcu, total) }
        // Leave `pos` at the next marker (the bit reader never reads past one).
        resetBits()
    }

    func truncated(_ mcu: Int, _ total: Int) -> ImageError {
        Self.fail("compressed data of scan \(scanCount) ends early, at block group \(mcu + 1) of \(total) (file truncated or corrupt)")
    }

    mutating func restart(_ expected: inout Int) throws(ImageError) {
        if count < padBits { throw Self.fail("compressed data ends early before restart marker RST\(expected) in scan \(scanCount) (truncated or corrupt)") }
        resetBits()
        while pos < data.count && data[pos] != 0xFF { pos += 1 }
        while pos < data.count && data[pos] == 0xFF { pos += 1 }
        guard pos < data.count else { throw Self.fail("file ends before restart marker RST\(expected) (truncated)") }
        guard Int(data[pos]) == 0xD0 + expected else {
            throw Self.fail("restart marker RST\(expected) expected in scan \(scanCount), found marker 0x\(String(data[pos], radix: 16)) (corrupt data)")
        }
        pos += 1
        expected = (expected + 1) & 7
        eobrun = 0
        for i in 0..<4 { preds[i] = 0 }
    }

    @inline(__always) mutating func block(_ ci: Int, _ bx: Int, _ by: Int, _ ss: Int, _ se: Int, _ ah: Int, _ al: Int,
                                          _ coefBase: UnsafeMutablePointer<Int16>?, _ planeBase: UnsafeMutablePointer<UInt8>,
                                          _ scratch: UnsafeMutablePointer<Int16>, _ ws: UnsafeMutablePointer<Int>) throws(ImageError) {
        let c = comps[ci]
        if let base = coefBase {
            let b = base + c.coefOffset + (by * c.blocksW + bx) * 64
            if ss == 0 {
                if ah == 0 { try dcFirst(ci, c.dcTable, b, al) } else { if bit() != 0 { b[0] |= Int16(truncatingIfNeeded: 1 << al) } }
            } else if ah == 0 {
                try acFirst(c.acTable, b, ss, se, al)
            } else {
                try acRefine(c.acTable, b, ss, se, al)
            }
        } else {
            try sequential(ci, c.dcTable, c.acTable, scratch)
            let stride = c.blocksW * 8
            quant.withUnsafeBufferPointer { q in
                JPEG.idct(scratch, q.baseAddress! + c.tq * 64, planeBase + c.planeOffset + by * 8 * stride + bx * 8, stride, ws)
            }
        }
    }

    // MARK: entropy decoding

    @inline(__always) mutating func fill() {
        while count <= 56 {
            var byte: UInt64 = 0
            if !atMarker && pos < data.count {
                let b = data[pos]
                if b == 0xFF {
                    if pos + 1 < data.count && data[pos + 1] == 0 { pos += 2; byte = 0xFF } else { atMarker = true }
                } else {
                    pos += 1; byte = UInt64(b)
                }
            } else {
                atMarker = true
            }
            if atMarker { padBits += 8 }
            bits |= byte << UInt64(56 - count)
            count += 8
        }
    }

    @inline(__always) mutating func consume(_ n: Int) { bits <<= UInt64(n); count -= n }

    @inline(__always) mutating func bit() -> Int {
        if count < 1 { fill() }
        let v = Int(bits >> 63)
        consume(1)
        return v
    }

    @inline(__always) mutating func receive(_ n: Int) -> Int {
        if n == 0 { return 0 }
        if count < n { fill() }
        let v = Int(bits >> UInt64(64 - n))
        consume(n)
        return v
    }

    @inline(__always) mutating func receiveExtend(_ n: Int) -> Int {
        if n == 0 { return 0 }
        let v = receive(n)
        return v < 1 << (n - 1) ? v - (1 << n) + 1 : v
    }

    /// Next Huffman symbol from table `t`.
    @inline(__always) mutating func huff(_ t: Int) throws(ImageError) -> Int {
        if count < 16 { fill() }
        let e = Int(lookup[t * 512 + Int(bits >> 55)])
        if e != 0 { consume(e >> 8); return e & 0xFF }
        var len = 10
        while len <= 16 {
            let code = Int(bits >> UInt64(64 - len))
            if code <= maxcode[t * 18 + len] {
                let k = valoff[t * 18 + len] + code
                guard k >= 0 && k < 256 else { break }
                consume(len)
                return Int(symbols[t * 256 + k])
            }
            len += 1
        }
        throw Self.fail("invalid Huffman code in scan \(scanCount) (corrupt data)")
    }

    mutating func sequential(_ ci: Int, _ dc: Int, _ ac: Int, _ blk: UnsafeMutablePointer<Int16>) throws(ImageError) {
        blk.update(repeating: 0, count: 64)
        let s = try huff(dc)
        guard s <= 16 else { throw Self.fail("DC difference category \(s) is invalid (corrupt data)") }
        preds[ci] &+= receiveExtend(s)
        blk[0] = Int16(truncatingIfNeeded: preds[ci])
        var k = 1
        while k < 64 {
            let rs = try huff(ac)
            let r = rs >> 4, sz = rs & 15
            if sz == 0 {
                if r != 15 { break }
                k += 16; continue
            }
            k += r
            guard k < 64 else { throw Self.fail("AC coefficient run goes past the end of a block (corrupt data)") }
            blk[JPEG.natural[k]] = Int16(truncatingIfNeeded: receiveExtend(sz))
            k += 1
        }
    }

    mutating func dcFirst(_ ci: Int, _ dc: Int, _ b: UnsafeMutablePointer<Int16>, _ al: Int) throws(ImageError) {
        let s = try huff(dc)
        guard s <= 16 else { throw Self.fail("DC difference category \(s) is invalid (corrupt data)") }
        preds[ci] &+= receiveExtend(s)
        b[0] = Int16(truncatingIfNeeded: preds[ci] &<< al)
    }

    mutating func acFirst(_ ac: Int, _ b: UnsafeMutablePointer<Int16>, _ ss: Int, _ se: Int, _ al: Int) throws(ImageError) {
        if eobrun > 0 { eobrun -= 1; return }
        var k = ss
        while k <= se {
            let rs = try huff(ac)
            let r = rs >> 4, s = rs & 15
            if s == 0 {
                if r < 15 {
                    eobrun = (1 << r) - 1
                    if r > 0 { eobrun += receive(r) }
                    break
                }
                k += 16; continue
            }
            k += r
            guard k <= se else { throw Self.fail("AC coefficient run goes past the end of the band (corrupt data)") }
            b[JPEG.natural[k]] = Int16(truncatingIfNeeded: receiveExtend(s) &<< al)
            k += 1
        }
    }

    mutating func acRefine(_ ac: Int, _ b: UnsafeMutablePointer<Int16>, _ ss: Int, _ se: Int, _ al: Int) throws(ImageError) {
        let p1 = 1 << al, m1 = -1 << al
        var k = ss
        if eobrun == 0 {
            while k <= se {
                let rs = try huff(ac)
                var r = rs >> 4
                let s = rs & 15
                var value = 0
                if s != 0 {
                    value = bit() != 0 ? p1 : m1
                } else if r != 15 {
                    eobrun = 1 << r
                    if r > 0 { eobrun += receive(r) }
                    break
                }
                while k <= se {
                    let z = b + JPEG.natural[k]
                    if z.pointee != 0 {
                        if bit() != 0 && Int(z.pointee) & p1 == 0 {
                            z.pointee = Int16(truncatingIfNeeded: Int(z.pointee) + (z.pointee >= 0 ? p1 : m1))
                        }
                    } else {
                        if r == 0 { break }
                        r -= 1
                    }
                    k += 1
                }
                if s != 0 && k <= se { b[JPEG.natural[k]] = Int16(truncatingIfNeeded: value) }
                k += 1
            }
        }
        if eobrun > 0 {
            while k <= se {
                let z = b + JPEG.natural[k]
                if z.pointee != 0 && bit() != 0 && Int(z.pointee) & p1 == 0 {
                    z.pointee = Int16(truncatingIfNeeded: Int(z.pointee) + (z.pointee >= 0 ? p1 : m1))
                }
                k += 1
            }
            eobrun -= 1
        }
    }

    // MARK: output

    mutating func idctAll() throws(ImageError) {
        for (i, c) in comps.enumerated() where !quantDefined[c.tq] {
            throw Self.fail("component \(i + 1) uses quantization table \(c.tq) that was never defined")
        }
        let ws = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        defer { ws.deallocate() }
        let cs = comps
        coefs.withUnsafeBufferPointer { cb in
            quant.withUnsafeBufferPointer { qb in
                planes.withUnsafeMutableBufferPointer { pb in
                    for c in cs {
                        let stride = c.blocksW * 8
                        var by = 0
                        while by < c.usedBH {
                            var bx = 0
                            while bx < c.usedBW {
                                JPEG.idct(cb.baseAddress! + c.coefOffset + (by * c.blocksW + bx) * 64, qb.baseAddress! + c.tq * 64,
                                          pb.baseAddress! + c.planeOffset + by * 8 * stride + bx * 8, stride, ws)
                                bx += 1
                            }
                            by += 1
                        }
                    }
                }
            }
        }
        coefs = []
    }

    /// Upsamples each component to full size and converts to RGBA.
    /// Chroma filter: linear interpolation between sample centres, edges clamped, in exact
    /// integers (for 2x: weights 3/4 and 1/4, like libjpeg's "fancy" upsampling, without
    /// its alternating rounding bias).
    func convert() throws(ImageError) -> Bitmap {
        let nc = comps.count
        enum Kind { case grey, rgb, ycc, cmyk, ycck }
        let kind: Kind
        switch nc {
        case 1: kind = .grey
        case 3:
            if adobeTransform == 0 { kind = .rgb }
            else if adobeTransform == -1 && !jfif && comps[0].id == 0x52 && comps[1].id == 0x47 && comps[2].id == 0x42 { kind = .rgb }
            else { kind = .ycc }
        default: kind = adobeTransform == 2 ? .ycck : .cmyk
        }
        let w = width, h = height
        var out = [UInt8](repeating: 255, count: w * h * 4)
        // Per component: horizontal taps (i0, i1, weight of i1) for ratios above 1.
        var hTaps: [[Int]] = []
        for c in comps {
            let r = hmax / c.h
            var taps = [Int](repeating: 0, count: r == 1 ? 0 : w * 3)
            if r > 1 {
                for x in 0..<w {
                    let num = 2 * x + 1 - r
                    let i0 = num >= 0 ? num / (2 * r) : -((-num + 2 * r - 1) / (2 * r))
                    let frac = num - i0 * 2 * r
                    taps[x * 3] = min(max(i0, 0), c.width - 1); taps[x * 3 + 1] = min(i0 + 1, c.width - 1); taps[x * 3 + 2] = frac
                }
            }
            hTaps.append(taps)
        }
        var rows = [UInt8](repeating: 0, count: nc * w)
        var vrow = [Int](repeating: 0, count: comps.map(\.width).max()!)
        planes.withUnsafeBufferPointer { pb in
            out.withUnsafeMutableBufferPointer { ob in
                rows.withUnsafeMutableBufferPointer { rb in
                    vrow.withUnsafeMutableBufferPointer { vb in
                        let plane = pb.baseAddress!, o = ob.baseAddress!, row = rb.baseAddress!, tmp = vb.baseAddress!
                        var y = 0
                        while y < h {
                            var ci = 0
                            while ci < nc {
                                let c = comps[ci]
                                let stride = c.blocksW * 8, rh = hmax / c.h, rv = vmax / c.v
                                let dst = row + ci * w
                                let p = plane + c.planeOffset
                                if rh == 1 && rv == 1 {
                                    dst.update(from: p + y * stride, count: w)
                                } else {
                                    let num = 2 * y + 1 - rv
                                    let i0 = num >= 0 ? num / (2 * rv) : -((-num + 2 * rv - 1) / (2 * rv))
                                    let wb = num - i0 * 2 * rv, wa = 2 * rv - wb
                                    let a = p + min(max(i0, 0), c.height - 1) * stride, b = p + min(i0 + 1, c.height - 1) * stride
                                    var x = 0
                                    while x < c.width { tmp[x] = wa * Int(a[x]) + wb * Int(b[x]); x += 1 }
                                    if rh == 1 {
                                        let d = 2 * rv, half = rv
                                        x = 0
                                        while x < w { dst[x] = UInt8(truncatingIfNeeded: (tmp[x] + half) / d); x += 1 }
                                    } else {
                                        let d = 4 * rh * rv, half = 2 * rh * rv
                                        hTaps[ci].withUnsafeBufferPointer { tb in
                                            let t = tb.baseAddress!
                                            var x = 0
                                            while x < w {
                                                let f = t[x * 3 + 2]
                                                dst[x] = UInt8(truncatingIfNeeded: ((2 * rh - f) * tmp[t[x * 3]] + f * tmp[t[x * 3 + 1]] + half) / d)
                                                x += 1
                                            }
                                        }
                                    }
                                }
                                ci += 1
                            }
                            let line = o + y * w * 4
                            let r0 = row, r1 = row + w, r2 = row + 2 * w, r3 = row + 3 * w
                            var x = 0
                            switch kind {
                            case .grey:
                                while x < w { let g = r0[x]; line[x * 4] = g; line[x * 4 + 1] = g; line[x * 4 + 2] = g; x += 1 }
                            case .rgb:
                                while x < w { line[x * 4] = r0[x]; line[x * 4 + 1] = r1[x]; line[x * 4 + 2] = r2[x]; x += 1 }
                            case .ycc, .ycck:
                                JPEG.crR.withUnsafeBufferPointer { crR in JPEG.cbB.withUnsafeBufferPointer { cbB in
                                    JPEG.crG.withUnsafeBufferPointer { crG in JPEG.cbG.withUnsafeBufferPointer { cbG in
                                        @inline(__always) func clamp(_ v: Int) -> Int { v < 0 ? 0 : (v > 255 ? 255 : v) }
                                        let ycck = kind == .ycck
                                        while x < w {
                                            let yy = Int(r0[x]), cb = Int(r1[x]), cr = Int(r2[x])
                                            var r = clamp(yy + crR[cr]), g = clamp(yy + ((cbG[cb] + crG[cr]) >> 16)), b = clamp(yy + cbB[cb])
                                            if ycck {
                                                let k = Int(r3[x])
                                                r = ((255 - r) * k + 127) / 255; g = ((255 - g) * k + 127) / 255; b = ((255 - b) * k + 127) / 255
                                            }
                                            line[x * 4] = UInt8(truncatingIfNeeded: r); line[x * 4 + 1] = UInt8(truncatingIfNeeded: g)
                                            line[x * 4 + 2] = UInt8(truncatingIfNeeded: b)
                                            x += 1
                                        }
                                    } }
                                } }
                            case .cmyk:
                                // Adobe stores CMYK inverted (Photoshop); RGB = stored C * stored K / 255.
                                while x < w {
                                    let k = Int(r3[x])
                                    line[x * 4] = UInt8(truncatingIfNeeded: (Int(r0[x]) * k + 127) / 255)
                                    line[x * 4 + 1] = UInt8(truncatingIfNeeded: (Int(r1[x]) * k + 127) / 255)
                                    line[x * 4 + 2] = UInt8(truncatingIfNeeded: (Int(r2[x]) * k + 127) / 255)
                                    x += 1
                                }
                            }
                            y += 1
                        }
                    }
                }
            }
        }
        return Bitmap(width: w, height: h, pixels: out)
    }
}
