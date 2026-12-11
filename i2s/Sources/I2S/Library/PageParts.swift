import Polymer

// Ported from meimei macOS/Views/Library/PageParts.swift, the parts the pages wave builds on:
// the section scale (Customize) and `WithPageScale`. The album and artist menus are
// `AppActions.albumMenu(_:)` / `artistMenu(_:)` (App/AppMenus.swift); "New Playlist…" there opens
// the playlist sheet with the tracks (`Browser.newPlaylist(with:)`, meimei's PlaylistDraft.start).
// Still to come with the page sections (CustomElement page cases): `pageSection(_:)`,
// `pageBackgroundMenu`, "Customize This Page…".

private enum PageScaleKey: EnvironmentKey { static let defaultValue = 1.0 }

extension EnvironmentValues {
    /// The user's scale for the page section this view is in (Customize). Text multiplies its size
    /// by it; sections multiply covers, charts, rows and spacing.
    var pageScale: Double {
        get { self[PageScaleKey.self] }
        set { self[PageScaleKey.self] = newValue }
    }
}

/// Reads the section's scale for content built inside a page's own view (where the environment
/// is the page's, not the section's).
struct WithPageScale<Content: View>: View {
    @Environment(\.pageScale) private var scale
    let content: (Double) -> Content

    init(@ViewBuilder content: @escaping (Double) -> Content) { self.content = content }

    var body: some View { content(scale) }
}
