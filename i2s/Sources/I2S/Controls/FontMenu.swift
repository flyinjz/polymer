import Polymer

// Ported from meimei macOS/Views/Controls/FontMenu.swift: a typeface dropdown. The field shows the
// current family in itself; opening it lists every family, mono and sans, each in its own face.
// Expands in place, so it works inside scroll views the same on every platform.

extension AppFontFamily {
    /// meimei `AppFontFamily.note`: one line about the family, shown under its name.
    var note: String {
        switch self {
        case .geistMono: "Calm and thin. The default."
        case .jetBrainsMono: "Taller letters, very legible."
        case .blexMono: "IBM Plex Mono, warm and engineered."
        case .iosevka: "Narrow; fits the most into dense tables."
        case .commitMono: "Neutral and quiet."
        case .monaspiceNeon: "GitHub's Monaspace Neon, crisp and technical."
        case .inter: "The neutral interface sans."
        case .geist: "Geist Mono's proportional sibling."
        case .plexSans: "IBM's sans, warm and engineered."
        case .spaceGrotesk: "Geometric, with a technical edge."
        }
    }
}

struct FontMenu: View {
    var selection: AppFontFamily
    var id = "font-menu"
    var onSelect: @MainActor (AppFontFamily) -> Void
    @State private var open = false
    @Environment(\.skin) private var skin

    @MainActor static func font(_ family: AppFontFamily, _ size: Double) -> Font { Font(Fonts.face(family, .regular), size: size) }

    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Text(selection.label).font(Self.font(selection, 12.5)).foregroundStyle(skin.textPrimary)
                    Spacer(minLength: 4)
                    Text(selection.isMono ? "[mono]" : "[sans]").styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
                    Text(Glyph.role(open ? "chevron.up" : "chevron.down")).font(SettingsType.icon(8)).foregroundStyle(skin.textTertiary)
                }
                .padding(horizontal: 9)
                .frame(height: 30)
                .background(skin.textPrimary.opacity(open ? 0.07 : 0.04))
                .border(open ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.16), width: 1)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier(id)
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    group("mono", AppFontFamily.allCases.filter(\.isMono))
                    group("sans", AppFontFamily.allCases.filter { !$0.isMono })
                }
                .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .background(Color(white: 0, opacity: 0.55))
                .border(skin.textPrimary.opacity(0.16), width: 1)
                .padding(EdgeInsets(top: -1, leading: 0, bottom: 0, trailing: 0))
                .transition(.opacity)
            }
        }
        .clipped()
    }

    private func group(_ title: String, _ families: [AppFontFamily]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
                .padding(EdgeInsets(top: 6, leading: 9, bottom: 2, trailing: 9))
            ForEach(families, id: \.self) { family in
                FontRow(family: family, selected: family == selection) {
                    onSelect(family)
                    withAnimation(.easeOut(duration: 0.2)) { open = false }
                }
                .accessibilityIdentifier("\(id)-\(family.rawValue)")
            }
        }
    }
}

private struct FontRow: View {
    var family: AppFontFamily
    var selected: Bool
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                Text(selected ? ">" : " ").styledFont(SettingsType.font(11)).foregroundStyle(skin.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(family.label).font(FontMenu.font(family, 13.5)).foregroundStyle(skin.textPrimary)
                    Text(family.note).font(FontMenu.font(family, 10.5)).foregroundStyle(skin.textTertiary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("Aa 0123").font(FontMenu.font(family, 11)).foregroundStyle(skin.textSecondary)
            }
            .padding(EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9))
            .background(selected ? skin.accent.opacity(0.14) : hovering ? skin.textPrimary.opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }
    }
}
