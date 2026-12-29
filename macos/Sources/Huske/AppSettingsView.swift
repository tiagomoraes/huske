import HuskeKit
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window's tabs. Everything that is a setting lives here, in
/// one window (⌘,): the main window keeps only the three places you work in.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case recording
    case transcription
    case sync
    case calendar
    case engine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .recording: return "Recording"
        case .transcription: return "Transcription"
        case .sync: return "Sync"
        case .calendar: return "Calendar"
        case .engine: return "Engine"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .recording: return "mic"
        case .transcription: return "text.quote"
        case .sync: return "arrow.triangle.2.circlepath"
        case .calendar: return "calendar"
        case .engine: return "cpu"
        }
    }
}

/// The native Settings window: a toolbar of tabs, each one a grouped Form.
/// As wide as a Settings window is, as tall as the person wants it.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    /// The width, and the height it opens at.
    static let size = CGSize(width: 680, height: 620)
    static let minHeight: CGFloat = 420

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsPage(tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .frame(width: Self.size.width)
        .frame(minHeight: Self.minHeight, idealHeight: Self.size.height, maxHeight: .infinity)
    }
}

/// One tab's content.
struct SettingsPage: View {
    let tab: SettingsTab

    var body: some View {
        Group {
            switch tab {
            case .general: GeneralSettings()
            case .recording: ConfigView(scope: .recording)
            case .transcription: ConfigView(scope: .transcription)
            case .sync: ConnectView()
            case .calendar: CalendarSettings()
            case .engine: DoctorView()
            }
        }
        .environment(\.settingsEmbedded, true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - General

/// How Huske behaves as an app: starting with the Mac, and staying current.
struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        SettingsForm {
            Section {
                Toggle(
                    isOn: Binding(
                        get: { model.openAtLogin },
                        set: { model.setOpenAtLogin($0) }
                    )
                ) {
                    // The title fades with the switch; the reason it can't be
                    // used stays readable.
                    SettingTitle("Open Huske at login")
                    if !model.canManageLoginItem {
                        Text("Available in the packaged Huske.app.")
                    }
                    if let error = model.loginItemError {
                        SettingDetail(error, color: Theme.err)
                    }
                }
                .disabled(!model.canManageLoginItem)
                FormToggle(
                    "Start recording when Huske opens",
                    detail: "With both on, your Mac records from the moment you log in.",
                    isOn: $model.autoStartRecording)
            } header: {
                Text("Startup")
            }

            Section {
                FormToggle(
                    "Check for new versions",
                    detail: "Once a day Huske asks GitHub for the latest release number. Nothing "
                        + "else is sent, and no audio, transcript or identifier leaves this Mac.",
                    isOn: $model.checkForAppUpdates)
                LabeledContent {
                    HStack(spacing: 8) {
                        if model.appUpdateChecking {
                            ProgressView().controlSize(.small)
                        }
                        if let update = model.appUpdate {
                            Button("Release Notes") { openURL(update.pageURL) }
                            Button("Download") { openURL(update.downloadURL ?? update.pageURL) }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button("Check Now") { model.checkForAppUpdatesNow() }
                                .disabled(model.appUpdateChecking)
                        }
                    }
                } label: {
                    Text(updateLine)
                }
            } header: {
                Text("Updates")
            } footer: {
                SettingsFootnote("`HUSKE_NO_UPDATE_CHECK=1` turns the check off for the app and the engine alike.")
            }

            Section {
                LabeledContent("Huske") {
                    Text("Version \(model.appVersion)")
                        .font(.figures(12.5))
                        .textSelection(.enabled)
                }
                LabeledContent {
                    Button("Engine Settings…") { model.settingsTab = .engine }
                } label: {
                    Text("Engine")
                    Text(EngineInUseSection.versionLabel(model))
                        .font(.figures(11.5))
                        .foregroundStyle(model.binaryURL == nil ? Theme.err : Theme.ink2)
                }
                SettingsFileRow()
            } header: {
                Text("About")
            }
        }
    }

    @Environment(\.openURL) private var openURL

    /// What the last check found.
    private var updateLine: String {
        if let update = model.appUpdate {
            return "Huske \(update.tag) is available"
        }
        if model.appUpdateChecking {
            return "Checking…"
        }
        if model.appUpdateAsked {
            return "Huske is up to date"
        }
        return "Latest version"
    }
}

// MARK: - Calendar

struct CalendarSettings: View {
    var body: some View {
        SettingsForm {
            CalendarSettingsSection()
        }
    }
}

// MARK: - Engine

/// Which engine this app drives. Worth stating plainly: the app is a shell
/// over the CLI, so "which huske" decides what actually records, and a Mac
/// with a uv tool *and* a Homebrew install has two that drift apart.
struct EngineInUseSection: View {
    @Environment(AppModel.self) private var model
    @State private var pickingBinary = false

    var body: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    Button("Auto-Detect") { model.clearBinaryOverride() }
                        .disabled(model.binaryOverride == nil)
                    Button("Choose…") { pickingBinary = true }
                }
            } label: {
                Text(Self.versionLabel(model))
                    .font(.figures(13))
                    .foregroundStyle(model.binaryURL == nil ? Theme.err : Theme.ink)
                Text(model.binaryURL.map { EngineSwitchRow.tildeAbbreviated($0.path) } ?? "No engine found")
                    .font(.code(11))
                    .textSelection(.enabled)
                Text(selectionSummary)
            }
            .fileImporter(
                isPresented: $pickingBinary,
                allowedContentTypes: [.unixExecutable, .executable, .item]
            ) { result in
                if case .success(let url) = result {
                    model.setBinaryOverride(url.path)
                }
            }
            if let reason = model.engineFailureReason {
                SettingsNoticeRow(kind: .error, text: reason)
            }
            // With one install this is noise; with two it is the answer to
            // "why is Huske running a version I already upgraded past?".
            if model.engineCandidates.count > 1 {
                ForEach(model.engineCandidates, id: \.url) { candidate in
                    candidateRow(candidate)
                }
            }
        } header: {
            Text("Engine in use")
        } footer: {
            if model.engineCandidates.count > 1 {
                FormNote("Auto-detect drives the newest engine it finds. Choosing one pins it until you switch back.")
            }
        }
    }

    /// "Not found" only when there is no engine; a found engine that did not
    /// report a version is still the engine in use.
    static func versionLabel(_ model: AppModel) -> String {
        guard model.binaryURL != nil else { return "Not found" }
        return model.binaryVersion.map { "huske \($0)" } ?? "Version unknown"
    }

    private var selectionSummary: String {
        if model.binaryOverride != nil {
            return "Pinned to this path."
        }
        let count = model.engineCandidates.count
        return count > 1 ? "Found automatically, the newest of \(count) installed." : "Found automatically."
    }

    private func candidateRow(_ candidate: EngineCandidate) -> some View {
        let inUse =
            candidate.url.resolvingSymlinksInPath()
            == model.binaryURL?.resolvingSymlinksInPath()
        return LabeledContent {
            if inUse {
                Text("In use")
            } else {
                Button("Use") { model.useEngine(candidate) }
            }
        } label: {
            Text("huske " + (candidate.version?.description ?? "(no version)"))
                .font(.figures(13))
                .foregroundStyle(candidate.version == nil ? Theme.err : Theme.ink)
            Text(EngineSwitchRow.tildeAbbreviated(candidate.origin))
                .font(.code(11))
                .textSelection(.enabled)
        }
    }
}
