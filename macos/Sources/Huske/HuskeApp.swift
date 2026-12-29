import HuskeKit
import SwiftUI

@main
struct HuskeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    @State private var model: AppModel

    init() {
        if ScreenRenderer.runIfRequested() {
            exit(0)
        }
        let model = AppModel()
        _model = State(initialValue: model)
        // The delegate starts everything at launch; it must not have to wait
        // for a window to hand it the model (there may never be one).
        AppDelegate.launchModel = model
    }

    var body: some Scene {
        // A single reusable window (not a WindowGroup): the app has exactly
        // one main window, and a closed one must come back on Dock click.
        Window("Huske", id: "main") {
            RootView()
                .capsuleButtons()
                .environment(model)
                .frame(minWidth: 880, minHeight: 580)
                .task {
                    delegate.model = model
                    delegate.openMainWindow = { openWindow(id: "main") }
                    model.windowOpener = { openWindow(id: "main") }
                    await model.bootstrapFromWindow()
                }
        }
        // A unified toolbar: the pane's title and subtitle at its leading
        // edge, the pane's controls and Record at its trailing one.
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1080, height: 720)
        .commands {
            // Where macOS users look for it, right under About.
            CommandGroup(after: .appInfo) {
                Button(
                    model.appUpdateChecking ? "Checking for Updates…" : "Check for Updates…"
                ) {
                    model.checkForAppUpdatesNow()
                }
                .disabled(model.appUpdateChecking)
            }
            CommandGroup(after: .newItem) {
                Button("Start Recording") { model.startRecording() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(model.session.isBusy || !model.engineReady)
                Button(model.session.snapshot?.paused == true ? "Resume Recording" : "Pause Recording") {
                    model.session.pauseResume()
                }
                .disabled(!model.session.isBusy || model.session.snapshot == nil
                    || model.session.snapshot?.stopping == true)
                Button("Stop Recording") { model.session.requestStop() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(!model.session.isBusy)
            }
            TranscriptMenuCommands()
            CommandGroup(after: .sidebar) {
                ForEach(Pane.allCases) { pane in
                    Button(pane.title) {
                        model.pane = pane
                        model.windowOpener?()
                    }
                    .keyboardShortcut(pane.shortcut, modifiers: [.command])
                    .disabled(model.binaryMissing)
                }
                Divider()
                Button("Command Palette…") { model.paletteVisible.toggle() }
                    .keyboardShortcut("k", modifiers: [.command])
                    .disabled(model.binaryMissing)
                Divider()
            }
        }

        // A small glass window rather than a menu: the session's time, what
        // is being recorded, the last line written down, and its controls.
        MenuBarExtra {
            MenuBarPopover()
                .capsuleButtons()
                .environment(model)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .capsuleButtons()
                .environment(model)
        }
        // Fixed width, free height: the window follows the view's limits.
        .windowResizability(.contentSize)
    }

    /// One compact brand signature whose trailing rune reflects session state,
    /// plus — only when switched on in Settings — the next meeting's countdown.
    private var menuBarLabel: some View {
        let state = menuBarState
        let countdown = model.calendar.countdownText
        let label = [state.accessibilityLabel, countdown.map { "next meeting \($0)" }]
            .compactMap { $0 }
            .joined(separator: ", ")
        return Image(nsImage: .huskeMenuBarLabel(for: state, text: countdown))
            .accessibilityLabel(Text(label))
            .help(label)
            .onAppear {
                // The menu bar label exists from launch, window or not: a
                // reminder clicked before any window opened can still show one.
                if model.windowOpener == nil {
                    model.windowOpener = { openWindow(id: "main") }
                }
            }
            // The Dock's recording light follows the session from here, the
            // one view that lives as long as the app does.
            .onChange(
                of: RecordingLight(busy: model.session.isBusy, snapshot: model.session.snapshot),
                initial: true
            ) { _, light in
                DockTile.show(light)
            }
    }

    private var menuBarState: HuskeMenuBarState {
        guard let snap = model.session.snapshot, model.session.isBusy else {
            return .idle
        }
        if snap.stopping { return .stopping }
        if snap.paused { return .paused }
        if snap.recording { return .recording }
        return .idle
    }
}

/// Intercepts quit while a recording we own is live: asks the engine to stop
/// gracefully, lets the drain finish (the window shows progress), then quits.
/// Also owns Dock-icon reopen: with the menu bar extra keeping the app alive
/// after the last window closes, a Dock click must bring the window back.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var model: AppModel?
    @MainActor var openMainWindow: (() -> Void)?
    /// Set by `HuskeApp.init`, before the app finishes launching.
    @MainActor static var launchModel: AppModel?

    /// Start-up, window or not. Opened at login, or with its main window
    /// closed at the last quit, Huske launches with no window — and start-up
    /// used to run only from that window's task, so nothing listened for the
    /// iPhone until someone opened it.
    /// Reminder clicks are delivered to the notification center's delegate;
    /// it must be in place before launch finishes, or the click that
    /// launched Huske is lost.
    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Self.launchModel?.calendar.notifier.becomeDelegate()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let model = Self.launchModel else { return }
            self.model = model
            model.bootstrapAtLaunch()
        }
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows: Bool
    ) -> Bool {
        MainActor.assumeIsolated {
            // Don't trust `hasVisibleWindows`: the status item's window can
            // count as visible. Look for windows that can actually be main.
            let mainish = sender.windows.filter { $0.canBecomeMain }
            if let mini = mainish.first(where: { $0.isMiniaturized }) {
                mini.deminiaturize(nil)
                return false
            }
            if mainish.contains(where: { $0.isVisible }) {
                return true // regular activation brings it forward
            }
            openMainWindow?()
            return false
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let model, model.session.ownsEngine, model.session.isBusy else {
                return .terminateNow
            }
            model.session.requestStop()
            Task { @MainActor in
                // Poll until the engine finishes draining (it caps its own
                // drain at 10 minutes; add slack, then give up and terminate).
                let deadline = Date().addingTimeInterval(11 * 60)
                while Date() < deadline, model.session.isBusy {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // recording continues with the menu bar extra
    }
}
