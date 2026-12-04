import Polymer

struct UIFonts {
    let ui: Font, small: Font, mono: Font, icon: Font

    init() {
        ui = Font(Fonts.face("Geist-Regular.otf"), size: 13)
        small = Font(Fonts.face("Geist-Regular.otf"), size: 11)
        mono = Font(Fonts.face("GeistMono-Regular.otf"), size: 12)
        icon = Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 14)
    }
}

enum Glyph {
    static let play = "\u{F04B}", pause = "\u{F04C}", previous = "\u{F048}", next = "\u{F051}"
}

/// Column widths shared by the header and the rows so they line up.
private enum Col {
    static let number = 44.0, artist = 220.0, album = 240.0, time = 64.0
}

struct MainWindow: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("i2s").font(fonts.ui)
                Text("\(Format.grouped(player.tracks.count)) songs").font(fonts.small).foregroundStyle(theme.colors.textMuted)
                Spacer()
            }
            .padding(horizontal: 16, vertical: 12)
            HairlineDivider()
            header
            HairlineDivider()
            if player.tracks.isEmpty {
                Text("No music yet").font(fonts.ui).foregroundStyle(theme.colors.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<player.tracks.count) { i in
                            TrackRow(index: i, track: player.tracks[i], isCurrent: player.current == i, fonts: fonts) { player.play(i) }
                        }
                    }
                }
            }
            HairlineDivider()
            PlayerBar(player: player, fonts: fonts)
        }
        .foregroundStyle(theme.colors.textPrimary)
        .background(theme.colors.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("#").frame(width: Col.number, alignment: .trailing).padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 12))
            Text("Title").frame(maxWidth: .infinity, alignment: .leading)
            Text("Artist").frame(width: Col.artist, alignment: .leading)
            Text("Album").frame(width: Col.album, alignment: .leading)
            Text("Time").frame(width: Col.time, alignment: .trailing)
        }
        .font(fonts.small)
        .foregroundStyle(theme.colors.textMuted)
        .padding(horizontal: 16, vertical: 6)
    }
}

struct TrackRow: View {
    let index: Int
    let track: FixtureTrack
    let isCurrent: Bool
    let fonts: UIFonts
    let play: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Text(isCurrent ? Glyph.play : "\(index + 1)")
                .font(isCurrent ? fonts.icon : fonts.mono)
                .frame(width: Col.number, alignment: .trailing).padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 12))
            Text(track.title).frame(maxWidth: .infinity, alignment: .leading)
            Text(track.artist).foregroundStyle(theme.colors.textSecondary).frame(width: Col.artist, alignment: .leading)
            Text(track.album).foregroundStyle(theme.colors.textSecondary).frame(width: Col.album, alignment: .leading)
            Text(Format.clock(Int(ScratchLibrary.trackSeconds))).font(fonts.mono).foregroundStyle(theme.colors.textMuted)
                .frame(width: Col.time, alignment: .trailing)
        }
        .font(fonts.ui)
        .foregroundStyle(isCurrent ? theme.colors.accent : theme.colors.textPrimary)
        .padding(horizontal: 16, vertical: 6)
        .background(isCurrent ? theme.colors.surfaceElevated : Color(white: 0, opacity: 0))
        .onTapGesture(perform: play)
    }
}

struct PlayerBar: View {
    let player: Player
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 4) {
                transport(Glyph.previous) { player.previous() }
                transport(player.isPlaying ? Glyph.pause : Glyph.play) { player.toggle() }
                transport(Glyph.next) { player.next() }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(fonts.ui)
                Text(subtitle).font(fonts.small).foregroundStyle(theme.colors.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.clock(Int(player.position))).font(fonts.mono).foregroundStyle(theme.colors.textSecondary)
            PolymerSlider(value: Binding(get: { player.position }, set: { player.seek($0) }), in: 0...player.duration, width: 320)
            Text(Format.clock(Int(player.duration))).font(fonts.mono).foregroundStyle(theme.colors.textMuted)
        }
        .padding(horizontal: 16, vertical: 12)
        .background(theme.colors.surface)
    }

    private var title: String { player.current.map { player.tracks[$0].title } ?? "Nothing playing" }
    private var subtitle: String { player.current.map { "\(player.tracks[$0].artist) · \(player.tracks[$0].album)" } ?? " " }

    private func transport(_ glyph: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(glyph).font(fonts.icon).frame(width: 36, height: 32)
        }
    }
}
