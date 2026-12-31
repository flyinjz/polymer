// The first visit to Find Music: what it does, a name, where music goes, whether to share. And the Account tab,
// where every answer can be changed.
import Polymer

struct FindMusicSetup: View {
    let store: SoulseekStore
    let library: MusicLibrary
    let type: PanelType
    let data: AppSettingsData
    @Environment(\.skin) private var skin

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .center, spacing: 0) {
                    FindSetupStep(store: store, library: library, type: type)
                        .frame(width: min(440, max(200, geo.size.width - 2 * skin.edge)))
                }
                .padding(vertical: skin.edge)
                .frame(width: geo.size.width)
                .frame(minHeight: geo.size.height)
            }
        }
        .onChange(of: store.connection) { _, now in
            // The name is theirs: on to the next question.
            if now == .on, store.page.step == .name { withAnimation(.easeOut(duration: 0.25)) { store.page.step = .folder } }
        }
        .accessibilityIdentifier("find-setup")
    }
}

private struct FindSetupStep: View {
    let store: SoulseekStore
    let library: MusicLibrary
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        Group {
            switch store.page.step {
            case .welcome: welcome
            case .name: name
            case .folder: folder
            case .sharing: sharing
            }
        }
        .transition(.opacity)
    }

    private func go(_ step: FindMusicState.Step) { withAnimation(.easeOut(duration: 0.25)) { store.page.step = step } }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .center, spacing: 0) {
            covers
            title("Find Music").padding(EdgeInsets(top: 30, leading: 0, bottom: 10, trailing: 0))
            text("Look through the collections of people all over the world, and bring whole albums straight into your library.", centered: true)
            FindMainButton(title: "Get Started", id: "find-start", type: type) { go(store.isOn ? .folder : .name) }.padding(EdgeInsets(top: 26, leading: 0, bottom: 14, trailing: 0))
            PageText("Free. No email, no payment, about a minute.", .pageDetails, size: 11.5, color: skin.textSecondary)
            small("Runs on the Soulseek network.", centered: true).padding(EdgeInsets(top: 28, leading: 0, bottom: 0, trailing: 0))
        }
    }

    /// The listener's own newest covers, the middle one in front.
    private var covers: some View {
        let keys = LibraryPagesModel.of(library).sorted(.added).lazy.compactMap(\.group.coverKey).prefix(5).map { $0 }
        let sizes = [52.0, 68, 96, 68, 52], fade = [0.35, 0.65, 1, 0.65, 0.35], order = [3, 1, 0, 2, 4]
        return HStack(spacing: 10) {
            ForEach(0..<5) { i in
                FindArt(library: library, cover: order[i] < keys.count ? keys[order[i]] : nil, isAlbum: i % 2 == 0, size: sizes[i], type: type).opacity(fade[i])
            }
        }
    }

    private var name: some View {
        let store = store, state = store.page
        let busy = store.connection == .connecting
        func next() {
            guard !busy else { return }
            store.signIn(name: state.name.trimmingSpaces, password: state.hasAccount ? state.password : nil)
        }
        return VStack(alignment: .leading, spacing: 0) {
            steps(0)
            title(state.hasAccount ? "Welcome back" : "Choose a name")
            text(state.hasAccount ? "Sign in with the name and password you already use." : "It's how others see you, also next to what you search for. Don't use your real one.")
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 20, trailing: 0))
            VStack(alignment: .leading, spacing: 10) {
                FindField(placeholder: "Name", text: Binding(get: { state.name }, set: { state.name = $0 }), height: 42, id: "find-name", type: type, onReturn: next)
                if state.hasAccount {
                    FindField(placeholder: "Password", text: Binding(get: { state.password }, set: { state.password = $0 }), secure: true, height: 42, id: "find-password", type: type, onReturn: next)
                }
            }
            FindProblem(store: store, type: type)
            HStack(spacing: 16) {
                FindMainButton(title: busy ? "One moment\u{2026}" : "Continue", enabled: !busy && !state.name.isEmpty && (!state.hasAccount || !state.password.isEmpty), id: "find-continue", type: type, action: next)
                FindLink(title: state.hasAccount ? "I'm new here" : "I already have a name", size: 12, id: "find-has-account") { state.hasAccount.toggle() }
            }
            .padding(EdgeInsets(top: 20, leading: 0, bottom: 26, trailing: 0))
            small(state.hasAccount ? "This is your Soulseek account. The network sends passwords unencrypted, so yours shouldn't be one you use anywhere else. i2s keeps it in this computer's password store."
                  : "This makes a Soulseek account. i2s thinks up a strong password and keeps it in this computer's password store, so there is nothing to remember.")
        }
    }

    private var folder: some View {
        let store = store
        return VStack(alignment: .leading, spacing: 0) {
            steps(1)
            title("Where should music go?")
            text("Everything you get is saved here, each album in its own folder.").padding(EdgeInsets(top: 8, leading: 0, bottom: 20, trailing: 0))
            FindFolderBox(store: store, type: type)
            HStack(spacing: 16) {
                FindMainButton(title: "Continue", id: "find-folder-continue", type: type) { go(.sharing) }
            }
            .padding(EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0))
        }
    }

    private var sharing: some View {
        let store = store, state = store.page
        return VStack(alignment: .leading, spacing: 0) {
            steps(2)
            title("Share your music too?")
            text("It all works because people share. You can change your mind at any time.").padding(EdgeInsets(top: 8, leading: 0, bottom: 20, trailing: 0))
            VStack(alignment: .leading, spacing: 10) {
                FindChoice(title: "Share my library", detail: "Others can copy songs from it, two at a time. Some people only send to those who share.", on: state.shares, id: "find-share-yes", type: type) { state.shares = true }
                FindChoice(title: "Not now", detail: "You can still search and download. Some people will say no.", on: !state.shares, id: "find-share-no", type: type) { state.shares = false }
            }
            HStack(spacing: 16) {
                FindMainButton(title: "Start Finding Music", id: "find-finish", type: type) {
                    store.setSharing(state.shares)
                    withAnimation(.easeOut(duration: 0.25)) { store.finishSetup() }
                    state.password = ""; state.step = .welcome
                }
                FindLink(title: "Back", size: 12) { go(.folder) }
            }
            .padding(EdgeInsets(top: 20, leading: 0, bottom: 26, trailing: 0))
            small("Whoever sends you a file, or gets one from you, can see your internet address. If you share, others see the songs in your library folders and nothing else on this computer. Share and download only what you have the right to.")
        }
    }

    // MARK: Parts

    private func title(_ s: String) -> some View { Text(s).styledFont(type.bold(24)).foregroundStyle(skin.textPrimary).element(.libraryTitle) }
    private func text(_ s: String, centered: Bool = false) -> some View {
        PageText(s, .pageArtists, size: 13.5, color: skin.textSecondary).multilineTextAlignment(centered ? .center : .leading)
    }
    private func small(_ s: String, centered: Bool = false) -> some View {
        PageText(s, .pageDetails, size: 10.5, color: skin.textTertiary).multilineTextAlignment(centered ? .center : .leading)
    }
    private func steps(_ at: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { i in Capsule().foregroundStyle(i == at ? skin.accent : skin.textPrimary.opacity(i < at ? 0.35 : 0.14)).frame(width: i == at ? 22 : 8, height: 4) }
        }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 22, trailing: 0))
    }
}

/// The step's button: large, in the accent.
private struct FindMainButton: View {
    let title: String
    var enabled = true
    let id: String
    let type: PanelType
    let action: @MainActor () -> Void
    @Environment(\.skin) private var skin

    var body: some View {
        PillHover(enabled: enabled, action: action) { hovering in
            Text(title).styledFont(type.bold(13)).foregroundStyle(skin.textOnAccent).lineLimit(1)
                .padding(horizontal: 22).frame(height: 38)
                .box(skin.accent.opacity(hovering ? 1 : 0.92))
        }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityIdentifier(id)
    }
}

/// Why signing in didn't work, when it didn't.
private struct FindProblem: View {
    let store: SoulseekStore
    let type: PanelType
    @Environment(\.theme) private var theme

    var body: some View {
        let words: String? = switch store.connection {
        case .refused(let why): why
        case .waiting: "The network can't be reached. Check your internet connection; i2s keeps trying."
        default: nil
        }
        if let words {
            PageText(words, .pageDetails, size: 12, color: theme.colors.warning).padding(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0)).accessibilityIdentifier("find-problem")
        }
    }
}

private struct FindFolderBox: View {
    let store: SoulseekStore
    let type: PanelType
    @Environment(\.skin) private var skin

    var body: some View {
        let store = store, path = store.downloadFolder
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(Glyph.role("folder")).font(type.icon(18)).foregroundStyle(skin.accent)
                VStack(alignment: .leading, spacing: 2) {
                    PageText(Path.fileName(path), .pageTitles, size: 13.5, color: skin.textPrimary).lineLimit(1)
                    PageText(Path.parent(path), .pageDetails, size: 11, color: skin.textTertiary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PillButton(title: "Change\u{2026}", id: "find-folder") {
                    Platform.fileDialogs.openFolder(FileDialogOptions(title: "Where Music Goes", directory: store.library.musicFolder)) { if let path = $0 { store.setFolder(path) } }
                }
            }
            .padding(14)
            .box(skin.textPrimary.opacity(0.05), line: skin.textPrimary.opacity(0.1))
            .polymerContextMenu { [.action("Use the Music Folder", enabled: store.saved.folder != nil) { store.setFolder(nil) }] }
            PageText(store.folderIsInLibrary ? "It's inside your music folder, so new albums show up in your library by themselves."
                     : "This folder isn't part of your library. Add it in the Library window to see new albums there.",
                     .pageDetails, size: 11.5, color: skin.textSecondary)
        }
    }
}

private struct FindChoice: View {
    let title: String, detail: String
    let on: Bool
    let id: String
    let type: PanelType
    let action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(Glyph.role(on ? "largecircle.fill.circle" : "circle")).font(type.icon(16)).foregroundStyle(on ? skin.accent : skin.textTertiary)
            VStack(alignment: .leading, spacing: 4) {
                PageText(title, .pageTitles, size: 13.5, color: skin.textPrimary)
                PageText(detail, .pageDetails, size: 12, color: skin.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .box(skin.textPrimary.opacity(on ? 0.07 : hovering ? 0.05 : 0.03), line: on ? skin.accent.opacity(0.7) : skin.textPrimary.opacity(0.1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Account

struct FindSettings: View {
    let store: SoulseekStore
    let type: PanelType
    let width: Double
    @State private var forgetting = false
    @Environment(\.skin) private var skin
    @Environment(\.theme) private var theme

    var body: some View {
        let store = store, state = store.page
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SettingsCard(title: "Account") {
                    HStack(spacing: 12) {
                        SettingsLabel(text: store.saved.name)
                        Spacer(minLength: 10)
                        if store.password != nil { PillButton(title: "Copy Password", compact: true, id: "find-copy-password") { if let p = store.password { Platform.clipboard.setSecret(p) } } }
                        PillButton(title: store.connection == .off ? "Go Online" : "Go Offline", compact: true, id: "find-online") { store.toggleOnline() }
                    }
                    .frame(minHeight: SettingsType.rowHeight)
                    if store.isPasswordUnsaved {
                        PageText("This computer's password store didn't take your password. Copy it and keep it somewhere safe, or you can't sign in with this name again.", .pageDetails, size: 12, color: theme.colors.warning)
                            .padding(vertical: 6).accessibilityIdentifier("find-unsaved")
                    }
                    if case .refused = store.connection {
                        FindProblem(store: store, type: type)
                        HStack(spacing: 10) {
                            FindField(placeholder: "Password", text: Binding(get: { state.password }, set: { state.password = $0 }), secure: true, id: "find-password", type: type) { again() }
                            PillButton(title: "Sign In", prominent: true, id: "find-sign-in") { again() }
                        }
                        .padding(EdgeInsets(top: 10, leading: 0, bottom: 6, trailing: 0))
                    }
                    SettingsRowDivider()
                    HStack(spacing: 12) {
                        SettingsLabel(text: forgetting ? "Your music stays. Without the password, the name can't be used again." : "Use another account", secondary: true)
                        Spacer(minLength: 10)
                        if forgetting { PillButton(title: "Keep", compact: true, id: "find-keep") { forgetting = false } }
                        PillButton(title: "Forget Account", compact: true, id: "find-forget") {
                            if forgetting { forgetting = false; state.tab = .search; state.name = ""; store.forget() } else { forgetting = true }
                        }
                    }
                    .frame(minHeight: SettingsType.rowHeight)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsLabel(text: "Where music goes", secondary: true)
                    FindFolderBox(store: store, type: type)
                }
                SettingsCard(title: "Sharing") {
                    SettingsToggleRow(title: "Share my library", subtitle: "Others can search it and copy songs from it. Some people only send to those who share.",
                                      isOn: Binding(get: { store.saved.sharing }, set: { store.setSharing($0) }), id: "find-sharing") { store.setSharing(false) }
                    if store.saved.sharing {
                        SettingsSliderRow(title: "Songs sent at a time", value: Binding(get: { Double(store.saved.slots) }, set: { store.setSlots(Int($0)) }), range: 1...8, step: 1,
                                          text: { "\(Int($0))" }) { store.setSlots(2) }
                    }
                }
                SettingsCard(title: "Privacy") {
                    SettingsToggleRow(title: "Remember searches", subtitle: "Keeps your last searches on this computer to offer them again. Off also clears the ones kept so far.",
                                      isOn: Binding(get: { store.remembersSearches }, set: { store.remembersSearches = $0 }), id: "find-remember") { store.remembersSearches = true }
                    ForEach(store.blocked, id: \.self) { user in
                        SettingsRowDivider()
                        HStack(spacing: 12) {
                            SettingsLabel(text: user)
                            SettingsLabel(text: "Blocked", secondary: true)
                            Spacer(minLength: 10)
                            PillButton(title: "Unblock", compact: true, id: "find-unblock") { store.unblock(user) }
                        }
                        .frame(minHeight: SettingsType.rowHeight)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsLabel(text: "What others can see", secondary: true)
                    fact("While you're online", "Your name. i2s is online only while Find Music is open, something is downloading, or you share.")
                    fact("When you search", "Your words, next to your name. They are passed on to other people's programs, which look for a match.")
                    fact("When a file moves between you", "Your internet address. With a VPN, they see the VPN's.")
                    fact("When you share", "The songs in your library folders, by file and folder name, to copy. Nothing else on this computer.")
                }
                SettingsNote(text: "Find Music runs on the Soulseek network, which doesn't encrypt anything, your password included. Don't use that password anywhere else. Share and download only what you have the right to.")
            }
            .frame(width: min(width, 620), alignment: .leading)
            .padding(EdgeInsets(top: 2, leading: skin.edge, bottom: skin.edge, trailing: skin.edge))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func fact(_ when: String, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            PageText(when, .pageTitles, size: 12.5, color: skin.textPrimary)
            PageText(what, .pageDetails, size: 12, color: skin.textSecondary)
        }
        .padding(vertical: 3)
    }

    private func again() {
        let state = store.page
        guard !state.password.isEmpty else { return }
        store.signIn(name: store.saved.name, password: state.password)
        state.password = ""
    }
}
