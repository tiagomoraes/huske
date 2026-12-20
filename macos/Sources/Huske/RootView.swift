import HuskeKit
import SwiftUI

/// The three places in the main window. Everything else is a setting and
/// lives in the Settings window (⌘,), see `SettingsTab`.
enum Pane: String, CaseIterable, Identifiable {
    case record
    case transcripts
    case phone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .record: return "Now"
        case .transcripts: return "Transcripts"
        case .phone: return "iPhone"
        }
    }

    var symbol: String {
        switch self {
        case .record: return "waveform"
        case .transcripts: return "doc.text"
        case .phone: return "iphone"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .record: return "1"
        case .transcripts: return "2"
        case .phone: return "3"
        }
    }
}

/// The window is the system's own: a `NavigationSplitView` whose sidebar is
/// a real sidebar `List` (on macOS 26 the floating Liquid Glass panel, with
/// row heights that follow the person's sidebar size setting), and a unified
/// toolbar that carries one thing, the record control.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        Group {
            if model.binaryMissing {
                OnboardingView()
            } else {
                NavigationSplitView {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 180, ideal: 204, max: 260)
                } detail: {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.canvas)
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) {
                                RecordControl()
                            }
                        }
                }
                .overlay { CommandPaletteOverlay() }
            }
        }
        .background(Theme.canvas)
        .task {
            model.settingsOpener = { openSettings() }
        }
        .sheet(isPresented: $model.recoverSheetVisible) {
            RecoverSheet()
        }
        .sheet(
            isPresented: Binding(
                get: { model.phoneSync.pairingSheetVisible },
                set: { visible in if !visible { model.phoneSync.endPairing() } })
        ) {
            PairPhoneSheet()
                .environment(model)
        }
        .sheet(
            isPresented: Binding(
                get: { model.accessibility.guideVisible },
                set: { model.accessibility.guideVisible = $0 })
        ) {
            AccessibilityGuideSheet()
                .environment(model)
        }
        // Speaker names are on but macOS hasn't allowed them: open the guide
        // once, the first time that is known (ADR 0015).
        .onChange(of: wantsCallNamesAccess, initial: true) { _, wants in
            if wants && !model.binaryMissing {
                model.accessibility.offerIfNeeded(callNamesOn: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.accessibility.refresh()
        }
        .onChange(of: model.session.snapshot?.recording) { _, recording in
            // Recording state at a glance from the Dock, matching the menu bar.
            NSApp.dockTile.badgeLabel = recording == true ? "REC" : nil
        }
        .onChange(of: model.session.isBusy) { _, busy in
            if !busy {
                NSApp.dockTile.badgeLabel = nil
            }
        }
    }

    /// The engine can name speakers, the person hasn't turned that off, and
    /// macOS hasn't allowed the read — or a call already said so.
    private var wantsCallNamesAccess: Bool {
        guard !model.accessibility.trusted else { return false }
        if model.session.snapshot?.warnings["call_names"] != nil { return true }
        let config = model.config
        return config.snapshot?.effective["call_names"] != nil && config.bool("call_names", default: true)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.pane {
        case .record: RecordView()
        case .transcripts: TranscriptsView()
        case .phone: PhoneView()
        }
    }
}

// MARK: - sidebar

/// Three places and a way to Settings. No wordmark, no version, no boxes:
/// the window already says it is Huske, and the sidebar's job is to say where
/// you are. State shows only when it matters — a red dot on Now while
/// recording, a count on iPhone while recordings are on their way.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: selection) {
            ForEach(Pane.allCases) { pane in
                SidebarRow(pane: pane)
                    .tag(pane)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter()
        }
    }

    /// The list selects optionally; the window always shows one pane.
    private var selection: Binding<Pane?> {
        Binding(
            get: { model.pane },
            set: { if let pane = $0 { model.pane = pane } })
    }
}

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let pane: Pane

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(pane.title)
                Spacer(minLength: 4)
                if pane == .record, isRecording {
                    // The recording light: red while it records, dimmed
                    // while paused, like the toolbar mark.
                    Circle()
                        .fill(isPaused ? Theme.ink3 : Theme.signal)
                        .frame(width: 7, height: 7)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .motion(Theme.settle, value: isRecording)
        } icon: {
            Image(systemName: pane.symbol)
                // Monochrome: the sidebar is chrome, and colour is the
                // recording light's job. `.secondary` still turns white on an
                // emphasised selection.
                .foregroundStyle(.secondary)
        }
        .badge(pane == .phone ? phoneOnTheWay : 0)
        .accessibilityLabel(accessibilityLabel)
        .help("\(pane.title) (⌘\(String(pane.shortcut.character)))")
    }

    private var isRecording: Bool {
        model.session.isBusy && model.session.snapshot?.recording == true
    }

    private var isPaused: Bool {
        model.session.snapshot?.paused == true
    }

    /// iPhone recordings that have left the phone but aren't transcripts yet.
    private var phoneOnTheWay: Int {
        model.phoneSync.recordings.filter { !$0.state.isTerminal && $0.state != .unknown }.count
    }

    private var accessibilityLabel: String {
        switch pane {
        case .record where isRecording: return isPaused ? "Now, paused" : "Now, recording"
        case .phone where phoneOnTheWay > 0:
            return "iPhone, \(phoneOnTheWay) recording\(phoneOnTheWay == 1 ? "" : "s") on the way"
        default: return pane.title
        }
    }
}

/// Pinned to the sidebar's floor, set apart by space alone: Settings, and a
/// quiet note when a newer Huske.app exists.
struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let update = model.appUpdate {
                UpdateChip(release: update)
            }
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .buttonStyle(SidebarFooterButtonStyle())
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}

/// A footer action drawn like a sidebar row, so it reads as one of them.
struct SidebarFooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .labelStyle(SidebarFooterLabelStyle())
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                        .fill(
                            configuration.isPressed
                                ? Theme.selection
                                : (hovering ? Theme.selection.opacity(0.6) : Color.clear))
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                .hoverTracking($hovering)
                .animation(Theme.easeFast, value: hovering)
        }
    }
}

private struct SidebarFooterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink2)
                .frame(width: 20)
            configuration.title
                .font(.ui(13))
                .foregroundStyle(Theme.ink)
        }
    }
}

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

/// A newer Huske.app exists. Deliberately quiet: it sits on the sidebar's
/// floor, never in front of a session, and it links out rather than
/// pretending the app can replace itself.
struct UpdateChip: View {
    let release: AppRelease
    @State private var hovering = false

    var body: some View {
        Link(destination: release.downloadURL ?? release.pageURL) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 14))
                    .frame(width: 20)
                Text("Huske \(release.tag) is out")
                    .font(.ui(12.5, .medium))
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous)
                    .fill(hovering ? Theme.selection.opacity(0.6) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingCursor(hovering: $hovering)
        .animation(Theme.easeFast, value: hovering)
        .help("Download Huske \(release.tag)")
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

/// The Huske mark, drawn natively: the margin bar and three lines of a
/// page. On a tile (`tiled`) it is the app icon's face; bare, it is the
/// mark. The bar is the recording light.
struct LogoMark: View {
    var size: CGFloat = 64
    var tiled = true

    var body: some View {
        Canvas { context, canvasSize in
            let u = canvasSize.width / 64.0
            func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                let rect = CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 2.75 * u, style: .continuous),
                    with: .color(color))
            }
            let lines: Color
            if tiled {
                context.fill(
                    Path(
                        roundedRect: CGRect(origin: .zero, size: canvasSize),
                        cornerRadius: 14.5 * u, style: .continuous),
                    with: .color(Color(nsColor: NSColor(rgb: 0x1C1E22))))
                lines = Color(nsColor: NSColor(rgb: 0xF2F3F5))
            } else {
                lines = Theme.ink
            }
            bar(13.25, 9.5, 5.5, 44.5, Theme.signal)
            bar(23.75, 27.5, 27, 5.5, lines)
            bar(23.75, 38, 19, 5.5, lines)
            bar(23.75, 48.5, 11, 5.5, lines)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Huske")
    }
}
