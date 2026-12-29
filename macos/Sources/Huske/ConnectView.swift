// Cloud sync pane. Huske.app publishes finalized transcript files; the MCP
// service is a separate Linux/VPS package and never runs inside this app.
//
// Two ways to reach GitHub: "Connect GitHub" (the Huske Sync app — no SSH,
// a token scoped to one repository; the engine owns the sign-in) and the
// manual repository URL that uses this Mac's own Git sign-in.

import AppKit
import HuskeKit
import SwiftUI

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var rendering
    @Environment(\.openURL) private var openURL
    /// The user asked for the manual (SSH / own Git sign-in) setup.
    @State private var manualRequested = false
    /// Picking a different repository while already publishing.
    @State private var choosingRepository = false

    var body: some View {
        let config = model.config
        SettingsForm {
            Section {
                if showsManualSetup {
                    manualSetup
                } else {
                    githubSetup
                }
                if let message = model.github.message {
                    SettingsNoticeRow(kind: .error, text: message)
                }
            } header: {
                SettingsSectionHeader(
                    title: "GitHub",
                    detail: "Keep a private copy of your transcripts on GitHub, where your AI tools can read them.")
            } footer: {
                FormNote(
                    "Only transcript Markdown is synced. Audio, screenshots, logs, settings and "
                        + "credentials stay on this Mac.")
            }

            if hasRemote || config.writeError != nil {
                Section {
                    if hasRemote {
                        publishControls
                    }
                    if let error = config.writeError {
                        SettingsNoticeRow(kind: .error, text: error, actionTitle: "Dismiss") {
                            config.clearWriteError()
                        }
                    }
                } header: {
                    Text("Publishing")
                }
            }

            agentsSection
        }
        .task {
            guard !rendering else { return }
            if model.config.snapshot == nil, model.capabilities?.configCLI == true {
                await model.config.reload(binary: model.binaryURL)
            }
            await refreshGitHub()
        }
        // Coming back from the browser (approved the app, created or shared a
        // repository) is the moment the answer changes.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !rendering else { return }
            Task { await refreshGitHub() }
        }
    }

    // MARK: mode

    private var hasRemote: Bool { !model.config.string("sync_remote").isEmpty }

    private var showsManualSetup: Bool {
        let github = model.github
        if github.supported == false { return true }
        if github.status?.usesGitHubApp == true { return false }
        if manualRequested { return true }
        // Someone already publishing with their own Git sign-in keeps that
        // setup until they choose Connect GitHub.
        return hasRemote && model.config.string("sync_auth", default: "git") != "github-app"
            && !github.connected && github.login == .idle
    }

    private func refreshGitHub() async {
        await model.github.refresh(binary: model.binaryURL)
        if model.github.connected,
            model.github.status?.repository == nil || choosingRepository
        {
            await model.github.loadShared(binary: model.binaryURL)
        }
    }

    // MARK: Connect GitHub

    @ViewBuilder
    private var githubSetup: some View {
        let github = model.github
        switch github.login {
        case .starting:
            SettingsProgressRow(text: "Asking GitHub for a sign-in code…")
        case .waiting(let code):
            waitingForApproval(code)
        case .idle:
            if github.connected {
                connectedSetup
            } else {
                connectPrompt
            }
        }
    }

    @ViewBuilder
    private var connectPrompt: some View {
        let expired = model.github.status?.usesGitHubApp == true
        LabeledContent {
            Button("Connect GitHub") {
                model.github.connect(binary: model.binaryURL)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.binaryURL == nil)
        } label: {
            Text(expired ? "Sign-in expired" : "Huske Sync")
            Text(
                expired
                    ? "The GitHub sign-in expired or was revoked. Connect again to keep publishing."
                    : "Reads and writes only the one private repository you share with it. It "
                        + "can't see, create or delete anything else.")
        }
        HStack {
            Spacer()
            Button("Use an SSH Key Instead") {
                manualRequested = true
            }
            .buttonStyle(.pointingLink)
        }
    }

    @ViewBuilder
    private func waitingForApproval(_ code: GitHubDeviceCode) -> some View {
        LabeledContent {
            Text(code.userCode)
                .font(.figures(22, .semibold))
                .tracking(2)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
        } label: {
            Text("Sign-in code")
            Text("Enter it on GitHub, then approve Huske Sync.")
        }
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Waiting for your approval…")
                .foregroundStyle(Theme.ink2)
            Spacer(minLength: 8)
            Button("Cancel") {
                model.github.cancelLogin()
            }
            Button("Copy Code and Open GitHub") {
                model.github.copyCodeAndOpenGitHub(code)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var connectedSetup: some View {
        let github = model.github
        LabeledContent {
            Button("Disconnect") {
                choosingRepository = false
                model.disconnectGitHub()
            }
            .disabled(github.working)
        } label: {
            Text("Account")
            Text("Connected as @\(github.status?.login ?? "")")
        }

        if let repository = github.status?.repository, github.status?.usesGitHubApp == true,
            !choosingRepository
        {
            LabeledContent {
                HStack(spacing: 8) {
                    if let url = URL(string: "https://github.com/\(repository)") {
                        Button("Open on GitHub") { openURL(url) }
                    }
                    Button("Change…") {
                        choosingRepository = true
                        Task { await model.github.loadShared(binary: model.binaryURL) }
                    }
                }
            } label: {
                Text("Publishing to")
                Text(repository)
                    .textSelection(.enabled)
            }
        } else {
            repositoryPicker
        }
    }

    @ViewBuilder
    private var repositoryPicker: some View {
        let github = model.github
        let shared = github.shared
        step(
            "1. Create a private repository",
            detail: "Your transcripts go there, and nowhere else.",
            action: "Create on GitHub…",
            url: URL(string: shared?.newRepositoryUrl ?? github.status?.newRepositoryUrl ?? ""))
        step(
            "2. Share it with Huske Sync",
            detail: "Choose “Only select repositories” and pick it.",
            action: "Share on GitHub…",
            url: URL(
                string: shared?.installationSettingsUrl ?? shared?.installUrl
                    ?? github.status?.installUrl ?? ""))

        if let shared {
            ForEach(shared.usable) { repo in
                LabeledContent {
                    Button("Publish Here") {
                        choosingRepository = false
                        model.useGitHubRepository(repo.fullName)
                    }
                    .disabled(github.working || model.syncRunning)
                } label: {
                    Text(repo.fullName)
                    Text("Private")
                }
            }
            ForEach(shared.publicOnes) { repo in
                Text("\(repo.fullName) is public, so Huske won't publish there.")
                    .foregroundStyle(Theme.ink2)
            }
            if shared.sharesEverything, let settings = shared.installationSettingsUrl,
                let url = URL(string: settings)
            {
                SettingsNoticeRow(
                    kind: .warning,
                    text: "Huske Sync can see all your repositories. It only needs the one with "
                        + "your transcripts.",
                    actionTitle: "Limit Access…"
                ) { openURL(url) }
            }
        }

        HStack(spacing: 8) {
            if choosingRepository {
                Button("Keep the Current Repository") { choosingRepository = false }
                    .buttonStyle(.pointingLink)
            }
            Spacer()
            if github.loadingShared || github.working {
                ProgressView().controlSize(.small)
            }
            Button("Check Again") {
                Task { await model.github.loadShared(binary: model.binaryURL) }
            }
            .disabled(github.loadingShared)
        }
    }

    private func step(_ title: String, detail: String, action: String, url: URL?) -> some View {
        LabeledContent {
            if let url {
                Button(action) { openURL(url) }
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }

    // MARK: manual setup (this Mac's own Git sign-in)

    @ViewBuilder
    private var manualSetup: some View {
        let config = model.config
        CommittingTextField(
            title: "Repository",
            explicit: config.isExplicit("sync_remote"),
            detail: "Uses this Mac's Git sign-in: an SSH key on your GitHub account, or the "
                + "HTTPS URL after `gh auth login`.",
            value: config.string("sync_remote"),
            prompt: "git@github.com:you/huske-transcripts.git",
            monospaced: true,
            width: 290
        ) { value in
            if value.isEmpty {
                config.unset("sync_remote")
            } else {
                config.set("sync_remote", to: .string(value))
            }
        }
        CommittingTextField(
            title: "Branch",
            explicit: config.isExplicit("sync_branch"),
            value: config.string("sync_branch", default: "main"),
            prompt: "main",
            monospaced: true,
            width: 140
        ) { config.set("sync_branch", to: .string($0)) }
        HStack(spacing: 8) {
            if model.github.supported != false {
                Button("Connect GitHub Instead") {
                    manualRequested = false
                    model.github.connect(binary: model.binaryURL)
                }
                .buttonStyle(.pointingLink)
            }
            Spacer()
            Button("Create a Private Repository…") { openURL(Self.newRepositoryURL) }
        }
    }

    // MARK: publishing

    @ViewBuilder
    private var publishControls: some View {
        let config = model.config
        Toggle(isOn: config.boolBinding("sync_enabled")) {
            SettingTitle("Sync automatically", explicit: config.isExplicit("sync_enabled"))
            Text(
                model.session.isBusy
                    ? "Starts with the next recording. Until then, use Sync now."
                    : "Pulls first, then commits and pushes after every finished transcript.")
        }

        LabeledContent {
            HStack(spacing: 8) {
                if model.syncRunning {
                    ProgressView().controlSize(.small)
                }
                Button("Sync Now") { model.syncNow() }
                    .disabled(model.syncRunning)
            }
        } label: {
            if let message = model.syncMessage {
                HStack(spacing: 5) {
                    Image(
                        systemName: model.syncSucceeded == true
                            ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(model.syncSucceeded == true ? Theme.ok : Theme.err)
                    .accessibilityHidden(true)
                    Text(model.syncSucceeded == true ? "Last sync worked" : "Last sync failed")
                }
                Text(message)
                    .font(.code(11))
                    .textSelection(.enabled)
            } else {
                Text("Sync now")
                Text("Publishes anything new without waiting.")
            }
        }

        // The recording engine's own sync runs in the background; its last
        // problem stays here until a clean run clears it.
        if let warning = model.session.snapshot?.warnings["sync"] {
            SettingsNoticeRow(kind: .warning, text: warning)
        }
    }

    // MARK: agents

    private var agentsSection: some View {
        Section {
            Text(
                "Claude, ChatGPT, Codex, Cursor and GitHub Copilot can read this repository "
                    + "through their own GitHub integration, with no server to run. When one "
                    + "asks which repositories to allow, choose only this one, and turn off any "
                    + "setting that lets the vendor train on your content."
            )
            .foregroundStyle(Theme.ink2)
            .fixedSize(horizontal: false, vertical: true)
            LabeledContent {
                Button("Deployment Guide") { openURL(Self.serviceGuideURL) }
            } label: {
                Text("Search over MCP")
                // `.init` picks the LocalizedStringKey overload so the
                // Markdown code spans render as code, not as backticks.
                Text(
                    .init(
                        "Run the separate `huske-mcp` service on a VPS. It pulls this repository, "
                            + "keeps a small SQLite index, and offers `search`, `fetch`, `recap`, "
                            + "`overview` and `sync_status`."))
            }
        } header: {
            Text("Read it from your AI tools")
        }
    }

    /// GitHub's new-repository form, prefilled and private by default. The
    /// query parameters are documented; unknown ones are ignored by GitHub.
    static let newRepositoryURL = URL(
        string: "https://github.com/new?name=huske-transcripts&visibility=private"
            + "&description=Private%20meeting%20transcripts%20published%20by%20Huske")!

    static let serviceGuideURL = URL(
        string: "https://github.com/tiagomoraes/huske/tree/develop/services/huske_mcp")!
}
