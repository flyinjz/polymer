// Text field extras: secure entry, number fields, select-all on focus,
// focus shortcuts, the clipboard and the standard edit actions and menu.
import PolymerBase
import PolymerText

/// The standard edit actions of text fields and editors. The app's command
/// system offers them as `edit.cut`, `edit.copy`, `edit.paste` and
/// `edit.selectAll`; a text field's right-click menu lists them.
public enum TextEditAction: String, CaseIterable, Hashable, Sendable {
    case cut, copy, paste, selectAll

    public var title: String {
        switch self { case .cut: "Cut"; case .copy: "Copy"; case .paste: "Paste"; case .selectAll: "Select All" }
    }
    /// The key used with Command (Ctrl on Windows and Linux).
    public var key: KeyEquivalent {
        switch self { case .cut: "x"; case .copy: "c"; case .paste: "v"; case .selectAll: "a" }
    }
}

/// Where text fields cut, copy and paste. Apps get the system clipboard
/// (`Application` sets it); checks and previews get an in-memory one.
@MainActor
public protocol TextClipboard: AnyObject {
    func string() -> String?
    func setString(_ s: String)
}

/// A clipboard held in memory.
public final class InMemoryTextClipboard: TextClipboard, @unchecked Sendable {
    /// The clipboard used when none is set.
    nonisolated(unsafe) public static let shared = InMemoryTextClipboard()
    private var value: String?
    public nonisolated init(_ value: String? = nil) { self.value = value }
    public func string() -> String? { value }
    public func setString(_ s: String) { value = s }
}

/// A key that focuses a text field from anywhere in the window (`.focusShortcut("f")`).
public struct FocusShortcut: Hashable, Sendable {
    public var key: KeyEquivalent
    public var modifiers: EventModifiers
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) { self.key = key; self.modifiers = modifiers }
    func matches(_ p: KeyPress) -> Bool { p.phase == .down && p.key == key && p.modifiers == modifiers }
}

private enum TextClipboardKey: EnvironmentKey {
    static var defaultValue: any TextClipboard { InMemoryTextClipboard.shared }
}
private enum SelectsAllOnFocusKey: EnvironmentKey { static var defaultValue: Bool { false } }
private enum FocusShortcutKey: EnvironmentKey { static var defaultValue: FocusShortcut? { nil } }

extension EnvironmentValues {
    /// The clipboard text fields and editors use.
    public var textClipboard: any TextClipboard {
        get { self[TextClipboardKey.self] }
        set { self[TextClipboardKey.self] = newValue }
    }
    var selectsAllOnFocus: Bool {
        get { self[SelectsAllOnFocusKey.self] }
        set { self[SelectsAllOnFocusKey.self] = newValue }
    }
    var focusShortcut: FocusShortcut? {
        get { self[FocusShortcutKey.self] }
        set { self[FocusShortcutKey.self] = newValue }
    }
}

extension View {
    /// Text fields inside select all their text when they take focus from the
    /// keyboard or a focus shortcut (a click still places the caret).
    public func selectsAllOnFocus(_ selects: Bool = true) -> some View {
        EnvironmentModifier(content: self) { $0.selectsAllOnFocus = selects }
    }
    /// The key that focuses the text field inside from anywhere in the window,
    /// such as Command-F for a filter field. A focused view that handles the key keeps it.
    public func focusShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View {
        EnvironmentModifier(content: self) { $0.focusShortcut = FocusShortcut(key, modifiers: modifiers) }
    }
}

// MARK: Secure entry

/// A text field that shows a bullet for each character and never copies or
/// cuts its text (SwiftUI `SecureField`). The element tree shows bullets too.
public struct SecureField: View, PrimitiveView {
    let field: TextField
    public init(_ placeholder: String = "", text: Binding<String>, onSubmit: (@MainActor () -> Void)? = nil) {
        var f = TextField(placeholder, text: text, onSubmit: onSubmit)
        f.isSecure = true
        field = f
    }
    func resolve(_ existing: Node?, _ c: ResolveContext) -> Node { field.resolve(existing, c) }
}

// MARK: Number fields

/// How a number field shows its value (SwiftUI's `.number` format): at most
/// `fractionDigits.upperBound` decimals, trailing zeros dropped down to
/// `fractionDigits.lowerBound`. Parsing takes an optional sign, digits and one
/// `.` or `,` as the decimal mark; spaces are ignored.
public struct NumberFieldFormat: Hashable, Sendable {
    public var fractionDigits: ClosedRange<Int>
    public init(fractionDigits: ClosedRange<Int> = 0...6) { self.fractionDigits = fractionDigits }

    public static let number = NumberFieldFormat()
    /// Exactly `digits` decimals.
    public static func number(precision digits: Int) -> NumberFieldFormat { NumberFieldFormat(fractionDigits: digits...digits) }

    public func string(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        let hi = min(max(0, fractionDigits.upperBound), 9)
        var p: UInt64 = 1
        for _ in 0..<hi { p *= 10 }
        let scaled = (abs(v) * Double(p)).rounded()
        guard scaled < 9e18 else { return v < 0 ? "-" : "" + String(Int64(abs(v))) }
        let n = UInt64(scaled)
        var whole = String(n / p)
        var frac = hi > 0 ? String(n % p) : ""
        if hi > 0 { frac = String(repeating: "0", count: hi - frac.count) + frac }
        while frac.count > max(0, fractionDigits.lowerBound), frac.last == "0" { frac.removeLast() }
        if !frac.isEmpty { whole += "." + frac }
        return (v < 0 && n != 0 ? "-" : "") + whole
    }

    public func value(_ s: String) -> Double? {
        var sign = 1.0, whole = 0.0, frac = 0.0, scale = 1.0
        var seenDigit = false, seenMark = false, first = true
        for ch in s where ch != " " {
            defer { first = false }
            if first, ch == "-" || ch == "+" { sign = ch == "-" ? -1 : 1; continue }
            if ch == "." || ch == "," {
                if seenMark { return nil }
                seenMark = true; continue
            }
            guard let d = ch.wholeNumberValue, ch.isASCII else { return nil }
            seenDigit = true
            if seenMark { scale /= 10; frac += Double(d) * scale } else { whole = whole * 10 + Double(d) }
        }
        return seenDigit ? sign * (whole + frac) : nil
    }
}

/// What a number field does on commit and step (closures over its binding).
struct NumberFieldNodeConfig {
    /// Parses and writes the text; returns the text to show.
    let commit: @MainActor (String) -> String
    /// Steps the value by k steps; returns the text to show.
    let step: (@MainActor (String, Int) -> String)?
}

// MARK: Edit menu

/// The right-click menu of a text field: the standard edit actions, those
/// that can't run now dimmed.
struct TextEditMenu: View {
    weak var target: (any TextEditableNode)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(TextEditAction.allCases, id: \.self) { action in
                Button {
                    target?.perform(action)
                    dismiss()
                } label: {
                    HStack(spacing: 16) {
                        Text(action.title)
                        Spacer(minLength: 0)
                        Text("Cmd+" + String(action.key.character).uppercased()).foregroundStyle(Color(white: 1, opacity: 0.5))
                    }
                    .padding(horizontal: 8, vertical: 3)
                    .frame(minWidth: 140)
                }
                .disabled(!(target?.canPerform(action) ?? false))
            }
        }
    }
}
