import Polymer

/// The boxed strip at the bottom: track count, total length and how many are shown; while a
/// scan runs, how many files it has looked at.
struct StatusBar: View {
    let browser: Browser
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let library = browser.library
        PanelBox(.statusBar, height: 26) {
            HStack(spacing: 12.5) {
                Text("\(Format.grouped(library.trackCount)) tracks")
                separator
                Text(panelDuration(Int(library.totalDuration)))
                separator
                Text("\(Format.grouped(browser.shownCount)) shown").foregroundStyle(theme.colors.textMuted)
                if library.isScanning {
                    separator
                    Text("Scanning… \(Format.grouped(library.scanned)) files").foregroundStyle(theme.colors.textMuted)
                }
            }
            .styledFont(fonts.status)
            .foregroundStyle(theme.colors.textSecondary)
            .element(.statusText)
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 0))
            .frame(maxHeight: .infinity)
        }
    }

    private var separator: some View { theme.colors.separator.frame(width: 1, height: 10) }
}
