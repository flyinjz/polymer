// Ported from meimei macOS/Views/Downloads/MessagesPage.swift (in progress).
import Polymer

struct MessagesPage: View {
    let store: SoulseekStore
    var onBrowse: @MainActor (String) -> Void
    var body: some View { Text("Messages").padding(20) }
}
