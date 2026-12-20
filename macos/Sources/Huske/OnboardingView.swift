import HuskeKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - onboarding (engine binary missing)

struct OnboardingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 22) {
                LogoMark(size: 76)
                VStack(spacing: 10) {
                    Text("Welcome to Huske")
                        .font(.ui(26, .semibold))
                        .kerning(-0.4)
                        .foregroundStyle(Theme.ink)
                    Text(
                        "Huske needs its recording engine — a one-time, local "
                            + "install. Everything runs on this Mac."
                    )
                    .font(.ui(13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.ink2)
                    .lineSpacing(3)
                    .frame(maxWidth: 420)
                }

                EngineSetupActions(kind: .install)
                    .frame(maxWidth: 460)
            }
            Spacer()
            Text("huske records and transcribes entirely on this Mac — nothing leaves your machine.")
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        // If the user installs from a terminal instead, notice and move on.
        .task { await model.pollForBinary() }
    }
}

/// Install/upgrade actions shared by onboarding and the outdated-engine
/// screen: one click when a package manager can actually reach the engine in
/// use, copyable commands otherwise, with the manager's output streamed live.
struct EngineSetupActions: View {
    let kind: EngineInstaller.Kind
    @Environment(AppModel.self) private var model
    @State private var installer = EngineInstaller()
    @State private var pickingBinary = false
    /// A manager reported success and the app is still driving the same old
    /// engine. Upgrading something the app does not use looks exactly like
    /// upgrading nothing, so this state has to be named out loud.
    @State private var upgradeMissedTarget = false

    /// The manager to offer, or nil for "no one-click upgrade would be honest".
    ///
    /// For an upgrade it must be the manager that owns the engine *in use*.
    /// Falling back to "whatever is installed on this Mac" is how the app came
    /// to offer `uv tool upgrade huske` for an engine uv had never seen: it
    /// exits 0, upgrades some other install, and this screen never changes.
    private var manager: EngineInstaller.Manager? {
        guard kind == .upgrade else { return EngineInstaller.available().first }
        guard case .managed(let owner) = model.engineProvenance else { return nil }
        return owner.locate() != nil ? owner : nil
    }

    /// What the copyable commands should say when no manager owns the engine.
    /// You cannot upgrade a source checkout — you install a released one.
    private var fallbackKind: EngineInstaller.Kind {
        model.engineProvenance == .sourceCheckout ? .install : kind
    }

    var body: some View {
        VStack(spacing: 14) {
            if !installer.log.isEmpty {
                InstallConsole(lines: installer.log)
            }
            if installer.running {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(kind == .install
                        ? "Installing the huske engine…"
                        : "Upgrading the huske engine…")
                        .font(.ui(12))
                        .foregroundStyle(Theme.ink2)
                }
            } else {
                actions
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

    @ViewBuilder
    private var actions: some View {
        if installer.failed {
            Text("That didn't finish cleanly — the log above has the details. You can retry, or install from a terminal.")
                .font(.ui(12))
                .foregroundStyle(Theme.err)
                .multilineTextAlignment(.center)
        }
        if upgradeMissedTarget {
            Text(
                "The upgrade finished, but Huske is still pointed at "
                    + "\(model.binaryURL?.path ?? "the same engine")"
                    + " — it wasn't the one that got upgraded. Switch engines below."
            )
            .font(.ui(12))
            .foregroundStyle(Theme.err)
            .multilineTextAlignment(.center)
        }
        if kind == .upgrade {
            EngineSwitcher(prominent: manager == nil)
        }
        if let manager {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        Task { await run(manager) }
                    } label: {
                        Label(
                            kind == .install
                                ? "Install with \(manager.displayName)"
                                : "Upgrade with \(manager.displayName)",
                            systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)

                    checkAgainButton
                    locateButton
                }
                Text("runs `\(manager.commandLine(for: kind))`")
                    .font(.code(10.5))
                    .foregroundStyle(Theme.ink3)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                InstallCommandRow(
                    label: "uv",
                    command: EngineInstaller.Manager.uv.commandLine(for: fallbackKind))
                InstallCommandRow(
                    label: "brew",
                    command: EngineInstaller.Manager.brew.commandLine(for: fallbackKind))
            }
            HStack(spacing: 10) {
                checkAgainButton
                locateButton
            }
            Text(noManagerHint)
                .font(.ui(11.5))
                .foregroundStyle(Theme.ink3)
                .multilineTextAlignment(.center)
        }
    }

    private var noManagerHint: String {
        guard kind == .upgrade else {
            return "No uv or Homebrew found for a one-click install — run either command in a terminal; huske appears here by itself."
        }
        switch model.engineProvenance {
        case .sourceCheckout:
            return "This engine is a source checkout, so no package manager can upgrade it. Rebuild it in the repo, or install a released engine with one of the commands above."
        case .managed, .unknown:
            return "Nothing on this Mac manages that engine, so there is no upgrade to run in place — install a released engine with one of the commands above."
        }
    }

    private func run(_ manager: EngineInstaller.Manager) async {
        upgradeMissedTarget = false
        guard await installer.run(kind, using: manager) else { return }
        model.refreshBinary()
        await model.bootstrap()
        // Success from the manager is not success for the user: it may well
        // have upgraded an engine the app is not pointed at.
        upgradeMissedTarget = kind == .upgrade && !model.engineReady
    }

    private var checkAgainButton: some View {
        Button {
            model.refreshBinary()
            Task { await model.bootstrap() }
        } label: {
            Label("Check again", systemImage: "arrow.clockwise")
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private var locateButton: some View {
        Button("Locate huske…") { pickingBinary = true }
            .buttonStyle(SecondaryButtonStyle())
    }
}

/// What to offer when the selected engine will not run at all: switch to one
/// that does, unpin, repoint, or re-check.
///
/// Deliberately no upgrade button. A binary that never executed has no version
/// to move, and every package-manager offer here would act on something else.
struct EngineRepairActions: View {
    @Environment(AppModel.self) private var model
    @State private var pickingBinary = false

    var body: some View {
        let hasAlternatives = !model.healthyAlternatives.isEmpty
        VStack(spacing: 12) {
            EngineSwitcher(prominent: true)
            HStack(spacing: 10) {
                if model.binaryOverride != nil {
                    Button { model.clearBinaryOverride() } label: {
                        Label("Auto-detect", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(hasAlternatives ? AnyButtonStyle(SecondaryButtonStyle())
                                                 : AnyButtonStyle(PrimaryButtonStyle()))
                }
                Button {
                    model.refreshBinary()
                    Task { await model.bootstrap() }
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("Locate huske…") { pickingBinary = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if model.binaryOverride != nil {
                Text("Huske is pinned to that path in Settings (⌘,). Auto-detect drops the pin and drives the newest engine it can find.")
                    .font(.ui(11))
                    .foregroundStyle(Theme.ink3)
                    .multilineTextAlignment(.center)
            }
            if !hasAlternatives {
                VStack(alignment: .leading, spacing: 8) {
                    InstallCommandRow(
                        label: "uv",
                        command: EngineInstaller.Manager.uv.commandLine(for: .install))
                    InstallCommandRow(
                        label: "brew",
                        command: EngineInstaller.Manager.brew.commandLine(for: .install))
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
}

/// Every *working* engine on this Mac that isn't the one in use, one click
/// each — the way out of a selection that can't be repaired from in here.
///
/// "Working" means it answered `--version`. A candidate that stayed silent is
/// not an escape route; it may be broken in exactly the same way.
struct EngineSwitcher: View {
    @Environment(AppModel.self) private var model
    /// The first row leads the screen when nothing better is on offer.
    var prominent = false

    var body: some View {
        let alternatives = model.healthyAlternatives
        if !alternatives.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(alternatives.count == 1
                    ? "Another engine is installed"
                    : "Other engines are installed")
                    .font(.ui(12.5, .semibold))
                    .foregroundStyle(Theme.ink2)
                ForEach(Array(alternatives.enumerated()), id: \.element.url) { index, candidate in
                    EngineSwitchRow(
                        candidate: candidate, prominent: prominent && index == 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct EngineSwitchRow: View {
    @Environment(AppModel.self) private var model
    let candidate: EngineCandidate
    var prominent = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("huske \(candidate.version?.description ?? "?")")
                    .font(.ui(12.5, .semibold))
                    .foregroundStyle(Theme.ink)
                Text(EngineSwitchRow.tildeAbbreviated(candidate.origin))
                    .font(.code(10.5))
                    .foregroundStyle(Theme.ink3)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            Button("Use this engine") { model.useEngine(candidate) }
                .buttonStyle(prominent ? AnyButtonStyle(PrimaryButtonStyle())
                                       : AnyButtonStyle(SecondaryButtonStyle()))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                .fill(Theme.well)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    /// Paths are shown to be read, not to be complete: `~/.local/bin` beats
    /// `/Users/<someone>/.local/bin` in a one-line row.
    static func tildeAbbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        guard path.hasPrefix(home) else { return path }
        return "~" + path.dropFirst(home.count)
    }
}

/// Streamed package-manager output, auto-scrolled, in the recover-sheet's
/// sunken console voice.
struct InstallConsole: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.code(10.5))
                            .foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                            .id(index)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 150)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                    .fill(Theme.well)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .onChange(of: lines.count) {
                proxy.scrollTo(lines.count - 1, anchor: .bottom)
            }
        }
    }
}

struct InstallCommandRow: View {
    let label: String
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            Text(label)
                .font(.code(11, .medium))
                .foregroundStyle(Theme.ink2)
                .frame(width: 48, alignment: .leading)
            Text(command)
                .font(.code(12))
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11))
                    .foregroundStyle(copied ? Theme.ok : Theme.ink2)
            }
            .buttonStyle(.plain)
            .pointingCursor()
            .help("Copy")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                .fill(Theme.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }
}
