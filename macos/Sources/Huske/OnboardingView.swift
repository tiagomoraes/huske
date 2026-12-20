import HuskeKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - onboarding (engine binary missing)

/// The first thing a new Mac sees: the mark, one sentence about what is
/// missing, and the one way to get it. Nothing else competes.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 32)
            VStack(spacing: 28) {
                LogoMark(size: 64)
                VStack(spacing: 8) {
                    Text("Welcome to Huske")
                        .font(.ui(24, .semibold))
                        .kerning(-0.35)
                        .foregroundStyle(Theme.ink)
                    Text(
                        "Huske needs its recording engine. It's a one-time install, "
                            + "and everything runs on this Mac."
                    )
                    .font(.ui(13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.ink2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
                }

                EngineSetupActions(kind: .install)
                    .frame(maxWidth: 460)
            }
            .padding(.horizontal, 32)
            Spacer(minLength: 32)
            Text("Huske records and transcribes on this Mac. Nothing leaves it.")
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas, ignoresSafeAreaEdges: .all)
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
    /// You cannot upgrade a source checkout; you install a released one.
    private var fallbackKind: EngineInstaller.Kind {
        model.engineProvenance == .sourceCheckout ? .install : kind
    }

    var body: some View {
        VStack(spacing: 16) {
            if !installer.log.isEmpty {
                InstallConsole(lines: installer.log)
            }
            if installer.running {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(kind == .install ? "Installing the engine…" : "Updating the engine…")
                        .font(.ui(13))
                        .foregroundStyle(Theme.ink2)
                }
            } else {
                actions
            }
        }
        .motion(Theme.ease, value: installer.running)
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
            Notice(
                kind: .error,
                text: "That didn't finish cleanly. The log above has the details. Try again, "
                    + "or install from a terminal.")
        }
        if upgradeMissedTarget {
            Notice(
                kind: .error,
                text: "The update finished, but Huske still uses "
                    + "\(model.binaryURL.map { EngineSwitchRow.tildeAbbreviated($0.path) } ?? "the same engine"), "
                    + "which isn't the one that was updated. Switch engines below.")
        }
        if kind == .upgrade {
            EngineSwitcher(prominent: manager == nil)
        }
        if let manager {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button(
                        kind == .install
                            ? "Install with \(manager.displayName)"
                            : "Update with \(manager.displayName)"
                    ) {
                        Task { await run(manager) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)

                    checkAgainButton
                    locateButton
                }
                (Text("Runs ") + Text(manager.commandLine(for: kind)).font(.code(11)))
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink3)
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                InstallCommandRow(
                    label: "uv",
                    command: EngineInstaller.Manager.uv.commandLine(for: fallbackKind))
                InstallCommandRow(
                    label: "brew",
                    command: EngineInstaller.Manager.brew.commandLine(for: fallbackKind))
            }
            HStack(spacing: 8) {
                checkAgainButton
                locateButton
            }
            Text(noManagerHint)
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var noManagerHint: String {
        guard kind == .upgrade else {
            return "No uv or Homebrew here for a one-click install. Run either command in a "
                + "terminal and Huske picks the engine up by itself."
        }
        switch model.engineProvenance {
        case .sourceCheckout:
            return "This engine is a source checkout, so no package manager can update it. "
                + "Rebuild it in the repo, or install a released engine with one of the commands above."
        case .managed, .unknown:
            return "Nothing on this Mac manages that engine, so there's no update to run in place. "
                + "Install a released engine with one of the commands above."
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
        Button("Check Again") {
            model.refreshBinary()
            Task { await model.bootstrap() }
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
        VStack(spacing: 14) {
            EngineSwitcher(prominent: true)
            HStack(spacing: 8) {
                if model.binaryOverride != nil {
                    Button("Auto-Detect") { model.clearBinaryOverride() }
                        .buttonStyle(
                            hasAlternatives
                                ? AnyButtonStyle(SecondaryButtonStyle()) : AnyButtonStyle(PrimaryButtonStyle()))
                        .help("Drop the pinned path and use the newest engine Huske can find")
                }
                Button("Check Again") {
                    model.refreshBinary()
                    Task { await model.bootstrap() }
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("Locate huske…") { pickingBinary = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if model.binaryOverride != nil {
                Text(
                    "Huske is pinned to that path in Settings. Auto-detect drops the pin and uses "
                        + "the newest engine it can find."
                )
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !hasAlternatives {
                VStack(alignment: .leading, spacing: 6) {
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
/// each: the way out of a selection that can't be repaired from in here.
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
                ListHeader(
                    alternatives.count == 1 ? "Another engine is installed" : "Other engines are installed")
                VStack(spacing: 4) {
                    ForEach(Array(alternatives.enumerated()), id: \.element.url) { index, candidate in
                        EngineSwitchRow(candidate: candidate, prominent: prominent && index == 0)
                    }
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
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("huske \(candidate.version?.description ?? "?")")
                    .font(.ui(13, .medium))
                    .foregroundStyle(Theme.ink)
                Text(EngineSwitchRow.tildeAbbreviated(candidate.origin))
                    .font(.code(11))
                    .foregroundStyle(Theme.ink3)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            Button("Use This Engine") { model.useEngine(candidate) }
                .buttonStyle(
                    prominent ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous)
                .fill(Theme.well)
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

/// Streamed command output (a package manager, `huske recover`): mono on the
/// sunken well, pinned to the newest line as it grows.
struct InstallConsole: View {
    let lines: [String]
    var height: CGFloat = 150
    /// Shown while there are no lines yet.
    var placeholder: String?

    @Environment(\.screenRendering) private var rendering

    var body: some View {
        Group {
            if rendering {
                // The offscreen renderer draws no ScrollView content.
                VStack(alignment: .leading, spacing: 2) { content }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) { content }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
                }
                // Pinned to the bottom as lines overflow, while short logs still
                // start cleanly at the top edge.
                .defaultScrollAnchor(.bottom)
            }
        }
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous)
                .fill(Theme.well)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous))
    }

    @ViewBuilder
    private var content: some View {
        if lines.isEmpty, let placeholder {
            Text(placeholder)
                .font(.code(11))
                .foregroundStyle(Theme.ink3)
        }
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            Text(line)
                .font(.code(11))
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}

/// A command to run in a terminal, with the manager it belongs to and a way
/// to copy it.
struct InstallCommandRow: View {
    let label: String
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            Text(label)
                .font(.code(11))
                .foregroundStyle(Theme.ink3)
                .frame(width: 44, alignment: .leading)
            Text(command)
                .font(.code(12))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    copied = false
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusMD + 2, style: .continuous)
                .fill(Theme.well)
        )
    }
}
