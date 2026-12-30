import Polymer

/// Settings, Services: connect Apple Music and Spotify, choose what i2s shows, read it again.
struct ServicesPage: View {
    let hub: ServiceHub
    @Environment(\.skin) private var skin

    var body: some View {
        let hub = hub
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard(title: "Listen from") {
                source(nil, "Your files", hub.showing == nil ? "Showing" : nil)
                ForEach(StreamingKind.allCases.filter { hub.connected.contains($0) }) { kind in
                    SettingsRowDivider()
                    source(kind, kind.name, hub.showing == kind ? "Showing" : nil)
                }
            }
            SettingsCard(title: "Apple Music") { appleMusic }
            SettingsCard(title: "Spotify") { spotify }
            SettingsNote(text: "Services play through their own apps, so the equalizer, crossfade and volume leveling apply only to your files. One service shows at a time, and Spotify shows no lyrics: its terms ask for both.")
        }
    }

    private func source(_ kind: StreamingKind?, _ name: String, _ state: String?) -> some View {
        let hub = hub
        return row(name) {
            if let state {
                SettingsLabel(text: state, size: 11, secondary: true)
            } else {
                PillButton(title: "Show", compact: true, id: "service-show-" + (kind?.rawValue ?? "files")) { hub.show(kind) }
            }
        }
    }

    @ViewBuilder private var appleMusic: some View {
        if hub.isAvailable(.appleMusic) {
            status(.appleMusic, "Your library and playlists from the Music app, played by it. macOS asks you to allow this once.")
        } else {
            SettingsNote(text: "Apple Music needs the Music app on a Mac.")
        }
    }

    @ViewBuilder private var spotify: some View {
        let hub = hub
        if hub.isAvailable(.spotify) {
            if !hub.connected.contains(.spotify) {
                SettingsNote(text: "Needs Spotify Premium, the Spotify app, and a client ID of your own. On the Spotify dashboard, create an app with the redirect address \(SpotifyAccount.callback) and the Web API, then paste its client ID here.")
                row("Client ID") {
                    DialogTextField(placeholder: "Client ID", text: Binding(get: { hub.spotifyClient }, set: { hub.spotifyClient = $0 }))
                        .frame(width: 280)
                        .accessibilityIdentifier("spotify-client")
                }
                row("Spotify dashboard") {
                    PillButton(title: "Open", compact: true, id: "spotify-dashboard") { Platform.workspace.openAddress("https://developer.spotify.com/dashboard") }
                }
                SettingsRowDivider()
            }
            status(.spotify, "Your liked songs, saved albums and playlists, played by the Spotify app.",
                   enabled: !hub.spotifyClient.trimmingSpaces.isEmpty)
        } else {
            SettingsNote(text: "Spotify works on the Mac only, for now.")
        }
    }

    @ViewBuilder private func status(_ kind: StreamingKind, _ what: String, enabled: Bool = true) -> some View {
        let hub = hub, connected = hub.connected.contains(kind), work = hub.work[kind]
        row(connected ? (work.map(Self.words) ?? "\(Format.grouped(hub.library(for: kind).trackCount)) songs") : (work.map(Self.words) ?? "Not connected")) {
            HStack(spacing: 8) {
                if connected {
                    PillButton(title: "Read Again", compact: true, enabled: work == nil, id: "service-read-" + kind.rawValue) { hub.refresh(kind) }
                    if hub.problems[kind] != nil, kind == .spotify {
                        PillButton(title: "Sign In Again", compact: true, enabled: work == nil, id: "service-again-" + kind.rawValue) { hub.connect(kind) }
                    }
                    PillButton(title: "Disconnect", compact: true, id: "service-disconnect-" + kind.rawValue) { hub.disconnect(kind) }
                } else {
                    PillButton(title: "Connect", prominent: true, compact: true, enabled: enabled && work == nil, id: "service-connect-" + kind.rawValue) { hub.connect(kind) }
                }
            }
        }
        if let problem = hub.problems[kind] { SettingsNote(text: problem) } else if !connected { SettingsNote(text: what) }
    }

    static func words(_ w: ServiceHub.Work) -> String {
        switch w {
        case .connecting: "Connecting…"
        case .reading(0): "Reading your library…"
        case .reading(let n): "Reading your library… \(Format.grouped(n)) songs"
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
}
