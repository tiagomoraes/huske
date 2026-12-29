// Hidden dev utility: `Huske --render-screens <dir>` renders the main screens
// offscreen to PNGs (no window server interaction) and exits. Used to verify
// the UI headlessly and to produce documentation screenshots.
//
// Caveat: ImageRenderer skips AppKit-backed controls (toggles, pickers,
// progress views render as placeholders) — everything custom-drawn is
// faithful. Add `--live` to host each screen in a real window instead and
// capture it with `screencapture`: the real pop-up buttons, switches and text
// views, laid out by AppKit — what the app actually looks like. It needs the
// window server (and Screen Recording permission for the calling terminal).
// `--only <text>` keeps the screens whose name contains it.

import AppKit
import HuskeKit
import HuskeSync
import SwiftUI

@MainActor
enum ScreenRenderer {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let flagIndex = args.firstIndex(of: "--render-screens"),
              args.count > flagIndex + 1
        else { return false }
        let outDir = URL(fileURLWithPath: args[flagIndex + 1], isDirectory: true)
        // A render must not open the Accessibility guide on its own.
        AccessibilityAccess.offersOnItsOwn = false
        // Fixtures only: no view's task may call the installed engine.
        CLIRunner.offline = true
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        // `scripts/smoke-launch.sh` checks this line: the renderer started.
        print("render-screens: started")
        render(into: outDir)
        return true
    }

    private static func render(into outDir: URL) {
        let model = makeActiveModel()
        let idleModel = makeIdleModel()
        LiveSaid.preview = demoSaid(now: Date())
        let pausedModel = makeActiveModel()
        var pausedNow = demoSnapshot(now: Date())
        pausedNow.paused = true
        pausedModel.session.ingest(message: .state(pausedNow))

        var screens: [(String, AnyView)] = [
            ("root-record-active", AnyView(RootView().environment(model))),
            ("root-record-stop-armed",
             AnyView(RootView().environment(makeActiveModel()).environment(\.recordControlPreviewStopArmed, true))),
            ("root-record-details",
             AnyView(RootView().environment(makeActiveModel()).environment(\.nowPreviewShowsDetails, true))),
            ("root-record-paused", AnyView(RootView().environment(pausedModel))),
            ("root-record-idle", AnyView(RootView().environment(idleModel))),
            ("onboarding", AnyView(OnboardingView().environment(idleModel))),
            ("engine-outdated", AnyView(EngineOutdatedView().environment(makeOutdatedModel()))),
            ("engine-unusable", AnyView(EngineUnusableView().environment(makeUnusableModel()))),
        ]
        seedCleanedTranscript()
        let transcriptsModel = makeTranscriptsModel()
        transcriptsModel.pane = .transcripts
        screens.append(("root-transcripts", AnyView(RootView().environment(transcriptsModel))))
        // A cleaned-up transcript with its original showing: the way back to
        // what the transcriber actually heard.
        let originalModel = makeTranscriptsModel()
        originalModel.pane = .transcripts
        screens.append(
            ("root-transcripts-original",
             AnyView(RootView().environment(originalModel).environment(\.transcriptPreviewShowsOriginal, true))))
        // The toolbar record control is the reason this one exists: recording
        // state and its controls must be present on a pane that isn't Now.
        let recordingElsewhere = makeTranscriptsModel()
        recordingElsewhere.pane = .transcripts
        recordingElsewhere.session.setPhaseForDemo(.active(attached: false))
        recordingElsewhere.session.ingest(message: .state(demoSnapshot(now: Date())))
        screens.append(
            ("root-transcripts-recording", AnyView(RootView().environment(recordingElsewhere))))
        let pausedElsewhere = makeTranscriptsModel()
        pausedElsewhere.pane = .transcripts
        pausedElsewhere.session.setPhaseForDemo(.active(attached: false))
        var paused = demoSnapshot(now: Date())
        paused.paused = true
        pausedElsewhere.session.ingest(message: .state(paused))
        screens.append(
            ("root-transcripts-paused", AnyView(RootView().environment(pausedElsewhere))))
        let paletteModel = makeActiveModel()
        paletteModel.paletteVisible = true
        screens.append(("root-palette", AnyView(RootView().environment(paletteModel))))
        // iPhone sync (specs/002-phone-sync): the pane with paired phones and
        // recordings in every state, plus the pairing sheet before and after
        // the phone connects.
        let phoneModel = makePhoneModel()
        phoneModel.pane = .phone
        let emptyPhoneModel = makeIdleModel()
        emptyPhoneModel.pane = .phone
        // An engine from before the inbox existed: the pane must say so.
        emptyPhoneModel._previewInject(
            capabilities: EngineCapabilities(
                version: "0.13.0", controlSocket: true, configCLI: true, devicesCLI: true),
            binary: URL(fileURLWithPath: "/opt/homebrew/bin/huske"), version: "0.13.0")
        emptyPhoneModel.phoneSync._previewInject(devices: [], recordings: [], listening: true)
        screens.append(("root-iphone-empty", AnyView(RootView().environment(emptyPhoneModel))))

        var sized: [(String, AnyView, CGSize)] = screens.map { ($0.0, $0.1, CGSize(width: 1080, height: 720)) }

        // The Settings window, one tab per screen at the window's own size.
        // Pages are rendered directly: the tab strip is the system's.
        let settings = SettingsView.size
        func settingsPage(_ tab: SettingsTab, _ model: AppModel, height: CGFloat? = nil) -> (AnyView, CGSize) {
            (AnyView(SettingsPage(tab: tab).environment(model)),
             CGSize(width: settings.width, height: height ?? settings.height))
        }
        let generalModel = makeIdleModel()
        let (general, generalSize) = settingsPage(.general, generalModel)
        sized.append(("settings-general", general, generalSize))
        let (recording, recordingSize) = settingsPage(.recording, makeConfigModel(), height: 1500)
        sized.append(("settings-recording", recording, recordingSize))
        let (transcription, transcriptionSize) = settingsPage(.transcription, makeConfigModel(), height: 1500)
        sized.append(("settings-transcription", transcription, transcriptionSize))
        // Cloud sync owns the whole ADR 0009 publish story, so it stays under
        // the same headless design review as every other screen.
        let (sync, syncSize) = settingsPage(.sync, makeConfigModel(), height: 900)
        sized.append(("settings-sync", sync, syncSize))
        for (suffix, githubModel) in makeGitHubSyncModels() {
            let (page, size) = settingsPage(.sync, githubModel, height: 900)
            sized.append(("settings-sync-\(suffix)", page, size))
        }
        let (engine, engineSize) = settingsPage(.engine, makeDoctorModel(), height: 1100)
        sized.append(("settings-engine", engine, engineSize))
        // The whole Configuration pane, tall enough that nothing is cut: the
        // dictionary and transcript cleanup in the states that matter —
        // Apple Intelligence ready, a cloud provider waiting for consent, and
        // one still waiting for its key.
        for (name, fixture) in [
            ("config-cleanup-apple", CleanupFixture.appleReady),
            ("config-cleanup-cloud-consent", CleanupFixture.cloudAwaitingConsent),
            ("config-cleanup-cloud-key", CleanupFixture.cloudNeedsKey),
        ] {
            let (page, size) = settingsPage(.transcription, makeCleanupConfigModel(fixture), height: 1900)
            sized.append((name, page, size))
        }
        // Transcription models (`huske models`): the Model row on the
        // Configuration pane, and the picker sheet — one model in use, one
        // downloading, two that don't transcribe the configured language, a
        // Try result — plus an ad-hoc repo in use with a refused entry.
        let (modelsPage, modelsSize) = settingsPage(.transcription, makeCleanupConfigModel(.modelCatalog), height: 1900)
        sized.append(("config-models", modelsPage, modelsSize))
        sized.append(
            ("models-sheet", AnyView(ModelPickerSheet().environment(makeModelsSheetModel(adhoc: false))),
             CGSize(width: 680, height: 2000)))
        sized.append(
            ("models-sheet-adhoc", AnyView(ModelPickerSheet().environment(makeModelsSheetModel(adhoc: true))),
             CGSize(width: 680, height: 1660)))
        // Taller canvas: the static render cannot scroll, and every state
        // row should stay under review.
        sized.append(("root-iphone", AnyView(RootView().environment(phoneModel)), CGSize(width: 1080, height: 940)))
        let invite = PairingInvite.mint(
            macID: "8C1F0E52-7A41-4E0B-9E7C-2D5B6F3A9C10", macName: "MacBook Pro de Tiago")
        let pairingModel = makePhoneModel()
        pairingModel.phoneSync._previewInject(invite: invite)
        sized.append(("pair-sheet", AnyView(PairPhoneSheet().environment(pairingModel)), CGSize(width: 430, height: 525)))
        let pairedModel = makePhoneModel()
        pairedModel.phoneSync._previewInject(invite: invite, paired: phoneFixtureDevices()[0])
        sized.append(("pair-sheet-paired", AnyView(PairPhoneSheet().environment(pairedModel)), CGSize(width: 430, height: 525)))
        // Speaker names (ADR 0015): the Accessibility guide before asking,
        // while waiting for the switch, and once it is on — plus the warning a
        // call raises without it, with its way into the guide.
        for (name, trusted, asked, waiting) in [
            ("accessibility-guide", false, false, false),
            ("accessibility-guide-waiting", false, true, true),
            ("accessibility-guide-allowed", true, true, false),
        ] {
            let guideModel = makeIdleModel()
            guideModel.accessibility._previewInject(trusted: trusted, asked: asked, waiting: waiting)
            sized.append((name, AnyView(AccessibilityGuideSheet().environment(guideModel)), CGSize(width: 460, height: 440)))
        }
        let callWarningModel = makeActiveModel()
        var callWarning = demoSnapshot(now: Date())
        callWarning.warnings["call_names"] =
            "Speaker names need Accessibility: allow Huske in System Settings → Privacy & "
            + "Security → Accessibility, or turn off call names."
        callWarningModel.session.ingest(message: .state(callWarning))
        sized.append(
            ("root-record-call-names-warning", AnyView(RootView().environment(callWarningModel)),
             CGSize(width: 1080, height: 720)))

        // Settings → Calendar (ADR 0016), before and after connecting.
        let calendarIdle = makeConfigModel()
        calendarIdle.calendar._previewInject(source: StaticCalendarSource.demo(), connected: false)
        let (calendarConnect, calendarConnectSize) = settingsPage(.calendar, calendarIdle)
        sized.append(("settings-calendar-connect", calendarConnect, calendarConnectSize))
        let calendarOn = makeConfigModel()
        calendarOn.calendar._previewInject(source: StaticCalendarSource.demo(), connected: true)
        let (calendarPage, calendarSize) = settingsPage(.calendar, calendarOn, height: 900)
        sized.append(("settings-calendar", calendarPage, calendarSize))

        // MARK: iPhone/sheets track renders
        // The iPhone pane on its own (the static renderer cannot draw the
        // split view around it), at the width the detail column gets.
        let phonePaneModel = makePhoneModel()
        sized.append(("phone-pane", AnyView(PhoneView().environment(phonePaneModel)), CGSize(width: 820, height: 1000)))
        let phonePaneEmpty = makeIdleModel()
        phonePaneEmpty._previewInject(
            capabilities: EngineCapabilities(
                version: "0.13.0", controlSocket: true, configCLI: true, devicesCLI: true),
            binary: URL(fileURLWithPath: "/opt/homebrew/bin/huske"), version: "0.13.0")
        phonePaneEmpty.phoneSync._previewInject(devices: [], recordings: [], listening: true)
        sized.append(
            ("phone-pane-empty", AnyView(PhoneView().environment(phonePaneEmpty)), CGSize(width: 820, height: 720)))
        // The command palette over a plain canvas (borderless when live, so
        // the glass panel is the only chrome).
        let palettePanelModel = makeActiveModel()
        palettePanelModel.paletteVisible = true
        sized.append(
            ("palette-panel", AnyView(CommandPaletteOverlay().environment(palettePanelModel)),
             CGSize(width: 900, height: 720)))
        // Recovering audio, while it runs and once it is done.
        let recoverLines = [
            "scanning ~/huske/audio for orphaned chunks",
            "found 2 orphaned chunks in session 20260721T093000",
            "chunk 004 (mic, 4m 12s) queued for transcription",
            "chunk 005 (mic, 0m 48s) queued for transcription",
            "chunk 004 -> 101210_8a3f2c19_004.md",
        ]
        sized.append(
            ("recover-sheet", AnyView(
                RecoverSheet(preview: .init(log: recoverLines, running: true, exitCode: nil))
                    .environment(makeIdleModel())), CGSize(width: 540, height: 420)))
        sized.append(
            ("recover-sheet-done", AnyView(
                RecoverSheet(preview: .init(
                    log: recoverLines + ["chunk 005 -> 101210_8a3f2c19_005.md", "recovered 2 chunks"],
                    running: false, exitCode: 0))
                    .environment(makeIdleModel())), CGSize(width: 540, height: 420)))
        // The menu bar popover: recording (with the last transcribed line
        // and a meeting still to come), and idle with the day's meetings.
        let popoverRecording = makeActiveModel()
        popoverRecording.calendar._previewInject(source: StaticCalendarSource.demo(), connected: true)
        let popoverIdle = makeIdleModel()
        popoverIdle.calendar._previewInject(source: StaticCalendarSource.demo(), connected: true)
        let popoverIdlePlain = makeIdleModel()
        // The recording one is titled by the meeting its transcript names.
        for (name, popoverModel, line, title, height) in [
            ("menubar-popover-recording", popoverRecording,
             "So the decision is to ship the mobile build on Friday and keep the retention review for next week.",
             "Weekly product sync", CGFloat(515)),
            ("menubar-popover-idle", popoverIdle, nil, nil, CGFloat(455)),
            ("menubar-popover-idle-clean", popoverIdlePlain, nil, nil, CGFloat(285)),
        ] {
            sized.append(
                (name, AnyView(
                    VStack(spacing: 0) {
                        MenuBarPopover(
                            previewLine: line, previewTitle: title,
                            previewSources: "MacBook Pro Microphone & Mac audio"
                        ).environment(popoverModel)
                        Spacer(minLength: 0)
                    }
                    .background(Theme.raised)),
                 CGSize(width: MenuBarPopover.width, height: height)))
        }

        // The idle record control in each phase, at the popover's width.
        sized.append(
            ("menubar-record-control", AnyView(
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(
                        [PopoverRecordControl.Phase.ready, .starting, .unavailable], id: \.self
                    ) { phase in
                        PopoverRecordControl(
                            phase: phase,
                            detail: phase == .unavailable
                                ? "Install the recording engine to start"
                                : "MacBook Pro Microphone & Mac audio") {}
                    }
                }
                .padding(12)
                .frame(width: MenuBarPopover.width)
                .background(Theme.raised)),
             CGSize(width: MenuBarPopover.width, height: 210)))

        let args = CommandLine.arguments
        let live = args.contains("--live")
        let only = args.firstIndex(of: "--only").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        if live {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        for (name, view, size) in sized {
            if let only, !name.contains(only) { continue }
            for dark in [false, true] {
                NSApplication.shared.appearance = NSAppearance(
                    named: dark ? .darkAqua : .aqua)
                if live {
                    let url = outDir.appendingPathComponent("\(name)\(dark ? "-dark" : "").png")
                    if captureLive(view, size: size, dark: dark, windowed: name.hasPrefix("root-"), to: url) {
                        print("wrote \(url.path)")
                    } else {
                        FileHandle.standardError.write(Data("live capture failed: \(name)\n".utf8))
                    }
                    continue
                }
                // Main-window screens draw their own grounds (StaticShell);
                // sheets, pages and popovers sit on the window background.
                let framed = view
                    .environment(\.screenRendering, true)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .frame(width: size.width, height: size.height)
                    .background(
                        name.hasPrefix("root-") ? Theme.canvas : Color(nsColor: .windowBackgroundColor))
                let renderer = ImageRenderer(content: framed)
                renderer.scale = 2.0
                guard let image = renderer.nsImage,
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:])
                else {
                    FileHandle.standardError.write(Data("render failed: \(name)\n".utf8))
                    continue
                }
                let url = outDir.appendingPathComponent("\(name)\(dark ? "-dark" : "").png")
                try? png.write(to: url)
                print("wrote \(url.path)")
            }
        }
        NSApplication.shared.appearance = nil
    }

    /// One screen in a real window, captured by the window server. Main-window
    /// screens (`windowed`) get the real chrome: a titled, full-size-content
    /// window whose hosting view bridges SwiftUI toolbars, so the record
    /// control and the sidebar's glass render as they do in the app.
    private static func captureLive(
        _ view: AnyView, size: CGSize, dark: Bool, windowed: Bool, to url: URL
    ) -> Bool {
        let style: NSWindow.StyleMask =
            windowed ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let window = RenderWindow(
            contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size),
            styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // Main-window screens bring their own grounds (the system's sidebar
        // and title bar, the canvas under the content); everything else is
        // a sheet, a page or a popover on the system's window background.
        let framed = view
            .capsuleButtons()
            .environment(\.colorScheme, dark ? .dark : .light)
            // Drawn as in the window in front, without taking focus from
            // the app that has it (AppKit's own chrome stays inactive).
            .modifier(DrawnAsKeyWindow())
            .frame(width: size.width, height: size.height)
        let host = NSHostingView(
            rootView: windowed
                ? AnyView(framed)
                : AnyView(framed.background(Color(nsColor: .windowBackgroundColor))))
        if windowed {
            // The window's own chrome, as the app's `Window` scene gets it:
            // titles and toolbars bridged from SwiftUI, nothing painted.
            host.sceneBridgingOptions = [.toolbars, .title]
            window.toolbarStyle = .unified
            window.toolbar = NSToolbar(identifier: "render")
        }
        window.contentView = host
        window.setFrame(NSRect(origin: NSPoint(x: 40, y: 40), size: size), display: true)
        window.orderFrontRegardless()
        // Let SwiftUI lay out, AppKit draw, and any first-appearance task run.
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        defer { window.orderOut(nil) }
        do {
            try capture.run()
            capture.waitUntilExit()
        } catch {
            return false
        }
        return capture.terminationStatus == 0
    }

    // MARK: model fixtures

    private static func demoSnapshot(now: Date) -> ControlSnapshot {
        ControlSnapshot(
            sessionId: "20260721T093000_demo",
            recording: true,
            paused: false,
            stopping: false,
            currentChunkSeq: 3,
            queueDepth: 1,
            screenshotsEnabled: true,
            distillEnabled: true,
            lastSavedName: "093012_demo0000_002.md",
            peakMicDb: -21.4,
            peakSystemDb: -33.8,
            chunkStartedAt: now.addingTimeInterval(-312),
            nextRotationAt: now.addingTimeInterval(1488),
            sessionStartedAt: now.addingTimeInterval(-1520),
            huskeVersion: "0.11.0",
            outputRoot: NSHomeDirectory() + "/huske/transcripts",
            lastSavedPath: nil,
            screenshotsCount: 12,
            inputDeviceName: "MacBook Pro Microphone",
            warnings: [:],
            events: [
                SessionEvent(
                    rawTimestamp: "2026-07-21T09:31:00-03:00", severity: .info,
                    message: "chunk 001 queued for transcription"),
                SessionEvent(
                    rawTimestamp: "2026-07-21T09:31:20-03:00", severity: .info,
                    message: "chunk 001 → 093012_demo0000_001.md"),
                SessionEvent(
                    rawTimestamp: "2026-07-21T09:36:05-03:00", severity: .info,
                    message: "chunk 002 cleaned up with Apple Intelligence"),
            ],
            distillLabel: "Apple Intelligence"
        )
    }

    /// What the Now stage shows as said: the last three lines of a call.
    private static func demoSaid(now: Date) -> LiveSaid {
        var said = LiveSaid()
        said.title = "Weekly product sync"
        said.attendees = ["Ana Ruiz", "Marta Alves"]
        said.chunks[2] = [
            TranscriptRun(
                index: 0, time: "09:54:40", source: .system,
                text: "…and retention has been flat since October, which is why I’d rather wait a week.",
                speaker: "Marta Alves"),
            TranscriptRun(
                index: 1, time: "09:54:52", source: .system,
                text: "So we ship the mobile build on Friday and keep the retention review for next week.",
                speaker: "Ana Ruiz"),
            TranscriptRun(
                index: 2, time: "09:55:01", source: .mic,
                text: "Agreed. I’ll move the Kubernetes upgrade to Monday so it doesn’t collide with the release."),
        ]
        // The demo session started 25:20 ago; the text reaches 25:02.
        said.transcribedUntil = now.addingTimeInterval(-18)
        return said
    }

    private static func makeActiveModel() -> AppModel {
        let model = makeIdleModel()
        model.session.setPhaseForDemo(.active(attached: false))
        model.session.ingest(message: .state(demoSnapshot(now: Date())))
        model.session.ingest(
            message: .devices(
                DeviceList(
                    devices: [
                        InputDeviceEntry(index: 1, name: "MacBook Pro Microphone", channels: 1, sampleRate: 48000)
                    ],
                    currentIndex: 1)))
        return model
    }

    private static func makeIdleModel() -> AppModel {
        let model = AppModel()
        model._previewInject(
            capabilities: EngineCapabilities(
                version: "0.11.0", controlSocket: true, configCLI: true, devicesCLI: true))
        return model
    }

    private static func makeOutdatedModel() -> AppModel {
        let model = AppModel()
        model._previewInject(
            capabilities: EngineCapabilities(
                version: "0.10.0", controlSocket: false, configCLI: false, devicesCLI: false),
            binary: URL(
                fileURLWithPath: NSHomeDirectory() + "/.local/share/uv/tools/huske/bin/huske"),
            version: "0.10.0")
        return model
    }

    /// The pinned-checkout failure this screen was written for: a console
    /// script whose virtualenv was rebuilt, with two healthy engines sitting
    /// beside it. Kept under the headless design review because it is the
    /// screen a developer machine hits most often.
    private static func makeUnusableModel() -> AppModel {
        let model = AppModel()
        model._previewInject(
            capabilities: EngineCapabilities(
                version: nil, controlSocket: false, configCLI: false, devicesCLI: false,
                failure: "Its interpreter is gone — "
                    + NSHomeDirectory() + "/code/huske/.venv/bin/python no longer exists, "
                    + "so the virtualenv behind this binary was deleted or rebuilt."),
            binary: URL(fileURLWithPath: NSHomeDirectory() + "/code/huske/.venv/bin/huske"),
            candidates: [
                EngineCandidate(
                    url: URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin/huske"),
                    version: EngineVersion("0.14.0"),
                    origin: NSHomeDirectory() + "/.local/bin"),
                EngineCandidate(
                    url: URL(fileURLWithPath: "/opt/homebrew/bin/huske"),
                    version: EngineVersion("0.13.0"), origin: "/opt/homebrew/bin"),
            ])
        return model
    }

    private static func phoneFixtureDevices() -> [PairedDevice] {
        let now = Date()
        return [
            PairedDevice(
                deviceID: "5B0F7E4C-1111-4C67-9C0B-3C8F3A1B2D11", key: Data(count: 32),
                name: "iPhone de Tiago", model: "iPhone17,1",
                createdAt: now.addingTimeInterval(-86_400 * 12),
                pairedAt: now.addingTimeInterval(-86_400 * 12),
                lastSeenAt: now.addingTimeInterval(-240)),
            PairedDevice(
                deviceID: "9A2C44D0-2222-4C67-9C0B-3C8F3A1B2D11", key: Data(count: 32),
                name: "Work iPhone", model: "iPhone16,2",
                createdAt: now.addingTimeInterval(-86_400 * 40),
                pairedAt: now.addingTimeInterval(-86_400 * 40),
                lastSeenAt: now.addingTimeInterval(-86_400 * 3)),
        ]
    }

    private static func makePhoneModel() -> AppModel {
        let model = AppModel()
        model._previewInject(
            capabilities: EngineCapabilities(
                version: "0.14.0", controlSocket: true, configCLI: true, devicesCLI: true,
                inboxCLI: true),
            binary: URL(fileURLWithPath: "/opt/homebrew/bin/huske"),
            version: "0.14.0")
        let now = Date()
        typealias Recording = PhoneSyncCoordinator.Recording
        model.phoneSync._previewInject(
            devices: phoneFixtureDevices(),
            recordings: [
                Recording(
                    id: "r5", title: "Voice memo — groceries", deviceName: "iPhone de Tiago",
                    startedAt: now.addingTimeInterval(-300), durationSeconds: 94,
                    byteCount: 760_000, state: .receiving, progress: 0.42),
                Recording(
                    id: "r4", title: "Reunião com a Ana", deviceName: "iPhone de Tiago",
                    startedAt: now.addingTimeInterval(-3_600), durationSeconds: 1_834.5,
                    byteCount: 14_801_234, state: .transcribing, progress: 0.66,
                    detail: "Transcribing part 2 of 3"),
                Recording(
                    id: "r3", title: "Standup", deviceName: "Work iPhone",
                    startedAt: now.addingTimeInterval(-7_200), durationSeconds: 912,
                    byteCount: 7_300_000, state: .queued, detail: "Waiting for the transcriber"),
                Recording(
                    id: "r2", title: "1:1 with Marta", deviceName: "Work iPhone",
                    startedAt: now.addingTimeInterval(-86_400), durationSeconds: 2_710,
                    byteCount: 21_000_000, state: .transcribed, progress: 1,
                    detail: "2 transcript chunks",
                    transcripts: ["/tmp/huske-preview/2026-11-18/101500_9a2c44d0_001.md"]),
                Recording(
                    id: "r1", title: "Lecture — week 9", deviceName: "iPhone de Tiago",
                    startedAt: now.addingTimeInterval(-86_400 * 2), durationSeconds: 5_400,
                    byteCount: 43_000_000, state: .failed,
                    detail: "afconvert could not decode audio.m4a (unsupported codec)"),
            ],
            listening: true)
        return model
    }

    /// Today and yesterday as the store names its folders, so renders show
    /// "Today" and "Yesterday" whenever they run.
    private static func fixtureDays() -> (today: String, yesterday: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let now = Date()
        return (formatter.string(from: now),
                formatter.string(from: now.addingTimeInterval(-86_400)))
    }

    /// Synthetic conversations: a meeting in two chunks (cleaned up, with its
    /// original), a voice note from the iPhone, a call, and yesterday's two.
    private static func makeTranscriptsModel() -> AppModel {
        let model = makeIdleModel()
        let (today, yesterday) = fixtureDays()
        func entry(_ day: String, _ time: String, _ seq: Int, _ sid: String) -> TranscriptEntry {
            let name = "\(time)_\(sid)_\(String(format: "%03d", seq)).md"
            return TranscriptEntry(
                url: URL(fileURLWithPath: "/tmp/huske-preview/\(day)/\(name)"),
                filename: name,
                timeString: "\(time.prefix(2)):\(time.dropFirst(2).prefix(2)):\(time.suffix(2))",
                sessionId8: sid,
                chunkSeq: seq
            )
        }
        // (day, time, seq, session, meeting, origin, seconds, first words)
        let rows: [(String, String, Int, String, String?, String?, Int, String)] = [
            (today, "100930", 2, "a1c4e7f2", "Weekly product sync", nil, 420,
             "So we ship the mobile build on Friday and keep the retention review for next week."),
            (today, "100200", 1, "a1c4e7f2", "Weekly product sync", nil, 450,
             "Okay, I think everyone’s here. Two things today: the mobile release and retention."),
            (today, "091500", 1, "b8d20a6e", nil, "phone", 64,
             "Okay, quick idea before I forget it: the inbox should sort by who is waiting on me."),
            (today, "083000", 2, "c3e91f04", "Supplier call", nil, 600,
             "If the second batch slips, we move the launch, not the quality bar."),
            (today, "082000", 1, "c3e91f04", "Supplier call", nil, 720,
             "Thanks for making time. We wanted to go over the delivery dates for March."),
            (yesterday, "160500", 1, "d5f17b33", "Hiring loop debrief", nil, 1860,
             "I think the take-home told us more than the whiteboard round did."),
            (yesterday, "093000", 1, "e7a20c58", "Standup", nil, 540,
             "Nothing blocking on my side, the export job is running on staging."),
        ]
        var days: [String: [TranscriptEntry]] = [:]
        for (day, time, seq, sid, meeting, origin, seconds, words) in rows {
            let e = entry(day, time, seq, sid)
            days[day, default: []].append(e)
            TranscriptGlances.previewSeeds[e.url.path] = TranscriptGlance(
                excerpt: words, durationSeconds: seconds,
                audioSources: origin == "phone" ? ["microphone"] : ["microphone", "system"],
                origin: origin, meetingTitle: meeting)
        }
        model.transcripts._previewInject(
            root: URL(fileURLWithPath: "/tmp/huske-preview"),
            days: [today, yesterday].map { TranscriptDay(date: $0, entries: days[$0] ?? []) }
        )
        return model
    }

    private static func makeDoctorModel() -> AppModel {
        let model = makeIdleModel()
        model._previewInject(
            doctor: DoctorReport(
                version: "0.11.0",
                ok: true,
                checks: [
                    DoctorCheck(name: "Python", ok: true, detail: "3.13.2", hint: nil),
                    DoctorCheck(name: "huske version", ok: true, detail: "0.11.0", hint: nil),
                    DoctorCheck(name: "parakeet-mlx", ok: true, detail: "0.5.2", hint: nil),
                    DoctorCheck(
                        name: "microphone", ok: true,
                        detail: "'MacBook Pro Microphone' (1ch, 48000 Hz)", hint: nil),
                    DoctorCheck(name: "mic sample", ok: true, detail: "peak -36.4 dB (audible)", hint: nil),
                    DoctorCheck(name: "system audio", ok: true, detail: "Core Audio process tap usable", hint: nil),
                    DoctorCheck(
                        name: "sync repository", ok: true,
                        detail: "configured; credentials are managed by Git",
                        hint: nil),
                ],
                inputDevices: [
                    InputDeviceEntry(index: 1, name: "MacBook Pro Microphone", channels: 1, sampleRate: 48000),
                    InputDeviceEntry(index: 3, name: "ZoomAudioDevice", channels: 2, sampleRate: 48000),
                ]
            ))
        return model
    }

    /// Connect GitHub, step by step: not connected → code → choose a
    /// repository → publishing.
    private static func makeGitHubSyncModels() -> [(String, AppModel)] {
        func status(connected: Bool, repository: String?) -> GitHubSyncStatus {
            GitHubSyncStatus(
                auth: repository == nil ? "git" : "github-app", connected: connected,
                login: connected ? "you" : nil, repository: repository,
                remote: repository.map { "https://github.com/\($0).git" },
                syncEnabled: repository != nil,
                installUrl: "https://github.com/apps/huske-sync/installations/new",
                newRepositoryUrl: "https://github.com/new?name=huske-transcripts&visibility=private")
        }
        func model(remote: String?) -> AppModel {
            let model = makeIdleModel()
            var file = #""input_device": "MacBook Pro Microphone""#
            if let remote {
                file += #", "sync_enabled": true, "sync_auth": "github-app", "sync_remote": "\#(remote)""#
            }
            let json = #"{"path": "/tmp/config.toml", "exists": true, "file": {\#(file)}, "effective": {\#(file)}}"#
            if let snapshot = try? ConfigBridge.parseShowJSON(json) {
                model.config._previewInject(snapshot: snapshot)
            }
            return model
        }

        let connect = model(remote: nil)
        connect.github._previewInject(status: status(connected: false, repository: nil))

        let code = model(remote: nil)
        code.github._previewInject(
            status: status(connected: false, repository: nil),
            login: .waiting(
                GitHubDeviceCode(
                    userCode: "WDJB-MJHT", verificationUri: "https://github.com/login/device",
                    expiresIn: 900)))

        let choose = model(remote: nil)
        choose.github._previewInject(
            status: status(connected: true, repository: nil),
            shared: GitHubSharedRepositories(
                installed: true, repositorySelection: "all",
                repositories: [
                    GitHubRepository(fullName: "you/huske-transcripts", isPrivate: true),
                    GitHubRepository(fullName: "you/website", isPrivate: false),
                ],
                installUrl: "https://github.com/apps/huske-sync/installations/new",
                installationSettingsUrl: "https://github.com/settings/installations/1",
                newRepositoryUrl: "https://github.com/new?name=huske-transcripts&visibility=private",
                current: nil))

        let publishing = model(remote: "https://github.com/you/huske-transcripts.git")
        publishing.github._previewInject(
            status: status(connected: true, repository: "you/huske-transcripts"))

        return [("connect", connect), ("code", code), ("choose", choose), ("publishing", publishing)]
    }

    private static func makeConfigModel() -> AppModel {
        let model = makeIdleModel()
        let json = """
            {"path": "\(NSHomeDirectory())/.config/huske/config.toml", "exists": true,
             "file": {"input_device": "MacBook Pro Microphone", "chunk_minutes": 15.0,
                      "sync_enabled": true,
                      "sync_remote": "git@github.com:you/huske-transcripts.git",
                      "sync_branch": "main"},
             "effective": {"asr_engine": "parakeet",
                           "parakeet_model": "mlx-community/parakeet-tdt-0.6b-v3",
                           "language": "", "whisper_idle_unload": true,
                           "speech_gated": true, "silence_split_seconds": 60.0,
                           "chunk_minutes": 15.0,
                           "input_device": "MacBook Pro Microphone",
                           "system_audio_backend": "auto", "echo_cancel": true,
                           "echo_dedup": "drop", "call_names": true, "my_names": [],
                           "output_root": "\(NSHomeDirectory())/huske/transcripts",
                           "audio_root": "\(NSHomeDirectory())/huske/audio",
                           "keep_audio": false, "keep_audio_format": "opus",
                           "screenshots_enabled": false,
                           "screenshots_interval_seconds": 60.0,
                           "sync_enabled": true, "sync_provider": "git",
                           "sync_remote": "git@github.com:you/huske-transcripts.git",
                           "sync_branch": "main", "distill_enabled": false,
                           "distill_model": "qwen3.5:0.8b", "menu_bar_enabled": true,
                           "calendar_metadata": "title",
                           "calendar_snapshot_path": "\(NSHomeDirectory())/huske/calendar/events.json"}}
            """
        if let snapshot = try? ConfigBridge.parseShowJSON(json) {
            model.config._previewInject(snapshot: snapshot)
        }
        // The Calls card asking for Accessibility, whatever the host Mac allows.
        model.accessibility._previewInject(trusted: false, asked: false, waiting: false)
        // Two engines installed — the state that used to be invisible. Renders
        // the "Also installed, not in use" line so it stays under design review.
        model._previewInject(
            binary: URL(fileURLWithPath: "/opt/homebrew/bin/huske"),
            version: "0.11.0",
            candidates: [
                EngineCandidate(
                    url: URL(fileURLWithPath: "/opt/homebrew/bin/huske"),
                    version: EngineVersion("0.11.0"), origin: "/opt/homebrew/bin"),
                EngineCandidate(
                    url: URL(fileURLWithPath: NSHomeDirectory() + "/.local/bin/huske"),
                    version: EngineVersion("0.10.0"), origin: "~/.local/bin"),
            ])
        return model
    }

    // MARK: transcript cleanup fixtures

    enum CleanupFixture {
        case appleReady, cloudAwaitingConsent, cloudNeedsKey
        /// Apple Intelligence cleanup on an engine with `huske models`,
        /// Whisper large-v3 turbo chosen from the catalog.
        case modelCatalog
    }

    /// The engine's real provider table (`huske llm status --json`).
    private static let providersJSON = """
        [{"name": "mlx", "label": "Built-in model", "placement": "on_device", "needs_key": false,
          "default_model": "mlx-community/Qwen3.5-0.8B-4bit", "default_endpoint": null},
         {"name": "apple", "label": "Apple Intelligence", "placement": "on_device", "needs_key": false,
          "default_model": "apple-on-device", "default_endpoint": null},
         {"name": "ollama", "label": "Ollama", "placement": "local", "needs_key": false,
          "default_model": "qwen3.5:0.8b", "default_endpoint": "http://127.0.0.1:11434"},
         {"name": "openai_compatible", "label": "OpenAI-compatible server", "placement": "local",
          "needs_key": false, "default_model": null, "default_endpoint": "http://127.0.0.1:1234/v1"},
         {"name": "openai", "label": "OpenAI", "placement": "cloud", "needs_key": true,
          "default_model": null, "default_endpoint": "https://api.openai.com/v1"},
         {"name": "anthropic", "label": "Anthropic", "placement": "cloud", "needs_key": true,
          "default_model": "claude-haiku-5-5", "default_endpoint": "https://api.anthropic.com/v1"},
         {"name": "openrouter", "label": "OpenRouter", "placement": "cloud", "needs_key": true,
          "default_model": null, "default_endpoint": "https://openrouter.ai/api/v1"}]
        """

    private static let appleJSON = """
        {"available": true, "reason": null, "detail": "Apple Intelligence is ready on this Mac.",
         "hint": null, "context_size": 8192, "helper": "/Applications/Huske.app/Contents/Helpers/huske-apple-llm"}
        """

    private static func makeCleanupConfigModel(_ fixture: CleanupFixture) -> AppModel {
        let model = AppModel()
        model._previewInject(
            capabilities: EngineCapabilities(
                version: "0.15.0", controlSocket: true, configCLI: true, devicesCLI: true,
                inboxCLI: true, llmCLI: true, languagesCLI: true,
                modelsCLI: fixture == .modelCatalog),
            binary: URL(fileURLWithPath: "/opt/homebrew/bin/huske"),
            version: "0.15.0",
            candidates: [
                EngineCandidate(
                    url: URL(fileURLWithPath: "/opt/homebrew/bin/huske"),
                    version: EngineVersion("0.15.0"), origin: "/opt/homebrew/bin")
            ])
        let home = NSHomeDirectory()
        let engine: String
        let cleanupKeys: String
        let fileKeys: String
        let statusJSON: String
        var models: LLMModelList?
        var test: LLMTestResult?
        switch fixture {
        case .appleReady:
            engine = #""asr_engine": "parakeet", "language": "pt", "parakeet_word_boost": false"#
            cleanupKeys = #""distill_enabled": true, "distill_backend": "apple", "distill_instructions": """#
            fileKeys = #""distill_enabled": true, "distill_backend": "apple", "language": "pt", "vocabulary": [], "vocabulary_replacements": {}"#
            statusJSON = """
                {"enabled": true, "backend": "apple", "label": "Apple Intelligence",
                 "placement": "on_device", "leaves_mac": false, "host": null, "endpoint": null,
                 "model": "apple-on-device", "consent": true, "key_required": false,
                 "key_accepted": false, "key_present": false, "ready": true, "reason": "ready",
                 "detail": "Apple Intelligence is ready (8,192-token context)", "hint": null,
                 "context_tokens": 8192,
                 "keys": {"openai_compatible": false, "openai": false, "anthropic": false, "openrouter": false},
                 "apple": \(appleJSON), "providers": \(providersJSON)}
                """
            var sample = LLMTestResult()
            sample.ok = true
            sample.label = "apple:apple-on-device"
            sample.input = [
                "good morning everyone today we'll review the cube ernetes deploy and the okrs for the quarter",
                "sounds good i'll post the dash board link in slack after the meeting",
            ]
            sample.output = [
                "Good morning, everyone. Today we'll review the Kubernetes deploy and the OKRs for the quarter.",
                "Sounds good. I'll post the dashboard link in Slack after the meeting.",
            ]
            sample.changed = 2
            sample.seconds = 1.6
            test = sample
        case .cloudAwaitingConsent:
            engine = #""asr_engine": "whisper", "model": "large-v3-turbo", "language": "pt", "parakeet_word_boost": false"#
            cleanupKeys = #""distill_enabled": true, "distill_backend": "anthropic", "distill_instructions": "Remove filler words. Keep Portuguese and English as spoken.""#
            fileKeys = #""distill_enabled": true, "distill_backend": "anthropic", "asr_engine": "whisper", "model": "large-v3-turbo", "language": "pt", "vocabulary": [], "distill_instructions": """#
            statusJSON = """
                {"enabled": true, "backend": "anthropic", "label": "Anthropic", "placement": "cloud",
                 "leaves_mac": true, "host": "api.anthropic.com",
                 "endpoint": "https://api.anthropic.com/v1", "model": "claude-haiku-5-5",
                 "consent": false, "key_required": true, "key_accepted": true, "key_present": true,
                 "ready": false, "reason": "needs_consent",
                 "detail": "sending transcripts to api.anthropic.com hasn't been allowed",
                 "hint": "Allow it in Huske.app → Configuration, or run `huske llm allow-cloud`.",
                 "context_tokens": 32000,
                 "keys": {"openai_compatible": false, "openai": false, "anthropic": true, "openrouter": false},
                 "apple": \(appleJSON), "providers": \(providersJSON)}
                """
            models = LLMModelList(
                backend: "anthropic",
                models: ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"])
        case .cloudNeedsKey:
            engine = #""asr_engine": "parakeet", "language": "", "parakeet_word_boost": true"#
            cleanupKeys = #""distill_enabled": false, "distill_backend": "openai", "distill_instructions": """#
            fileKeys = #""distill_backend": "openai", "parakeet_word_boost": true, "vocabulary": []"#
            statusJSON = """
                {"enabled": false, "backend": "openai", "label": "OpenAI", "placement": "cloud",
                 "leaves_mac": true, "host": "api.openai.com", "endpoint": "https://api.openai.com/v1",
                 "model": null, "consent": false, "key_required": true, "key_accepted": true,
                 "key_present": false, "ready": false, "reason": "needs_key",
                 "detail": "no OpenAI API key in the Keychain",
                 "hint": "Add it in Huske.app → Configuration, or run `huske llm key set openai`.",
                 "context_tokens": 32000,
                 "keys": {"openai_compatible": false, "openai": false, "anthropic": false, "openrouter": false},
                 "apple": \(appleJSON), "providers": \(providersJSON)}
                """
            models = LLMModelList(
                backend: "openai",
                error: "add an API key for OpenAI first (`huske llm key set openai`)")
        case .modelCatalog:
            engine = #""asr_model": "whisper-large-v3-turbo", "asr_engine": "whisper", "model": "large-v3-turbo", "language": "pt", "parakeet_word_boost": false"#
            cleanupKeys = #""distill_enabled": true, "distill_backend": "apple", "distill_instructions": """#
            fileKeys = #""asr_model": "whisper-large-v3-turbo", "asr_engine": "whisper", "language": "pt", "distill_enabled": true, "distill_backend": "apple", "vocabulary": [], "vocabulary_replacements": {}"#
            statusJSON = """
                {"enabled": true, "backend": "apple", "label": "Apple Intelligence",
                 "placement": "on_device", "leaves_mac": false, "host": null, "endpoint": null,
                 "model": "apple-on-device", "consent": true, "key_required": false,
                 "key_accepted": false, "key_present": false, "ready": true, "reason": "ready",
                 "detail": "Apple Intelligence is ready (8,192-token context)", "hint": null,
                 "context_tokens": 8192,
                 "keys": {"openai_compatible": false, "openai": false, "anthropic": false, "openrouter": false},
                 "apple": \(appleJSON), "providers": \(providersJSON)}
                """
        }
        let vocabulary = #""vocabulary": ["Kubernetes", "OKR", "Huske", "Marta Ribeiro", "Parakeet", "Whisper", "OpenRouter", "LangGraph", "Vercel", "SwiftUI", "PyAV", "Keychain"], "vocabulary_replacements": {"cube ernetes": "Kubernetes", "okay are": "OKR", "open router": "OpenRouter"}"#
        let json = """
            {"path": "\(home)/.config/huske/config.toml", "exists": true,
             "file": {\(fileKeys)},
             "effective": {\(engine), \(cleanupKeys), \(vocabulary),
                           "parakeet_model": "mlx-community/parakeet-tdt-0.6b-v3",
                           "whisper_idle_unload": true, "speech_gated": true,
                           "silence_split_seconds": 60.0, "chunk_minutes": 15.0,
                           "input_device": "MacBook Pro Microphone",
                           "system_audio_backend": "auto", "echo_cancel": true,
                           "capture_sync": true, "echo_dedup": "drop",
                           "output_root": "\(home)/huske/transcripts",
                           "audio_root": "\(home)/huske/audio",
                           "keep_audio": false, "keep_audio_format": "opus",
                           "screenshots_enabled": false, "screenshots_interval_seconds": 60.0,
                           "distill_model": null, "distill_endpoint": null,
                           "menu_bar_enabled": true}}
            """
        if let snapshot = try? ConfigBridge.parseShowJSON(json) {
            model.config._previewInject(snapshot: snapshot)
        } else {
            FileHandle.standardError.write(Data("bad config fixture: \(fixture)\n".utf8))
        }
        do {
            model.cleanup._previewInject(
                status: try LLMBridge.parseStatus(statusJSON), models: models, test: test)
        } catch {
            FileHandle.standardError.write(Data("bad status fixture: \(fixture)\n".utf8))
        }
        if fixture == .modelCatalog, let catalog = modelCatalogFixture() {
            model.models._previewInject(catalog: catalog)
        }
        return model
    }

    // MARK: transcription model fixtures

    /// `huske models --json` from a real run (Portuguese configured), with
    /// Whisper large-v3 turbo in use and a mix of models on disk.
    private static let catalogModelsJSON = """
        [{"id": "parakeet-tdt-0.6b-v3", "name": "Parakeet v3", "family": "parakeet", "family_label": "Parakeet", "repo": "mlx-community/parakeet-tdt-0.6b-v3", "label": "parakeet:tdt-0.6b-v3", "summary": "Fast and quiet on silence; 25 European languages, recognised automatically.", "note": "Can't be told the language: mixed Portuguese and English can slip into English.", "languages": ["bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it", "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"], "language_count": 25, "pins_language": false, "dictionary": "boost", "size_mb": 2508, "speed": "fastest", "accuracy": "very good", "measured": "51x real time on an M3 Pro; 5 of 10 jargon terms right in Portuguese, 9 in English", "default": true, "recommended": true, "in_catalog": true, "downloaded": true, "removable": true, "disk_mb": 2508, "in_use": false, "runtime_available": true},
         {"id": "whisper-large-v3-turbo", "name": "Whisper large-v3 turbo", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-large-v3-turbo", "label": "mlx-whisper:large-v3-turbo", "summary": "Locks the language you choose and spells jargon well; the pick for mixed-language meetings.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 1614, "speed": "fast", "accuracy": "very good", "measured": "24x real time on an M3 Pro; 7 of 10 jargon terms right in Portuguese, 10 in English", "default": false, "recommended": true, "in_catalog": true, "downloaded": true, "removable": true, "disk_mb": 1614, "in_use": true, "runtime_available": true, "bits": null, "quantizable": true, "compact_id": "whisper-large-v3-turbo-q4"},
         {"id": "whisper-large-v3-turbo-q4", "name": "Whisper large-v3 turbo, compact", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-large-v3-turbo-q4", "label": "mlx-whisper:large-v3-turbo-q4", "summary": "Same accuracy as turbo in a third of the memory (4-bit), slightly slower.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 464, "speed": "fast", "accuracy": "very good", "measured": "20x real time on an M3 Pro; 7 of 10 jargon terms right in Portuguese", "default": false, "recommended": false, "in_catalog": true, "downloaded": true, "removable": true, "disk_mb": 464, "in_use": false, "runtime_available": true, "bits": 4, "quantizable": false, "compact_id": null},
         {"id": "whisper-large-v3", "name": "Whisper large-v3", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-large-v3-mlx", "label": "mlx-whisper:large-v3", "summary": "The most accurate, and the slowest and heaviest.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 3084, "speed": "slow", "accuracy": "best", "measured": "8x real time on an M3 Pro; 9 of 10 jargon terms right in Portuguese", "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true, "bits": null, "quantizable": true, "compact_id": "whisper-large-v3-q4"},
         {"id": "whisper-large-v3-q4", "name": "Whisper large-v3, compact", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-large-v3-mlx-4bit", "label": "mlx-whisper:large-v3-mlx-4bit", "summary": "Large-v3's accuracy in a third of the memory (4-bit), and a little faster.", "note": "Checked on synthetic speech: if names slip on your meetings, the 8-bit or full model is the fallback.", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 974, "speed": "moderate", "accuracy": "best", "measured": "13x real time on an M3 Pro (full large-v3: 9x on the same sample); 9 of 10 jargon terms right in Portuguese, like full large-v3; peaks at 2.6 GB, not 4.6 GB", "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true, "bits": 4, "quantizable": false, "compact_id": null},
         {"id": "whisper-medium", "name": "Whisper medium", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-medium-mlx", "label": "mlx-whisper:medium", "summary": "Older middle ground; turbo is faster and more accurate.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 1525, "speed": "moderate", "accuracy": "good", "measured": null, "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true, "bits": null, "quantizable": true, "compact_id": null},
         {"id": "whisper-small", "name": "Whisper small", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-small-mlx", "label": "mlx-whisper:small", "summary": "Light and quick; misses more names and jargon.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 481, "speed": "fast", "accuracy": "good", "measured": "34x real time on an M3 Pro; 3 of 10 jargon terms right in Portuguese", "default": false, "recommended": false, "in_catalog": true, "downloaded": true, "removable": true, "disk_mb": 481, "in_use": false, "runtime_available": true, "bits": null, "quantizable": true, "compact_id": "whisper-small-q4"},
         {"id": "whisper-small-q4", "name": "Whisper small, compact", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-small-mlx-q4", "label": "mlx-whisper:small-mlx-q4", "summary": "The smallest useful Whisper (4-bit): quick, but rough on jargon.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 197, "speed": "fastest", "accuracy": "good", "measured": "46x real time on an M3 Pro; 3 of 10 jargon terms right in Portuguese", "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true, "bits": 4, "quantizable": false, "compact_id": null},
         {"id": "whisper-base", "name": "Whisper base", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-base-mlx", "label": "mlx-whisper:base", "summary": "Tiny download for quick tests; not for real meetings.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 144, "speed": "fastest", "accuracy": "basic", "measured": null, "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true, "bits": null, "quantizable": true, "compact_id": null},
         {"id": "whisper-tiny", "name": "Whisper tiny", "family": "whisper", "family_label": "Whisper", "repo": "mlx-community/whisper-tiny-mlx", "label": "mlx-whisper:tiny", "summary": "The smallest Whisper; for trying Huske out, not for keeping.", "note": "", "languages": null, "language_count": 100, "pins_language": true, "dictionary": "prompt", "size_mb": 74, "speed": "fastest", "accuracy": "basic", "measured": null, "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true, "bits": null, "quantizable": true, "compact_id": null},
         {"id": "parakeet-tdt-0.6b-v2", "name": "Parakeet v2, English", "family": "parakeet", "family_label": "Parakeet", "repo": "mlx-community/parakeet-tdt-0.6b-v2", "label": "parakeet:tdt-0.6b-v2", "summary": "English only; the previous Parakeet, still excellent for English.", "note": "English only.", "languages": ["en"], "language_count": 1, "pins_language": false, "dictionary": "boost", "size_mb": 2472, "speed": "fastest", "accuracy": "very good", "measured": null, "default": false, "recommended": false, "in_catalog": true, "downloaded": false, "in_use": false, "runtime_available": true},
         {"id": "parakeet-tdt_ctc-110m", "name": "Parakeet 110M, English", "family": "parakeet", "family_label": "Parakeet", "repo": "mlx-community/parakeet-tdt_ctc-110m", "label": "parakeet:tdt_ctc-110m", "summary": "English only and very light: the fastest model here.", "note": "English only.", "languages": ["en"], "language_count": 1, "pins_language": false, "dictionary": "boost", "size_mb": 459, "speed": "fastest", "accuracy": "good", "measured": "81x real time on an M3 Pro; 6 of 10 jargon terms right in English", "default": false, "recommended": false, "in_catalog": true, "downloaded": true, "removable": true, "disk_mb": 459, "in_use": false, "runtime_available": true}]
        """
    private static let catalogFamiliesJSON = """
        [{"name": "parakeet", "label": "Parakeet", "pins_language": false, "dictionary": "boost", "available": true}, {"name": "whisper", "label": "Whisper", "pins_language": true, "dictionary": "prompt", "available": true}]
        """

    private static func modelCatalogFixture() -> ModelCatalog? {
        let json = #"{"current": null, "models": "# + catalogModelsJSON + #", "families": "#
            + catalogFamiliesJSON + "}"
        do {
            return try ModelsBridge.parseCatalog(json)
        } catch {
            FileHandle.standardError.write(Data("bad model catalog fixture: \(error)\n".utf8))
            return nil
        }
    }

    private static func makeModelsSheetModel(adhoc: Bool) -> AppModel {
        let model = makeCleanupConfigModel(.modelCatalog)
        guard var catalog = modelCatalogFixture() else { return model }
        if adhoc {
            // A repo typed into "Another model": listed first, facts unknown.
            catalog.models = catalog.models.map {
                var row = $0
                row.inUse = false
                return row
            }
            let custom = TranscriptionModel(
                id: "someone/whisper-large-v4-mlx", name: "large-v4",
                family: "whisper", familyLabel: "Whisper",
                repo: "someone/whisper-large-v4-mlx",
                label: "mlx-whisper:large-v4", languageCount: 100, pinsLanguage: true,
                dictionary: "prompt", inCatalog: false, downloaded: false, inUse: true)
            catalog.models.insert(custom, at: 0)
            catalog.current = custom
            model.models._previewInject(
                catalog: catalog, customDraft: "nvidia/canary-1b-flash",
                customError: "Huske can't tell which engine runs 'nvidia/canary-1b-flash' (it knows: "
                    + "parakeet, whisper). Repos are matched by name, folders by their config.json.")
            return model
        }
        var sample = ModelTryResult()
        sample.ok = true
        sample.audioSeconds = 10.4
        sample.loadSeconds = 2.8
        sample.seconds = 0.53
        sample.xRealtime = 19.6
        sample.language = "pt"
        sample.text = "Bom dia, pessoal. Hoje a gente vai revisar o planejamento do trimestre, conferir "
            + "os números da última semana e combinar os próximos passos com o time."
        model.models._previewInject(
            catalog: catalog,
            downloads: ["whisper-medium": .init(bytes: 640_500_000, total: 1_525_000_000)],
            tries: ["whisper-large-v3-turbo-q4": sample],
            compaction: .init(
                id: "whisper-base", download: .init(bytes: 61_000_000, total: 144_000_000)),
            // Download and Use: the choice waits for the weights.
            fetching: .init(id: "whisper-medium", custom: false))
        // Recording right now: the sheet says the choice waits for the next one.
        model.session.setPhaseForDemo(.active(attached: false))
        model.session.ingest(message: .state(demoSnapshot(now: Date())))
        return model
    }

    /// The newest transcript in the transcripts fixture, cleaned up with
    /// Apple Intelligence, and the raw ASR output beside it. Synthetic text.
    /// The two chunks of "Weekly product sync": the second one cleaned up by
    /// Apple Intelligence with the transcriber's original beside it.
    private static func seedCleanedTranscript() {
        let (today, _) = fixtureDays()
        let dir = "/tmp/huske-preview/\(today)/"
        func front(_ seq: Int, _ start: String, _ end: String, _ seconds: Int) -> String {
            """
            ---
            session_id: 20260721T100200_a1c4e7f2
            chunk_seq: \(seq)
            date: \(today)
            start_time: \(today)T\(start):00-03:00
            end_time: \(today)T\(end):00-03:00
            duration_seconds: \(seconds)
            duration_actual_seconds: \(seconds).0
            gap_seconds: 0.0
            audio_sources:
              - microphone
              - system
            model: cohere:transcribe-2-nano
            language: en
            incomplete: false
            huske_version: 0.18.0
            meeting_title: Weekly product sync
            meeting_id: 5C1A9E2B-demo
            meeting_attendees:
              - Ana Ruiz
              - Marta Alves
            """
        }
        let first = front(1, "10:02", "10:09", 450) + """

            ---

            # 10:02 – 10:09

            [10:02:12 · system · Ana Ruiz] Okay, I think everyone’s here. Two things today: the mobile release and the retention numbers Marta pulled on Monday.

            [10:02:31 · system · Marta Alves] Retention has been flat since October. Nothing alarming, but I’d rather understand it before we change onboarding again.

            [10:03:04 · mic] Then let’s not tie the two together. The build is ready; the review can wait a week without costing us anything.
            """
        let cleanedFront = front(2, "10:09", "10:16", 420) + """

            postprocessed_by: apple:apple-on-device
            postprocessed_at: \(today)T10:16:31-03:00
            raw_transcript: 100930_a1c4e7f2_002.asr.txt
            ---

            # 10:09 – 10:16

            """
        let cleaned = cleanedFront + """
            [10:09:30 · system · Ana Ruiz] So we ship the mobile build on Friday and keep the retention review for next week.

            [10:09:48 · mic] Agreed. I’ll move the Kubernetes upgrade to Monday so it doesn’t collide with the release.

            [10:10:05 · system · Marta Alves] Can you post the OKR dashboard link in Slack after the call?
            """
        let raw = front(2, "10:09", "10:16", 420) + """

            ---

            # 10:09 – 10:16

            [10:09:30 · system · Ana Ruiz] so we ship the mobile build on friday and keep the retention review for next week

            [10:09:48 · mic] agreed i'll move the cube ernetes upgrade to monday so it doesn't collide with the release

            [10:10:05 · system · Marta Alves] can you post the okay are dash board link in slack after the call
            """
        TranscriptDocumentPane.previewDocuments[dir + "100200_a1c4e7f2_001.md"] = TranscriptParser.parse(first)
        TranscriptDocumentPane.previewDocuments[dir + "100930_a1c4e7f2_002.md"] = TranscriptParser.parse(cleaned)
        TranscriptDocumentPane.previewDocuments[dir + "100930_a1c4e7f2_002.asr.txt"] = TranscriptParser.parse(raw)
    }
}

/// SwiftUI's side of drawing as the window in front (see `WindowActive`).
private struct DrawnAsKeyWindow: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        content.environment(\.appearsActive, true)
        #else
        content.environment(\.controlActiveState, .key)
        #endif
    }
}

/// A capture window that draws as the one in front (title bar, toolbar and
/// its edge as in the key window) without taking focus from the app that has
/// it: the harness never activates.
private final class RenderWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
