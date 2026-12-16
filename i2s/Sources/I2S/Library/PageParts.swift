import Polymer

// Ported from meimei macOS/Views/Library/PageParts.swift, the parts the pages wave builds on:
// the section scale (Customize) and `WithPageScale`. The album and artist menus are
// `AppActions.albumMenu(_:)` / `artistMenu(_:)` (App/AppMenus.swift); "New Playlist…" there opens
// the playlist sheet with the tracks (`Browser.newPlaylist(with:)`, meimei's PlaylistDraft.start).
// Sections (`pageSection(_:)`: an element with its own scale), the page's background menu and
// "Customize This Page…", and page text in meimei's roles (`PageText`, its `textRole`).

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

// MARK: - Sections

extension CustomizeStore {
    /// The sections `page` shows, in the user's order (Polymer's section order; hidden ones left out).
    func sections(_ page: PageID) -> [CustomElement] {
        _ = engine.revision
        return engine.visibleSections(page.rawValue, defaults: page.sections.map(\.rawValue)).compactMap(CustomElement.init(rawValue:))
    }

    /// "Customize This Page…": Customize on, with the page's first section picked.
    func customizeEntry(_ page: PageID) -> MenuEntry {
        .action("Customize This Page\u{2026}") { [self] in
            guard let first = sections(page).first ?? page.sections.first else { return }
            isCustomizing = true
            engine.select(first.rawValue)
            tab = .element
        }
    }
}

extension View {
    /// A section of a library page: an element (pick, scale, move, hide, its menu) with
    /// everything in it at the user's scale for it.
    func pageSection(_ element: CustomElement) -> some View { PageSection(element: element, content: self) }

    /// The page's own menu on a right-click anywhere nothing more specific has one (it sits
    /// behind the page's content).
    func pageBackgroundMenu(_ entries: @escaping @MainActor () -> [MenuEntry]) -> some View {
        background(Color(white: 0, opacity: 0.0001).polymerContextMenu(entries))
    }
}

private struct PageSection<Content: View>: View {
    let element: CustomElement
    let content: Content
    @Environment(\.customizeStore) private var store

    var body: some View {
        let scale = store?.customization(element).scale ?? 1
        content.environment(\.pageScale, scale).element(element).accessibilityIdentifier("section-" + element.rawValue)
    }
}

// MARK: - Text

/// Page text in one of meimei's roles (`pageTitles`, `pageDetails` ...): the role's Customize
/// style over the design's size and colour, at the section's scale. One view per text, no
/// wrapper: the role's look is read here.
struct PageText: View {
    let text: String
    let role: CustomElement
    let size: Double
    var bold = false
    let color: Color
    @Environment(\.customizeStore) private var store
    @Environment(\.textLook) private var look
    @Environment(\.pageScale) private var scale
    @Environment(\.theme) private var appTheme

    init(_ text: String, _ role: CustomElement, size: Double, bold: Bool = false, color: Color) {
        self.text = text; self.role = role; self.size = size; self.bold = bold; self.color = color
    }

    private static let regular = Fonts.face("IBMPlexSans-Regular.otf"), heavy = Fonts.face("IBMPlexSans-Bold.otf")

    var body: some View {
        let l = TextLook(style: store?.style(role) ?? ElementStyle(), textScale: look.textScale, typeface: look.typeface)
        Text(text).font(l.font(Font(bold ? Self.heavy : Self.regular, size: size), scale: scale)).foregroundStyle(l.color(color, appTheme.colors))
    }
}

/// Lines on pages that sit on glass: no fill, only the 1px line (any veil stacks on the pane's own).
enum PageLine {
    static let color = Color(white: 1, opacity: 0.13)
}

extension View {
    /// A section's frame on a page already on glass: the 1px line and the corner ticks.
    func pageGlass(_ skin: Skin) -> some View {
        border(PageLine.color).fuiCorners(skin)
    }
}
