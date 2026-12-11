// Points in time and the civil (proleptic Gregorian) calendar, without
// Foundation. `Date` counts seconds since 2001-01-01 00:00:00 UTC, as
// Foundation's does, so stored values carry over unchanged. There is no
// `Date()`: "now" comes from a `WallClock` (the platform installs the real
// one; checks and previews use `FixedWallClock`), so every result is
// reproducible.

public struct Date: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    public var timeIntervalSinceReferenceDate: Double

    /// Seconds from 1970-01-01 to 2001-01-01.
    public static let timeIntervalBetween1970AndReferenceDate: Double = 978_307_200

    public init(timeIntervalSinceReferenceDate t: Double) { timeIntervalSinceReferenceDate = t }
    public init(timeIntervalSince1970 t: Double) { timeIntervalSinceReferenceDate = t - Date.timeIntervalBetween1970AndReferenceDate }

    public var timeIntervalSince1970: Double { timeIntervalSinceReferenceDate + Date.timeIntervalBetween1970AndReferenceDate }
    public func timeIntervalSince(_ other: Date) -> Double { timeIntervalSinceReferenceDate - other.timeIntervalSinceReferenceDate }
    public func addingTimeInterval(_ t: Double) -> Date { Date(timeIntervalSinceReferenceDate: timeIntervalSinceReferenceDate + t) }

    public static func + (d: Date, t: Double) -> Date { d.addingTimeInterval(t) }
    public static func - (d: Date, t: Double) -> Date { d.addingTimeInterval(-t) }
    public static func < (a: Date, b: Date) -> Bool { a.timeIntervalSinceReferenceDate < b.timeIntervalSinceReferenceDate }

    /// ISO 8601 in UTC, e.g. `2026-12-02T10:30:00Z`.
    public var description: String { ISO8601.string(from: self) }

    /// As Foundation: a single Double, seconds since 2001-01-01.
    public init(from decoder: any Decoder) throws {
        timeIntervalSinceReferenceDate = try decoder.singleValueContainer().decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(timeIntervalSinceReferenceDate)
    }
}

/// The wall clock: current time and the local offset from UTC. The platform
/// layer provides the real one; this module only defines the interface.
public protocol WallClock: Sendable {
    var now: Date { get }
    /// Seconds east of UTC in local time at `date` (daylight saving included).
    func utcOffset(at date: Date) -> Int
}

/// A clock that never moves, for checks, previews and UTC calculations.
public struct FixedWallClock: WallClock {
    public var now: Date
    public var offset: Int
    public init(now: Date = Date(timeIntervalSinceReferenceDate: 0), utcOffset: Int = 0) { self.now = now; offset = utcOffset }
    public func utcOffset(at date: Date) -> Int { offset }
}

/// Civil fields of a moment. Unset fields are nil when building a date
/// (`Calendar.date(from:)` treats them as the start of the period).
public struct DateComponents: Hashable, Sendable {
    public var year: Int?
    public var month: Int?
    public var day: Int?
    public var hour: Int?
    public var minute: Int?
    public var second: Int?
    /// 1 = Sunday … 7 = Saturday, as Foundation. Read-only in practice: `date(from:)` ignores it.
    public var weekday: Int?
    public var nanosecond: Int?

    public init(year: Int? = nil, month: Int? = nil, day: Int? = nil, hour: Int? = nil, minute: Int? = nil,
                second: Int? = nil, weekday: Int? = nil, nanosecond: Int? = nil) {
        self.year = year; self.month = month; self.day = day; self.hour = hour
        self.minute = minute; self.second = second; self.weekday = weekday; self.nanosecond = nanosecond
    }
}

/// Proleptic Gregorian calendar in the time zone of a `WallClock`.
public struct Calendar: Sendable {
    public enum Component: Sendable { case year, month, day, hour, minute, second, weekday }

    public let clock: any WallClock

    public init(clock: any WallClock) { self.clock = clock }

    /// The calendar in UTC.
    public static let utc = Calendar(clock: FixedWallClock())

    // MARK: Days ↔ civil dates (Howard Hinnant's algorithms, exact for every Int year)

    /// Days since 1970-01-01 for a civil date (month and day already in range).
    public static func days(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public static func civil(days z0: Int) -> (year: Int, month: Int, day: Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    public static func isLeapYear(_ y: Int) -> Bool { y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: return isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    // MARK: Date ↔ components

    /// Local seconds since 1970 (UTC seconds plus the offset), floored to whole seconds, and the fraction.
    func localSeconds(_ date: Date) -> (seconds: Int, fraction: Double) {
        let t = date.timeIntervalSince1970 + Double(clock.utcOffset(at: date))
        let s = t.rounded(.down)
        return (Int(s), t - s)
    }

    public func dateComponents(from date: Date) -> DateComponents {
        let (s, frac) = localSeconds(date)
        let days = s >= 0 ? s / 86_400 : (s - 86_399) / 86_400
        let sod = s - days * 86_400
        let (y, m, d) = Calendar.civil(days: days)
        return DateComponents(year: y, month: m, day: d, hour: sod / 3600, minute: sod / 60 % 60, second: sod % 60,
                              weekday: Calendar.weekday(days: days), nanosecond: Int((frac * 1e9).rounded(.down)))
    }

    public func component(_ c: Component, from date: Date) -> Int {
        let k = dateComponents(from: date)
        switch c {
        case .year: return k.year!
        case .month: return k.month!
        case .day: return k.day!
        case .hour: return k.hour!
        case .minute: return k.minute!
        case .second: return k.second!
        case .weekday: return k.weekday!
        }
    }

    /// 1 = Sunday … 7 = Saturday.
    static func weekday(days: Int) -> Int {
        let w = (days + 4) % 7 // 1970-01-01 was a Thursday (5).
        return (w < 0 ? w + 7 : w) + 1
    }

    /// The moment for local civil fields. Out-of-range fields carry over
    /// (month 13 is January next year, day 0 the last day of the previous month).
    /// A local time skipped by a daylight-saving jump resolves to the later offset.
    public func date(from c: DateComponents) -> Date {
        var y = c.year ?? 2001
        var m = (c.month ?? 1) - 1
        y += m >= 0 ? m / 12 : (m - 11) / 12
        m = ((m % 12) + 12) % 12
        let days = Calendar.days(year: y, month: m + 1, day: 1) + (c.day ?? 1) - 1
        let h: Int = c.hour ?? 0, mi: Int = c.minute ?? 0, s: Int = c.second ?? 0
        let whole: Int = days * 86_400 + h * 3600 + mi * 60 + s
        let local = Double(whole) + Double(c.nanosecond ?? 0) / 1e9
        return fromLocal(local)
    }

    /// Local seconds since 1970 to a moment, using the offset in effect then.
    func fromLocal(_ local: Double) -> Date {
        var guess = Date(timeIntervalSince1970: local - Double(clock.utcOffset(at: Date(timeIntervalSince1970: local))))
        for _ in 0..<2 {
            let next = Date(timeIntervalSince1970: local - Double(clock.utcOffset(at: guess)))
            if next == guess { break }
            guess = next
        }
        return guess
    }

    public func startOfDay(for date: Date) -> Date {
        let k = dateComponents(from: date)
        return self.date(from: DateComponents(year: k.year, month: k.month, day: k.day))
    }

    /// Calendar arithmetic, as Foundation: days keep the local time of day across
    /// daylight-saving changes; months and years clamp the day (Jan 31 + 1 month = Feb 28/29).
    public func date(byAdding c: Component, value: Int, to date: Date) -> Date {
        switch c {
        case .second: return date.addingTimeInterval(Double(value))
        case .minute: return date.addingTimeInterval(Double(value) * 60)
        case .hour: return date.addingTimeInterval(Double(value) * 3600)
        case .day, .weekday:
            var k = dateComponents(from: date)
            k.day! += value
            k.weekday = nil
            return self.date(from: k)
        case .month, .year:
            var k = dateComponents(from: date)
            let total = k.year! * 12 + (k.month! - 1) + (c == .year ? value * 12 : value)
            k.year = total >= 0 ? total / 12 : (total - 11) / 12
            k.month = total - k.year! * 12 + 1
            k.day = min(k.day!, Calendar.daysInMonth(year: k.year!, month: k.month!))
            k.weekday = nil
            return self.date(from: k)
        }
    }

    /// Whole units from `start` to `end`, truncated toward zero, as
    /// Foundation's `dateComponents([unit], from:to:)`.
    public func count(_ c: Component, from start: Date, to end: Date) -> Int {
        if end < start { return -count(c, from: end, to: start) }
        switch c {
        case .second: return Int(end.timeIntervalSince(start).rounded(.towardZero))
        case .minute: return Int((end.timeIntervalSince(start) / 60).rounded(.towardZero))
        case .hour: return Int((end.timeIntervalSince(start) / 3600).rounded(.towardZero))
        case .day, .weekday:
            let a = localSeconds(start), b = localSeconds(end)
            let da = Calendar.floorDiv(a.seconds, 86_400), db = Calendar.floorDiv(b.seconds, 86_400)
            var n = db - da
            if n > 0, date(byAdding: .day, value: n, to: start) > end { n -= 1 }
            return n
        case .month, .year:
            let ka = dateComponents(from: start), kb = dateComponents(from: end)
            var n = (kb.year! - ka.year!) * 12 + (kb.month! - ka.month!)
            if n > 0, date(byAdding: .month, value: n, to: start) > end { n -= 1 }
            return c == .year ? n / 12 : n
        }
    }

    public func isDateInWeekend(_ date: Date) -> Bool {
        let w = component(.weekday, from: date)
        return w == 1 || w == 7
    }

    static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : (a - b + 1) / b }
}

// MARK: - Formatting

/// A fixed date pattern in Unicode (TR35) symbols with English names, as
/// `DateFormatter.dateFormat` with the `en_US_POSIX` locale. Supported:
/// `y yy yyyy`, `M MM MMM MMMM`, `d dd`, `E EEE EEEE`, `H HH`, `h hh`,
/// `m mm`, `s ss`, `S…` (fraction), `a`, `'quoted text'`; other letters are
/// rejected when the pattern is made, so a typo fails at once.
public struct DateFormat: Sendable, Hashable {
    enum Part: Hashable, Sendable { case literal(String), field(Character, Int) }
    let parts: [Part]
    public let pattern: String

    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August",
                             "September", "October", "November", "December"]
    static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    public init(_ pattern: String) {
        self.pattern = pattern
        var parts: [Part] = []
        let chars = Array(pattern)
        var i = 0
        var literal = ""
        while i < chars.count {
            let ch = chars[i]
            if ch == "'" {
                if i + 1 < chars.count, chars[i + 1] == "'" { literal.append("'"); i += 2; continue }
                i += 1
                while i < chars.count {
                    if chars[i] == "'" {
                        if i + 1 < chars.count, chars[i + 1] == "'" { literal.append("'"); i += 2; continue }
                        break
                    }
                    literal.append(chars[i]); i += 1
                }
                i += 1
                continue
            }
            if ch.isASCII, ch.isLetter {
                precondition("yMdEHhmsSa".contains(ch), "DateFormat: pattern letter '\(ch)' in \"\(pattern)\" is not supported; quote literal text as 'text'.")
                var n = 1
                while i + n < chars.count, chars[i + n] == ch { n += 1 }
                if !literal.isEmpty { parts.append(.literal(literal)); literal = "" }
                parts.append(.field(ch, n))
                i += n
                continue
            }
            literal.append(ch); i += 1
        }
        if !literal.isEmpty { parts.append(.literal(literal)) }
        self.parts = parts
    }

    /// `dateStyle = .medium` in English (US): `Dec 2, 2026`.
    public static let mediumDate = DateFormat("MMM d, y")

    public func string(from date: Date, in calendar: Calendar) -> String {
        let k = calendar.dateComponents(from: date)
        var out = ""
        func pad(_ v: Int, _ n: Int) -> String {
            let s = String(abs(v))
            return (v < 0 ? "-" : "") + String(repeating: "0", count: max(0, n - s.count)) + s
        }
        for part in parts {
            switch part {
            case .literal(let s): out += s
            case .field(let ch, let n):
                switch ch {
                case "y": out += n == 2 ? pad(((k.year! % 100) + 100) % 100, 2) : pad(k.year!, n)
                case "M":
                    if n >= 4 { out += DateFormat.monthNames[k.month! - 1] }
                    else if n == 3 { out += String(DateFormat.monthNames[k.month! - 1].prefix(3)) }
                    else { out += pad(k.month!, n) }
                case "d": out += pad(k.day!, n)
                case "E":
                    let name = DateFormat.weekdayNames[k.weekday! - 1]
                    out += n >= 4 ? name : String(name.prefix(3))
                case "H": out += pad(k.hour!, n)
                case "h": out += pad(k.hour! % 12 == 0 ? 12 : k.hour! % 12, n)
                case "m": out += pad(k.minute!, n)
                case "s": out += pad(k.second!, n)
                case "S":
                    // Truncated, as ICU does.
                    var digits = pad(k.nanosecond!, 9)
                    if n < 9 { digits = String(digits.prefix(n)) } else { digits += String(repeating: "0", count: n - 9) }
                    out += digits
                case "a": out += k.hour! < 12 ? "AM" : "PM"
                default: break
                }
            }
        }
        return out
    }
}

/// ISO 8601 internet date-times, as Foundation's `ISO8601DateFormatter` default
/// (`2026-12-02T10:30:00Z`, UTC, whole seconds).
public enum ISO8601 {
    public static func string(from date: Date) -> String {
        DateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'").string(from: date, in: .utc)
    }

    /// Parses `YYYY-MM-DDTHH:MM:SS[.fff](Z|±HH:MM|±HHMM)`; nil when malformed.
    public static func date(from text: String) -> Date? {
        let b = Array(text.utf8)
        var i = 0
        func num(_ n: Int) -> Int? {
            guard i + n <= b.count else { return nil }
            var v = 0
            for k in 0..<n {
                let c = b[i + k]
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            i += n
            return v
        }
        func lit(_ c: UInt8) -> Bool { if i < b.count, b[i] == c { i += 1; return true }; return false }
        guard let y = num(4), lit(0x2D), let mo = num(2), lit(0x2D), let d = num(2), lit(0x54) || lit(0x74) || lit(0x20),
              let h = num(2), lit(0x3A), let mi = num(2), lit(0x3A), let s = num(2),
              (1...12).contains(mo), d >= 1, d <= Calendar.daysInMonth(year: y, month: mo), h < 24, mi < 60, s < 61 else { return nil }
        var frac = 0.0
        if lit(0x2E) || lit(0x2C) {
            var scale = 0.1
            let start = i
            while i < b.count, b[i] >= 0x30, b[i] <= 0x39 { frac += Double(b[i] - 0x30) * scale; scale /= 10; i += 1 }
            if i == start { return nil }
        }
        var offset = 0
        if lit(0x5A) || lit(0x7A) {
        } else if i < b.count, b[i] == 0x2B || b[i] == 0x2D {
            let sign = b[i] == 0x2D ? -1 : 1
            i += 1
            guard let oh = num(2) else { return nil }
            _ = lit(0x3A)
            guard let om = num(2) else { return nil }
            offset = sign * (oh * 3600 + om * 60)
        } else { return nil }
        guard i == b.count else { return nil }
        let secs = Calendar.days(year: y, month: mo, day: d) * 86_400 + h * 3600 + mi * 60 + s - offset
        return Date(timeIntervalSince1970: Double(secs) + frac)
    }
}
