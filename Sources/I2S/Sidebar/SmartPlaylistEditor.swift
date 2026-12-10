import Polymer

// Ported from meimei macOS/Views/Sidebar/SmartPlaylistEditor.swift (PlaylistEditorSheet): creates
// a playlist (manual or smart) or edits one. The sheet's title, subtitle, "N tracks match" and
// Cancel / Create (Save) are the Polymer sheet's (Library/LibrarySheets.swift); this is the form.

/// What the editor is editing; Create / Save writes it to the library.
@MainActor
@Observable
final class PlaylistDraft {
    @ObservationIgnored let library: MusicLibrary
    let existing: MusicPlaylist?
    /// Tracks a new manual playlist starts with (New Playlist from Selection).
    let initialTrackIDs: [UUID]
    var name = ""
    var isSmart = false
    var matchAll = true
    var rules: [SmartRule] = [SmartRule()]
    var order: SmartOrder = .library
    var limitEnabled = false
    var limit = "25"

    init(library: MusicLibrary, existing: MusicPlaylist?, initialTrackIDs: [UUID]) {
        self.library = library
        self.existing = existing
        self.initialTrackIDs = initialTrackIDs
        guard let existing else { return }
        name = existing.name
        isSmart = existing.isSmart
        matchAll = existing.matchAll
        rules = existing.rules.isEmpty ? [SmartRule()] : existing.rules
        order = existing.smartOrder
        if let l = existing.smartLimit {
            limitEnabled = true
            limit = String(l)
        }
    }

    var trimmedName: String { name.trimmingSpaces }

    var title: String {
        guard let existing else { return initialTrackIDs.isEmpty ? "New Playlist" : "New Playlist from Selection" }
        return existing.isSmart ? "Edit Smart Playlist" : "Rename Playlist"
    }

    var subtitle: String {
        if isSmart { return "Matches update automatically as your library changes." }
        if !initialTrackIDs.isEmpty { return initialTrackIDs.count == 1 ? "Starts with 1 track." : "Starts with \(initialTrackIDs.count) tracks." }
        return "Add tracks by dragging them onto it, or right-click \u{2192} Add to Playlist."
    }

    var limitValue: Int? { limitEnabled ? Int(limit).flatMap { $0 > 0 ? $0 : nil } : nil }

    var previewCount: Int {
        let draft = MusicPlaylist(name: "", isSmart: true, matchAll: matchAll, rules: rules, smartOrder: order, smartLimit: limitValue)
        return draft.resolveSmart(from: library.tracks, now: MusicLibrary.now()).count
    }

    var canSave: Bool { !trimmedName.isEmpty && (!isSmart || !rules.isEmpty) }

    /// Picks a field: the operator stays if the field allows it, else the field's first.
    func setField(_ field: SmartField, at i: Int) {
        guard rules.indices.contains(i) else { return }
        rules[i].field = field
        let allowed = SmartOp.ops(for: field)
        if !allowed.contains(rules[i].op), let first = allowed.first { rules[i].op = first }
    }

    func save(_ browser: Browser) {
        guard canSave else { return }
        if let existing {
            if existing.isSmart {
                var p = existing
                p.name = trimmedName; p.rules = rules; p.matchAll = matchAll; p.smartOrder = order; p.smartLimit = limitValue
                library.saveSmartPlaylist(p)
            } else {
                library.renamePlaylist(existing.id, to: trimmedName)
            }
        } else if isSmart {
            let p = MusicPlaylist(name: trimmedName, isSmart: true, matchAll: matchAll, rules: rules, smartOrder: order, smartLimit: limitValue)
            library.saveSmartPlaylist(p)
            browser.open(.playlist(p.id))
        } else {
            browser.open(.playlist(library.newPlaylist(named: trimmedName, with: initialTrackIDs)))
        }
    }
}

/// The editor's form: name, Playlist / Smart Playlist, and the rules for a smart one.
struct PlaylistEditorForm: View {
    let draft: PlaylistDraft
    @Environment(\.skin) private var skin

    var body: some View {
        let draft = draft
        VStack(alignment: .leading, spacing: 14) {
            DialogTextField(placeholder: "Name", text: Binding(get: { draft.name }, set: { draft.name = $0 }))
                .accessibilityIdentifier("playlist-name")
            if draft.existing == nil && draft.initialTrackIDs.isEmpty {
                EditorSegmented(options: [false, true], selection: Binding(get: { draft.isSmart }, set: { draft.isSmart = $0 }),
                                label: { $0 ? "Smart Playlist" : "Playlist" })
            }
            if draft.isSmart { smartEditor }
        }
    }

    private var smartEditor: some View {
        let draft = draft
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Match").styledFont(DialogType.font(12)).foregroundStyle(skin.textSecondary)
                EditorSegmented(options: [true, false], selection: Binding(get: { draft.matchAll }, set: { draft.matchAll = $0 }),
                                label: { $0 ? "all rules" : "any rule" })
                    .frame(width: 180)
            }
            VStack(spacing: 6) {
                ForEach(0..<draft.rules.count) { i in ruleRow(i) }
            }
            HStack(spacing: 5) {
                Text(PanelGlyph.plus).font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 11))
                Text("Add Rule").styledFont(DialogType.font(11.5))
            }
            .foregroundStyle(skin.accent)
            .contentShape(Rectangle())
            .onTapGesture { draft.rules.append(SmartRule()) }
            .accessibilityIdentifier("add-rule")
            Hairline(color: skin.hairline, inset: 0).padding(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
            HStack(spacing: 8) {
                Text("Order by").styledFont(DialogType.font(12)).foregroundStyle(skin.textSecondary)
                EditorMenu(options: SmartOrder.allCases, selection: Binding(get: { draft.order }, set: { draft.order = $0 }), label: \.label)
                    .frame(width: 160)
                Spacer(minLength: 0)
                EditorSwitch(isOn: Binding(get: { draft.limitEnabled }, set: { draft.limitEnabled = $0 }))
                Text("Limit to").styledFont(DialogType.font(12)).foregroundStyle(draft.limitEnabled ? skin.textSecondary : skin.textTertiary)
                DialogTextField(text: Binding(get: { draft.limit }, set: { draft.limit = $0 }))
                    .frame(width: 52)
                    .disabled(!draft.limitEnabled)
                    .opacity(draft.limitEnabled ? 1 : 0.5)
                Text("tracks").styledFont(DialogType.font(12)).foregroundStyle(draft.limitEnabled ? skin.textSecondary : skin.textTertiary)
            }
        }
    }

    private func ruleRow(_ i: Int) -> some View {
        let draft = draft
        let rule = draft.rules[i]
        return HStack(spacing: 6) {
            EditorMenu(options: SmartField.allCases, selection: Binding(get: { rule.field }, set: { draft.setField($0, at: i) }), label: \.label)
                .frame(width: 150)
            EditorMenu(options: SmartOp.ops(for: rule.field),
                       selection: Binding(get: { rule.op }, set: { if draft.rules.indices.contains(i) { draft.rules[i].op = $0 } }), label: \.label)
                .frame(width: 130)
            if rule.field.kind != .flag {
                DialogTextField(placeholder: rule.field.kind == .number ? "0" : "Value",
                                text: Binding(get: { rule.value }, set: { if draft.rules.indices.contains(i) { draft.rules[i].value = $0 } }))
            } else {
                Spacer(minLength: 0)
            }
            Text(PanelGlyph.minusCircle).font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 12))
                .foregroundStyle(skin.textTertiary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
                .opacity(draft.rules.count < 2 ? 0.4 : 1)
                .onTapGesture { if draft.rules.count > 1 { draft.rules.removeAll { $0.id == rule.id } } }
                .help("Remove rule")
        }
    }
}

/// Two or more choices side by side, the chosen one raised (meimei SettingsSegmented).
private struct EditorSegmented<T: Hashable>: View {
    let options: [T]
    let selection: Binding<T>
    let label: (T) -> String
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<options.count) { i in
                let on = options[i] == selection.wrappedValue
                Text(label(options[i])).styledFont(DialogType.font(12, bold: on))
                    .foregroundStyle(on ? skin.textPrimary : skin.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                    .background(on ? Color(white: 1, opacity: 0.12) : Color(white: 0, opacity: 0.0001))
                    .border(on ? Color(white: 1, opacity: 0.14) : Color.clear, width: 1)
                    .contentShape(Rectangle())
                    .onTapGesture { selection.wrappedValue = options[i] }
            }
        }
        .padding(2)
        .background(skin.textPrimary.opacity(0.05))
    }
}

/// A pop-up field for a short list of choices (meimei DialogMenu): the choice and a chevron;
/// a click opens the menu with the choice checked.
private struct EditorMenu<T: Hashable>: View {
    let options: [T]
    let selection: Binding<T>
    let label: (T) -> String
    @Environment(\.skin) private var skin

    var body: some View {
        let options = options, selection = selection, label = label
        HStack(spacing: 6) {
            Text(label(selection.wrappedValue)).styledFont(DialogType.font(12)).foregroundStyle(skin.textPrimary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(PanelGlyph.chooser).font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 9)).foregroundStyle(skin.textTertiary)
        }
        .padding(EdgeInsets(top: 0, leading: 11, bottom: 0, trailing: 9))
        .frame(height: 26)
        .background(skin.textPrimary.opacity(0.07))
        .contentShape(Rectangle())
        .popupMenu {
            PolymerMenuPanel(options.map { o in
                MenuEntry.action(label(o), checked: o == selection.wrappedValue) { selection.wrappedValue = o }
            }, width: 200)
        }
        .environment(\.drawsMenuSurface, false)
    }
}

/// An on / off switch (meimei SettingsToggleSwitch).
private struct EditorSwitch: View {
    let isOn: Binding<Bool>
    @Environment(\.skin) private var skin

    var body: some View {
        ZStack(alignment: isOn.wrappedValue ? .trailing : .leading) {
            Rectangle().foregroundStyle(isOn.wrappedValue ? skin.accent : Color(white: 1, opacity: 0.06))
                .frame(width: 34, height: 18)
                .border(Color(white: 1, opacity: 0.18), width: 1)
            Rectangle().foregroundStyle(isOn.wrappedValue ? skin.textOnAccent : Color(white: 0.6))
                .frame(width: 12, height: 12)
                .padding(3)
        }
        .frame(width: 34, height: 18)
        .contentShape(Rectangle())
        .onTapGesture { isOn.wrappedValue.toggle() }
        .accessibilityIdentifier("limit-switch")
    }
}
