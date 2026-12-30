import Polymer

/// The cover-art pane (meimei `NowPlayingPanelView`): the cover is the largest square that fits
/// the pane's width and leaves room for the details below it (at most 520 pt), then title,
/// artist, "Album · Year", the like button, and the format line (codec and resolution, Hi-Res in
/// the accent, plays). Clicking the cover shows the album; right-click has the player's menu.
struct NowPlayingPanel: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.appSettings) private var settings
    @Environment(\.skin) private var skin
    /// Past this the cover only gets blurrier and pushes everything else away.
    nonisolated static let maxArtwork = 520.0
    /// Details under the cover, as meimei lays them out (measured against the references):
    /// playing, 8 + 19 + 17 + 16 + 6 above the format line, 16 + 7 for it; idle, 8 + 19 + 17 + 4.
    nonisolated static func infoHeight(playing: Bool, _ d: AppSettingsData = AppSettingsData()) -> Double {
        playing ? 89 - (d.showFormatStrip ? 0 : 16) - (d.showNowPlayingSubtitle ? 0 : 16) : 48
    }

    var body: some View {
        let playing = player.hasTrack, d = settings?.data ?? AppSettingsData(), edge = skin.edge
        PanelBox(.nowPlayingPanel) {
            GeometryReader { proxy in
                let side = Self.side(width: proxy.size.width, height: proxy.size.height, info: Self.infoHeight(playing: playing, d), edge: edge)
                NowPlayingContent(player: player, type: PanelType(fonts: fonts), side: side,
                                  // The words keep to the cover's sides; beside a small one they get room of their own.
                                  width: max(side, min(proxy.size.width - 2 * edge, 220)), edge: edge,
                                  strip: d.showFormatStrip, details: d.showNowPlayingSubtitle)
            }
        }
    }

    /// meimei's `ArtworkFitLayout`: width less the inset each side, capped, leaving the details room.
    static func side(width: Double, height: Double, info: Double, edge: Double = 12) -> Double {
        var side = min(width - 2 * edge, maxArtwork)
        if height.isFinite, height > 0 { side = min(side, height - edge - info) }
        return max(48, side.rounded(.down))
    }
}

/// The pane's content for a cover `side`; compared by it, so only a size or track change runs it.
private struct NowPlayingContent: View, Equatable {
    let player: Player
    let type: PanelType
    let side: Double, width: Double, edge: Double
    let strip: Bool, details: Bool
    @Environment(\.theme) private var theme
    @Environment(\.appActions) private var actions

    nonisolated static func == (a: NowPlayingContent, b: NowPlayingContent) -> Bool { a.player === b.player && a.side == b.side && a.width == b.width && a.edge == b.edge && a.strip == b.strip && a.details == b.details }

    var body: some View {
        let track = player.current
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let track {
                    CoverView(library: player.library, key: track.coverKey, size: side, type: type)
                } else {
                    // meimei `ArtworkView` placeholder: the waveform glyph at a quarter of the side.
                    theme.colors.surface.frame(width: side, height: side)
                        .overlay(Text(Glyph.role("waveform")).font(type.icon(max(9, side * 0.26))).foregroundStyle(theme.colors.textMuted))
                }
            }
            .onTapGesture { if let track { actions?.browser.section = .album(track.albumKey) } }
            .help(track == nil ? "" : "Show album")
            .accessibilityIdentifier("now-playing-cover")
            .element(.nowPlayingCover)
            .padding(EdgeInsets(top: edge, leading: 0, bottom: 0, trailing: 0))
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(track?.title ?? "Nothing playing").styledFont(type.mono(13)).lineLimit(1)
                        .frame(height: 19, alignment: .leading).element(.nowPlayingTitle)
                    Text(track.map { $0.artist.isEmpty ? $0.displayArtist : $0.artist } ?? "Pick something from your library")
                        .styledFont(type.mono(11.5)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
                        .frame(height: 17, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { if let track { actions?.browser.open(.artist(track.displayArtist)) } }
                        .accessibilityIdentifier("now-playing-artist")
                        .element(.nowPlayingArtist)
                    if details, let subtitle = Self.subtitle(track) {
                        Text(subtitle).styledFont(type.mono(10.5)).foregroundStyle(theme.colors.textMuted)
                            .lineLimit(1).frame(height: 16, alignment: .leading).element(.nowPlayingDetails)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let track {
                    TransportButton(glyph: track.liked ? PanelGlyph.heartFilled : PanelGlyph.heart, font: type.icon(13), width: 22,
                                    isActive: track.liked, rest: theme.colors.textMuted, help: track.liked ? "Unlike" : "Like") {
                        player.library.setLiked([track.id], !track.liked)
                    }
                    .accessibilityIdentifier("like")
                }
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: track == nil ? 4 : 6, trailing: 0))
            if strip, let track {
                FormatStrip.line(track, type: type, theme: theme).element(.nowPlayingDetails)
                    .padding(EdgeInsets(top: 0, leading: 0, bottom: 7, trailing: 0))
            }
        }
        .frame(width: width)
        .frame(maxWidth: .infinity)
        .polymerContextMenu { actions?.playerMenu ?? [] }
    }

    /// "Album · Year", leaving out what is empty; nil when both are.
    static func subtitle(_ track: MusicTrack?) -> String? {
        guard let track else { return nil }
        let parts = [track.album, track.year.map { "\($0)" } ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Codec and resolution as one quiet line, Hi-Res in the accent, then the play count (a function,
/// not a view: one body less on every track change).
@MainActor
enum FormatStrip {
    static func line(_ track: MusicTrack, type: PanelType, theme: Theme) -> some View {
        HStack(spacing: 6) {
            Text(details(track)).foregroundStyle(theme.colors.textDisabled).layoutPriority(1)
            if isHiRes(track) {
                Text("Hi-Res").foregroundStyle(theme.colors.accent.opacity(0.75))
            }
            Spacer(minLength: 0)
            if track.plays > 0 {
                Text(track.plays == 1 ? "1 play" : "\(track.plays) plays").foregroundStyle(theme.colors.textDisabled)
            }
        }
        .styledFont(type.mono(10.5))
        .lineLimit(1)
    }

    /// "FLAC · 24-bit · 96 kHz"; lossy: "MP3 · 320 kbps" (from size and length).
    static func details(_ t: MusicTrack) -> String {
        if t.isLossless { return "\(t.format) · \(t.bitDepth)-bit · \(sampleRate(t.sampleRate))" }
        let kbps = t.duration > 0 ? Int((Double(t.size) * 8 / t.duration / 1000).rounded()) : 0
        return kbps > 0 ? "\(t.format) · \(kbps) kbps" : t.format
    }

    /// meimei `Track.isHiRes`: above 44.1 kHz or 16 bits.
    static func isHiRes(_ t: MusicTrack) -> Bool { t.sampleRate > 44_100 || t.bitDepth > 16 }

    static func sampleRate(_ hz: Int) -> String {
        hz % 1000 == 0 ? "\(hz / 1000) kHz" : "\(hz / 1000).\(hz % 1000 / 100) kHz"
    }
}
