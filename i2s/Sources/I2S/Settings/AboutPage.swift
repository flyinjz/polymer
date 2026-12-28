import Polymer

// Settings → About: the app and its version, its legal notices, and the license of every part others made.

enum AppInfo {
    /// Kept in step with `Tools/build_app.sh`.
    static let version = "0.2.0"

    static var system: String {
        switch Platform.operatingSystem { case .macOS: "macOS"; case .windows: "Windows"; case .linux: "Linux"; case .iOS: "iOS"; case .headless: "Headless" }
    }
}

/// A part of i2s that someone else made. `file` is its license in `Resources/Fonts/Licenses`.
struct Attribution: Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String, by: String, license: String, file: String

    static let typefaces: [Attribution] = [
        .init(name: "IBM Plex Sans", by: "IBM", license: "OFL 1.1", file: "IBMPlexSans"),
        .init(name: "Inter", by: "The Inter Project Authors", license: "OFL 1.1", file: "Inter"),
        .init(name: "Geist", by: "Vercel", license: "OFL 1.1", file: "Geist"),
        .init(name: "Geist Mono", by: "Vercel and basement.studio", license: "OFL 1.1", file: "GeistMono"),
        .init(name: "Space Grotesk", by: "Florian Karsten", license: "OFL 1.1", file: "SpaceGrotesk"),
        .init(name: "Blex Mono", by: "IBM, patched by Nerd Fonts", license: "OFL 1.1", file: "IBMPlexMono"),
        .init(name: "JetBrains Mono", by: "JetBrains", license: "OFL 1.1", file: "JetBrainsMono"),
        .init(name: "Iosevka", by: "Renzhi Li (Belleve Invis)", license: "OFL 1.1", file: "Iosevka"),
        .init(name: "Commit Mono", by: "Eigil Nikolajsen", license: "OFL 1.1", file: "CommitMono"),
        .init(name: "SN Pro", by: "Supernotes", license: "OFL 1.1", file: "SNPro"),
        .init(name: "Monaspice Neon", by: "GitHub, patched by Nerd Fonts", license: "OFL 1.1", file: "Monaspace"),
        .init(name: "Doto", by: "The Doto Project Authors", license: "OFL 1.1", file: "Doto"),
    ]
    /// Listed once it is installed: its license comes with it.
    static let satoshi = Attribution(name: "Satoshi", by: "Indian Type Foundry", license: "Fontshare FFL", file: "Satoshi")
    static let icons: [Attribution] = [
        .init(name: "Phosphor", by: "Phosphor Icons", license: "MIT", file: "Phosphor"),
        .init(name: "Tabler Icons", by: "Paweł Kuna", license: "MIT", file: "Tabler"),
        .init(name: "Material Symbols", by: "Google", license: "Apache 2.0", file: "MaterialSymbols"),
        .init(name: "Remix Icon", by: "Remix Design", license: "Remix License 1.0", file: "Remix"),
        .init(name: "Carbon", by: "IBM", license: "Apache 2.0", file: "Carbon"),
        .init(name: "Symbols Nerd Font", by: "Ryan L McIntyre", license: "MIT", file: "NerdFontsSymbols"),
        .init(name: "Nerd Fonts", by: "Ryan L McIntyre", license: "MIT and OFL 1.1", file: "NerdFonts"),
        .init(name: "Material Design Icons", by: "Pictogrammers", license: "Apache 2.0", file: "MaterialDesignIcons"),
        .init(name: "Codicons", by: "Microsoft", license: "CC BY 4.0", file: "Codicons"),
        .init(name: "Font Awesome Free", by: "Fonticons", license: "CC BY 4.0", file: "FontAwesome"),
        .init(name: "Octicons", by: "GitHub", license: "MIT", file: "Octicons"),
    ]

    /// The license's text, nil when its file is missing.
    var text: String? {
        Platform.resource(named: Path.join("Fonts/Licenses", file + ".txt")).flatMap { try? Platform.files.read($0) }.map { String(decoding: $0.flatMap { $0 == 9 ? [32, 32, 32, 32] : [$0] }, as: UTF8.self) }
    }
}

struct AboutPage: View {
    let player: Player?
    /// The license being read, in place of the page.
    @State private var reading: Attribution?
    @State private var copied = false
    @Environment(\.skin) private var skin

    var body: some View {
        if let reading {
            LicenseText(part: reading) { self.reading = nil }
        } else {
            VStack(alignment: .leading, spacing: 22) {
                app
                SettingsCard(title: "Notices") {
                    notice("© 2026 pgr. All rights reserved.", id: "copyright")
                    notice("i2s is provided as is, without warranty of any kind. Keep a copy of files you care about, above all before you edit their tags.")
                    notice("i2s plays the files you already have. It includes no music and gives you no rights to any.")
                    notice("Product and company names belong to their owners. Naming them here does not mean they endorse i2s.")
                }
                SettingsCard(title: "Online services") {
                    service("LRCLIB", "Synced and plain lyrics", "lrclib.net")
                    SettingsRowDivider()
                    service("lyrics.ovh", "Plain lyrics", "lyrics.ovh")
                    SettingsRowDivider()
                    service("iTunes Search", "Album covers", "itunes.apple.com")
                    SettingsNote(text: "Asked only when you look something up, and i2s is not affiliated with them. Lyrics and covers belong to their owners.", top: 4)
                        .padding(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                }
                parts("Typefaces", Attribution.typefaces + (AppFontFamily.satoshi.isInstalled ? [Attribution.satoshi] : []))
                parts("Icons", Attribution.icons)
                SettingsNote(text: "Everything else, from the audio engine to the renderer, is i2s’s own code on Polymer.")
            }
        }
    }

    private var app: some View {
        HStack(spacing: 18) {
            if let icon = Self.icon { Image(icon).resizable().frame(width: 76, height: 76) }
            VStack(alignment: .leading, spacing: 4) {
                Text("i2s").styledFont(SettingsType.font(22, bold: true)).foregroundStyle(skin.textPrimary)
                Text("A music player for the files you own.").styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
                Text("Version \(AppInfo.version) for \(AppInfo.system)").styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textTertiary)
                    .accessibilityIdentifier("settings-about-version")
            }
            Spacer(minLength: 12)
            PillButton(title: copied ? "Copied" : "Copy Details", compact: true, id: "about-copy") {
                Platform.clipboard.setString(details)
                copied = true
            }
            .help("The version, system and output, for a bug report")
        }
    }

    /// What a bug report needs; nothing about the music itself but how much there is.
    private var details: String {
        var out = ["i2s \(AppInfo.version)", "System: \(AppInfo.system)"]
        if let player {
            out.append("Songs: \(player.library.trackCount)")
            out.append("Output: " + (player.options.device.isEmpty ? "system default" : player.options.device))
            if let error = player.error { out.append("Audio error: \(error)") }
        }
        return out.joined(separator: "\n")
    }

    private func notice(_ text: String, id: String = "notice") -> some View {
        Text(text).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .accessibilityIdentifier("settings-about-" + id)
    }

    private func service(_ name: String, _ what: String, _ host: String) -> some View {
        HStack {
            Text(name).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).frame(width: 140, alignment: .leading)
            Text(what).styledFont(SettingsType.font(12)).foregroundStyle(skin.textSecondary)
            Spacer()
            Text(host).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textTertiary)
        }
        .frame(minHeight: 28)
    }

    private func parts(_ title: String, _ list: [Attribution]) -> some View {
        SettingsCard(title: title) {
            ForEach(list) { a in PartRow(part: a) { reading = a } }
        }
    }

    /// The app's icon, read once.
    private static let icon: RenderImage? = Platform.resource(named: "AppIcon.png").flatMap { try? Platform.files.read($0) }
        .flatMap { try? RenderImage.decodeImage($0) }.map { RenderImage($0) }
}

private struct PartRow: View {
    let part: Attribution
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(part.name).styledFont(SettingsType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1).frame(width: 160, alignment: .leading)
                Text(part.by).styledFont(SettingsType.font(12)).foregroundStyle(skin.textTertiary).lineLimit(1)
                Spacer(minLength: 8)
                Text(part.license).styledFont(SettingsType.font(11.5)).foregroundStyle(hovering ? skin.textPrimary : skin.textSecondary).lineLimit(1).layoutPriority(1)
                Text(Glyph.role("chevron.right")).font(SettingsType.icon(10)).foregroundStyle(hovering ? skin.textPrimary : skin.textTertiary)
            }
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .onHover { hovering = $0 }
        .help("Read the license")
        .accessibilityIdentifier("settings-license-" + part.file)
        .polymerContextMenu { [.action("Read License") { action() }] }
    }
}

/// One license in full, with the way back.
private struct LicenseText: View {
    let part: Attribution
    let back: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        // Paragraphs apart: only the ones in view are laid out.
        let text = part.text ?? "The license file is missing from this copy of i2s."
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                PillButton(title: "Back", glyph: "chevron.left", compact: true, id: "license-back") { back() }
                Text(part.name).styledFont(SettingsType.font(14, bold: true)).foregroundStyle(skin.textPrimary)
                Text(part.license).styledFont(SettingsType.font(12)).foregroundStyle(skin.textTertiary)
                Spacer()
                PillButton(title: "Copy", compact: true, id: "license-copy") { Platform.clipboard.setString(text) }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<lines.count) { i in
                    Text(lines[i].isEmpty ? " " : lines[i]).styledFont(SettingsType.font(11.5)).foregroundStyle(skin.textSecondary)
                }
            }
            .accessibilityIdentifier("settings-license-text")
        }
    }
}
