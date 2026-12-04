// Number and duration text without Foundation: the few shapes the apps use in place of
// `String(format:)`, `NumberFormatter` and `ByteCountFormatter`. English only, no locale.

public enum Format {
    /// `String(format: "%.<places>f", v)` (places 0...9), exact: rounds the true binary value
    /// half to even in integer arithmetic, as printf does. From 1e15 up the integer part is printed
    /// as is (clamped to UInt64) with zero decimals.
    public static func decimal(_ v: Double, places: Int) -> String {
        let p = min(max(places, 0), 9)
        guard v.isFinite else { return v.isNaN ? "nan" : (v < 0 ? "-inf" : "inf") }
        let sign = v.sign == .minus ? "-" : ""
        let a = abs(v)
        guard a < 1e15 else { return sign + String(UInt64(min(a, 1.8e19))) + (p > 0 ? "." + String(repeating: "0", count: p) : "") }
        var pow10: UInt128 = 1
        for _ in 0..<p { pow10 *= 10 }
        let m = UInt128(a.significandBitPattern | (a.isNormal ? 1 << 52 : 0))
        let e = Int(a.isNormal ? a.exponent : -1022) - 52
        var q: UInt128
        if e >= 0 {
            q = (m << UInt128(e)) * pow10
        } else {
            let num = m * pow10, shift = -e
            if shift >= 127 {
                q = 0
            } else {
                q = num >> UInt128(shift)
                let rem = num & ((1 << UInt128(shift)) - 1), half: UInt128 = 1 << UInt128(shift - 1)
                if rem > half || (rem == half && q & 1 == 1) { q += 1 }
            }
        }
        var digits = String(q)
        if p > 0 {
            if digits.utf8.count <= p { digits = String(repeating: "0", count: p - digits.utf8.count + 1) + digits }
            let cut = digits.index(digits.endIndex, offsetBy: -p)
            digits = digits[..<cut] + "." + digits[cut...]
        }
        return sign + digits
    }

    /// `1234567` -> `1,234,567`.
    public static func grouped(_ n: Int) -> String {
        let digits = Array(String(n.magnitude).utf8)
        var out: [UInt8] = []
        for (i, d) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(0x2C) }
            out.append(d)
        }
        return (n < 0 ? "-" : "") + String(decoding: out, as: UTF8.self)
    }

    /// `ByteCountFormatter` with `.file` style: decimal units, "Zero KB", "1 byte", "999 bytes",
    /// then KB with no decimals, MB with one, GB and larger with two (trailing zeros dropped).
    public static func bytes(_ n: Int64) -> String {
        if n == 0 { return "Zero KB" }
        if n == 1 { return "1 byte" }
        if n < 1000 { return "\(n) bytes" }
        let units = ["KB", "MB", "GB", "TB", "PB", "EB"]
        var u = 0, unit: UInt128 = 1000
        while u < units.count - 1 && UInt128(n) * 1000 >= unit * 999_500 {
            u += 1; unit *= 1000
        }
        let places = min(u, 2)
        var pow10: UInt128 = 1
        for _ in 0..<places { pow10 *= 10 }
        let r = (UInt128(n) * pow10 * 2 + unit) / (2 * unit)      // half up
        var text = String(r / pow10)
        if places > 0 && r % pow10 != 0 {
            var frac = Format.pad(Int(r % pow10), places)
            while frac.hasSuffix("0") { frac.removeLast() }
            text += "." + frac
        }
        return "\(text) \(units[u])"
    }

    /// `m:ss`, or `h:mm:ss` from one hour (`Track.swift` clock text).
    public static func clock(_ seconds: Int) -> String {
        let s = max(seconds, 0)
        let h = s / 3600, m = s / 60 % 60, sec = s % 60
        return h > 0 ? "\(h):\(pad(m, 2)):\(pad(sec, 2))" : "\(m):\(pad(sec, 2))"
    }

    /// Zero-padded decimal: `%0<width>d`.
    public static func pad(_ n: Int, _ width: Int) -> String {
        let s = String(n.magnitude)
        return (n < 0 ? "-" : "") + String(repeating: "0", count: max(width - s.utf8.count, 0)) + s
    }

    /// Uppercase hex, zero-padded: `%0<width>X`.
    public static func hex(_ v: UInt64, width: Int) -> String {
        let s = String(v, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(width - s.utf8.count, 0)) + s
    }
}
