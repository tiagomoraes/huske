// The record control, the toolbar's one item. Recording state and the
// controls that change it are chrome, not content: they sit in the toolbar,
// so every pane has them at the same coordinates (Music's transport works
// the same way). It replaces the sidebar's old transport box.
//
// Idle, it is a single red Record button, the only tinted control in the
// window. While recording it becomes the transport: the Huske mark alive
// (the three lines become the level meter and the bar is lit), the elapsed
// time, Pause and Stop. The live mark proves audio is arriving, which a
// pulsing dot alone never did.
//
// On macOS 26 the control draws its own glass (its toolbar item hides the
// toolbar's): one shape that morphs, Record tinted red and the transport
// plain, so Record becomes the transport instead of being replaced by it.
// Before 26, Record is the system's prominent button and the transport
// brings a material capsule (Glass.swift).

import HuskeKit
import SwiftUI

struct RecordControl: View {
    @Environment(AppModel.self) private var model
    @Environment(\.screenRendering) private var screenRendering
    @Environment(\.recordControlPreviewStopArmed) private var previewStopArmed

    /// Stop is two-step here: the ambient control is easy to hit by accident
    /// and a stop cannot be undone (restarting mints a new session id, so the
    /// recording splits). The Now pane's labelled Stop, ⌘. and the menu bar
    /// stay single-action: going there is intent enough.
    @State private var stopArmed = false
    @State private var disarmTask: Task<Void, Never>?
    /// Every state's glass shares one id in here, so each morphs into the next.
    @Namespace private var glass
    private static let glassID = "record-control"

    private var isStopArmed: Bool { stopArmed || previewStopArmed }

    private static let armedSeconds: UInt64 = 3

    var body: some View {
        GlassGroup(spacing: 8) {
            content
        }
            .motion(Theme.morph, value: status)
            .motion(Theme.ease, value: isStopArmed)
            .onChange(of: status) { _, new in
                disarmStop()
                announce(new)
            }
            .onChange(of: model.pane) { disarmStop() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Recording")
    }

    // MARK: state

    private var status: TransportStatus {
        TransportStatus(phase: model.session.phase, snapshot: model.session.snapshot)
    }

    @ViewBuilder
    private var content: some View {
        switch model.session.phase {
        case .idle:
            recordButton
        case .launching:
            pending("Starting…", help: "Huske is starting the recording engine")
        case .failed(let message):
            failed(message)
        case .active:
            if let snapshot = model.session.snapshot {
                live(snapshot)
            } else {
                pending("Connecting…", help: "Connecting to the session")
            }
        }
    }

    // MARK: idle

    /// No `keyboardShortcut`: ⌘R is bound by the app menu, which works from
    /// anywhere; the help text only advertises it.
    @ViewBuilder
    private var recordButton: some View {
        if screenRendering {
            // ImageRenderer cannot draw native buttons.
            HStack(spacing: 6) {
                Circle().fill(Theme.onSignal).frame(width: 9, height: 9)
                Text("Record").font(.ui(13, .medium)).foregroundStyle(Theme.onSignal)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(model.engineReady ? Theme.signal : Theme.signal.opacity(0.45)))
        } else {
            nativeRecordButton
        }
    }

    private var nativeRecordButton: some View {
        Button {
            model.startRecording()
        } label: {
            Label("Record", systemImage: "record.circle")
        }
        .labelStyle(.titleAndIcon)
        .recordButtonStyle()
        .disabled(!model.engineReady)
        .controlGlass(
            tint: model.engineReady ? Theme.signal : Theme.signal.opacity(0.45),
            id: Self.glassID, in: glass)
        .help(model.engineReady ? "Start recording (⌘R)" : blockedReason)
    }

    /// Why the control is inert: the toolbar is on every pane, so it is often
    /// the first place a broken engine is noticed.
    private var blockedReason: String {
        if model.engineUnusable { return "Huske can't run the selected engine. See Now for the fix." }
        if model.engineOutdated { return "Upgrade the engine before recording" }
        return "No Huske engine found"
    }

    // MARK: live

    private func live(_ snapshot: ControlSnapshot) -> some View {
        let onNow = model.pane == .record
        return HStack(spacing: 2) {
            // Only clickable when another pane is open: on Now, hovering the
            // elapsed time must not show a nested pill or a redundant "Show Now".
            if onNow {
                clockReadout(snapshot)
                    .padding(.leading, 8)
                    .padding(.trailing, 8)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(snapshot.paused ? "Paused" : "Recording")
            } else {
                Button {
                    model.pane = .record
                } label: {
                    clockReadout(snapshot)
                        .padding(.leading, 7)
                        .padding(.trailing, 8)
                }
                .buttonStyle(TransportButtonStyle(shape: .capsule))
                .help("Show Now (⌘1)")
                .accessibilityLabel(snapshot.paused ? "Paused. Show Now" : "Recording. Show Now")
            }

            if snapshot.stopping {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Finishing")
                        .font(.ui(12.5, .medium))
                        .foregroundStyle(Theme.ink2)
                }
                .padding(.horizontal, 8)
                .help("Transcribing what is left, then stopping")
            } else {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)

                Button {
                    disarmStop()
                    model.session.pauseResume()
                } label: {
                    Image(systemName: snapshot.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(TransportButtonStyle(shape: .circle))
                .help(snapshot.paused ? "Resume recording" : "Pause recording")
                .accessibilityLabel(snapshot.paused ? "Resume recording" : "Pause recording")

                stopButton
            }
        }
        // Concentric inset inside the outer Liquid Glass toolbar capsule so
        // hover washes and the armed Stop pill keep equal breathing room from
        // the glass rim on every edge.
        .padding(.leading, onNow ? 2 : 3)
        .padding(.trailing, 4)
        .frame(height: 28)
        .toolbarCapsuleBeforeGlass()
        .controlGlass(id: Self.glassID, in: glass)
    }

    private func clockReadout(_ snapshot: ControlSnapshot) -> some View {
        HStack(spacing: 7) {
            LiveMark(snapshot: snapshot, size: 17)
            SessionClock(
                startedAt: snapshot.sessionStartedAt,
                endedAt: model.session.stopRequestedAt,
                font: .figures(13, .medium),
                // Dimmed while paused: the session clock still counts,
                // but it is no longer counting recorded audio.
                tint: snapshot.paused ? Theme.ink3 : Theme.ink,
                showsHelp: false)
        }
    }

    /// An icon until armed; armed, it says "Stop" in the recording red, and
    /// the second click is the real stop. It disarms itself after a moment.
    private var stopButton: some View {
        Button {
            if isStopArmed {
                disarmStop()
                model.session.requestStop()
            } else {
                armStop()
            }
        } label: {
            Group {
                if isStopArmed {
                    Text("Stop")
                        .font(.ui(12, .semibold))
                        .foregroundStyle(Theme.onSignal)
                        .padding(.horizontal, 11)
                        .frame(height: 22)
                        .background(Capsule().fill(Theme.signal))
                        .padding(.leading, 2)
                        .padding(.trailing, 2)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .transition(.opacity)
                }
            }
        }
        .buttonStyle(TransportButtonStyle(shape: .circle, washes: !isStopArmed))
        .help(isStopArmed ? "Click again to stop. Cancels itself in a moment." : "Stop recording (asks once more)")
        .accessibilityLabel(isStopArmed ? "Confirm stop recording" : "Stop recording, needs confirmation")
    }

    // MARK: starting, failed

    private func pending(_ text: String, help: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.ui(12.5, .medium))
                .foregroundStyle(Theme.ink2)
            Button {
                model.session.cancelLaunch()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(TransportButtonStyle(shape: .circle))
            .help("Cancel starting the session")
            .accessibilityLabel("Cancel starting the session")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 28)
        .help(help)
        .toolbarCapsuleBeforeGlass()
        .controlGlass(id: Self.glassID, in: glass)
    }

    private func failed(_ message: String) -> some View {
        HStack(spacing: 2) {
            Button {
                model.pane = .record
            } label: {
                Label("Couldn't record", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.ui(12.5, .medium))
                    .foregroundStyle(Theme.ink)
                    .symbolRenderingMode(.multicolor)
                    .padding(.horizontal, 8)
            }
            .buttonStyle(TransportButtonStyle(shape: .capsule))
            .help(message)
            Button {
                model.session.dismissFailure()
                model.startRecording()
            } label: {
                Text("Retry")
                    .font(.ui(12.5, .semibold))
                    .padding(.horizontal, 8)
            }
            .buttonStyle(TransportButtonStyle(shape: .capsule))
            .help("Try starting again")
        }
        .padding(.horizontal, 3)
        .frame(height: 28)
        .toolbarCapsuleBeforeGlass()
        .controlGlass(id: Self.glassID, in: glass)
    }

    // MARK: two-step stop

    private func armStop() {
        stopArmed = true
        disarmTask?.cancel()
        disarmTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: Self.armedSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            stopArmed = false
        }
    }

    private func disarmStop() {
        disarmTask?.cancel()
        disarmTask = nil
        stopArmed = false
    }

    // MARK: VoiceOver

    /// Without this a VoiceOver user gets no signal that recording started or
    /// stopped.
    private func announce(_ status: TransportStatus) {
        guard !screenRendering else { return }
        let message: String
        switch status {
        case .recording: message = "Recording started"
        case .paused: message = "Recording paused"
        case .finishing: message = "Finishing. Transcribing the remaining audio"
        case .idle: message = "Recording stopped"
        case .failed: message = "Recording session failed"
        case .starting, .connecting: return
        }
        AccessibilityNotification.Announcement(message).post()
    }
}

// MARK: - pieces

/// The Huske mark, alive. The margin bar is the recording light (lit while
/// recording, ink while paused) and the three lines are the level meter:
/// the top line follows whichever source is louder, the second the
/// microphone, the third what the Mac plays. 20 fps, only while audio is
/// actually moving, and still under Reduce Motion.
struct LiveMark: View {
    let snapshot: ControlSnapshot
    var size: CGFloat = 18

    @State private var meter = MeterEngine()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var moving: Bool {
        snapshot.recording && !snapshot.paused && !snapshot.stopping
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !moving || reduceMotion)) { context in
            let levels = meter.sample(
                micDb: moving ? snapshot.peakMicDb : -120,
                systemDb: moving ? snapshot.peakSystemDb : -120,
                at: context.date)
            let still = !moving || reduceMotion
            MarkGlyph(
                fractions: still
                    ? [1, 1, 1]
                    : [
                        max(levels.mic.level, levels.system.level),
                        levels.mic.level,
                        levels.system.level,
                    ],
                lit: snapshot.recording && !snapshot.paused)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The mark's geometry on its 64-unit grid; `fractions` scale the three
/// lines (0…1, floored so the mark never vanishes).
struct MarkGlyph: View {
    var fractions: [Double] = [1, 1, 1]
    var lit = true
    /// The three lines; quiet ink when the mark is only a resting sign.
    var lineColor: Color = Theme.ink

    private static let lines: [(y: CGFloat, width: CGFloat)] = [(27.5, 27), (38, 19), (48.5, 11)]

    var body: some View {
        Canvas { context, canvasSize in
            let u = canvasSize.width / 64.0
            func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(
                    roundedRect: CGRect(x: x * u, y: y * u, width: w * u, height: h * u),
                    cornerRadius: 2.75 * u, style: .continuous)
            }
            context.fill(pill(13.25, 9.5, 5.5, 44.5), with: .color(lit ? Theme.signal : Theme.ink3))
            for (index, line) in Self.lines.enumerated() {
                let fraction = index < fractions.count ? fractions[index] : 1
                let width = max(5.5, line.width * (0.3 + 0.7 * min(max(fraction, 0), 1)))
                context.fill(pill(23.75, line.y, width, 5.5), with: .color(lineColor))
            }
        }
    }
}

/// A transport button inside the toolbar capsule: no bezel of its own (the
/// capsule is the bezel), a subtle concentric wash on hover and press.
struct TransportButtonStyle: ButtonStyle {
    enum HighlightShape { case circle, capsule }

    var shape: HighlightShape = .capsule
    /// False for a label that brings its own fill (the armed Stop).
    var washes = true

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, shape: shape, washes: washes)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let shape: HighlightShape
        let washes: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(Theme.ink)
                .frame(height: 24)
                .background {
                    if washes {
                        let fill = configuration.isPressed
                            ? Color.primary.opacity(0.14)
                            : (hovering ? Color.primary.opacity(0.085) : Color.clear)
                        switch shape {
                        case .circle: Circle().fill(fill)
                        case .capsule: Capsule().fill(fill)
                        }
                    }
                }
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                // Huske draws these (the toolbar only lends its glass), so
                // they take the hand like every other control Huske draws.
                .pointingCursor(hovering: $hovering)
                .motion(Theme.easeFast, value: hovering)
        }
    }
}

private struct RecordControlPreviewStopArmedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var recordControlPreviewStopArmed: Bool {
        get { self[RecordControlPreviewStopArmedKey.self] }
        set { self[RecordControlPreviewStopArmedKey.self] = newValue }
    }
}

extension View {
    /// The Record button. On macOS 26 only its words: the signal-tinted glass
    /// around them is the control's own (`controlGlass`), the shape the
    /// transport grows from. Before 26, the bordered prominent push button
    /// lit with the signal red.
    @ViewBuilder
    func recordButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            buttonStyle(RecordLabelButtonStyle())
        } else {
            buttonStyle(.borderedProminent).tint(Theme.signal)
        }
        #else
        buttonStyle(.borderedProminent).tint(Theme.signal)
        #endif
    }
}

/// Record's words on its red glass: white, the toolbar's type, the row
/// height the transport has. In a window in the background macOS draws the
/// glass without its tint, as it does every prominent button, so the words
/// take the ink.
private struct RecordLabelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlActiveState) private var activeState

        var body: some View {
            configuration.label
                .font(.ui(13, .medium))
                .foregroundStyle(
                    activeState == .inactive ? Theme.ink : Theme.onSignal.opacity(isEnabled ? 1 : 0.7))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .contentShape(Capsule())
                .opacity(configuration.isPressed ? 0.85 : 1)
                .pointingCursor()
        }
    }
}
