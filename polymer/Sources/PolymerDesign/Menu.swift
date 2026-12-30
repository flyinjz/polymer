// Menus (G2): the pgr menu panel (meimei's AppMenu: frosted glass over a blur of
// what is behind, a white hairline and top highlight, a header naming what the
// menu acts on, 25pt rows with a leading icon, a check square, a shortcuts
// column, groups set apart by space and a small lower-case label, never a rule,
// submenus to the right), keyboard navigation and type-select, opened from a button (`PolymerMenu`) or a right-click
// (`.polymerContextMenu`). Both ride the tree's menu layer, so a click outside
// or Escape closes them and an item closes them after it runs.
import PolymerApp
import PolymerBase
import PolymerText
import PolymerUI

/// One row of a menu.
public struct MenuItem {
    public var title: String
    /// Shown right-aligned in the shortcuts column (for example "Cmd+K" or a count).
    public var shortcut: String?
    public var isChecked: Bool
    public var isEnabled: Bool
    public var isDestructive: Bool
    /// A symbol name drawn in the leading column through the environment's `menuLook`.
    public var icon: String?
    /// Entries of the submenu this row opens; nil for an action row.
    public var submenu: [MenuEntry]?
    /// Optional custom font for this row's title (e.g. font pickers previewing each typeface).
    public var font: Font?
    public var action: (@MainActor () -> Void)?

    public init(_ title: String, shortcut: String? = nil, isChecked: Bool = false, isEnabled: Bool = true,
                isDestructive: Bool = false, icon: String? = nil, submenu: [MenuEntry]? = nil, font: Font? = nil,
                action: (@MainActor () -> Void)? = nil) {
        self.title = title; self.shortcut = shortcut; self.isChecked = isChecked; self.isEnabled = isEnabled
        self.isDestructive = isDestructive; self.icon = icon; self.submenu = submenu; self.font = font; self.action = action
    }
}

/// What a menu lists: rows, group breaks (space), small group labels and a title block.
public enum MenuEntry {
    case item(MenuItem)
    /// Sets the next group apart by space.
    case divider
    /// A small lower-case label over the group below it.
    case header(String)
    /// What the menu acts on: a title over an optional subtitle, full width on a faint band
    /// (first in the list).
    case title(String, subtitle: String?)

    /// An action row.
    public static func action(_ title: String, icon: String? = nil, shortcut: String? = nil, checked: Bool = false, enabled: Bool = true,
                              destructive: Bool = false, font: Font? = nil,
                              _ action: @escaping @MainActor () -> Void) -> MenuEntry {
        .item(MenuItem(title, shortcut: shortcut, isChecked: checked, isEnabled: enabled, isDestructive: destructive, icon: icon,
                       font: font, action: action))
    }

    /// A row that opens `entries` to its right.
    public static func submenu(_ title: String, icon: String? = nil, enabled: Bool = true, _ entries: [MenuEntry]) -> MenuEntry {
        .item(MenuItem(title, isEnabled: enabled, icon: icon, submenu: entries))
    }

    /// A row for a command: its title, shortcut, enabled and checked state, and action.
    @MainActor public static func command(_ command: Command) -> MenuEntry {
        .item(MenuItem(command.title, shortcut: command.shortcut?.label(), isChecked: command.isChecked?() ?? false,
                       isEnabled: command.isEnabled(), action: command.perform))
    }

    /// The rows of a command group, separators as dividers; ids the registry lacks are left out.
    @MainActor public static func commands(_ group: CommandGroup, registry: CommandRegistry) -> [MenuEntry] {
        group.items.compactMap { item in
            switch item {
            case .separator: return .divider
            case .command(let id): return registry.command(for: id).map { .command($0) }
            }
        }
    }

    var item: MenuItem? { if case .item(let i) = self { return i }; return nil }
    var isSelectable: Bool { item?.isEnabled ?? false }
}

/// How an app dresses its menus: the symbol font and lookup for row icons, and the bold
/// face of the title block (nil: the row font). Equal when the fonts and faces are (the glyph
/// lookup is the app's one function), so setting it each frame invalidates nothing.
public struct MenuLook: Equatable {
    public var iconFont: Font?
    public var glyph: @MainActor (String) -> String?
    /// The text face of rows and labels (nil: the environment font's).
    public var textFace: FontFace?
    public var boldFace: FontFace?
    /// Every size of the menu (rows, type, icons, insets, corners, width) times this: 1 on a
    /// desktop; about 1.45 on a phone, where a finger chooses the row.
    public var scale: Double
    /// The panel's corner radius in place of the theme's (nil: the theme's medium radius, scaled).
    public var cornerRadius: Double?

    public init(iconFont: Font? = nil, textFace: FontFace? = nil, boldFace: FontFace? = nil, scale: Double = 1,
                cornerRadius: Double? = nil, glyph: @escaping @MainActor (String) -> String? = { _ in nil }) {
        self.iconFont = iconFont; self.textFace = textFace; self.boldFace = boldFace; self.scale = scale
        self.cornerRadius = cornerRadius; self.glyph = glyph
    }

    public static func == (a: MenuLook, b: MenuLook) -> Bool {
        a.iconFont == b.iconFont && a.textFace === b.textFace && a.boldFace === b.boldFace && a.scale == b.scale
            && a.cornerRadius == b.cornerRadius
    }
}

extension Optional where Wrapped == Font {
    /// The menu's text at `size`: the look's face, else this font's.
    func menu(_ look: MenuLook?, _ size: Double, bold: Bool = false) -> Font? {
        guard let f = self else {
            if let face = (bold ? look?.boldFace : nil) ?? look?.textFace { return Font(face, size: size) }
            return nil
        }
        let face = (bold ? look?.boldFace : nil) ?? look?.textFace ?? f.face
        return Font(face, size: size, fallbacks: f.fallbacks)
    }
}

private enum MenuLookKey: EnvironmentKey { static var defaultValue: MenuLook? { nil } }

extension EnvironmentValues {
    /// Icons and the title face of menus opened below (`MenuLook`).
    public var menuLook: MenuLook? {
        get { self[MenuLookKey.self] }
        set { self[MenuLookKey.self] = newValue }
    }
}

/// Row metrics shared by the panel and submenu placement.
enum MenuMetrics {
    static let rowHeight = 25.0
    static let groupGap = 6.0
    static let labelHeight = 16.0
    static let inset = 4.0
    static let titleHeight = 30.0
    static let titleWithSubtitle = 44.0

    /// The title block sits above the inset rows.
    static func titleBlock(_ entries: [MenuEntry], scale: Double = 1) -> Double {
        guard case .title(_, let sub)? = entries.first else { return 0 }
        return (sub == nil ? titleHeight : titleWithSubtitle) * scale
    }

    static func height(_ e: MenuEntry, first: Bool, scale: Double = 1) -> Double {
        let h: Double = switch e {
        case .item: rowHeight
        case .divider: groupGap
        case .header: labelHeight + (first ? 4 : 10)
        case .title: 0
        }
        return h * scale
    }

    /// Top of row `index`, from the panel's top edge.
    static func top(of index: Int, in entries: [MenuEntry], scale: Double = 1) -> Double {
        var y = titleBlock(entries, scale: scale) + inset * scale
        for i in 0..<min(index, entries.count) { y += height(entries[i], first: i == firstRow(entries), scale: scale) }
        return y
    }

    /// The first entry after the title block.
    static func firstRow(_ entries: [MenuEntry]) -> Int {
        if case .title? = entries.first { return 1 }
        return 0
    }
}

/// The menu panel: what `PolymerMenu` and `.polymerContextMenu` show. Usable on its own
/// (for example inside a popover). Arrow keys move, → opens a submenu, ← closes it,
/// Return or Space runs the row, a letter jumps to the next row starting with it.
public struct PolymerMenuPanel: View {
    public let entries: [MenuEntry]
    public let width: Double

    @State private var path: [Int] = []
    @State private var shown = false

    public init(_ entries: [MenuEntry], width: Double = 220) {
        self.entries = entries
        self.width = width
    }

    public var body: some View {
        MenuLevel(entries: entries, level: 0, width: width, path: $path)
            // Comes in over 0.13 s: fades in while dropping the last 3 points into place.
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : -3)
            .onChange(of: true, initial: true) { _, _ in
                withAnimation(.easeOut(duration: 0.13)) { shown = true }
            }
            .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press) }
            .polymerCustomizable("polymer.menu")
    }

    /// The entries shown at `level` (the root, or the submenu open at the level above).
    private func entries(at level: Int) -> [MenuEntry]? {
        var list = entries
        for l in 0..<level {
            guard l < path.count, let sub = list[path[l]].item?.submenu else { return nil }
            list = sub
        }
        return list
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let level = max(0, path.count - 1)
        guard let list = entries(at: level) else { return .ignored }
        let current = path.isEmpty ? nil : path[level]
        func move(_ step: Int) {
            guard list.contains(where: \.isSelectable) else { return }
            var i = current ?? (step > 0 ? -1 : list.count)
            repeat { i = (i + step + list.count) % list.count } while !list[i].isSelectable
            if path.isEmpty { path = [i] } else { path[level] = i }
        }
        switch press.key {
        case .downArrow: move(1); return .handled
        case .upArrow: move(-1); return .handled
        case .rightArrow:
            if let c = current, let sub = list[c].item?.submenu, list[c].isSelectable,
               let first = sub.firstIndex(where: \.isSelectable) {
                path.append(first)
            }
            return .handled
        case .leftArrow:
            if path.count > 1 { path.removeLast() }
            return .handled
        case .escape:
            if path.count > 1 { path.removeLast(); return .handled }
            return .ignored
        case .return, .space:
            guard let c = current else { return .handled }
            activate(list, c, level: level)
            return .handled
        default:
            guard press.modifiers.isEmpty, let ch = press.characters.lowercased().first, ch.isLetter || ch.isNumber else { return .ignored }
            let start = (current ?? -1) + 1
            for k in 0..<list.count {
                let i = (start + k) % list.count
                if list[i].isSelectable, list[i].item?.title.lowercased().first == ch {
                    if path.isEmpty { path = [i] } else { path[level] = i }
                    break
                }
            }
            return .handled
        }
    }

    @Environment(\.dismiss) private var dismiss

    private func activate(_ list: [MenuEntry], _ i: Int, level: Int) {
        guard let item = list[i].item, item.isEnabled else { return }
        if let sub = item.submenu {
            if let first = sub.firstIndex(where: \.isSelectable) { path.append(first) }
            return
        }
        item.action?()
        dismiss()
    }
}

/// One level of a menu: its panel and, to the right of the highlighted row, the open submenu.
private struct MenuLevel: View {
    let entries: [MenuEntry]
    let level: Int
    let width: Double
    @Binding var path: [Int]

    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let highlighted = level < path.count ? path[level] : nil
        panel(highlighted: highlighted)
            .overlay(submenu(highlighted: highlighted))
    }

    private var k: Double { look?.scale ?? 1 }

    private func panel(highlighted: Int?) -> some View {
        let start = MenuMetrics.firstRow(entries)
        let r = look?.cornerRadius ?? theme.radii.medium * k
        return VStack(alignment: .leading, spacing: 0) {
            if case .title(let title, let subtitle)? = entries.first {
                MenuTitle(title: title, subtitle: subtitle)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(start..<entries.count) { i in
                    row(i, highlighted: highlighted == i, first: i == start)
                }
            }
            .padding(MenuMetrics.inset * k)
        }
        .frame(width: width * k, alignment: .topLeading)
        .menuSurface(radius: r)
    }

    @Environment(\.font) private var font
    @Environment(\.menuLook) private var look

    @ViewBuilder
    private func row(_ i: Int, highlighted: Bool, first: Bool) -> some View {
        switch entries[i] {
        case .title:
            EmptyView()
        case .divider:
            Color.clear.frame(height: MenuMetrics.groupGap * k)
        case .header(let title):
            // Headers are sentence case, as given (first letter capitalised).
            let label = Text(title.prefix(1).uppercased() + title.dropFirst())
            (font.menu(look, 9.5 * k).map { label.font($0) } ?? label)
                .foregroundStyle(theme.colors.textMuted)
                .lineLimit(1)
                .padding(EdgeInsets(top: 0, leading: 10 * k, bottom: 3 * k, trailing: 10 * k))
                .frame(maxWidth: .infinity, minHeight: MenuMetrics.height(entries[i], first: first, scale: k),
                       maxHeight: MenuMetrics.height(entries[i], first: first, scale: k), alignment: .bottomLeading)
        case .item(let item):
            MenuRow(item: item, highlighted: highlighted)
                .onHover { inside in
                    if inside { path = Array(path.prefix(level)) + [i] }
                }
                .onTapGesture {
                    if item.submenu != nil {
                        path = Array(path.prefix(level)) + [i]
                    } else {
                        item.action?()
                        dismiss()
                    }
                }
                .disabled(!item.isEnabled)
        }
    }

    @ViewBuilder
    private func submenu(highlighted: Int?) -> some View {
        if let h = highlighted, let item = entries[h].item, item.isEnabled, let sub = item.submenu {
            ZStack(alignment: .topLeading) {
                Color.clear
                MenuLevel(entries: sub, level: level + 1, width: width, path: $path)
                    .offset(x: width * k - 1, y: MenuMetrics.top(of: h, in: entries, scale: k) - MenuMetrics.inset * k
                        - MenuMetrics.titleBlock(sub, scale: k))
            }
        }
    }
}

/// The one surface of everything that floats over the window (menus, hover text, sheets): the
/// theme's glass over a blur of what is behind, or its solid background, with a hairline, a 1px
/// top highlight and a shadow.
private struct MenuSurface<Content: View>: View, HiddenFromElementTree {
    let content: Content
    let radius: Double
    @Environment(\.theme) private var theme

    var body: some View {
        content
            .background(fill)
            // A 1px top highlight inside the hairline, as on meimei's frosted panes.
            .overlay(theme.colors.lift(0.08).frame(height: 1).padding(horizontal: max(1, radius))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).allowsHitTesting(false))
            .border(theme.colors.lift(0.16), width: 1, cornerRadius: radius)
            .shadow(color: theme.colors.shade(0.5), radius: 16, y: 8)
    }

    @ViewBuilder
    private var fill: some View {
        if theme.glass.enabled && theme.glass.blurRadius > 0 {
            ZStack {
                if radius > 0 {
                    BackdropBlur(radius: theme.glass.blurRadius).clipShape(RoundedRectangle(cornerRadius: radius))
                } else {
                    BackdropBlur(radius: theme.glass.blurRadius)
                }
                ThemedSurfaceFill(color: theme.glass.tint, cornerRadius: radius)
            }
        } else {
            ZStack {
                ThemedSurfaceFill(color: theme.colors.isLight ? .white : .black, cornerRadius: radius)
                ThemedSurfaceFill(color: theme.colors.background.opacity(0.97), cornerRadius: radius)
            }
        }
    }
}

extension View {
    /// Puts the view on the surface menus have (`MenuSurface`).
    func menuSurface(radius: Double) -> some View { MenuSurface(content: self, radius: radius) }
}

/// The title block: what the menu acts on, on a faint band (meimei's menu header).
private struct MenuTitle: View {
    let title: String
    let subtitle: String?

    @Environment(\.theme) private var theme
    @Environment(\.font) private var font
    @Environment(\.menuLook) private var look

    var body: some View {
        let c = theme.colors, k = look?.scale ?? 1
        VStack(alignment: .leading, spacing: 2 * k) {
            let t = Text(title)
            (font.menu(look, 11.5 * k, bold: true).map { t.font($0) } ?? t)
                .foregroundStyle(c.textPrimary)
                .lineLimit(1)
            if let subtitle {
                let s = Text(subtitle)
                (font.menu(look, 10 * k).map { s.font($0) } ?? s)
                    .foregroundStyle(c.textMuted)
                    .lineLimit(1)
            }
        }
        .padding(EdgeInsets(top: 10 * k, leading: 14 * k, bottom: 9 * k, trailing: 14 * k))
        .frame(maxWidth: .infinity, minHeight: (subtitle == nil ? MenuMetrics.titleHeight : MenuMetrics.titleWithSubtitle) * k,
               maxHeight: (subtitle == nil ? MenuMetrics.titleHeight : MenuMetrics.titleWithSubtitle) * k, alignment: .topLeading)
        .background(ThemedSurfaceFill(color: theme.radii.medium > 0 ? .clear : c.textPrimary.opacity(0.04), cornerRadius: 0))
    }
}

private struct MenuRow: View {
    let item: MenuItem
    let highlighted: Bool

    @Environment(\.theme) private var theme
    @Environment(\.font) private var font
    @Environment(\.menuLook) private var look

    var body: some View {
        let c = theme.colors, k = look?.scale ?? 1
        let text = item.isDestructive ? (highlighted ? c.accent : c.accent.opacity(0.85))
            : (highlighted ? c.textPrimary : c.textSecondary)
        let iconColor = item.isChecked ? c.accent : item.isDestructive ? c.accent.opacity(0.85) : (highlighted ? c.textPrimary : c.textMuted)
        HStack(spacing: 9 * k) {
            ZStack {
                if item.isChecked {
                    Rectangle().foregroundStyle(c.accent).frame(width: 6 * k, height: 6 * k)
                } else if let name = item.icon, let look, let iconFont = look.iconFont, let g = look.glyph(name) {
                    Text(g).font(Font(iconFont.face, size: 11 * k, fallbacks: iconFont.fallbacks)).foregroundStyle(iconColor)
                }
            }
            .frame(width: 14 * k, height: 14 * k)
            let titleText = Text(item.title)
            (item.font.map { titleText.font($0) } ?? font.menu(look, 11.5 * k).map { titleText.font($0) } ?? titleText)
                .foregroundStyle(text)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 18 * k)
            if let shortcut = item.shortcut {
                let d = Text(KeyShortcut.label(shortcut))
                (font.menu(look, 10 * k).map { d.font($0) } ?? d)
                    .foregroundStyle(c.textMuted)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if item.submenu != nil {
                if let look, let iconFont = look.iconFont, let g = look.glyph("chevron.right") {
                    Text(g).font(Font(iconFont.face, size: 8 * k, fallbacks: iconFont.fallbacks))
                        .foregroundStyle(highlighted ? c.textPrimary : c.textMuted)
                } else {
                    Text("›").foregroundStyle(highlighted ? c.textPrimary : c.textMuted)
                }
            }
        }
        .padding(horizontal: 8 * k)
        .frame(maxWidth: .infinity, minHeight: MenuMetrics.rowHeight * k, maxHeight: MenuMetrics.rowHeight * k, alignment: .leading)
        .background(ThemedSurfaceFill(color: highlighted && item.isEnabled ? c.textPrimary.opacity(0.09) : .clear, cornerRadius: theme.radii.small * k))
        .contentShape(Rectangle())
        .opacity(item.isEnabled ? 1 : 0.35)
        .animation(.easeOut(duration: 0.08), value: highlighted)
    }
}

/// A button that opens a menu below itself (SwiftUI's `Menu`).
public struct PolymerMenu: View {
    public let title: String
    public let entries: [MenuEntry]
    public let width: Double

    @Environment(\.theme) private var theme

    public init(_ title: String, width: Double = 220, entries: [MenuEntry]) {
        self.title = title; self.entries = entries; self.width = width
    }

    public var body: some View {
        let entries = entries, width = width
        HStack(spacing: theme.spacing.xs) {
            Text(title)
            Text("↓").foregroundStyle(theme.colors.textMuted)
        }
        .padding(horizontal: theme.spacing.md, vertical: theme.spacing.xs)
        .background(ThemedSurfaceFill(color: theme.colors.surfaceElevated, cornerRadius: theme.radii.small))
        .border(theme.colors.border, width: theme.borders.borderWidth, cornerRadius: theme.radii.small)
        .contentShape(Rectangle())
        .popupMenu { PolymerMenuPanel(entries, width: width) }
        .environment(\.drawsMenuSurface, false)
        .polymerCustomizable("polymer.menubutton")
    }
}

extension View {
    /// A right-click menu in the pgr look. Build entries from commands with
    /// `MenuEntry.commands(group, registry:)` so the menu and the command system agree.
    public func polymerContextMenu(width: Double = 220, _ entries: @escaping @MainActor () -> [MenuEntry]) -> some View {
        environment(\.drawsMenuSurface, false)
            .contextMenu { PolymerMenuPanel(entries(), width: width) }
    }
}
