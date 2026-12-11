// Ported from meimei macOS/Views/Downloads/SoulseekSetupView.swift: first-run Soulseek
// configuration in the Downloads window's own layout: a rail of steps, and the step on the right.
// Registration happens here; the server creates an account the first time an unused username
// signs in. Nothing connects before the account step. The password is never stored (phase 2:
// the keychain); the fake network accepts any password.
import Polymer

struct SoulseekSetupView: View {
    let store: SoulseekStore
    var onFinish: @MainActor () -> Void

    enum Step: Int, CaseIterable, Sendable {
        case overview, network, account, location, sharing, review
        var label: String {
            switch self {
            case .overview: return "overview"
            case .network: return "network"
            case .account: return "account"
            case .location: return "location"
            case .sharing: return "sharing"
            case .review: return "review"
            }
        }
        var title: String { label.capitalizedFirst }
    }

    enum SharingChoice { case downloads, downloadsAndLibrary, nothing }

    @State var step: Step
    @State private var reached: Step
    @State private var registering: Bool
    @State private var username: String
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var working = false
    @State private var sharing: SharingChoice = .downloads
    @Environment(\.skin) private var skin

    init(store: SoulseekStore, step: Step = .overview, onFinish: @escaping @MainActor () -> Void) {
        self.store = store
        self.onFinish = onFinish
        _step = State(initialValue: step)
        _reached = State(initialValue: step)
        _registering = State(initialValue: store.settings.username.isEmpty)
        _username = State(initialValue: store.settings.username)
    }

    var body: some View {
        HStack(spacing: Corners.inset) {
            rail
                .frame(width: 196)
                .frame(maxHeight: .infinity)
                .frostedPane(skin, tint: 0.08)
                .element(.downloadsNav)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { content }
                        .padding(24)
                        .frame(maxWidth: 680, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .clipped()
                footer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .frostedPane(skin, tint: 0.14)
            .element(.downloadsPage)
        }
    }

    // MARK: Rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("setup")
                .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                .padding(EdgeInsets(top: 4, leading: 8, bottom: 8, trailing: 0))
            ForEach(Step.allCases, id: \.self) { s in
                StepRow(number: s.rawValue + 1, title: s.title, current: s == step,
                        done: s.rawValue < reached.rawValue || (s == .account && isSignedIn),
                        enabled: s.rawValue <= reached.rawValue && !working, id: "dl-setup-step-\(s.label)") { step = s }
            }
            Spacer()
        }
        .padding(10)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Text(Format.pad(step.rawValue + 1, 2) + " / " + Format.pad(Step.allCases.count, 2))
                .styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
            if working { DLProgress(fraction: nil).frame(width: 90, height: 2) }
            Spacer()
            if step != .overview {
                PillButton(title: "Back", enabled: !working, id: "dl-setup-back") { step = Step(rawValue: step.rawValue - 1)!; error = nil }
            }
            PillButton(title: primaryTitle, prominent: true, enabled: canContinue && !working, id: "dl-setup-primary", action: primary)
        }
        .padding(EdgeInsets(top: 16, leading: 24, bottom: 16, trailing: 24))
        .onKeyPress(.return) {
            guard canContinue && !working else { return .ignored }
            primary()
            return .handled
        }
    }

    private var isSignedIn: Bool { store.status == .online && !store.settings.username.isEmpty && store.settings.username == username }

    private var primaryTitle: String {
        switch step {
        case .account: return isSignedIn ? "Continue" : (registering ? "Register" : "Sign In")
        case .review: return "Finish"
        default: return "Continue"
        }
    }

    private var canContinue: Bool {
        guard step == .account, !isSignedIn else { return true }
        let name = username.trimmingWhitespace
        return !name.isEmpty && !password.isEmpty && (!registering || password == confirm)
    }

    private func advance() {
        error = nil
        guard let next = Step(rawValue: step.rawValue + 1) else { return }
        step = next
        if next.rawValue > reached.rawValue { reached = next }
    }

    func primary() {
        switch step {
        case .overview:
            store.settings.enabled = true
            advance()
        case .network:
            advance()
        case .account:
            if isSignedIn { advance(); return }
            working = true
            error = nil
            store.signIn(username: username, password: password, creating: registering) { reason in
                working = false
                if let reason { error = reason } else { password = ""; confirm = ""; advance() }
            }
        case .location:
            try? store.files.createDirectory(store.settings.downloadFolder)
            advance()
        case .sharing:
            store.settings.shareDownloads = sharing != .nothing
            store.settings.shareLibrary = sharing == .downloadsAndLibrary
            store.rebuildShares()
            advance()
        case .review:
            store.settings.setupComplete = true
            onFinish()
        }
    }

    // MARK: Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .overview: SoulseekOverview(store: store)
        case .network: network
        case .account: account
        case .location: location
        case .sharing: sharingStep
        case .review: review
        }
    }

    private var network: some View {
        Group {
            LibraryHeader(title: "Network",
                          subtitle: "How Raven reaches Soulseek. Set this before signing in; no connection is made until the account step.")
            NetworkForm(store: store)
        }
    }

    private var account: some View {
        Group {
            LibraryHeader(title: "Account", subtitle: "Register a new account or sign in with an existing one.")
            if !isSignedIn {
                ChoiceChips(options: [("Register", nil), ("Sign In", nil)], selected: registering ? 0 : 1, id: "dl-setup-mode") {
                    if !working { registering = $0 == 0; error = nil }
                }
            }
            LibraryGroupBox(title: "credentials") {
                if isSignedIn {
                    HStack(spacing: 10) {
                        DLGlyph("person.crop.circle", size: 14).foregroundStyle(skin.textSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.settings.username).styledFont(TypeScale.strong)
                            Text("Signed in to \(store.serverAddress)").styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                        }
                        Spacer()
                        PillButton(title: "Sign Out", compact: true, id: "dl-setup-sign-out") { signOut() }
                            .help("Disconnects and forgets the password. Sign in with another account or register a new one.")
                    }
                    .padding(vertical: 4)
                    .polymerContextMenu { [.action("Sign Out", destructive: true) { signOut() }] }
                } else {
                    // Equal columns: two to sign in, three to register.
                    HStack(alignment: .top, spacing: 12) {
                        FormField(title: "Username", text: $username, placeholder: "")
                            .accessibilityIdentifier("dl-setup-username")
                            .frame(maxWidth: .infinity)
                        SecureFormField(title: "Password", text: $password, id: "dl-setup-password").frame(maxWidth: .infinity)
                        if registering { SecureFormField(title: "Confirm password", text: $confirm, id: "dl-setup-confirm").frame(maxWidth: .infinity) }
                    }
                    .padding(vertical: 4)
                    if registering && !confirm.isEmpty && confirm != password {
                        Text("Passwords do not match.").styledFont(TypeScale.caption).foregroundStyle(skin.accent)
                    }
                }
                if let error {
                    Text(error).styledFont(TypeScale.strong).foregroundStyle(skin.accent)
                        .padding(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                        .accessibilityIdentifier("dl-setup-error")
                }
            }
            LibraryGroupBox(title: "session") {
                SessionLog(lines: store.sessionLog)
            }
            LibraryGroupBox(title: "details") {
                SpecRow(label: "route", value: store.routeLabel)
                SpecRow(label: "registration", value: "Created by the server on first sign-in with an unused username")
                SpecRow(label: "recovery", value: "Passwords cannot be reset")
                SpecRow(label: "storage", value: "Not saved in this version: sign in each session")
            }
        }
    }

    /// Ends the session and forgets the password, back to the form.
    private func signOut() {
        store.signOut()
        username = ""
        password = ""
        confirm = ""
        error = nil
        registering = false
    }

    private var location: some View {
        Group {
            LibraryHeader(title: "Location", subtitle: "Completed downloads are saved to this folder.")
            LibraryGroupBox(title: "download folder") {
                HStack(spacing: 12) {
                    DLGlyph("downloads", size: 13).foregroundStyle(skin.textSecondary)
                    Text(DLTime.tilde(store.settings.downloadFolder))
                        .styledFont(TypeScale.body).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    PillButton(title: "Change…", compact: true, id: "dl-setup-change-folder") {
                        Platform.fileDialogs.openFolder(FileDialogOptions(title: "Download Folder", directory: store.settings.downloadFolder)) { path in
                            if let path { store.settings.downloadFolder = path }
                        }
                    }
                }
                .padding(vertical: 2)
                .accessibilityIdentifier("dl-setup-folder")
            }
            LibraryGroupBox(title: "organization") {
                SettingsToggleRow(title: "Preserve remote folder structure",
                                  subtitle: "Each download is saved inside the folder name used by the uploader.",
                                  isOn: store.binding(\.keepFolders), id: "dl-setup-keep-folders")
                SpecRow(label: "partial files", value: "Hidden .part files until complete; resumed on retry")
            }
        }
    }

    private var sharingStep: some View {
        Group {
            LibraryHeader(title: "Sharing",
                          subtitle: "Many users upload only to peers who share files. Sharing the download folder is the common configuration.")
            VStack(spacing: 6) {
                option(.downloads, "Download folder", "Completed downloads are shared.", tag: "recommended", id: "downloads")
                option(.downloadsAndLibrary, "Download folder and library", "Includes every folder in the i2s library.", tag: nil, id: "library")
                option(.nothing, "None", "Some users will decline your download requests.", tag: nil, id: "none")
            }
            LibraryGroupBox(title: "details") {
                SpecRow(label: "visibility", value: "Shared files can be browsed and downloaded by any Soulseek user")
                SpecRow(label: "partial files", value: "Never shared")
                SpecRow(label: "upload slots", value: "\(store.settings.uploadSlots) simultaneous")
            }
        }
    }

    private func option(_ choice: SharingChoice, _ head: String, _ detail: String, tag: String?, id: String) -> some View {
        let selected = sharing == choice
        return Button { sharing = choice } label: {
            HStack(spacing: 12) {
                DLGlyph(selected ? "checkmark.circle.fill" : "circle", size: 11)
                    .foregroundStyle(selected ? skin.accent : skin.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(head).styledFont(TypeScale.strong).foregroundStyle(skin.textPrimary)
                        if let tag { LibraryTag(text: tag) }
                    }
                    Text(detail).styledFont(TypeScale.caption).foregroundStyle(skin.textTertiary)
                }
                Spacer()
            }
            .padding(12)
            .background(selected ? skin.accent.opacity(0.1) : skin.textPrimary.opacity(0.03))
            .border(selected ? skin.accent.opacity(0.7) : skin.textPrimary.opacity(0.12), width: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dl-setup-share-" + id)
        .polymerContextMenu { [.action("Choose “\(head)”", checked: selected) { sharing = choice }] }
    }

    private var review: some View {
        Group {
            LibraryHeader(title: "Review", subtitle: "These settings can be changed later under Account and Sharing.")
            LibraryGroupBox(title: "configuration") {
                SpecRow(label: "account", value: store.settings.username, tag: store.status.label, tagAccent: store.status == .online)
                SpecRow(label: "location", value: DLTime.tilde(store.settings.downloadFolder))
                SpecRow(label: "sharing", value: store.settings.sharesNothing ? "None"
                        : (store.indexingShares ? "Indexing" : "\(store.sharedFiles) files in \(store.sharedFolders) folders"))
                SpecRow(label: "listening port", value: "TCP \(store.listeningPort.map { "\($0)" } ?? "\(store.settings.listenPort)")",
                        tag: store.listeningPort == nil ? "not listening" : "listening", tagAccent: store.listeningPort != nil)
            }
        }
    }
}

// MARK: - Parts

private struct StepRow: View {
    var number: Int
    var title: String
    var current: Bool
    var done: Bool
    var enabled: Bool
    var id: String
    var action: @MainActor () -> Void
    @State private var hovering = false
    @Environment(\.skin) private var skin

    var body: some View {
        Button { if enabled { action() } } label: {
            HStack(spacing: 10) {
                Text(Format.pad(number, 2))
                    .styledFont(SettingsType.font(10.5, bold: true))
                    .foregroundStyle(current ? skin.accent : skin.textTertiary)
                Text(title)
                    .styledFont(SettingsType.font(12, bold: current))
                    .foregroundStyle(current ? skin.textPrimary : enabled ? skin.textSecondary : skin.textTertiary)
                Spacer()
                if done && !current {
                    DLGlyph("checkmark.circle.fill", size: 9).foregroundStyle(skin.textTertiary)
                }
            }
            .padding(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
            .background(current ? skin.selection.opacity(0.55) : hovering && enabled ? skin.hover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
        .polymerContextMenu { [.action("Go to \(title)", enabled: enabled, action)] }
    }
}
