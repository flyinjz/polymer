import Polymer

/// The window's top strip: window squares and the sidebar toggle on the left, the search field
/// centred on the window, and the download / library / Customize icons on the right. While
/// customizing, the Customize banner takes the search field's place.
struct TopBar: View {
    let fonts: UIFonts
    @Binding var sidebarVisible: Bool
    let customize: CustomizeStore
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
            if customize.isCustomizing {
                banner.transition(AnyTransition.opacity.animation(.easeOut(duration: 0.14)))
            } else {
                search.element(.searchField)
            }
        }
        .frame(height: 46)
    }

    /// A box with its left part filled: the sidebar toggle.
    private var sidebarIcon: some View {
        let c = Color(hex: 0x939393)
        return HStack(spacing: 0) {
            c.frame(width: 4)
            Color(white: 0, opacity: 0.0001)
        }
        .frame(width: 11, height: 9)
        .border(c, width: 1)
        .frame(width: 28, height: 28)
    }

    /// "customize", what the pointer can do, and Done.
    private var banner: some View {
        let hint: String = {
            let n = customize.engine.selection.count
            if n > 1 { return "\(n) selected · edits apply to all · right-click to copy style" }
            switch customize.primary?.kind {
            case .text?: return "scroll to size · ⇧-click adds · right-click for more"
            case .panel?: return "drag to move · edges resize and snap · ⇧-click adds"
            case .controls?: return "scroll to size · ⇧-click adds · right-click for more"
            case nil: return "click to select · ⇧-click adds · drag a grip to move a pane · esc to finish"
            }
        }()
        return HStack(spacing: 10) {
            Text(Glyph.brush).font(fonts.iconSmall).foregroundStyle(theme.colors.accent)
            Text("customize").font(fonts.search).foregroundStyle(theme.colors.textPrimary)
            Text(hint).font(fonts.search).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
            Button { customize.isCustomizing = false } label: {
                Text("Done").font(fonts.search).foregroundStyle(theme.colors.accentText)
                    .padding(horizontal: 8).frame(height: 22).background(theme.colors.accent)
            }
            .accessibilityIdentifier("customize-done")
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 2))
        .frame(height: 28)
        .background(theme.colors.textPrimary.opacity(0.06))
        .border(theme.colors.accent.opacity(0.7))
    }

    /// meimei `SearchPill`: a glass capsule (the backdrop shows through a faint primary-ink
    /// fill), a hairline that turns the accent on hover; it opens the command palette.
    private var search: some View {
        let c = theme.colors, hot = searchHover
        return HStack(spacing: 8) {
            Text(Glyph.search).font(fonts.iconSmall).foregroundStyle(hot ? c.accent : c.textMuted)
            Text("Search songs, albums, artists, commands")
                .font(fonts.search)
                .foregroundStyle(hot ? c.textSecondary : c.textMuted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                Text("[").font(fonts.search)
                Text(Glyph.command).font(fonts.iconSmall)
                Text("K]").font(fonts.search)
            }
            .foregroundStyle(c.textMuted)
        }
        .padding(horizontal: 10)
        .frame(width: 380, height: 28)
        .background(c.textPrimary.opacity(hot ? 0.08 : 0.045))
        .border(hot ? c.accent.opacity(0.7) : c.textPrimary.opacity(0.16))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { searchHover = h } }
        .onTapGesture { ui?.paletteOpen = true }
        .accessibilityIdentifier("search")
        .help("Command Palette (⌘K)")
    }
}
