import Polymer

// The Settings window's pages: what the app does. How it looks is Customize's.

/// Opening, clicks, questions, notifications, lookups.
struct GeneralPage: View {
    let settings: AppSettings

    var body: some View {
        let r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "When i2s opens") {
                r.toggle("Continue where you left off", "The queue and your place in the song come back, paused.", \.resumeLastSession)
                SettingsRowDivider()
                r.toggle("Open the last page", "Otherwise i2s opens on all your songs.", \.rememberLastView)
            }
            SettingsCard(title: "Songs") {
                r.toggle("Play on single click", nil, \.playOnSingleClick)
                SettingsRowDivider()
                r.toggle("Confirm before removing songs from the library", nil, \.confirmBeforeRemovingFromLibrary)
                SettingsRowDivider()
                r.toggle("Notify when the song changes", nil, \.notifyOnSongChange)
            }
            SettingsCard(title: "Online") {
                r.toggle("Allow online lookups", "Lyrics from LRCLIB and lyrics.ovh, covers from the iTunes Store. Only when you ask, and only the song's names are sent.",
                         \.onlineLookups)
            }
        }
    }
}

/// Crossfade, pausing, leveling, the end of the queue, the sleep timer.
struct PlaybackPage: View {
    let settings: AppSettings
    let player: Player?

    var body: some View {
        let d = settings.data, r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Between songs") {
                r.slider("Crossfade", "One song fades out while the next fades in. Off plays songs gapless.", \.crossfadeSeconds,
                         0...PlayerOptions.crossfadeLimit, step: 0.5) { $0 == 0 ? "Off" : "\(Format.decimal($0, places: $0 == $0.rounded() ? 0 : 1)) s" }
                if d.crossfadeSeconds > 0 {
                    SettingsRowDivider()
                    r.choice("Fade shape", "Even loudness suits different songs; a straight line suits songs that share a beat.",
                             CrossfadeShape.allCases, \.crossfadeShape, label: \.label)
                    SettingsRowDivider()
                    r.toggle("Crossfade within albums", "Off keeps consecutive songs of an album gapless, as recorded.", \.crossfadeAlbums)
                }
                SettingsRowDivider()
                r.toggle("Fade when pausing", "A quarter of a second out, and back in when you play.", \.softPause)
                SettingsRowDivider()
                r.choice("After the last song", nil, QueueEnd.allCases, \.queueEnd, label: \.label)
            }
            SettingsCard(title: "Volume leveling") {
                r.choice("Play at the same loudness", "Uses the ReplayGain values in your files' tags. Songs without them play as they are.",
                         VolumeLeveling.allCases, \.volumeLeveling, label: \.label)
                if d.volumeLeveling != .off {
                    SettingsRowDivider()
                    r.slider("Adjustment", "Added to every levelled song; never past full scale.", \.levelingBoost, -12...12, step: 0.5) {
                        ($0 > 0 ? "+" : $0 < 0 ? "−" : "") + Format.decimal(abs($0), places: 1) + " dB"
                    }
                    LevelingStatus(library: player?.library)
                }
            }
            SettingsCard(title: "Sleep timer") {
                r.slider("Usual length", "Offered in the sleep timer's menu, and what its command starts.", \.sleepMinutes, 5...180, step: 5) { "\(Int($0)) min" }
                SettingsRowDivider()
                r.slider("Fade out", "The last seconds before the music stops.", \.sleepFade, 0...60, step: 5) { $0 == 0 ? "Off" : "\(Int($0)) s" }
                SettingsRowDivider()
                r.toggle("Show in the player bar", nil, \.showSleepButton)
            }
        }
    }
}

/// How many songs carry volume tags, and reading them again for songs scanned before i2s knew them.
private struct LevelingStatus: View {
    let library: MusicLibrary?
    @State private var tagged: Int?
    @Environment(\.skin) private var skin

    var body: some View {
        let folders = LibraryManager.shared?.folders, total = library?.trackCount ?? 0
        HStack(spacing: 10) {
            if let r = folders?.refreshing {
                Text("Reading tags… \(r.done) of \(r.total)")
            } else {
                Text("\(Format.grouped(tagged ?? 0)) of \(Format.grouped(total)) songs have volume tags.")
            }
            Spacer(minLength: 10)
            if let folders, let library, folders.refreshing == nil, (tagged ?? 0) < total {
                PillButton(title: "Read Tags Again", compact: true, id: "leveling-read") {
                    Task { _ = await folders.refreshFromFiles(Set(library.tracks.map(\.id))) }
                }
            }
        }
        .styledFont(SettingsType.font(11)).foregroundStyle(skin.textTertiary)
        .frame(minHeight: SettingsType.rowHeight)
        .onChange(of: library?.tracksRevision, initial: true) { _, _ in
            tagged = library?.tracks.reduce(0) { $0 + ($1.songGain != nil || $1.albumGain != nil ? 1 : 0) }
        }
        .accessibilityIdentifier("settings-leveling-status")
    }
}

/// The output, the signal path, the equalizer, headphones.
struct SoundPage: View {
    let settings: AppSettings
    let equalizer: Equalizer?
    let player: Player?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let s = equalizer?.settings ?? EqualizerSettings(), track = player?.current, d = settings.data
        let r = SettingsRows(settings: settings)
        _ = player?.devicesRevision
        // A chosen device that is unplugged stays in the list, so the choice is not lost.
        var devices = [""] + Platform.audioOutput.listDevices().map(\.name)
        if !devices.contains(d.outputDevice) { devices.append(d.outputDevice) }
        let present = Set(devices.dropLast(devices.last == d.outputDevice && !Platform.audioOutput.listDevices().contains { $0.name == d.outputDevice } ? 1 : 0))
        return VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Output") {
                r.choice("Play through", "While a chosen device is away, sound goes to the system's.", devices, \.outputDevice) { name in
                    name.isEmpty ? "System default" : present.contains(name) ? name : name + " (not connected)"
                }
                if let error = player?.error { SettingsNote(text: "No sound: \(error)", top: 2) }
                SettingsRowDivider()
                r.choice("Headphone blend", "Lets each ear hear a little of the other side, as with speakers. Turn it off for speakers.",
                         HeadphoneBlend.allCases, \.headphoneBlend, label: \.label)
            }
            SettingsCard(title: "Equalizer") {
                SettingsToggleRow(title: "Enable equalizer", subtitle: "Bypassed entirely when off: zero effect on sound.",
                                  isOn: Binding(get: { equalizer?.enabled ?? false }, set: { equalizer?.setEnabled($0) }),
                                  reset: { equalizer?.setEnabled(false) })
                EQCurvePreview(settings: s, height: 96)
                HStack(spacing: 10) {
                    SettingsNote(text: "\(equalizer?.activeName ?? "Flat") · \(Equalizer.bandCount) bands")
                    Spacer(minLength: 12)
                    PillButton(title: "Open Equalizer", prominent: true) { openWindow(id: AppWindows.equalizer) }
                }
                .padding(EdgeInsets(top: 10, leading: 0, bottom: 6, trailing: 0))
            }
            SettingsCard(title: "Signal path") {
                SignalPathView(equalizerEnabled: s.enabled, preamp: s.preampGain, volume: player?.volume ?? 1,
                               sampleRate: track?.sampleRate, bitDepth: track?.bitDepth, fileFormat: track?.format,
                               isPlaying: player?.isPlaying ?? false)
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
        }
    }
}

/// Every command with a shortcut, by group: read from the commands themselves.
struct ShortcutsPage: View {
    let commands: [Command]
    @Environment(\.skin) private var skin

    var body: some View {
        let listed = commands.filter { $0.shortcut != nil }
        var groups: [(name: String, commands: [Command])] = []
        for c in listed {
            let name = c.category == "App" ? "View" : c.category
            if let i = groups.firstIndex(where: { $0.name == name }) { groups[i].commands.append(c) } else { groups.append((name, [c])) }
        }
        return VStack(alignment: .leading, spacing: 22) {
            ForEach(groups, id: \.name) { group in
                SettingsCard(title: group.name) {
                    ForEach(group.commands, id: \.id) { c in
                        HStack {
                            Text(c.title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                            Spacer()
                            SettingsType.keys(c.shortcut?.label() ?? "", SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
                        }
                        .frame(height: 28)
                        .accessibilityIdentifier("settings-shortcut-\(c.id.rawValue)")
                    }
                }
            }
        }
    }
}

/// The version, where the data lives, what leaves the computer.
struct AboutPage: View {
    let library: MusicLibrary?
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "This app") {
                line("Version", AppInfo.version, id: "version")
            }
            if let library {
                SettingsCard(title: "Your data") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Library, playlists and settings").styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
                            Text(library.dataFolder).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 12)
                        PillButton(title: "Show", compact: true, id: "about-data") { Platform.workspace.reveal(library.dataFolder) }
                    }
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }
            }
            SettingsCard(title: "Privacy") {
                Text("Your library, plays and settings stay on this computer. i2s goes online only when you ask for lyrics or a cover, and then sends the song's title, artist, album and length.")
                    .styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
                    .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .accessibilityIdentifier("settings-privacy")
            }
        }
    }

    private func line(_ title: String, _ value: String, id: String) -> some View {
        HStack {
            Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary)
            Spacer()
            Text(value).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
        }
        .frame(minHeight: 30)
        .accessibilityIdentifier("settings-about-" + id)
    }
}

enum AppInfo {
    /// Kept in step with `Tools/build_app.sh`.
    static let version = "0.2.0"
}
