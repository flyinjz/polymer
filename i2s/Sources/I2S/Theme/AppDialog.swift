import Polymer

// Ported from meimei macOS/Views/Chrome/AppDialog.swift: shared chrome for sheets (settings, Get
// Info, duplicates, playlist editor), one button and field style so prompts don't fall back to
// stock controls. Sizes and copy as meimei; colours from the theme's skin. Not ported: the sheet
// window plumbing (`glassSheet`): a dialog here is drawn on the theme's glass at the sheet density.

struct DialogHeader: View {
    var title: String
    var subtitle: String? = nil
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .styledFont(DialogType.font(15, bold: true))
                .foregroundStyle(skin.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .styledFont(DialogType.font(11.5))
                    .foregroundStyle(skin.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 18, leading: 18, bottom: 12, trailing: 18))
    }
}

struct DialogButton: View {
    var title: String
    var prominent: Bool = false
    var enabled: Bool = true
    var action: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        Text(title)
            .styledFont(DialogType.font(12))
            .foregroundStyle(prominent ? skin.textOnAccent : skin.textPrimary)
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
            .frame(height: 26)
            .background(prominent ? skin.accent : skin.textPrimary.opacity(0.07))
            .border(prominent ? Color.clear : skin.hairline, width: 1)
            .opacity(enabled ? 1 : 0.4)
            .onTapGesture { if enabled { action() } }
    }
}

struct DialogTextField: View {
    var placeholder: String = ""
    @Binding var text: String
    @Environment(\.skin) private var skin

    var body: some View {
        TextField(placeholder, text: $text)
            .styledFont(DialogType.font(12))
            .foregroundStyle(skin.textPrimary)
            .padding(EdgeInsets(top: 0, leading: 11, bottom: 0, trailing: 11))
            .frame(height: 28)
            .background(skin.textPrimary.opacity(0.07))
            .border(Color(white: 1, opacity: 0.06), width: 0.5)
    }
}

/// A pop-up field for a short list of choices (meimei `DialogMenu`): the choice and a chevron;
/// clicking opens the app's menu with the choice checked.
struct DialogMenu<T: Hashable>: View {
    var options: [T]
    @Binding var selection: T
    var label: (T) -> String
    var id: String = "dialog-menu"
    @Environment(\.skin) private var skin

    var body: some View {
        let options = options, current = selection, label = label, binding = $selection
        HStack(spacing: 6) {
            Text(label(selection)).styledFont(DialogType.font(11)).foregroundStyle(skin.textPrimary).lineLimit(1)
            Spacer(minLength: 4)
            Text(Glyph.role("chevron.up.chevron.down")).font(Font(Fonts.face("SymbolsNerdFont-Regular.ttf"), size: 8))
                .foregroundStyle(skin.textTertiary)
        }
        .padding(EdgeInsets(top: 0, leading: 11, bottom: 0, trailing: 11))
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.textPrimary.opacity(0.07))
        .contentShape(Rectangle())
        .popupMenu {
            PolymerMenuPanel(options.map { o in MenuEntry.action(label(o), checked: o == current) { binding.wrappedValue = o } })
        }
        .environment(\.drawsMenuSurface, false)
        .accessibilityIdentifier(id)
    }
}

struct ConfirmDialog: View {
    var title: String
    var message: String
    var confirmTitle: String
    var onConfirm: @MainActor () -> Void
    var onCancel: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogHeader(title: title)
            Text(message)
                .styledFont(DialogType.font(12.5))
                .foregroundStyle(skin.textSecondary)
                .padding(EdgeInsets(top: 0, leading: 18, bottom: 18, trailing: 18))
            HStack(spacing: 8) {
                Spacer()
                DialogButton(title: "Cancel", action: onCancel)
                DialogButton(title: confirmTitle, prominent: true, action: onConfirm)
            }
            .padding(EdgeInsets(top: 0, leading: 18, bottom: 16, trailing: 18))
        }
        .frame(width: 420)
        .background(Color(white: 0, opacity: min(0.85, skin.contentOpacity + 0.22)))
        .border(Color(white: 1, opacity: 0.11), width: 1)
    }
}

/// The dialogs' type: the bundled mono at meimei's sizes, bold for titles.
@MainActor
enum DialogType {
    static func font(_ size: Double, bold: Bool = false) -> Font {
        Font(Fonts.face(bold ? "IBMPlexSans-Bold.otf" : "IBMPlexSans-Regular.otf"), size: size, fallbacks: Fonts.fallbacks)
    }
}
