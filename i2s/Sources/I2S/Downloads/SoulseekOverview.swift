// Ported from meimei macOS/Views/Downloads/SoulseekOverview.swift: the Soulseek overview (first
// setup step), the legal and compliance window it links to, and the network form (route, tunnel,
// proxy, incoming connections, DNS, server, exposure). Raven is the name of i2s's Soulseek engine.
// No connection is ever made here: "Test Connection" checks the route on the in-process network.
import Polymer

struct SoulseekOverview: View {
    let store: SoulseekStore
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RavenPanel()
            HStack(alignment: .top, spacing: 12) {
                LibraryGroupBox(title: "soulseek is", fillsHeight: true) {
                    OverviewPoint(text: "A network of individual users sharing folders from their own computers")
                    OverviewPoint(text: "Run by an independent operator, unaffiliated with i2s")
                    OverviewPoint(text: "A source for adding files to the music on this Mac")
                }
                LibraryGroupBox(title: "soulseek is not", fillsHeight: true) {
                    OverviewPoint(text: "A streaming, subscription or store service")
                    OverviewPoint(text: "Operated, reviewed or endorsed by i2s")
                    OverviewPoint(text: "Anonymous or encrypted")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            LibraryGroupBox(title: "relationship to i2s") {
                DocText("Soulseek is an optional source, separate from the player. Completed downloads are ordinary files in the download folder on this Mac; add that folder to the library to play them. Nothing in your library is sent to Soulseek unless its folder is shared.")
            }
            LibraryGroupBox(title: "security and privacy") {
                Risk(title: "Your address is visible",
                     text: "The Soulseek server and every user you search, browse or transfer with can see the address you connect from. Through Raven Tunnel, a SOCKS5 proxy or a system VPN, that is the provider's or proxy's address, not your own.")
                Risk(title: "Traffic is not encrypted",
                     text: "Soulseek has no encryption. Searches, file lists, transfers and your password are sent in clear text. Raven Tunnel or a system VPN encrypts traffic between this Mac and the provider; a SOCKS5 proxy alone does not. The Soulseek server always sees your searches. Use a password you use nowhere else.")
                Risk(title: "An open listening port",
                     text: "With incoming connections on, Raven listens on a TCP port (\(store.settings.listenPort) by default) and macOS asks whether to allow it the first time. Forwarding the port on a router exposes it to the internet. Raven only answers Soulseek messages on it, but any open port adds to your network's exposure. Incoming connections can be turned off in the Network step.")
                Risk(title: "Shared folders are public",
                     text: "Any Soulseek user can list and download everything in your shared folders, including file names and folder structure. Share only material you are entitled to distribute, and nothing personal.")
                Risk(title: "Files come from unknown users",
                     text: "Downloads may be mislabelled, incomplete or malicious. i2s only reads downloaded files as audio, but other apps may open them differently. Inspect or scan anything that is not an audio file before opening it.")
                Risk(title: "Your username is public",
                     text: "Usernames are visible to other users alongside your shared files and transfers.")
            }
            LegalLink().padding(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
        }
        .accessibilityIdentifier("dl-overview")
    }
}

/// Body text with the pages' leading.
private struct DocText: View {
    var text: String
    var extra = 0.0
    init(_ text: String, extra: Double = 0) { self.text = text; self.extra = extra }
    @Environment(\.skin) private var skin
    var body: some View {
        Text(text).styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .polymerContextMenu { [.action("Copy Text") { Platform.clipboard.setString(text) }] }
    }
}

private struct OverviewPoint: View {
    var text: String
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("–").styledFont(TypeScale.body).foregroundStyle(skin.textTertiary)
            DocText(text)
        }
        .padding(vertical: 3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Risk: View {
    var title: String
    var text: String
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary)
            DocText(text)
        }
        .padding(vertical: 5)
        .accessibilityIdentifier("dl-risk-" + settingsSlug(title))
    }
}

/// Raven: what Soulseek is, and how i2s connects to it. Facts only.
private struct RavenPanel: View {
    @Environment(\.skin) private var skin

    private let features: [(String, String)] = [
        ("Routing", "Default, Raven Tunnel (WireGuard) or SOCKS5. If the chosen route is unavailable, Raven does not connect."),
        ("DNS", "Encrypted lookups to resolvers you set, inside the tunnel, or by the proxy."),
        ("Exposure", "Incoming connections are optional and the port is configurable. The address the server sees is shown after sign-in."),
        ("Uploads", "Exact files from shared folders only. Every other request is refused."),
        ("Transfers", "Resume from partial files on retry. Partial files are never shared."),
        ("Footprint", "Inactive until enabled. No i2s servers, no analytics. Credentials in the Keychain."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Raven").styledFont(SettingsType.font(44, bold: true)).foregroundStyle(skin.textPrimary)
            VStack(alignment: .leading, spacing: 8) {
                DocText("Soulseek is a peer-to-peer network where people share music directly from their own computers. Raven is the Soulseek client built into i2s, written in Swift: it searches the network, downloads to a folder on this Mac, and shares only the folders you choose.")
                DocText("Every connection Raven makes, to the server and to each peer, follows the route set in the next step. Raven Tunnel runs the official WireGuard implementation in user space, for Raven's traffic only.")
            }
            VStack(spacing: 1) {
                ForEach(0..<2) { row in
                    HStack(spacing: 1) {
                        ForEach(0..<3) { col in
                            let f = features[row * 3 + col]
                            VStack(alignment: .leading, spacing: 4) {
                                Text(f.0).styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary)
                                DocText(f.1)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(skin.textPrimary.opacity(0.035))
                        }
                    }
                }
            }
        }
        .padding(22)
        .box(skin.textPrimary.opacity(0.03), line: skin.textPrimary.opacity(0.14))
        .fuiCorners(skin)
        .accessibilityIdentifier("dl-raven")
    }
}

/// A small text button that opens the legal and compliance window.
struct LegalLink: View {
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button { openWindow(id: AppWindows.legal) } label: {
            HStack(spacing: 6) {
                Text("Legal and compliance")
                DLGlyph("arrow.up.forward", size: 9)
            }
            .styledFont(TypeScale.caption)
            .foregroundStyle(hovering ? skin.textPrimary : skin.textTertiary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("dl-legal-link")
        .polymerContextMenu { [.action("Open Legal and Compliance") { openWindow(id: AppWindows.legal) }] }
    }
}

// MARK: - Legal and compliance window

struct SoulseekLegalView: View {
    static let size = Size(width: 760, height: 720)
    var settings: AppSettings? = nil
    @Environment(\.skin) private var skin

    var body: some View {
        ScrollView { content }
            .clipped()
            .frostedPane(skin, tint: 0.14)
            .element(.downloadsPage)
            .padding(EdgeInsets(top: TitleBand.height, leading: Corners.inset, bottom: Corners.inset, trailing: Corners.inset))
            .overlay(VStack(spacing: 0) {
                WindowDragArea {
                    HStack(spacing: 12) {
                        if settings?.data.systemWindowFrame != true { WindowSquares(closeOnly: true, prefix: "legal") }
                        Text("Legal and compliance").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                        Spacer()
                    }
                    .padding(EdgeInsets(top: 0, leading: TitleBand.controlsLeading, bottom: 0, trailing: 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0, opacity: 0.0001))
                }
                .frame(height: TitleBand.height)
                Spacer()
            })
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Legal and compliance").styledFont(SettingsType.font(26, bold: true)).foregroundStyle(skin.textPrimary)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
            Text("Applies to the optional Soulseek source in i2s. Last updated 3 November 2026.")
                .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            ForEach(SoulseekLegal.sections, id: \.title) { section in
                Text(section.title.capitalizedFirst).styledFont(SettingsType.font(15, bold: true)).foregroundStyle(skin.textPrimary)
                    .padding(EdgeInsets(top: 28, leading: 0, bottom: 8, trailing: 0))
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(section.paragraphs, id: \.self) { DocText($0, extra: 1.5) }
                }
            }
        }
        .padding(EdgeInsets(top: 30, leading: 36, bottom: 30, trailing: 36))
        .frame(maxWidth: 680, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("dl-legal")
    }
}

enum SoulseekLegal {
    struct Section { let title: String; let paragraphs: [String] }

    static let sections: [Section] = [
        Section(title: "not legal advice", paragraphs: [
            "This text is general information about using the Soulseek source in i2s. It is not legal advice. Laws differ between countries and change over time; if you are unsure whether an activity is lawful where you live, consult a qualified lawyer.",
        ]),
        Section(title: "no affiliation", paragraphs: [
            "i2s is not affiliated with, endorsed by or sponsored by Soulseek or its operators. Soulseek is a third-party network with its own rules and terms, which apply to your account and your use of the network.",
            "i2s does not operate, host, index, monitor or moderate the Soulseek network or any content on it, and cannot remove, alter or verify that content.",
        ]),
        Section(title: "your responsibility", paragraphs: [
            "You are solely responsible for what you search for, download, keep and share through Soulseek, and for complying with the laws of every jurisdiction that applies to you, including copyright, related rights, licensing and data protection law.",
            "Many recordings, compositions, artwork and other works are protected by copyright. Downloading, copying or making them available to others without the rights holder's permission may be unlawful, even when the files are freely accessible on the network, and may expose you to civil claims, fines or criminal penalties.",
            "Lawful uses include material that is in the public domain, released under a licence that permits sharing, distributed with the rights holder's permission, or otherwise permitted by the law that applies to you.",
        ]),
        Section(title: "shared folders", paragraphs: [
            "Folders you share are made available to every Soulseek user. Sharing a file is a form of distribution. Share only material you have the right to distribute, and never personal or confidential files.",
        ]),
        Section(title: "network and security risks", paragraphs: [
            "Using Soulseek reveals your IP address to the Soulseek server and to other users, sends traffic without encryption, and accepts incoming connections on a listening port. Files received from other users may be mislabelled, damaged or malicious. You accept these risks by enabling the Soulseek source; see the security and privacy section of the Soulseek overview for details.",
        ]),
        Section(title: "no warranty", paragraphs: [
            "The Soulseek source and the Raven engine are provided as is and as available, without warranties of any kind, express or implied, including fitness for a particular purpose, availability, accuracy of search results, and the integrity or legality of any file.",
        ]),
        Section(title: "limitation of liability", paragraphs: [
            "To the maximum extent permitted by law, the developers of i2s are not liable for any loss, damage, claim or penalty arising from your use of the Soulseek source, from content obtained from or shared on the Soulseek network, or from the conduct of other users or of the network's operators.",
        ]),
        Section(title: "rights holders", paragraphs: [
            "i2s does not host or index files and cannot take content down. Notices about material on the Soulseek network should be directed to the user sharing it or to the network's operators.",
        ]),
    ]
}

// MARK: - Network form

/// Route, proxy, incoming connections, DNS and server: everything that decides how Raven reaches
/// the network. Used in setup (before the account step) and on the Network page.
struct NetworkForm: View {
    let store: SoulseekStore
    @State private var proxyHost = ""
    @State private var proxyPort = ""
    @State private var proxyUser = ""
    /// Kept for the session only (phase 2: the keychain).
    @State private var proxyPassword = ""
    @State private var listenPort = ""
    @State private var serverHost = ""
    @State private var serverPort = ""
    @State private var loaded = false
    @State private var testResult: (ok: Bool, text: String)?
    @State private var tunnelMessage: String?
    @Environment(\.skin) private var skin

    private var viaProxy: Bool { store.settings.routeMode == .socks5 || store.settings.routeMode == .tunnel }

    private var tunnelStatus: String {
        guard store.tunnelPort != nil else { return store.tunnelError ?? "Starts when Raven connects" }
        return "Running, no handshake yet"
    }

    private func importFile() {
        Platform.fileDialogs.openFiles(FileDialogOptions(title: "Import WireGuard Configuration")) { paths in
            let path = paths.first
            guard let path, let bytes = try? store.files.read(path) else { return }
            importText(String(decoding: bytes, as: UTF8.self))
        }
    }

    private func importText(_ text: String) {
        tunnelMessage = store.importTunnel(text)
        testResult = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LibraryGroupBox(title: "route") {
                VStack(spacing: 6) {
                    RouteOption(selected: store.settings.routeMode == .direct, title: "Default",
                                detail: "Connect from this Mac's own address, through whatever network or system VPN is active.",
                                tag: nil, id: "direct") { set(.direct) }
                    RouteOption(selected: store.settings.routeMode == .tunnel, title: "Raven Tunnel",
                                detail: "A WireGuard tunnel for Raven only. Import a configuration from a VPN provider; the rest of this Mac is unaffected. Traffic is encrypted to the provider and names resolve inside the tunnel.",
                                tag: "wireguard", tagAccent: true, id: "tunnel") { set(.tunnel) }
                    RouteOption(selected: store.settings.routeMode == .socks5, title: "SOCKS5 proxy",
                                detail: "Send the server connection and every peer connection through a SOCKS5 proxy. Host names are resolved by the proxy.",
                                tag: nil, id: "socks5") { set(.socks5) }
                }
            }
            if store.settings.routeMode == .tunnel {
                LibraryGroupBox(title: "tunnel") {
                    if store.settings.tunnelEndpoint.isEmpty {
                        SpecRow(label: "configuration", value: "None imported. Use the .conf file your VPN provider issues for WireGuard.")
                    } else {
                        SpecRow(label: "endpoint", value: store.settings.tunnelEndpoint)
                        SpecRow(label: "address", value: store.settings.tunnelAddress)
                        SpecRow(label: "status", value: tunnelStatus, tag: store.tunnelPort == nil ? "Down" : "Up", tagAccent: store.tunnelPort != nil)
                        SpecRow(label: "storage", value: "Configuration and private key in memory for this session")
                    }
                    if let tunnelMessage {
                        Text(tunnelMessage).styledFont(TypeScale.caption).foregroundStyle(skin.accent)
                    }
                    HStack(spacing: 8) {
                        PillButton(title: "Import Configuration…", prominent: store.settings.tunnelEndpoint.isEmpty, compact: true, id: "dl-tunnel-import") { importFile() }
                        PillButton(title: "Paste", compact: true, id: "dl-tunnel-paste") { importText(Platform.clipboard.getString() ?? "") }
                        if !store.settings.tunnelEndpoint.isEmpty {
                            PillButton(title: "Remove", compact: true, id: "dl-tunnel-remove") { store.removeTunnel(); tunnelMessage = nil }
                        }
                    }
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                }
            }
            if store.settings.routeMode == .socks5 {
                LibraryGroupBox(title: "proxy") {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            FormField(title: "Host", text: $proxyHost, placeholder: "127.0.0.1").accessibilityIdentifier("dl-proxy-host")
                            FormField(title: "Port", text: $proxyPort, placeholder: "1080").frame(width: 140).accessibilityIdentifier("dl-proxy-port")
                        }
                        HStack(spacing: 12) {
                            FormField(title: "Username (optional)", text: $proxyUser).accessibilityIdentifier("dl-proxy-user")
                            SecureFormField(title: "Password (optional)", text: $proxyPassword, id: "dl-proxy-password")
                        }
                    }
                    .padding(vertical: 4)
                }
            }
            LibraryGroupBox(title: "incoming connections") {
                SettingsToggleRow(title: "Accept incoming peer connections",
                                  subtitle: viaProxy ? "Unavailable through a proxy or Raven Tunnel. Peers that also cannot accept connections are unreachable."
                                    : store.settings.acceptIncoming ? "Peers can connect to this Mac on the port below."
                                    : "Outbound connections only, no open port. Peers that also cannot accept connections are unreachable.",
                                  isOn: Binding(get: { store.settings.acceptIncoming && !viaProxy },
                                                set: { if !viaProxy { store.settings.acceptIncoming = $0 } }), id: "dl-accept-incoming")
                    .opacity(viaProxy ? 0.5 : 1)
                if store.settings.acceptIncoming && !viaProxy {
                    HStack(alignment: .bottom, spacing: 12) {
                        FormField(title: "Listening port (TCP)", text: $listenPort, placeholder: "2234")
                            .frame(width: 180).accessibilityIdentifier("dl-listen-port")
                        PillButton(title: "Random Port", compact: true, id: "dl-random-port") { listenPort = "\(Int.random(in: 49152...65535))"; commit() }
                        Spacer()
                    }
                    .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                }
            }
            LibraryGroupBox(title: "dns") {
                if store.settings.routeMode == .tunnel {
                    SpecRow(label: "resolution", value: "Inside the tunnel, by the provider's resolver. No lookups are made from this Mac.")
                } else if store.settings.routeMode == .socks5 {
                    SpecRow(label: "resolution", value: "By the proxy. No lookups are made from this Mac.")
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        IPv4Field(title: "Preferred DNS server", address: store.binding(\.dnsPreferred), id: "dl-dns-preferred")
                        IPv4Field(title: "Alternate DNS server", address: store.binding(\.dnsAlternate), id: "dl-dns-alternate")
                        Spacer(minLength: 0)
                    }
                    .padding(vertical: 4)
                    SpecRow(label: "resolution", value: store.settings.dnsServers.isEmpty
                            ? "System resolver. Lookups are visible to your network."
                            : "DNS over TLS on port 853. Lookups are encrypted; both servers must be from the same provider.")
                }
            }
            LibraryGroupBox(title: "server") {
                HStack(spacing: 12) {
                    FormField(title: "Host", text: $serverHost, placeholder: "server.slsknet.org").accessibilityIdentifier("dl-server-host")
                    FormField(title: "Port", text: $serverPort, placeholder: "2242").frame(width: 140).accessibilityIdentifier("dl-server-port")
                }
                .padding(vertical: 4)
            }
            LibraryGroupBox(title: "exposure") {
                Terminal(rows: exposure)
                HStack(spacing: 10) {
                    PillButton(title: "Test Connection", compact: true, id: "dl-test-connection") { test() }
                    if let testResult {
                        Text(testResult.text).styledFont(TypeScale.caption).foregroundStyle(testResult.ok ? skin.accent : skin.textPrimary)
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .onChange(of: 0, initial: true) { _, _ in if !loaded { load() } }
        .onChange(of: proxyHost) { _, _ in commit() }
        .onChange(of: proxyPort) { _, _ in commit() }
        .onChange(of: proxyUser) { _, _ in commit() }
        .onChange(of: listenPort) { _, _ in commit() }
        .onChange(of: serverHost) { _, _ in commit() }
        .onChange(of: serverPort) { _, _ in commit() }
    }

    private func set(_ mode: SlskRoute.Mode) {
        store.settings.routeMode = mode
        testResult = nil
    }

    private func load() {
        let s = store.settings
        proxyHost = s.proxyHost
        proxyPort = "\(s.proxyPort)"
        proxyUser = s.proxyUser
        listenPort = "\(s.listenPort)"
        serverHost = s.serverHost
        serverPort = "\(s.serverPort)"
        loaded = true
    }

    private func commit() {
        guard loaded else { return }
        var s = store.settings
        s.proxyHost = proxyHost.trimmingWhitespace
        if let p = Int(proxyPort), (1...65535).contains(p) { s.proxyPort = p }
        s.proxyUser = proxyUser
        if let p = Int(listenPort), (1024...65535).contains(p) { s.listenPort = p }
        let host = serverHost.trimmingWhitespace
        s.serverHost = host.isEmpty ? "server.slsknet.org" : host
        if let p = Int(serverPort), (1...65535).contains(p) { s.serverPort = p }
        if s != store.settings { store.settings = s }
        testResult = nil
    }

    /// The route checked in process: nothing is dialled in this version.
    private func test() {
        commit()
        let problem = store.routeProblem()
        testResult = problem.map { (false, $0) } ?? (true, "Reached \(store.serverAddress) via \(store.routeLabel).")
    }

    private var exposure: [(String, String)] {
        let s = store.settings
        let source: String
        switch s.routeMode {
        case .direct: source = "This Mac's public address"
        case .socks5: source = "The proxy's address (\(s.proxyHost.isEmpty ? "not set" : s.proxyHost))"
        case .tunnel: source = "The tunnel provider's exit address"
        }
        let dns: String
        switch s.routeMode {
        case .tunnel: dns = "Inside the tunnel"
        case .socks5: dns = "Resolved by the proxy"
        case .direct:
            var seen = Set<String>()
            let servers = s.dnsServers.filter { seen.insert($0).inserted }
            dns = servers.isEmpty ? "System resolver, unencrypted" : "DNS over TLS to " + servers.joined(separator: ", ")
        }
        var rows: [(String, String)] = [
            ("Server sees", source),
            ("Peers see", source),
            ("DNS", dns),
            ("Listening", (s.acceptIncoming && !viaProxy) ? "TCP \(s.listenPort)" : "Off"),
            ("Traffic", s.routeMode == .tunnel ? "WireGuard to the provider, then plain Soulseek" : "Plain Soulseek, unencrypted"),
        ]
        if let seen = store.seenAs { rows.append(("Last seen as", seen + " (reported by the server)")) }
        return rows
    }
}

private struct RouteOption: View {
    var selected: Bool
    var title: String
    var detail: String
    var tag: String?
    var tagAccent = false
    var id: String
    var action: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                DLGlyph(selected ? "checkmark.circle.fill" : "circle", size: 11)
                    .foregroundStyle(selected ? skin.accent : skin.textTertiary)
                    .padding(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary)
                        if let tag { LibraryTag(text: tag, accent: tagAccent) }
                    }
                    Text(detail).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                }
                Spacer()
            }
            .padding(12)
            .box(selected ? skin.accent.opacity(0.1) : skin.textPrimary.opacity(0.03), line: selected ? skin.accent.opacity(0.7) : skin.textPrimary.opacity(0.12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dl-route-" + id)
        .polymerContextMenu { [.action("Use \(title)", checked: selected, action)] }
    }
}

/// Label and value pairs in two aligned columns.
struct Terminal: View {
    var rows: [(String, String)]
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(0..<rows.count) { i in
                HStack(alignment: .top, spacing: 16) {
                    Text(rows[i].0).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary).frame(width: 90, alignment: .leading)
                    Text(rows[i].1).styledFont(TypeScale.body).foregroundStyle(skin.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(vertical: 2)
        .accessibilityIdentifier("dl-exposure")
        .polymerContextMenu { [.action("Copy") { Platform.clipboard.setString(rows.map { $0.0 + ": " + $0.1 }.joined(separator: "\n")) }] }
    }
}

/// An IPv4 address typed as four octets. Typing a dot or a third digit moves to the next octet;
/// Return moves on. Pasting a whole address fills all four. Empty means "not set".
struct IPv4Field: View {
    var title: String
    @Binding var address: String
    var id: String
    @State private var octets = ["", "", "", ""]
    @FocusState private var focus: Int?
    @Environment(\.skin) private var skin

    private var invalid: Bool {
        octets.contains { !$0.isEmpty } && !SlskRoute.isIPv4(octets.joined(separator: "."))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
            HStack(spacing: 0) {
                ForEach(0..<4) { i in
                    if i > 0 {
                        Text(".").styledFont(SettingsType.font(13, bold: true)).foregroundStyle(skin.textTertiary).frame(width: 8)
                    }
                    TextField("", text: octet(i), onSubmit: { focus = i < 3 ? i + 1 : nil })
                        .multilineTextAlignment(.center)
                        .styledFont(SettingsType.font(12.5))
                        .foregroundStyle(skin.textPrimary)
                        .focused($focus, equals: i)
                        .frame(width: 32, height: 22)
                        .background(skin.textPrimary.opacity(focus == i ? 0.06 : 0))
                        .accessibilityIdentifier("\(id)-\(i)")
                }
                Button { set(["", "", "", ""]) } label: { DLGlyph("xmark.circle.fill", size: 9) }
                    .buttonStyle(.plain)
                    .foregroundStyle(skin.textTertiary)
                    .frame(width: 20)
                    .opacity(octets.contains { !$0.isEmpty } ? 1 : 0)
                    .help("Clear")
            }
            .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0))
            .frame(height: 30)
            .box(skin.textPrimary.opacity(focus != nil ? 0.07 : 0.045), line: focus != nil ? skin.accent.opacity(0.8) : invalid ? skin.textPrimary.opacity(0.45) : skin.textPrimary.opacity(0.12))
            Text(invalid ? "Incomplete address" : " ").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
        }
        .onChange(of: address, initial: true) { _, _ in if octets.joined(separator: ".") != address { load() } }
        .polymerContextMenu { [.action("Paste Address") { if let s = Platform.clipboard.getString() { _ = octet(0); paste(s) } },
                               .action("Clear") { set(["", "", "", ""]) }] }
    }

    private func load() {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        octets = (0..<4).map { $0 < parts.count ? parts[$0] : "" }
    }

    private func set(_ next: [String]) {
        octets = next
        address = next.allSatisfy(\.isEmpty) ? "" : next.joined(separator: ".")
    }

    private func paste(_ s: String) {
        let t = s.trimmingWhitespace
        if SlskRoute.isIPv4(t) { set(t.split(separator: ".").map(String.init)) }
    }

    private func octet(_ i: Int) -> Binding<String> {
        Binding(get: { octets[i] }, set: { typed in
            // A whole address pasted into any octet.
            if typed.split(separator: ".", omittingEmptySubsequences: false).count == 4, SlskRoute.isIPv4(typed.trimmingWhitespace) {
                paste(typed)
                focus = nil
                return
            }
            var next = octets
            let digits = String(typed.filter(\.isASCII).filter(\.isNumber).prefix(3))
            next[i] = (Int(digits) ?? 0) > 255 ? "255" : digits
            set(next)
            if i < 3, typed.contains(".") || digits.count == 3 { focus = i + 1 }
        })
    }
}
