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
                r.choice("Double-clicking a song", "Return does the same, and so does one click when Play on single click is on.", SongClick.allCases, \.songClick,
                         label: \.label)
                SettingsRowDivider()
                r.toggle("Play on single click", nil, \.playOnSingleClick)
                SettingsRowDivider()
                r.toggle("Confirm before removing songs from the library", nil, \.confirmBeforeRemovingFromLibrary)
                SettingsRowDivider()
                r.toggle("Notify when the song changes", nil, \.notifyOnSongChange)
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
            SettingsCard(title: "Buttons") {
                r.choice("Shuffle", "Album by album plays each album whole and in order, and mixes which one comes next.", ShuffleBy.allCases, \.shuffleBy, label: \.label)
                SettingsRowDivider()
                r.toggle("Previous restarts the song first", "Once a song has played for three seconds. Off always goes to the song before.", \.previousRestarts)
                SettingsRowDivider()
                r.choice("Skip forward and back by", "The keys are listed under Shortcuts.", [5, 10, 15, 30, 60], \.skipSeconds) { "\(Int($0)) seconds" }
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
                r.toggle("Bit-perfect", "Each file plays at its own sample rate and bit depth, untouched, as long as no other app plays at the same time.", \.bitPerfect)
                if d.bitPerfect {
                    r.toggle("Silence other apps", "i2s takes the device for itself while it plays, so nothing can be mixed in. The system's volume control doesn't reach the device then.", \.exclusiveOutput)
                }
                if let o = player?.output, d.bitPerfect {
                    SettingsNote(text: o.isBitPerfect ? "Bit-perfect now: \(o.device)." : "Not bit-perfect now: " + o.reasons.joined(separator: "; ") + ".", top: 2)
                }
                SettingsRowDivider()
                r.toggle("Pause when headphones are unplugged", "Also when any other device i2s plays through goes away, so nothing blares from the speakers.", \.pauseOnDisconnect)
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

/// The folders, how they are kept up to date, sorting, plays. Folders and scanning are the Library window's own
/// options, shown here too because this is where people look for them.
struct LibrarySettingsPage: View {
    let settings: AppSettings
    let manager: LibraryManager?
    @Environment(\.skin) private var skin
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 22) {
            if let manager { folders(manager) }
            SettingsCard(title: "Sorting") {
                r.toggle("Ignore “The” when sorting", "Files The Beatles under B. A and An are skipped too.", \.ignoreArticles)
            }
            SettingsCard(title: "Plays") {
                r.choice("Count a song as played", "Decides what Most Played, Recently Played and smart playlists see.", CountPlay.allCases, \.countPlay, label: \.label)
            }
            SettingsCard(title: "Changes you make") {
                r.toggle("Write changes into the files", "Edited titles, covers and other tags are saved in the audio files, so other players see them.", \.writeTagsToFiles)
            }
        }
    }

    private func folders(_ manager: LibraryManager) -> some View {
        let f = manager.folders
        func bind(_ key: WritableKeyPath<ScanOptions, Bool>) -> Binding<Bool> {
            Binding(get: { f.options[keyPath: key] }, set: { f.options[keyPath: key] = $0 })
        }
        func open(_ section: String) { manager.show(section); openWindow(id: AppWindows.library) }
        return SettingsCard(title: "Music folders") {
            HStack(spacing: 10) {
                Text(f.folders.isEmpty ? "No folders added yet" : f.folders.map(\.name).joined(separator: ", "))
                    .styledFont(SettingsType.font(12)).foregroundStyle(f.folders.isEmpty ? skin.textTertiary : skin.textPrimary).lineLimit(1)
                Spacer(minLength: 10)
                PillButton(title: "Manage Folders", compact: true, id: "library-manage") { open("folders") }
            }
            .frame(minHeight: SettingsType.rowHeight)
            SettingsRowDivider()
            SettingsToggleRow(title: "Look for new music when i2s opens", isOn: bind(\.scanOnLaunch), reset: { f.options.scanOnLaunch = true })
            SettingsRowDivider()
            SettingsToggleRow(title: "Notice changes as they happen", subtitle: "Watches your folders while i2s is open.", isOn: bind(\.watchFolders),
                              reset: { f.options.watchFolders = true })
        }
    }
}

/// What the Privacy page can erase.
enum ErasedData: String, Sendable { case history, plays }

/// Lookups, the listening history, the data folder and a copy of it.
struct PrivacyPage: View {
    let settings: AppSettings
    let library: MusicLibrary?
    let history: ListenHistory?
    @State private var saved: String?
    @State private var problem: String?
    @Environment(\.skin) private var skin
    @Environment(\.appUI) private var ui

    var body: some View {
        let r = SettingsRows(settings: settings)
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Online") {
                Text("Your library, plays and settings stay on this computer. i2s goes online only when you ask for lyrics or a cover, and then sends the song's title, artist, album and length.")
                    .styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 4, trailing: 0))
                    .accessibilityIdentifier("settings-privacy")
                SettingsRowDivider()
                r.toggle("Allow online lookups", "Lyrics from LRCLIB and lyrics.ovh, covers from the iTunes Store. Off, i2s never goes online.", \.onlineLookups)
            }
            SettingsCard(title: "What i2s remembers") {
                r.toggle("Keep a listening history", "Feeds your Profile page. Off keeps what is there and adds nothing.", \.keepHistory)
                if let history {
                    SettingsRowDivider()
                    row(history.listens.isEmpty ? "The history is empty" : "\(Format.grouped(history.listens.count)) listens in the history") {
                        PillButton(title: "Clear History", compact: true, enabled: !history.listens.isEmpty, id: "clear-history") { ui?.erasing = .history }
                    }
                }
                if let library {
                    SettingsRowDivider()
                    row("Play counts of your songs") { PillButton(title: "Reset Plays", compact: true, id: "clear-plays") { ui?.erasing = .plays } }
                }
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
                    SettingsRowDivider()
                    HStack(spacing: 6) {
                        Text(problem ?? saved.map { "Saved as " + Path.fileName($0) } ?? "Back up").styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1)
                        HelpMark("Copies the library, playlists, plays, themes and settings to a folder you choose, not the music. To go back, quit i2s and put the files into the folder above.")
                        Spacer(minLength: 10)
                        if let saved { PillButton(title: "Show", compact: true, id: "backup-show") { Platform.workspace.reveal(saved) } }
                        PillButton(title: "Back Up…", compact: true, id: "backup") { backUp(library) }
                    }
                    .frame(minHeight: SettingsType.rowHeight)
                }
            }
        }
    }

    private func row<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Text(title).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1)
            Spacer(minLength: 10)
            trailing()
        }
        .frame(minHeight: SettingsType.rowHeight)
    }

    private func backUp(_ library: MusicLibrary) {
        let settings = settings
        Platform.fileDialogs.openFolder(FileDialogOptions(title: "Back Up To")) { folder in
            guard let folder else { return }
            // What is waiting to be written goes first, so the copy is current.
            library.saveNow()
            settings.saveNow()
            do {
                saved = try DataBackup.write(from: library.dataFolder, into: folder, day: DateFormat("yyyy-MM-dd").string(from: MusicLibrary.now(), in: Calendar.local),
                                             files: library.files)
                problem = nil
            } catch let error as FileError {
                saved = nil
                problem = "Not saved: \(error.message)"
            } catch {
                saved = nil
                problem = "Not saved"
            }
        }
    }
}

extension View {
    /// The questions before anything is erased, over the whole Settings window.
    @MainActor func privacySheets(_ ui: AppUI, library: MusicLibrary?, history: ListenHistory?, skin: Skin) -> some View {
        let what = ui.erasing
        return environment(\.appUI, ui)
            .polymerSheet(isPresented: Binding(get: { ui.erasing != nil }, set: { if !$0 { ui.erasing = nil } }),
                          title: what == .plays ? "Reset every play count?" : "Clear the listening history?", width: 440, buttons: [
                            SheetButton("Cancel", role: .cancel),
                            SheetButton(what == .plays ? "Reset All Plays" : "Erase History", role: .destructive) {
                                if what == .plays { library?.clearPlays() } else { history?.clear() }
                            },
                          ]) {
                Text(what == .plays ? "Most Played, Recently Played and On repeat start over. Likes, playlists and the listening history stay. This can’t be undone."
                     : "Your Profile page starts over. Play counts, likes and playlists stay. This can’t be undone.")
                    .styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
            }
    }
}
