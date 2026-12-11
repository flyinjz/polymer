import Polymer

// Ported from meimei macOS/Views/Settings/IconSettings.swift: icon pack tiles, icon size, and the
// per-icon editor (every role, and a browser to change any one). Difference: meimei listed every
// glyph of the symbols font by its PostScript name (CoreText); Polymer has no glyph names, so the
// browser lists the code points of every pack table, named by pack and role ("md play.fill").

/// Icon pack, size and per-icon choices (Settings → Appearance → Icons).
struct IconSettingsEditor: View {
    let settings: AppSettings
    @State private var editing = false
    @Environment(\.skin) private var skin

    static let previewRoles = ["play.fill", "pause.fill", "backward.fill", "shuffle", "repeat", "heart", "magnifyingglass", "gearshape"]

    var body: some View {
        let d = settings.data
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(IconPack.allCases, id: \.self) { pack in packTile(pack, selected: d.iconPack == pack) }
            }
            SettingsSliderRow(title: "Icon size", value: settings.binding(\.iconScale), range: 0.8...1.25,
                              reset: { settings.reset(\.iconScale) }) { "\(Int(($0 * 100).rounded()))%" }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    SettingsLabel(text: "Individual icons")
                    SettingsNote(text: d.iconOverrides.isEmpty ? "None changed" : "\(d.iconOverrides.count) changed")
                }
                Spacer()
                PillButton(title: "Edit Icons…", compact: true) { editing = true }
            }
        }
        .polymerSheet(isPresented: $editing, title: "Icons", width: 820, buttons: [SheetButton("Done", role: .primary)]) {
            IconOverridesSheet(settings: settings)
        }
    }

    private func packTile(_ pack: IconPack, selected: Bool) -> some View {
        Button { settings.data.iconPack = pack } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(pack.label).styledFont(SettingsType.font(11.5, bold: selected))
                    Spacer()
                    if selected { Text("[in use]").styledFont(SettingsType.font(10)).foregroundStyle(skin.accent) }
                }
                HStack(spacing: 9) {
                    ForEach(Self.previewRoles, id: \.self) { role in
                        Text((pack.table[role] ?? IconPackTables.material[role] ?? 0x25A1).glyphString).font(SettingsType.icon(14))
                    }
                }
                .foregroundStyle(selected ? skin.textPrimary : skin.textSecondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? skin.accent.opacity(0.1) : skin.textPrimary.opacity(0.03))
            .border(selected ? skin.accent.opacity(0.8) : skin.textPrimary.opacity(0.12), width: 1)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("settings-icon-pack-\(pack.rawValue)")
        .polymerContextMenu { [.action("Use \(pack.label)", checked: selected) { settings.data.iconPack = pack }] }
    }
}

/// Every icon role, and a browser of the packs' glyphs to change any one of them.
struct IconOverridesSheet: View {
    let settings: AppSettings
    @State private var selected = "play.fill"
    @State private var roleQuery = ""
    @State private var glyphQuery = ""
    @State private var set = "all"
    @Environment(\.skin) private var skin

    static let sets: [(id: String, label: String)] = [
        ("all", "All"), ("md", "Material"), ("cod", "Codicons"), ("fa", "Font Awesome"), ("oct", "Octicons"),
    ]

    /// Every code point of every pack, with a name ("md play.fill"); built once.
    static let glyphs: [(code: UInt32, name: String)] = {
        var seen = Set<UInt32>(), out: [(UInt32, String)] = []
        let packs: [(String, IconPack)] = [("md", .material), ("md", .materialOutline), ("md", .materialFilled), ("md", .materialCircle),
                                          ("md", .materialBox), ("cod", .codicons), ("fa", .fontAwesome), ("oct", .octicons)]
        for (prefix, pack) in packs {
            for (role, code) in pack.table.sorted(by: { $0.key < $1.key }) where seen.insert(code).inserted {
                out.append((code, prefix + " " + role))
            }
        }
        return out
    }()

    var body: some View {
        let theme = IconTheme.shared
        HStack(alignment: .top, spacing: Corners.inset) {
            roleList(theme)
                .padding(8)
                .frame(width: 260)
                .background(Color(white: 0, opacity: 0.08))
                .border(Color(white: 1, opacity: 0.11), width: 1)
            browser(theme)
                .padding(10)
                .background(Color(white: 0, opacity: 0.14))
                .border(Color(white: 1, opacity: 0.11), width: 1)
        }
        .frame(height: 470)
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0))
        .overlay(PillButton(title: "Reset All Icons", compact: true, enabled: !settings.data.iconOverrides.isEmpty) {
            settings.data.iconOverrides = [:]
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading))
    }

    private func roleList(_ theme: IconTheme) -> some View {
        VStack(spacing: 6) {
            DialogTextField(placeholder: "Find an icon", text: $roleQuery).accessibilityIdentifier("icons-find-role")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(roles, id: \.self) { role in
                        Button { selected = role } label: {
                            HStack(spacing: 10) {
                                Text(theme.glyph(role)).font(SettingsType.icon(15)).frame(width: 22)
                                Text(IconRoles.name(role)).styledFont(SettingsType.font(11.5)).lineLimit(1)
                                Spacer()
                                if settings.data.iconOverrides[role] != nil {
                                    Text("[custom]").styledFont(SettingsType.font(9.5)).foregroundStyle(skin.accent)
                                }
                            }
                            .padding(horizontal: 8)
                            .frame(height: 28)
                            .background(role == selected ? skin.selection.opacity(0.6) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("icon-role-\(role)")
                        .polymerContextMenu {
                            [.action("Use Pack Icon", enabled: settings.data.iconOverrides[role] != nil) { settings.data.iconOverrides[role] = nil }]
                        }
                    }
                }
            }
        }
    }

    private func browser(_ theme: IconTheme) -> some View {
        let shown = filtered
        let current = theme.code(for: selected)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(theme.glyph(selected)).font(SettingsType.icon(34))
                    .frame(width: 52, height: 52)
                    .border(skin.textPrimary.opacity(0.14), width: 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(IconRoles.name(selected)).styledFont(SettingsType.font(12.5, bold: true))
                    Text(IconRoles.usedFor(selected)).styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textSecondary)
                    Text(currentName(theme)).styledFont(SettingsType.font(10)).foregroundStyle(skin.textTertiary)
                }
                Spacer()
                PillButton(title: "Use Pack Icon", compact: true, enabled: settings.data.iconOverrides[selected] != nil) {
                    settings.data.iconOverrides[selected] = nil
                }
            }
            HStack(spacing: 6) {
                DialogTextField(placeholder: "Search \(Self.glyphs.count) glyphs (e.g. play, heart, folder)", text: $glyphQuery)
                    .accessibilityIdentifier("icons-find-glyph")
                DialogMenu(options: Self.sets.map(\.id), selection: $set, label: { id in Self.sets.first { $0.id == id }?.label ?? "All" },
                           id: "icons-set")
                    .frame(width: 140)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 4), count: 12), spacing: 4) {
                    ForEach(shown, id: \.code) { g in
                        let on = current == g.code
                        Text(g.code.glyphString).font(SettingsType.icon(18))
                            .frame(width: 40, height: 40)
                            .background(on ? skin.accent.opacity(0.18) : skin.textPrimary.opacity(0.03))
                            .border(on ? skin.accent : skin.textPrimary.opacity(0.08), width: 1)
                            .contentShape(Rectangle())
                            .onTapGesture { settings.data.iconOverrides[selected] = g.code }
                            .help(g.name)
                    }
                }
            }
            Text("\(shown.count) shown" + (shown.count == 600 ? " (refine the search to see more)" : ""))
                .styledFont(SettingsType.font(10.5)).foregroundStyle(skin.textTertiary)
        }
    }

    /// Roles in name order, matched by name, place or role id.
    private var roles: [String] {
        let q = Collation.fold(roleQuery)
        return IconTheme.roles
            .filter { r in q.isEmpty || [IconRoles.name(r), IconRoles.usedFor(r), r].contains { Collation.fold($0).contains(q) } }
            .sorted { Collation.compare(IconRoles.name($0), IconRoles.name($1)) == .less }
    }

    private func currentName(_ theme: IconTheme) -> String {
        guard let code = theme.code(for: selected) else { return "" }
        let name = Self.glyphs.first { $0.code == code }?.name ?? "U+" + Format.hex(UInt64(code), width: 4)
        return (settings.data.iconOverrides[selected] != nil ? "custom · " : "\(theme.pack.label) · ") + name
    }

    /// Matches by words in the glyph name; capped so the grid stays light.
    private var filtered: [(code: UInt32, name: String)] {
        let words = glyphQuery.lowercased().split(separator: " ").map(String.init)
        let hits = Self.glyphs.filter { g in
            (set == "all" || g.name.hasPrefix(set + " ")) && words.allSatisfy { g.name.contains($0) }
        }
        return Array(hits.prefix(600))
    }
}
