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

/// The native Settings window: a toolbar of tabs, each one a page on the
/// same canvas as the main window.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    static let size = CGSize(width: 680, height: 620)

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsPage(tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// One tab's content, on the shared canvas.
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
        .background(Theme.canvas)
    }
}

// MARK: - General

/// How Huske behaves as an app: starting with the Mac, and staying current.
struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(
                    "Open Huske at login",
                    isOn: Binding(
                        get: { model.openAtLogin },
                        set: { model.setOpenAtLogin($0) }
                    )
                )
                .disabled(!model.canManageLoginItem)
                if !model.canManageLoginItem {
                    footnote("Available when running the packaged Huske.app.")
                }
                if let error = model.loginItemError {
                    footnote(error, color: Theme.err)
                }
                Toggle("Start recording when Huske opens", isOn: $model.autoStartRecording)
                footnote("Turn on both and your Mac records from the moment you log in.")
            } header: {
                Text("Startup")
            }

            Section {
                Toggle("Check for new versions automatically", isOn: $model.checkForAppUpdates)
                footnote(
                    "Once a day Huske asks GitHub for the latest release number. Nothing else "
                        + "is sent, and no audio, transcript or identifier leaves this Mac. "
                        + "HUSKE_NO_UPDATE_CHECK=1 turns it off for the app and the engine alike.")
                HStack(spacing: 8) {
                    Button("Check Now") { model.checkForAppUpdatesNow() }
                        .disabled(model.appUpdateChecking)
                    if model.appUpdateChecking {
                        ProgressView().controlSize(.small)
                    }
                    Spacer(minLength: 8)
                    updateStatus
                }
            } header: {
                Text("Updates")
            }

            Section {
                LabeledContent("Huske") {
                    Text("Version \(model.appVersion)")
                        .font(.figures(12.5))
                        .foregroundStyle(Theme.ink2)
                        .textSelection(.enabled)
                }
                LabeledContent("Engine") {
                    HStack(spacing: 10) {
                        Text(EngineInUseCard.versionLabel(model))
                            .font(.figures(12.5))
                            .foregroundStyle(model.binaryURL == nil ? Theme.err : Theme.ink2)
                        Button("Engine Settings…") { model.settingsTab = .engine }
                            .controlSize(.small)
                    }
                }
            } header: {
                Text("About")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var updateStatus: some View {
        if let update = model.appUpdate {
            HStack(spacing: 10) {
                Text("Huske \(update.tag) is available.")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink)
                Link("Download", destination: update.downloadURL ?? update.pageURL)
                    .font(.ui(12))
                Link("Release Notes", destination: update.pageURL)
                    .font(.ui(12))
            }
        } else if model.appUpdateAsked, !model.appUpdateChecking {
            Text("Huske is up to date.")
                .font(.ui(12))
                .foregroundStyle(Theme.ink2)
        }
    }

    private func footnote(_ text: String, color: Color = Theme.ink2) -> some View {
        Text(text)
            .font(.ui(11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Calendar

struct CalendarSettings: View {
    var body: some View {
        Form {
            CalendarSettingsSection()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Engine

/// Which engine this app drives. Worth stating plainly: the app is a shell
/// over the CLI, so "which huske" decides what actually records, and a Mac
/// with a uv tool *and* a Homebrew install has two that drift apart.
struct EngineInUseCard: View {
    @Environment(AppModel.self) private var model
    @State private var pickingBinary = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel("Engine in use")
                    Spacer()
                    Text(Self.versionLabel(model))
                        .font(.figures(12.5, .medium))
                        .foregroundStyle(model.binaryURL == nil ? Theme.err : Theme.ink2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.binaryURL.map { EngineSwitchRow.tildeAbbreviated($0.path) } ?? "No engine found")
                        .font(.code(11.5))
                        .foregroundStyle(model.binaryURL == nil ? Theme.err : Theme.ink)
                        .textSelection(.enabled)
                    Text(selectionSummary)
                        .font(.ui(11.5))
                        .foregroundStyle(Theme.ink2)
                }
                if let reason = model.engineFailureReason {
                    Text(reason)
                        .font(.ui(12))
                        .foregroundStyle(Theme.err)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button("Choose…") { pickingBinary = true }
                        .buttonStyle(SecondaryButtonStyle(size: .small))
                    Button("Auto-detect") { model.clearBinaryOverride() }
                        .buttonStyle(SecondaryButtonStyle(size: .small))
                        .disabled(model.binaryOverride == nil)
                }
                // With one install this is noise; with two it is the answer to
                // "why is Huske running a version I already upgraded past?".
                if model.engineCandidates.count > 1 {
                    VStack(spacing: 0) {
                        ForEach(Array(model.engineCandidates.enumerated()), id: \.element.url) { index, candidate in
                            if index > 0 { RowDivider(leading: 0, trailing: 0) }
                            candidateRow(candidate)
                        }
                    }
                    Text("Auto-detect drives the newest engine it finds. Choosing one pins it until you switch back.")
                        .font(.ui(11.5))
                        .foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .fileImporter(
            isPresented: $pickingBinary,
            allowedContentTypes: [.unixExecutable, .executable, .item]
        ) { result in
            if case .success(let url) = result {
                model.setBinaryOverride(url.path)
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
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("huske " + (candidate.version?.description ?? "(no version)"))
                    .font(.figures(12.5, inUse ? .semibold : .regular))
                    .foregroundStyle(candidate.version == nil ? Theme.err : Theme.ink)
                Text(EngineSwitchRow.tildeAbbreviated(candidate.origin))
                    .font(.code(11))
                    .foregroundStyle(Theme.ink2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if inUse {
                Text("In use")
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
            } else {
                Button("Use") { model.useEngine(candidate) }
                    .buttonStyle(SecondaryButtonStyle(size: .small))
            }
        }
        .padding(.vertical, 8)
    }
}
