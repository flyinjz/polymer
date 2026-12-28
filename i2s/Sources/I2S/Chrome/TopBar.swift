import Polymer

/// The window's top strip: window squares and the sidebar toggle on the left, the search field
/// centred on the window, and the download / library / Customize icons on the right.
struct TopBar: View {
    let fonts: UIFonts
    @Binding var sidebarVisible: Bool
    let customize: CustomizeStore
    let themes: ThemeManager
    let settings: AppSettings
    @Environment(\.theme) private var theme
    @Environment(\.appUI) private var ui
    @Environment(\.openWindow) private var openWindow
    @State private var searchHover = false

    var body: some View {
        ZStack {
            WindowDragArea { Color(white: 0, opacity: 0.0001).frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack(spacing: 0) {
                WindowSquares(zoom: true, prefix: "main")
                Button { sidebarVisible.toggle() } label: { sidebarIcon }.accessibilityIdentifier("sidebar-toggle")
                    .help(sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
                    .element(.sidebarToggle)
                    .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
                Spacer()
                HStack(spacing: 6) {
                    // meimei: Downloads with Soulseek off opens Settings → Sources, which explains it.
                    // meimei `TitleStrip`: bare glyph buttons (`TransportButton`) that brighten under
                    // the pointer and dip while pressed.
                    TransportButton(glyph: Glyph.download, font: fonts.icon, width: 28, help: "Downloads (⇧⌘D)") {
                        AppWindows.openDownloads(ui: ui, openWindow: openWindow)
                    }
                    .accessibilityIdentifier("downloads")
                    TransportButton(glyph: Glyph.library, font: fonts.icon, width: 28, help: "Library") {
                        openWindow(id: AppWindows.library)
                    }
                    .accessibilityIdentifier("library")
                    TransportButton(glyph: Glyph.brush, font: fonts.icon, width: 28, isActive: customize.isCustomizing,
                                    help: "Customize") { customize.isCustomizing.toggle() }
                    .accessibilityIdentifier("customize")
                }
                .element(.toolbarButtons)
            }
            .padding(EdgeInsets(top: 0, leading: 14.5, bottom: 0, trailing: 6.5))
            search.element(.searchField)
        }
        .frame(maxHeight: .infinity)
    }

    /// The strip's height without the gap under it.
    static let height = 46.0

    /// A box with its left part filled: the sidebar toggle.
    private var sidebarIcon: some View {
        let c = theme.colors.textSecondary
        return HStack(spacing: 0) {
            c.frame(width: 4)
            Color(white: 0, opacity: 0.0001)
        }
        .frame(width: 11, height: 9)
        .border(c, width: 1)
        .frame(width: 28, height: 28)
    }

    /// meimei `SearchPill`: a glass capsule (the backdrop shows through a faint primary-ink
    /// fill), a hairline that turns the accent on hover; it opens the command palette.
    private var search: some View {
        let c = theme.colors, hot = searchHover, look = settings.data.buttonFill
        return HStack(spacing: 8) {
            Text(Glyph.search).font(fonts.iconSmall).foregroundStyle(hot ? c.accent : c.textMuted)
            Text("Search songs, albums, artists, commands")
                .font(fonts.search)
                .foregroundStyle(hot ? c.textSecondary : c.textMuted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            SettingsType.keys("⌘K", fonts.search).foregroundStyle(c.textMuted)
        }
        .padding(horizontal: 10)
        .frame(width: 380, height: 28)
        .box(look == .solid || hot ? c.textPrimary.opacity(hot ? 0.08 : 0.045) : Color(white: 0, opacity: 0.0001),
             line: look == .text ? nil : hot ? c.accent.opacity(0.7) : c.textPrimary.opacity(0.16))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { searchHover = h } }
        .onTapGesture { ui?.paletteOpen = true }
        .accessibilityIdentifier("search")
        .help("Command Palette (⌘K)")
    }
}
