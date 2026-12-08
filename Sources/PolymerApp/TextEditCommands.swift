// The standard edit commands (Cut, Copy, Paste, Select All) and the system
// clipboard for text fields.
import PolymerBase
import PolymerPlatform
import PolymerUI

/// Text fields' clipboard backed by the platform clipboard.
final class PlatformTextClipboard: TextClipboard {
    func string() -> String? { Platform.clipboard.getString() }
    func setString(_ s: String) { Platform.clipboard.setString(s) }
}

extension CommandRegistry {
    /// Registers `edit.cut`, `edit.copy`, `edit.paste` and `edit.selectAll`
    /// (Command-X/C/V/A), acting on the focused text field or editor of `tree`.
    /// Commands the app registered under those ids are kept.
    public func registerTextEditing(_ tree: ViewTree) {
        for action in TextEditAction.allCases {
            let id = CommandID("edit.\(action.rawValue)")
            guard command(for: id) == nil else { continue }
            register(Command(
                id: id, title: action.title, category: "Edit",
                shortcut: KeyShortcut(action.key, modifiers: .command),
                isEnabled: { [weak tree] in tree?.canPerformTextEdit(action) ?? false },
                perform: { [weak tree] in tree?.performTextEdit(action) }))
        }
    }
}
