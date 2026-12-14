// Menus (G2): the pgr menu panel (dark glass, 1px lines, 25pt rows, a check
// square, a shortcuts column, submenus to the right), keyboard navigation and
// type-select, opened from a button (`PolymerMenu`) or a right-click
// (`.polymerContextMenu`). Both ride the tree's menu layer, so a click outside
// or Escape closes them and an item closes them after it runs.
import PolymerApp
import PolymerBase
import PolymerUI

/// One row of a menu.
public struct MenuItem {
    public var title: String
    /// Shown right-aligned in the shortcuts column (for example "Cmd+K" or a count).
    public var shortcut: String?
    public var isChecked: Bool
    public var isEnabled: Bool
    public var isDestructive: Bool
    /// Entries of the submenu this row opens; nil for an action row.
    public var submenu: [MenuEntry]?
    /// Optional custom font for this row's title (e.g. font pickers previewing each typeface).
    public var font: Font?
    public var action: (@MainActor () -> Void)?

    public init(_ title: String, shortcut: String? = nil, isChecked: Bool = false, isEnabled: Bool = true,
                isDestructive: Bool = false, submenu: [MenuEntry]? = nil, font: Font? = nil,
                action: (@MainActor () -> Void)? = nil) {
        self.title = title; self.shortcut = shortcut; self.isChecked = isChecked; self.isEnabled = isEnabled
        self.isDestructive = isDestructive; self.submenu = submenu; self.font = font; self.action = action
    }
}

/// What a menu lists: rows, 1px dividers and small section headers.
public enum MenuEntry {
    case item(MenuItem)
    case divider
    case header(String)

    /// An action row.
    public static func action(_ title: String, shortcut: String? = nil, checked: Bool = false, enabled: Bool = true,
                              destructive: Bool = false, font: Font? = nil,
                              _ action: @escaping @MainActor () -> Void) -> MenuEntry {
        .item(MenuItem(title, shortcut: shortcut, isChecked: checked, isEnabled: enabled, isDestructive: destructive, font: font, action: action))
    }

    /// A row that opens `entries` to its right.
    public static func submenu(_ title: String, enabled: Bool = true, _ entries: [MenuEntry]) -> MenuEntry {
        .item(MenuItem(title, isEnabled: enabled, submenu: entries))
    }

    /// A row for a command: its title, shortcut, enabled and checked state, and action.
    @MainActor public static func command(_ command: Command) -> MenuEntry {
        .item(MenuItem(command.title, shortcut: command.shortcut?.displayString, isChecked: command.isChecked?() ?? false,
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

/// Row metrics shared by the panel and submenu placement.
enum MenuMetrics {
    static let rowHeight = 25.0
    static let dividerHeight = 7.0
    static let headerHeight = 20.0
    static let inset = 4.0

    static func height(_ e: MenuEntry) -> Double {
        switch e {
        case .item: rowHeight
        case .divider: dividerHeight
        case .header: headerHeight
        }
    }

    /// Top of row `index`, from the panel's top edge.
    static func top(of index: Int, in entries: [MenuEntry]) -> Double {
        var y = inset
        for i in 0..<min(index, entries.count) { y += height(entries[i]) }
        return y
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

    private func panel(highlighted: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<entries.count) { i in
                row(i, highlighted: highlighted == i)
            }
        }
        .padding(MenuMetrics.inset)
        .frame(width: width, alignment: .topLeading)
        .background(surface)
        .border(theme.colors.border, width: theme.borders.borderWidth)
    }

    @ViewBuilder
    private var surface: some View {
        if theme.glass.enabled && theme.glass.blurRadius > 0 {
            ZStack {
                BackdropBlur(radius: theme.glass.blurRadius)
                ThemedSurfaceFill(color: theme.glass.tint, cornerRadius: 0)
            }
        } else {
            ThemedSurfaceFill(color: theme.colors.surfaceElevated, cornerRadius: 0)
        }
    }

    @ViewBuilder
    private func row(_ i: Int, highlighted: Bool) -> some View {
        switch entries[i] {
        case .divider:
            HairlineDivider()
                .padding(vertical: (MenuMetrics.dividerHeight - 1) / 2)
        case .header(let title):
            Text(title)
                .foregroundStyle(theme.colors.textMuted)
                .lineLimit(1)
                .padding(horizontal: 8)
                .frame(maxWidth: .infinity, minHeight: MenuMetrics.headerHeight, maxHeight: MenuMetrics.headerHeight,
                       alignment: .bottomLeading)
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
                    .offset(x: width - 1, y: MenuMetrics.top(of: h, in: entries) - MenuMetrics.inset)
            }
        }
    }
}

private struct MenuRow: View {
    let item: MenuItem
    let highlighted: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let text = item.isDestructive ? c.danger : c.textPrimary
        HStack(spacing: 9) {
            ZStack {
                if item.isChecked {
                    Rectangle().foregroundStyle(c.accent).frame(width: 6, height: 6)
                }
            }
            .frame(width: 14, height: 14)
            let titleText = Text(item.title)
            (item.font.map { titleText.font($0) } ?? titleText)
                .foregroundStyle(text)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 18)
            if let shortcut = item.shortcut {
                Text(shortcut)
                    .foregroundStyle(c.textMuted)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if item.submenu != nil {
                Text("›")
                    .foregroundStyle(highlighted ? c.textPrimary : c.textMuted)
            }
        }
        .padding(horizontal: 8)
        .frame(maxWidth: .infinity, minHeight: MenuMetrics.rowHeight, maxHeight: MenuMetrics.rowHeight, alignment: .leading)
        .background(ThemedSurfaceFill(color: highlighted && item.isEnabled ? c.hover : .clear, cornerRadius: 0))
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
        .background(ThemedSurfaceFill(color: theme.colors.surfaceElevated, cornerRadius: 0))
        .border(theme.colors.border, width: theme.borders.borderWidth)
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
