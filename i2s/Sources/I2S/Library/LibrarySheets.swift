import Polymer

// The library's sheets (meimei MainWindowView's playlistEditor / pendingRemoval sheets and
// CollectionRailView's delete confirmation): the playlist editor (Sidebar/SmartPlaylistEditor),
// Delete Playlist and Remove from Library. `browser.sheet` says which shows;
// `.librarySheets(browser:)` goes on the window's root so the dim covers everything.

/// What the library shows over the window.
enum LibrarySheet: Equatable {
    case playlistEditor(PlaylistDraft)
    case deletePlaylist(UUID)
    case removeTracks(Set<UUID>)

    nonisolated static func == (a: LibrarySheet, b: LibrarySheet) -> Bool {
        switch (a, b) {
        case (.playlistEditor(let x), .playlistEditor(let y)): x === y
        case (.deletePlaylist(let x), .deletePlaylist(let y)): x == y
        case (.removeTracks(let x), .removeTracks(let y)): x == y
        default: false
        }
    }
}

extension Browser {
    /// The New Playlist sheet; with `ids`, "New Playlist from Selection" starting with those tracks.
    func newPlaylist(with ids: [UUID] = []) {
        guard library.service == nil else { return }        // playlists there are made there
        sheet = .playlistEditor(PlaylistDraft(library: library, existing: nil, initialTrackIDs: ids))
    }

    /// Rename a manual playlist, or edit a smart one's rules.
    func editPlaylist(_ id: UUID) {
        guard library.service == nil, let p = library.playlist(id) else { return }
        sheet = .playlistEditor(PlaylistDraft(library: library, existing: p, initialTrackIDs: []))
    }

    /// Removes tracks from the library, asking first when Settings say so (the files stay on disk).
    func removeFromLibrary(_ ids: Set<UUID>) {
        guard !ids.isEmpty, library.service == nil else { return }
        if settings?.data.confirmBeforeRemovingFromLibrary ?? true {
            sheet = .removeTracks(ids)
        } else {
            library.remove(ids)
            selection.subtract(ids)
        }
    }
}

extension View {
    /// The library sheets over this view while `browser.sheet` is set; apply to the window's root.
    func librarySheets(browser: Browser) -> some View { LibrarySheetHost(browser: browser, content: self) }
}

private struct LibrarySheetHost<Content: View>: View {
    let browser: Browser
    let content: Content

    var body: some View {
        let browser = browser
        let shown = Binding(get: { browser.sheet != nil }, set: { if !$0 { browser.sheet = nil } })
        let look = Self.look(browser)
        // One sheet modifier whatever shows, so opening a sheet never rebuilds the window under it.
        return content.polymerSheet(isPresented: shown, title: look.title, subtitle: look.subtitle, width: look.width,
                                    status: look.status, buttons: look.buttons) {
            switch browser.sheet {
            case .playlistEditor(let draft): PlaylistEditorForm(draft: draft)
            case .deletePlaylist: ConfirmMessage(text: "Only the playlist is deleted. Its tracks stay in your library.")
            case .removeTracks: ConfirmMessage(text: "The files stay where they are on disk. You can add them again any time.")
            case nil: EmptyView()
            }
        }
        .font(DialogType.font(12.5))
    }

    private struct Look {
        var title = "", subtitle: String? = nil, width = 420.0, status: String? = nil, buttons: [SheetButton] = []
    }

    private static func look(_ browser: Browser) -> Look {
        let cancel = SheetButton("Cancel", role: .cancel)
        switch browser.sheet {
        case .playlistEditor(let draft):
            let n = draft.isSmart ? draft.previewCount : 0
            return Look(title: draft.title, subtitle: draft.subtitle, width: 560,
                        status: draft.isSmart ? (n == 1 ? "1 track matches" : "\(n) tracks match") : nil,
                        buttons: [cancel, SheetButton(draft.existing == nil ? "Create" : "Save", role: .primary, isEnabled: draft.canSave) {
                            draft.save(browser)
                        }])
        case .deletePlaylist(let id):
            let name = browser.library.playlist(id)?.name ?? "Playlist"
            return Look(title: "Delete \u{201C}\(name)\u{201D}?", buttons: [cancel, SheetButton("Delete", role: .destructive) {
                if browser.section == .playlist(id) { browser.open(.all) }
                browser.library.deletePlaylist(id)
            }])
        case .removeTracks(let ids):
            return Look(title: ids.count > 1 ? "Remove \(ids.count) tracks from the library?" : "Remove this track from the library?",
                        buttons: [cancel, SheetButton("Remove", role: .destructive) {
                            browser.library.remove(ids)
                            browser.selection.subtract(ids)
                        }])
        case nil:
            return Look()
        }
    }
}

private struct ConfirmMessage: View {
    let text: String
    @Environment(\.skin) private var skin

    var body: some View {
        Text(text).styledFont(DialogType.font(12.5)).foregroundStyle(skin.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
