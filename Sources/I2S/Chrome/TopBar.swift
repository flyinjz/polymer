import Polymer

/// The window's top strip: window squares and the sidebar toggle on the left, the search field
/// centred on the window, and the download / library / theme icons on the right.
struct TopBar: View {
    let fonts: UIFonts
    @Binding var sidebarVisible: Bool
    @State private var query = ""
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                HStack(spacing: 6.5) { square; square; square }
                Button { sidebarVisible.toggle() } label: { sidebarIcon }.accessibilityIdentifier("sidebar-toggle")
                    .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
                Spacer()
                HStack(spacing: 6) {
                    icon(Glyph.download); icon(Glyph.library); icon(Glyph.brush)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 14.5, bottom: 0, trailing: 6.5))
            search
        }
        .frame(height: 46)
    }

    /// One of the three window squares.
    private var square: some View {
        Color(white: 1, opacity: 0.015).frame(width: 12.5, height: 12.5).border(Color(hex: 0x3B333F), width: 1)
    }

    /// A box with its left part filled: the sidebar toggle.
    private var sidebarIcon: some View {
        let c = Color(hex: 0x4C474F)
        return HStack(spacing: 0) {
            c.frame(width: 4)
            Color(white: 0, opacity: 0.0001)
        }
        .frame(width: 11, height: 9)
        .border(c, width: 1)
        .frame(width: 28, height: 28)
    }

    /// A toolbar icon that has nothing to open yet.
    private func icon(_ glyph: String) -> some View {
        Text(glyph).font(fonts.icon).foregroundStyle(theme.colors.textSecondary).frame(width: 28, height: 28)
    }

    private var search: some View {
        HStack(spacing: 0) {
            Text(Glyph.search).font(fonts.iconSmall).foregroundStyle(theme.colors.textMuted)
                .frame(width: 20)
            TextField("Search songs, albums, artists, commands", text: $query)
                .font(fonts.search)
                .foregroundStyle(theme.colors.textPrimary)
                .frame(maxWidth: .infinity)
            HStack(spacing: 0) {
                Text("[").font(fonts.search)
                Text(Glyph.command).font(fonts.iconSmall)
                Text("K]").font(fonts.search)
            }
            .foregroundStyle(theme.colors.textMuted)
        }
        .padding(EdgeInsets(top: 0, leading: 7, bottom: 0, trailing: 11))
        .frame(width: 380, height: 26)
        .background(theme.colors.surfaceElevated)
        .border(Color(hex: 0x2D2731))
    }
}
