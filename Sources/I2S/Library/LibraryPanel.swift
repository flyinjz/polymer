import Polymer

/// Centre column: the section's heading, count line, Filter field, Group / Shuffle / Play and
/// the track table (`TrackTable`) or the album / artist list. An empty library shows its folder
/// and Choose Folder.
struct LibraryPanel: View {
    let player: Player
    let browser: Browser
    let fonts: UIFonts
    @Environment(\.theme) private var theme

    var body: some View {
        let type = PanelType(fonts: fonts)
        let library = browser.library
        PanelBox(.libraryPanel) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(heading).styledFont(type.bold(22)).lineLimit(1).frame(height: 28, alignment: .leading).element(.libraryTitle)
                    Text(countLine).styledFont(type.mono(11)).foregroundStyle(theme.colors.textMuted).frame(height: 17, alignment: .leading).element(.librarySummary)
                    toolbar(type).element(.libraryToolbar).padding(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
                }
                .padding(EdgeInsets(top: 16.5, leading: 18.5, bottom: 16, trailing: 17))
                if library.trackCount == 0 {
                    EmptyLibrary(library: library, type: type)
                } else if browser.section.isGroupList {
                    HairlineDivider()
                    GroupList(browser: browser, type: type)
                } else {
                    TrackTable(player: player, browser: browser, type: type).element(.tableText)
                }
            }
        }
        .foregroundStyle(theme.colors.textPrimary)
    }

    private var heading: String {
        switch browser.section {
        case .album(let key): browser.library.albums.first { $0.key == key }?.title ?? "Album"
        case .artist(let name): name
        case .playlist(let id): browser.library.playlist(id)?.name ?? "Playlist"
        default: browser.section.title
        }
    }

    private var countLine: String {
        switch browser.section {
        case .albums: return "\(Format.grouped(browser.albums.count)) albums"
        case .artists: return "\(Format.grouped(browser.artists.count)) artists"
        default:
            let rows = browser.rows
            return "\(Format.grouped(rows.count)) tracks · \(panelDuration(Int(rows.reduce(0) { $0 + $1.duration })))"
        }
    }

    private func toolbar(_ type: PanelType) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(PanelGlyph.filter).font(type.icon(12)).foregroundStyle(theme.colors.textMuted)
                ZStack(alignment: .leading) {
                    if browser.filter.isEmpty { Text("Filter").font(type.mono(12)).foregroundStyle(theme.colors.textSecondary) }
                    TextField("", text: Binding(get: { browser.filter }, set: { browser.filter = $0 }))
                        .font(type.mono(12)).foregroundStyle(theme.colors.textPrimary)
                        .accessibilityIdentifier("filter")
                }
            }
            .padding(horizontal: 10)
            .frame(width: 200, height: 25)
            .background(Color(white: 1, opacity: 0.035))
            toolButton(PanelGlyph.group, "Group", type, filled: browser.grouped) { browser.grouped.toggle() }
            toolButton(PanelGlyph.shuffle, "Shuffle", type) {
                let rows = browser.rows
                guard let pick = rows.randomElement() else { return }
                if !player.shuffle { player.toggleShuffle() }
                player.play(pick, in: rows)
            }
            toolButton(PanelGlyph.play, "Play", type, accent: true, padding: 12) {
                let rows = browser.rows
                if let first = rows.first { player.play(first, in: rows) }
            }
        }
    }

    private func toolButton(_ glyph: String, _ title: String, _ type: PanelType, filled: Bool = false, accent: Bool = false, padding: Double = 11,
                            action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(glyph).font(type.icon(12))
                Text(title).font(type.mono(12))
            }
            .foregroundStyle(accent ? theme.colors.accentText : theme.colors.textSecondary)
            .padding(horizontal: padding)
            .frame(height: 25)
            .background(accent ? theme.colors.accent : filled ? theme.colors.hover : Color(white: 0, opacity: 0))
            .border(accent ? theme.colors.accent : theme.colors.border)
        }
        .buttonStyle(.plain)
    }
}

/// No songs yet: the folder being read and Choose Folder…, or how far the first scan has got.
private struct EmptyLibrary: View {
    let library: MusicLibrary
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Text(library.isScanning ? "Scanning… \(Format.grouped(library.scanned)) files" : "Your library is empty")
                .font(type.mono(14))
            Text(library.musicFolder).font(type.mono(11)).foregroundStyle(theme.colors.textMuted).lineLimit(1).padding(horizontal: 18)
            if !library.isScanning {
                Button {
                    let library = library
                    Platform.fileDialogs.openFolder(FileDialogOptions(title: "Choose Music Folder", directory: library.musicFolder)) { path in
                        if let path { library.chooseMusicFolder(path) }
                    }
                } label: {
                    Text("Choose Folder…").font(type.mono(12)).foregroundStyle(theme.colors.accentText)
                        .padding(horizontal: 12).frame(height: 25)
                        .background(theme.colors.accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("choose-folder")
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Albums or Artists: one row each (cover, name, what is in it); a click opens it.
private struct GroupList: View {
    let browser: Browser
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        let albums = browser.section == .albums ? browser.albums : []
        let artists = browser.section == .artists ? browser.artists : []
        let count = albums.count + artists.count
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<count) { i in
                    if i < albums.count {
                        let a = albums[i]
                        row(a.key, a.coverKey, a.title, a.artist + (a.year.map { " · \($0)" } ?? ""), "\(a.trackIDs.count)") {
                            browser.section = .album(a.key)
                        }
                    } else {
                        let a = artists[i - albums.count]
                        row(a.name, a.coverKey, a.name, "\(a.albumCount) \(a.albumCount == 1 ? "album" : "albums")", "\(a.trackCount)") {
                            browser.section = .artist(a.name)
                        }
                    }
                }
            }
            .padding(EdgeInsets(top: 4, leading: 18, bottom: 4, trailing: 17))
        }
    }

    private func row(_ id: String, _ cover: String?, _ title: String, _ detail: String, _ count: String, open: @escaping @MainActor () -> Void) -> some View {
        HStack(spacing: 10) {
            CoverView(library: browser.library, key: cover, size: 31, type: type)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(type.mono(12)).lineLimit(1).frame(height: 16, alignment: .leading)
                Text(detail).font(type.mono(10)).foregroundStyle(theme.colors.textMuted).lineLimit(1).frame(height: 15, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(count).font(type.mono(10.5)).foregroundStyle(theme.colors.textDisabled)
        }
        .frame(height: 40)
        .background(Color(white: 0, opacity: 0.0001))
        .onTapGesture(perform: open)
        .accessibilityIdentifier("open-" + id)
    }
}
