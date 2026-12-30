import Polymer

/// The boxed strip at the bottom (meimei StatusBarView): track count, total length, how many are
/// shown, how many are selected (accent), and while a scan runs a progress line and how many
/// files it has looked at. Not ported: the stop-after / sleep / EQ chips (no such Player state).
struct StatusBar: View {
    let browser: Browser
    let fonts: UIFonts
    var settings = AppSettingsData()
    @Environment(\.theme) private var theme
    @Environment(\.skin) private var skin

    var body: some View {
        let library = browser.library
        PanelBox(.statusBar, height: 26) {
            HStack(spacing: 12.5) {
                Text("\(Format.grouped(library.trackCount)) tracks")
                separator
                Text(LibraryRules.longDuration(library.totalDuration))
                if browser.section != .findMusic {
                    separator
                    Text("\(Format.grouped(browser.shownCount)) shown").foregroundStyle(theme.colors.textMuted)
                }
                if settings.statusBarShowSelectionCount { SelectedCount(browser: browser) }
                if settings.statusBarShowScanProgress, library.isScanning {
                    separator
                    ScanLine().frame(width: 80, height: 4)
                    Text("Scanning… \(Format.grouped(library.scanned)) files").foregroundStyle(theme.colors.accent)
                }
            }
            .styledFont(fonts.status)
            .foregroundStyle(theme.colors.textSecondary)
            .element(.statusText)
            .padding(EdgeInsets(top: 0, leading: skin.edge, bottom: 0, trailing: skin.edge))
            .frame(maxHeight: .infinity)
        }
    }

    private var separator: some View { theme.colors.separator.frame(width: 1, height: 10) }
}

/// The scan's progress line: the file count has no known total, so a quarter-width bar in the
/// accent over the track.
private struct ScanLine: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .leading) {
            theme.colors.textPrimary.opacity(0.1)
            theme.colors.accent.frame(width: 20)
        }
    }
}

/// "N selected" while rows are selected: its own view, so a row click re-evaluates only this.
private struct SelectedCount: View {
    let browser: Browser
    @Environment(\.theme) private var theme

    var body: some View {
        let n = browser.selection.count
        HStack(spacing: 12.5) {
            if n > 0 {
                theme.colors.separator.frame(width: 1, height: 10)
                Text("\(Format.grouped(n)) selected").foregroundStyle(theme.colors.accent)
            }
        }
    }
}
