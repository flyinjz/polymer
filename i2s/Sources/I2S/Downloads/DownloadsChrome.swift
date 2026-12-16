// The small parts every Downloads page uses, ported from meimei's Downloads views
// (SoulseekOverview TypeScale, SearchPage TextOption / PanelListRow / TextAction,
// DownloadsView ChoiceChips / RowAction, SoulseekSetupView SpecRow / SessionLog /
// SecureFormField, GlassControls CapsuleProgress).
import Polymer

/// The type scale for the Soulseek pages: one body size, one caption size, weight for emphasis.
@MainActor
enum TypeScale {
    static var body: Font { SettingsType.font(12) }
    static var strong: Font { SettingsType.font(12, bold: true) }
    static var caption: Font { SettingsType.font(10.5) }
    static let leading = 3.0
    static func mono(_ size: Double, bold: Bool = false) -> Font { DialogType.font(size, bold: bold) }
    static func light(_ size: Double) -> Font { Font(Fonts.face("IBMPlexSans-Light.otf"), size: size, fallbacks: Fonts.fallbacks) }
}

/// An icon from the app's icon set (meimei `Glyph(name, size:)`).
struct DLGlyph: View, Equatable {
    var name: String
    var size: Double
    init(_ name: String, size: Double) { self.name = name; self.size = size }
    var body: some View { Text(Glyph.role(name)).font(SettingsType.icon(size)) }
}

/// A thin bar: ink on a faint track; nil fraction is an indeterminate stripe (meimei `CapsuleProgress`).
struct DLProgress: View {
    var fraction: Double?
    var tint: Color? = nil
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                skin.textPrimary.opacity(0.1)
                (tint ?? skin.textPrimary.opacity(0.85))
                    .frame(width: geo.size.width * (fraction.map { min(1, max(0, $0)) } ?? 0.28))
                    .offset(x: fraction == nil ? geo.size.width * 0.36 : 0)
            }
        }
    }
}

struct TextOption: View {
    var title: String
    var on: Bool
    var id: String
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            Text(title)
                .styledFont(on ? TypeScale.strong : TypeScale.body)
                .lineLimit(1)
                .foregroundStyle(on || hovering ? skin.textPrimary : skin.textTertiary)
                .padding(horizontal: 7)
                .frame(height: 22)
                .background(on ? skin.textPrimary.opacity(0.12) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
    }
}

struct PanelListRow: View {
    var title: String
    var selected: Bool
    var glyph: String? = nil
    var detail: String? = nil
    var id: String
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let glyph { DLGlyph(glyph, size: 9).foregroundStyle(skin.textTertiary) }
                Text(title).styledFont(selected ? TypeScale.strong : TypeScale.body).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(selected || hovering ? skin.textPrimary : skin.textSecondary)
                Spacer(minLength: 0)
                if let detail { Text(detail).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary) }
            }
            .padding(horizontal: 6)
            .frame(height: 22)
            .background(selected ? skin.textPrimary.opacity(0.12) : hovering ? skin.textPrimary.opacity(0.05) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
    }
}

/// A plain text button for inline actions ("Clear", "Expand All").
struct TextAction: View {
    var title: String
    var id: String? = nil
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            Text(title).styledFont(TypeScale.caption).lineLimit(1)
                .foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-" + (id ?? settingsSlug(title)))
    }
}

/// Two or three mutually exclusive choices, written as text; the chosen one
/// is highlighted. Counts follow in a lighter tone.
struct ChoiceChips: View {
    var options: [(title: String, count: Int?)]
    var selected: Int
    var id: String
    var onSelect: @MainActor (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<options.count) { i in
                let option = options[i]
                TextOption(title: option.count.map { "\(option.title)  \($0)" } ?? option.title, on: i == selected,
                           id: "\(id)-\(settingsSlug(option.title))") { onSelect(i) }
                    .polymerContextMenu { [.action("Show \(option.title)", checked: i == selected) { onSelect(i) }] }
            }
        }
        .padding(EdgeInsets(top: 0, leading: -7, bottom: 0, trailing: 0))
    }
}

/// A bare glyph button for a row: dim at rest, bright under the pointer.
struct RowAction: View, Equatable {
    var glyph: String
    var help: String
    var id: String
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    /// The action is the same for the same row; a redraw of the row's parent leaves it alone.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.glyph == b.glyph && a.help == b.help && a.id == b.id }

    var body: some View {
        Button(action: action) {
            DLGlyph(glyph, size: 10.5)
                .foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityIdentifier(id)
    }
}

/// A label / value line, like a specification sheet.
struct SpecRow: View {
    var label: String
    var value: String
    var tag: String? = nil
    var tagAccent = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label.capitalizedFirst).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).frame(width: 110, alignment: .leading)
            Text(value).styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
            Spacer(minLength: 8)
            if let tag { LibraryTag(text: tag, accent: tagAccent) }
        }
        .padding(vertical: 4)
        .accessibilityIdentifier("dl-spec-" + settingsSlug(label))
        .polymerContextMenu { [.action("Copy “\(label)”") { Platform.clipboard.setString(value) }] }
    }
}

/// The connection's recent events as plain terminal lines, newest last.
struct SessionLog: View {
    var lines: [SoulseekStore.LogLine]
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if lines.isEmpty {
                Text("Idle").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            }
            ForEach(Array(lines.filter { $0.topic == .server }.suffix(10))) { line in
                let parts = Self.split(line.text)
                HStack(alignment: .top, spacing: 14) {
                    Text(DLTime.clock(line.time)).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).frame(width: 54, alignment: .leading)
                    Text(parts.event).styledFont(TypeScale.strong).foregroundStyle(color(line.kind)).frame(width: 84, alignment: .leading)
                    Text(parts.detail).styledFont(TypeScale.body).foregroundStyle(skin.textSecondary).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
        .padding(vertical: 2)
        .accessibilityIdentifier("dl-session-log")
        .polymerContextMenu { [.action("Copy Session Log") { Platform.clipboard.setString(lines.map { DLTime.clock($0.time) + "  " + $0.text }.joined(separator: "\n")) }] }
    }

    /// "connect  host:port  via default" → ("connect", "host:port, via default").
    static func split(_ text: String, joiner: String = ", ") -> (event: String, detail: String) {
        let pieces = text.split(separator: "  ", omittingEmptySubsequences: false).map { String($0).trimmingWhitespace }.filter { !$0.isEmpty }
        guard let first = pieces.first else { return ("", "") }
        return (first, pieces.dropFirst().joined(separator: joiner))
    }

    private func color(_ kind: SoulseekStore.LogLine.Kind) -> Color {
        switch kind {
        case .info: return skin.textSecondary
        case .ok: return skin.textPrimary
        case .error: return skin.accent
        }
    }
}

/// `FormField` for passwords: the text is never shown and never saved.
struct SecureFormField: View {
    var title: String
    @Binding var text: String
    var id: String
    @Environment(\.skin) private var skin
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
            SecureField("", text: $text)
                .styledFont(SettingsType.font(12.5))
                .foregroundStyle(skin.textPrimary)
                .focused($focused)
                .padding(horizontal: 10)
                .frame(height: 30)
                .background(skin.textPrimary.opacity(focused ? 0.07 : 0.045))
                .border(focused ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.12), width: 1)
                .accessibilityIdentifier(id)
        }
    }
}

/// Times and counts as meimei's Downloads pages write them.
enum DLTime {
    /// "HH:mm:ss" in local time.
    static func clock(_ date: Date) -> String {
        let t = date.timeIntervalSince1970
        let local = Int((t + Double(Platform.clock.utcOffset(at: t))).rounded(.down))
        let s = ((local % 86_400) + 86_400) % 86_400
        return Format.pad(s / 3600, 2) + ":" + Format.pad(s / 60 % 60, 2) + ":" + Format.pad(s % 60, 2)
    }

    /// "m:ss" since a moment.
    static func elapsed(_ s: Double) -> String {
        let n = max(0, Int(s))
        return "\(n / 60):" + Format.pad(n % 60, 2)
    }

    /// "1,240", or "12k" from ten thousand (meimei `DownloadsView.count`).
    static func count(_ n: Int) -> String {
        n >= 10_000 ? Format.decimal(Double(n) / 1000, places: 0) + "k" : Format.grouped(n)
    }

    /// A path with the home folder as "~".
    static func tilde(_ path: String) -> String {
        let home = Path.parent(Platform.paths.music)
        return !home.isEmpty && path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
