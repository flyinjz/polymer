import Polymer

/// The boxed strip at the bottom: track count, total length and how many are shown.
struct StatusBar: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let count = Format.grouped(player.tracks.count)
        PanelBox {
            HStack(spacing: 12.5) {
                Text("\(count) tracks")
                separator
                Text(panelDuration(player.tracks.reduce(0) { $0 + $1.seconds }))
                separator
                Text("\(count) shown").foregroundStyle(theme.colors.textMuted)
            }
            .font(fonts.status)
            .foregroundStyle(theme.colors.textSecondary)
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 0))
            .frame(maxHeight: .infinity)
        }
        .frame(height: 26)
    }

    private var separator: some View { theme.colors.separator.frame(width: 1, height: 10) }
}
