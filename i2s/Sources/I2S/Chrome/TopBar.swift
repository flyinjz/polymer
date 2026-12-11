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

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                HStack(spacing: 6.5) { square; square; square }.element(.windowControls)
                Button { sidebarVisible.toggle() } label: { sidebarIcon }.accessibilityIdentifier("sidebar-toggle")
                    .help(sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
                    .element(.sidebarToggle)
                    .padding(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
                Spacer()
                HStack(spacing: 6) {
                    // meimei: Downloads with Soulseek off opens Settings → Sources, which explains it.
                    Button { AppWindows.openDownloads(ui: ui, openWindow: openWindow) } label: { icon(Glyph.download) }.accessibilityIdentifier("downloads")
                        .help("Downloads (⇧⌘D)")
                    Button { openWindow(id: AppWindows.library) } label: { icon(Glyph.library) }
                        .accessibilityIdentifier("library")
                        .help("Library")
                    Button { customize.isCustomizing.toggle() } label: {
                        Text(Glyph.brush).font(fonts.icon)
                            .foregroundStyle(customize.isCustomizing ? theme.colors.accent : theme.colors.textSecondary)
                            .frame(width: 28, height: 28)
                    }
                    .accessibilityIdentifier("customize")
                    .help("Customize")
                }
                .element(.toolbarButtons)
            }
            .padding(EdgeInsets(top: 0, leading: 14.5, bottom: 0, trailing: 6.5))
            if customize.isCustomizing { banner } else { search.element(.searchField) }
        }
        .frame(height: 46)
    }

    /// One of the three window squares.
    private var square: some View {
        Color(hex: 0x2A2A2A).frame(width: 12.5, height: 12.5).border(Color(hex: 0x636363), width: 1)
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

    /// A toolbar icon.
    private func icon(_ glyph: String) -> some View {
        Text(glyph).font(fonts.icon).foregroundStyle(theme.colors.textSecondary).frame(width: 28, height: 28)
            .help(Glyph.help(glyph))
    }

    /// "customize", what the pointer can do, and Done.
    private var banner: some View {
        let hint: String = {
            let n = customize.engine.selection.count
            if n > 1 { return "\(n) selected · edits apply to all · right-click to copy style" }
            switch customize.primary?.kind {
            case .text?: return "scroll to size · ↑↓ nudge · ⇧-click adds · right-click for more"
            case .panel?: return "drag to move · edges resize and snap · ⇧-click adds"
            case .controls?: return "drag to move · scroll to size · ⇧-click adds"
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
        .background(Color(white: 0, opacity: 0.85))
        .border(theme.colors.accent.opacity(0.7))
    }

    private var search: some View {
        HStack(spacing: 0) {
            Text(Glyph.search).font(fonts.iconSmall).foregroundStyle(theme.colors.textMuted)
                .frame(width: 20)
            // meimei `TitleStrip.onSearch`: the field opens the command palette.
            Text("Search songs, albums, artists, commands")
                .font(fonts.search)
                .foregroundStyle(theme.colors.textMuted)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 0))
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
        .border(theme.colors.border)
        .contentShape(Rectangle())
        .onTapGesture { ui?.paletteOpen = true }
        .accessibilityIdentifier("search")
        .help("Command Palette (⌘K)")
    }
}
