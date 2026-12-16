// Top-level app state: engine binary resolution, engine config, the live
// session, transcripts, doctor, recovery. One instance, injected via
// SwiftUI's environment.

import Foundation
import HuskeKit
import Observation
import ServiceManagement
import SwiftUI

@MainActor
@Observable
final class AppModel {
    static let binaryOverrideKey = "huskeBinaryPath"
    static let autoStartRecordingKey = "huskeAutoStartRecording"
    static let autoUpdateCheckKey = "huskeCheckForAppUpdates"

    /// Current sidebar pane.
    var pane: Pane = .record

    /// Command palette (⌘K) visibility.
    var paletteVisible = false

    /// Bumped whenever some UI (palette, shortcuts) wants the transcripts
    /// search field focused; TranscriptsView observes it.
    private(set) var transcriptSearchFocusRequest = 0

    func focusTranscriptSearch() {
        pane = .transcripts
        transcriptSearchFocusRequest += 1
    }

    // MARK: login + autostart

    /// Start recording as soon as the app opens. Paired with "Open at login",
    /// the Mac records from the moment the user logs in.
    var autoStartRecording = UserDefaults.standard.bool(forKey: AppModel.autoStartRecordingKey) {
        didSet {
            UserDefaults.standard.set(autoStartRecording, forKey: Self.autoStartRecordingKey)
        }
    }

    private(set) var openAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var loginItemError: String?

    /// Login items need a real .app bundle; `swift run` dev binaries can't register.
    var canManageLoginItem: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    func setOpenAtLogin(_ enabled: Bool) {
        loginItemError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemError = error.localizedDescription
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: engine binary

    private(set) var binaryURL: URL?
    private(set) var binaryVersion: String?
    /// The user's pinned engine path, mirrored from UserDefaults so the state
    /// below stays observable. Load-bearing when nothing resolves: a pin that
    /// went stale is a choice to repair, not a fresh Mac to onboard.
    private(set) var binaryOverride: String?
    /// Every `huske` found on this machine. Usually one; a Mac with both a uv
    /// tool and a Homebrew install has more, and they drift apart — so the ones
    /// we did *not* pick are worth showing rather than silently ignoring.
    private(set) var engineCandidates: [EngineCandidate] = []
    /// Engines present but not in use, newest first.
    var shadowedEngines: [EngineCandidate] {
        BinaryLocator.shadowed(among: engineCandidates, chosen: binaryURL)
    }
    /// Engines that are not in use *and* proved they run — the ones the app
    /// can offer to switch to when the current one cannot be fixed from here.
    var healthyAlternatives: [EngineCandidate] {
        shadowedEngines.filter { $0.version != nil }
    }
    /// nil while probing; set once the CLI has been feature-detected.
    private(set) var capabilities: EngineCapabilities?

    /// The single question every setup screen and transport control asks.
    var engineState: EngineState {
        guard !isDemo else { return .ready }
        return EngineStateResolver.resolve(
            binary: binaryURL, override: binaryOverride, capabilities: capabilities)
    }

    var engineReady: Bool { engineState == .ready }
    var binaryMissing: Bool { engineState == .missing }
    /// The engine runs, and predates the app's control protocol.
    var engineOutdated: Bool {
        if case .outdated = engineState { return true }
        return false
    }
    /// The engine cannot run at all — no upgrade reaches this one.
    var engineUnusable: Bool {
        if case .unusable = engineState { return true }
        return false
    }
    /// Why the selected engine cannot run, when it cannot.
    var engineFailureReason: String? {
        if case .unusable(_, let reason) = engineState { return reason }
        return nil
    }
    /// The path that failing state is about — possibly a pin that no longer
    /// resolves to anything, which is why it is not just `binaryURL`.
    var engineFailurePath: String? {
        if case .unusable(let path, _) = engineState { return path }
        return nil
    }
    /// True between choosing an engine and learning what it can do. Screens
    /// wait on it rather than flashing an idle state they take straight back —
    /// every "Check Again" and every engine switch passes through here.
    var engineProbing: Bool { !isDemo && binaryURL != nil && capabilities == nil }

    /// How the engine in use got here, which decides whether "upgrade" is a
    /// real offer or a dead end.
    var engineProvenance: EngineInstaller.Provenance {
        binaryURL.map { EngineInstaller.provenance(of: $0) } ?? .unknown
    }

    // MARK: subsystems

    let session = SessionController()
    let transcripts = TranscriptStore()
    let config = ConfigStore()
    /// Transcript cleanup status, models, keys and consent (`huske llm`).
    let cleanup = CleanupStore()
    /// The transcription-model catalog, downloads and Try runs (`huske models`).
    let models = ModelsStore()
    /// Receives recordings from paired iPhones (specs/002-phone-sync).
    let phoneSync = PhoneSyncCoordinator()
    let github = GitHubSyncController()
    /// The Accessibility permission speaker names need (ADR 0015) and the
    /// guide that walks someone through allowing it.
    let accessibility = AccessibilityAccess()
    /// The Mac's calendars: menu bar agenda, meeting reminders, and the
    /// snapshot that names meetings in transcripts (ADR 0016).
    let calendar = CalendarController()

    /// Opens (or brings back) the main window. Set by the app scene, which
    /// owns SwiftUI's `openWindow`.
    @ObservationIgnored var windowOpener: (() -> Void)?

    // MARK: doctor

    private(set) var doctorReport: DoctorReport?
    private(set) var doctorError: String?
    private(set) var doctorRunning = false

    // MARK: cloud sync

    private(set) var syncRunning = false
    private(set) var syncMessage: String?
    private(set) var syncSucceeded: Bool?

    // MARK: recover

    private(set) var recoverLog: [String] = []
    private(set) var recoverRunning = false
    private(set) var recoverExitCode: Int32?
    var recoverSheetVisible = false

    // MARK: devices (config pane, outside a session)

    private(set) var devicesReport: DevicesReport?

    let isDemo = ProcessInfo.processInfo.environment["HUSKE_APP_DEMO"] == "1"
    @ObservationIgnored private var demo: DemoSession?

    init() {
        refreshBinary()
        phoneSync.attach(model: self)
        calendar.attach(model: self)
    }

    // MARK: launch

    @ObservationIgnored private let launchGate = LaunchGate()

    /// From the app delegate, once the app has launched — window or not. A
    /// login item, or a main window that was closed at the last quit, starts
    /// with no window, and `bootstrap()` used to run only from that window's
    /// task: a paired iPhone could not reach the Mac (and "start recording
    /// when Huske opens" did nothing) until someone opened the window.
    func bootstrapAtLaunch() {
        launchGate.startAtLaunch { [weak self] in await self?.bootstrap() }
    }

    /// From the main window's task: joins the launch run while it is still
    /// going (a normal launch must not probe the engine twice); a window
    /// opened later bootstraps again, as it always has.
    func bootstrapFromWindow() async {
        await launchGate.runFromWindow { [weak self] in await self?.bootstrap() }
    }

    func bootstrap() async {
        if isDemo {
            let demo = DemoSession(controller: session)
            self.demo = demo
            demo.start()
            transcripts.setRoot(defaultTranscriptRoot())
            calendar.start()
            return
        }
        if let binaryURL {
            let caps = await EngineCapabilities.probe(binary: binaryURL)
            guard self.binaryURL == binaryURL else { return }
            capabilities = caps
            binaryVersion = caps.version ?? binaryVersion
            if caps.configCLI {
                await config.reload(binary: binaryURL)
            }
        }
        syncTranscriptRoot()
        // A calendar connected at an earlier launch comes back by itself; the
        // engine config (just reloaded) says where its snapshot goes.
        calendar.start()
        calendar.engineConfigChanged()
        // Listen for paired iPhones whether or not anything is recording:
        // the menu bar app is resident, so a phone can sync any time.
        phoneSync.startIfEnabled()
        // If an engine session is already recording (relaunch, login item
        // race, headless `huske run`), surface it instead of starting anew.
        session.attachIfEngineRunning()
        if autoStartRecording, !session.isBusy, capabilities?.controlSocket == true {
            startRecording()
        }
        if checkForAppUpdates {
            checkForAppUpdatesNow(force: false)
        }
    }

    // MARK: binary management

    func refreshBinary() {
        let override = UserDefaults.standard.string(forKey: Self.binaryOverrideKey)
        // Enumerate once and derive both the choice and the shadow list — each
        // candidate costs a `huske --version` subprocess, so don't probe twice.
        let found = BinaryLocator.candidates()
        engineCandidates = found
        binaryOverride = (override?.isEmpty == false) ? override : nil
        if let binaryOverride {
            binaryURL = BinaryLocator.locate(override: binaryOverride)
        } else {
            binaryURL = BinaryLocator.best(among: found)?.url
        }
        binaryVersion = nil
        capabilities = nil
    }

    /// Drive this specific engine from now on.
    ///
    /// Written as an override rather than left to auto-detection: the user
    /// picked it, and auto-detection would hand the session back to whichever
    /// install happens to report the highest version next week.
    func useEngine(_ candidate: EngineCandidate) {
        setBinaryOverride(candidate.url.path)
    }

    /// Drop the pin and go back to "newest installed engine wins".
    func clearBinaryOverride() {
        setBinaryOverride(nil)
    }

    func setBinaryOverride(_ path: String?) {
        if let path, !path.isEmpty {
            UserDefaults.standard.set(path, forKey: Self.binaryOverrideKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.binaryOverrideKey)
        }
        refreshBinary()
        Task { await bootstrap() }
    }

    /// Onboarding watcher: notices the engine appearing (e.g. installed from
    /// a terminal while the welcome screen is up) and moves on by itself.
    func pollForBinary() async {
        while !Task.isCancelled, binaryMissing {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, binaryMissing else { return }
            let override = UserDefaults.standard.string(forKey: Self.binaryOverrideKey)
            if BinaryLocator.locate(override: override) != nil {
                refreshBinary()
                await bootstrap()
            }
        }
    }

    // MARK: app updates

    /// This bundle's version — stamped from pyproject.toml at build time, so
    /// it is the same string the engine reports for the same release.
    var appVersion: String { stampedAppVersion ?? "0.0.0" }

    /// The bundle's version, or nil for an unstamped development build
    /// (`swift run` has no Info.plist). Screens show this one; the update
    /// check keeps `appVersion`, whose 0.0.0 makes any release look newer.
    var stampedAppVersion: String? {
        previewAppVersion
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Render seam: screenshots show a fixed app version, not the dev build's.
    private var previewAppVersion: String?

    /// The app's version beside the engine's. They update separately, so
    /// every screen that shows one shows both.
    var versions: AppEngineVersions {
        AppEngineVersions(app: stampedAppVersion, engine: binaryVersion)
    }

    /// The engine's version as people should read it, including the states
    /// where there is no number to show yet.
    var engineVersionLabel: String {
        if let binaryVersion { return binaryVersion }
        if binaryURL == nil { return "not found" }
        return engineProbing ? "checking…" : "unknown"
    }

    /// The command that upgrades the engine in use, when a package manager
    /// owns it. nil for a source checkout or an unknown install, where naming
    /// a command would upgrade some other engine.
    var engineUpgradeCommand: String? {
        guard case .managed(let manager) = engineProvenance else { return nil }
        return manager.commandLine(for: .upgrade)
    }

    /// Why the app and engine numbers differ and what to update, or nil.
    var versionSkewExplanation: String? {
        versions.explanation(engineUpgrade: engineUpgradeCommand)
    }

    /// Ask GitHub once a day whether a newer Huske.app exists.
    ///
    /// On by default, matching the banner the engine has always printed from
    /// its PyPI check — and honouring the same HUSKE_NO_UPDATE_CHECK opt-out.
    /// The app is the only surface an app user ever sees, so without this a
    /// new release is invisible to exactly the people who installed the zip.
    var checkForAppUpdates: Bool =
        (UserDefaults.standard.object(forKey: AppModel.autoUpdateCheckKey) as? Bool) ?? true
    {
        didSet {
            UserDefaults.standard.set(checkForAppUpdates, forKey: Self.autoUpdateCheckKey)
        }
    }

    private(set) var appUpdate: AppRelease?
    private(set) var appUpdateChecking = false
    /// Set once the user has asked in person, so "you're up to date" can be
    /// said out loud. The daily background check stays silent when there is
    /// nothing to report.
    private(set) var appUpdateAsked = false

    /// `force` skips the 24 h cache — what the menu command does, because
    /// someone who just asked deserves a real answer, not yesterday's.
    func checkForAppUpdatesNow(force: Bool = true) {
        guard !appUpdateChecking, !isDemo else { return }
        appUpdateChecking = true
        if force { appUpdateAsked = true }
        Task {
            self.appUpdate = await AppUpdateCheck.availableUpdate(
                currentVersion: self.appVersion, force: force)
            self.appUpdateChecking = false
        }
    }

    // MARK: session

    func startRecording() {
        guard let binaryURL else { return }
        session.startEngine(binary: binaryURL)
    }

    /// A meeting reminder or the menu asked Huske to record: start the
    /// engine if it is idle, resume it if it is paused, otherwise leave it be.
    /// Waits for start-up first — a reminder click can be what launched the
    /// app, and start-up may itself attach to a running engine.
    func ensureRecording() {
        Task { @MainActor in
            await launchGate.waitForLaunch()
            if session.isBusy {
                if session.snapshot?.paused == true { session.pauseResume() }
                return
            }
            guard engineReady else {
                // Nothing to record with yet: show why.
                openMainWindow()
                return
            }
            startRecording()
        }
    }

    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            windowOpener?()
        }
    }

    // MARK: config → transcripts root

    func syncTranscriptRoot() {
        let path = config.snapshot?.string("output_root")
        let url = path.map { URL(fileURLWithPath: $0, isDirectory: true) }
        transcripts.setRoot(url ?? defaultTranscriptRoot())
    }

    private func defaultTranscriptRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("huske/transcripts", isDirectory: true)
    }

    // MARK: cloud sync

    func syncNow() {
        Task { await performSync() }
    }

    /// Run `huske sync` once; `true` when it published without problems.
    @discardableResult
    func performSync() async -> Bool {
        guard let binaryURL, !syncRunning else { return false }
        syncRunning = true
        syncMessage = nil
        syncSucceeded = nil
        defer { syncRunning = false }
        do {
            let result = try await CLIRunner.run(
                binary: binaryURL, arguments: ["sync"], timeout: 180)
            let output = (result.stdout + "\n" + result.stderr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            syncSucceeded = result.status == 0
            syncMessage =
                output.isEmpty
                ? (result.status == 0 ? "Repository is current." : "Sync failed.")
                : output
            return result.status == 0
        } catch {
            syncSucceeded = false
            syncMessage = Self.describe(error)
            return false
        }
    }

    /// Finish "Connect GitHub": point sync at the chosen repository, publish
    /// once, and — only if that worked — publish automatically from now on.
    func useGitHubRepository(_ fullName: String) {
        Task {
            guard await github.use(fullName, binary: binaryURL) else { return }
            await config.reload(binary: binaryURL)
            if await performSync(), !config.bool("sync_enabled") {
                config.set("sync_enabled", to: .bool(true))
            }
            await github.refresh(binary: binaryURL)
        }
    }

    func disconnectGitHub() {
        Task {
            await github.disconnect(binary: binaryURL)
            await config.reload(binary: binaryURL)
        }
    }

    func runDoctor() {
        guard let binaryURL, !doctorRunning else { return }
        doctorRunning = true
        doctorError = nil
        Task {
            do {
                self.doctorReport = try await DoctorBridge.run(binary: binaryURL)
            } catch {
                self.doctorError = Self.describe(error)
            }
            self.doctorRunning = false
        }
    }

    // MARK: devices

    func refreshDevices() {
        guard let binaryURL, capabilities?.devicesCLI == true else { return }
        Task {
            self.devicesReport = try? await DevicesBridge.list(binary: binaryURL)
        }
    }

    // MARK: recover

    func runRecover() {
        guard let binaryURL, !recoverRunning else { return }
        recoverRunning = true
        recoverExitCode = nil
        recoverLog = []
        recoverSheetVisible = true
        Task {
            do {
                let status = try await CLIRunner.stream(
                    binary: binaryURL,
                    arguments: ["recover"],
                    onLine: { [weak self] line in
                        // EngineProcess delivers on the main queue.
                        MainActor.assumeIsolated {
                            self?.recoverLog.append(line)
                        }
                    }
                )
                self.recoverExitCode = status
            } catch {
                self.recoverLog.append("failed to launch: \(Self.describe(error))")
                self.recoverExitCode = -1
            }
            self.recoverRunning = false
        }
    }

    /// Preview/render seam for the offscreen screen renderer.
    func _previewInject(
        doctor: DoctorReport? = nil,
        capabilities caps: EngineCapabilities? = nil,
        binary: URL? = nil,
        version: String? = nil,
        appVersion: String? = nil,
        candidates: [EngineCandidate]? = nil
    ) {
        if let doctor { doctorReport = doctor }
        if let caps { capabilities = caps }
        if let binary { binaryURL = binary }
        if let version { binaryVersion = version }
        if let appVersion { previewAppVersion = appVersion }
        if let candidates { engineCandidates = candidates }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case ConfigBridgeError.commandFailed(let message),
            DoctorBridgeError.commandFailed(let message),
            DevicesBridgeError.commandFailed(let message),
            LLMBridgeError.badOutput(let message),
            ModelsBridgeError.badOutput(let message),
            ModelsBridgeError.failed(let message):
            return message
        default:
            return error.localizedDescription
        }
    }
}

// MARK: - engine configuration store

/// One step of a config write: what the engine is told, in order.
enum ConfigOp: Equatable {
    case set(String, JSONValue)
    /// A whole-number key (written without the float `.0`).
    case setInt(String, Int)
    case unset(String)

    var key: String {
        switch self {
        case .set(let key, _), .setInt(let key, _), .unset(let key): return key
        }
    }

    /// What the UI shows until the engine has answered; `.null` = default.
    var optimistic: JSONValue {
        switch self {
        case .set(_, let value): return value
        case .setInt(_, let value): return .number(Double(value))
        case .unset: return .null
        }
    }
}

@MainActor
@Observable
final class ConfigStore {
    private(set) var snapshot: HuskeConfigSnapshot?
    private(set) var loadError: String?
    private(set) var writeError: String?
    private(set) var loading = false
    /// Writes sent to the engine and not yet answered.
    private(set) var pendingWrites = 0
    /// Optimistic values for keys with an in-flight write (`.null` = unset).
    private var overrides: [String: JSONValue] = [:]

    @ObservationIgnored private var binary: URL?
    /// Each `huske config set` is a read-modify-write of one TOML file, so two
    /// at once could lose one. Writes run one after another, in order.
    @ObservationIgnored private var writeChain: Task<Void, Never>?

    func reload(binary: URL?) async {
        await load(binary: binary)
        overrides = [:]
    }

    private func load(binary: URL?) async {
        self.binary = binary
        guard let binary else {
            snapshot = nil
            return
        }
        loading = true
        defer { loading = false }
        do {
            snapshot = try await ConfigBridge.load(binary: binary)
            loadError = nil
        } catch {
            loadError = AppModel.describe(error)
        }
    }

    func clearWriteError() { writeError = nil }

    /// Preview/render seam.
    func _previewInject(snapshot snap: HuskeConfigSnapshot) {
        snapshot = snap
    }

    // MARK: typed accessors (override-aware)

    /// The value the UI should show: an in-flight write, else the engine's.
    func value(_ key: String) -> JSONValue? {
        if let pending = overrides[key] {
            return pending == .null ? nil : pending
        }
        return snapshot?.effective[key]
    }

    /// True while `key` waits for an unset to land (show the default).
    private func pendingUnset(_ key: String) -> Bool { overrides[key] == .null }

    func string(_ key: String, default fallback: String = "") -> String {
        if case .string(let s)? = overrides[key] { return s }
        if pendingUnset(key) { return fallback }
        return snapshot?.string(key) ?? fallback
    }

    func bool(_ key: String, default fallback: Bool = false) -> Bool {
        if case .bool(let b)? = overrides[key] { return b }
        if pendingUnset(key) { return fallback }
        return snapshot?.bool(key) ?? fallback
    }

    func double(_ key: String, default fallback: Double = 0) -> Double {
        if case .number(let n)? = overrides[key] { return n }
        if pendingUnset(key) { return fallback }
        return snapshot?.double(key) ?? fallback
    }

    func stringList(_ key: String) -> [String] {
        if case .array(let items)? = overrides[key] {
            return items.compactMap { if case .string(let s) = $0 { return s } else { return nil } }
        }
        if pendingUnset(key) { return [] }
        return snapshot?.stringList(key) ?? []
    }

    func stringMap(_ key: String) -> [String: String] {
        if case .object(let table)? = overrides[key] {
            return table.compactMapValues { if case .string(let s) = $0 { return s } else { return nil } }
        }
        if pendingUnset(key) { return [:] }
        return snapshot?.stringMap(key) ?? [:]
    }

    func isExplicit(_ key: String) -> Bool {
        snapshot?.explicitKeys.contains(key) ?? false
    }

    // MARK: writes

    func set(_ key: String, to value: JSONValue) {
        apply([.set(key, value)])
    }

    func setInt(_ key: String, to value: Int) {
        apply([.setInt(key, value)])
    }

    func unset(_ key: String) {
        apply([.unset(key)])
    }

    /// Run several writes in order as one step (switching the cleanup
    /// provider clears its model and endpoint first), then reload once.
    /// `completion` runs after the reload, on the main actor.
    func apply(_ ops: [ConfigOp], completion: (@MainActor () -> Void)? = nil) {
        guard let binary, !ops.isEmpty else { return }
        for op in ops {
            overrides[op.key] = op.optimistic
        }
        pendingWrites += 1
        let previous = writeChain
        writeChain = Task {
            await previous?.value
            var failed = false
            for op in ops {
                do {
                    switch op {
                    case .set(let key, let value):
                        guard let literal = ConfigLiteral.encode(value) else { continue }
                        try await ConfigBridge.set(binary: binary, key: key, value: literal)
                    case .setInt(let key, let value):
                        try await ConfigBridge.set(binary: binary, key: key, value: String(value))
                    case .unset(let key):
                        try await ConfigBridge.unset(binary: binary, key: key)
                    }
                } catch {
                    self.writeError = AppModel.describe(error)
                    failed = true
                    break
                }
            }
            if !failed { self.writeError = nil }
            await self.load(binary: binary)
            // Drop only this step's optimistic values, and only if a later
            // write has not replaced them meanwhile.
            for op in ops where self.overrides[op.key] == op.optimistic {
                self.overrides.removeValue(forKey: op.key)
            }
            self.pendingWrites -= 1
            completion?()
        }
    }

    /// Run after every write queued so far has landed.
    func afterPendingWrites(_ body: @escaping @MainActor () async -> Void) {
        let previous = writeChain
        Task {
            await previous?.value
            await body()
        }
    }

    // MARK: SwiftUI bindings

    func boolBinding(_ key: String, default fallback: Bool = false) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.bool(key, default: fallback) ?? fallback },
            set: { [weak self] newValue in self?.set(key, to: .bool(newValue)) }
        )
    }

    func stringBinding(_ key: String, default fallback: String = "") -> Binding<String> {
        Binding(
            get: { [weak self] in self?.string(key, default: fallback) ?? fallback },
            set: { [weak self] newValue in self?.set(key, to: .string(newValue)) }
        )
    }

    func doubleBinding(_ key: String, default fallback: Double = 0) -> Binding<Double> {
        Binding(
            get: { [weak self] in self?.double(key, default: fallback) ?? fallback },
            set: { [weak self] newValue in self?.set(key, to: .number(newValue)) }
        )
    }
}
