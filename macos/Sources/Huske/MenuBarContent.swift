import AppKit
import HuskeKit
import SwiftUI

/// Words and small actions for the menu bar popover.
@MainActor
enum MenuBarWords {
    static func state(_ snap: ControlSnapshot) -> String {
        snap.stopping ? "Finishing…" : (snap.paused ? "Paused" : (snap.recording ? "Recording" : "Idle"))
    }

    /// "10:30, in 12 min · Planning" or "Now · Planning".
    static func nextLine(_ meeting: MeetingEvent, now: Date) -> String {
        "\(whenLine(meeting, now: now)) · \(meeting.displayTitle)"
    }

    /// "Now", or "10:30, in 12 min".
    static func whenLine(_ meeting: MeetingEvent, now: Date) -> String {
        let when = MeetingAgenda.relative(start: meeting.start, end: meeting.end, now: now)
        let time = meeting.start.formatted(date: .omitted, time: .shortened)
        return when == "now" ? "Now" : "\(time), \(when)"
    }

    static func laterLine(_ meeting: MeetingEvent) -> String {
        "\(meeting.start.formatted(date: .omitted, time: .shortened)) · \(meeting.displayTitle)"
    }

    /// "iPhone: 1 recording transcribing" while phone recordings are moving.
    static func phoneLine(_ active: [PhoneSyncCoordinator.Recording]) -> String? {
        guard !active.isEmpty else { return nil }
        let noun = active.count == 1 ? "recording" : "recordings"
        let verb: String
        if active.contains(where: { $0.state == .receiving }) {
            verb = "arriving"
        } else if active.contains(where: { $0.state == .transcribing }) {
            verb = "transcribing"
        } else if active.contains(where: { $0.state == .received }) {
            verb = "waiting for the engine"
        } else {
            verb = "waiting to transcribe"
        }
        return "iPhone: \(active.count) \(noun) \(verb)"
    }

    static func openTranscripts(_ model: AppModel) {
        if model.session.isBusy {
            model.session.send(.openTranscripts)
        } else if let root = model.transcripts.root {
            NSWorkspace.shared.open(root)
        }
    }
}

// MARK: - popover (the `.window` style MenuBarExtra)

/// The menu bar extra as a small glass window: what is being recorded (titled
/// as Now titles it), the session's time, the last line Huske wrote down, and
/// the controls. When nothing is recording, Record and the day's meetings.
///
/// Meant for `MenuBarExtra { MenuBarPopover() } .menuBarExtraStyle(.window)`.
/// The window draws the glass; this view draws none of its own.
struct MenuBarPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.screenRendering) private var rendering

    /// Offscreen renders: stands in for the last transcribed line.
    var previewLine: String?
    /// Offscreen renders: stands in for the meeting the transcript names.
    var previewTitle: String?
    /// Offscreen renders: the microphone line a real device list would give.
    var previewSources: String?
    /// Offscreen renders: pins the record control's phase.
    var previewRecordPhase: PopoverRecordControl.Phase?

    @State private var lastLine: String?
    /// The meeting the engine matched, from this session's newest transcript
    /// chunk that names one (`meeting_title`), as Now reads it.
    @State private var meetingTitle: (session: String, title: String)?
    @State private var window: NSWindow?

    static let width: CGFloat = 304

    var body: some View {
        let session = model.session
        VStack(alignment: .leading, spacing: 0) {
            if session.isBusy, let snap = session.snapshot {
                recording(snap)
            } else {
                idle
            }
            if let phone = MenuBarWords.phoneLine(model.phoneSync.activeRecordings) {
                divider
                HStack(spacing: 8) {
                    Image(systemName: "iphone")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink3)
                        .frame(width: 16)
                    Text(phone.replacingOccurrences(of: "iPhone: ", with: ""))
                        .font(.ui(12))
                        .foregroundStyle(Theme.ink2)
                }
                .padding(.horizontal, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(phone)
            }
            divider
            footer
        }
        .padding(12)
        .frame(width: Self.width)
        .background {
            // The offscreen renderer draws AppKit views as placeholders.
            if !rendering { MenuBarWindowReader(window: $window) }
        }
        .motion(Theme.ease, value: session.isBusy)
        .task(id: session.snapshot?.lastSavedPath) {
            await loadLast(from: session.snapshot?.lastSavedPath, sessionId: session.snapshot?.sessionId)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
    }

    // MARK: recording

    @ViewBuilder
    private func recording(_ snap: ControlSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text(title(snap))
                    .font(.ui(13.5, .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                stateMark(snap)
            }

            clock(startedAt: snap.sessionStartedAt, dimmed: snap.paused || snap.stopping)
                .padding(.top, 2)
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)

        if let line = previewLine ?? lastLine {
            Text(line)
                .font(.reading(13))
                .foregroundStyle(Theme.ink2)
                .lineSpacing(3)
                .lineLimit(3)
                // The newest words matter; an overlong line loses its start.
                .truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .glassFill(Color.primary.opacity(0.045), in: Concentric.rect(minimum: Theme.radiusMD))
                .padding(.top, 10)
                .help("The last line Huske transcribed")
        }

        HStack(spacing: 8) {
            Button {
                model.session.pauseResume()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: snap.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(snap.paused ? "Resume" : "Pause")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PopoverFillButtonStyle())
            .disabled(snap.stopping)

            Button {
                model.session.requestStop()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Stop")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PopoverFillButtonStyle(kind: .signal))
            .disabled(snap.stopping)
        }
        .padding(.top, 12)

        VStack(spacing: 6) {
            Toggle(isOn: Binding(
                get: { snap.screenshotsEnabled },
                set: { _ in model.session.toggleScreenshots() })
            ) {
                HStack(spacing: 8) {
                    Image(systemName: "camera")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.ink3)
                        .frame(width: 16)
                    Text("Screenshots")
                        .font(.ui(12.5))
                        .foregroundStyle(Theme.ink2)
                }
            }
            .toggleStyle(.trailingSwitch)
            Toggle(isOn: Binding(
                get: { snap.distillEnabled },
                set: { _ in model.session.toggleDistill() })
            ) {
                HStack(spacing: 8) {
                    Image(systemName: "pencil.line")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.ink3)
                        .frame(width: 16)
                    Text("Transcript cleanup")
                        .font(.ui(12.5))
                        .foregroundStyle(Theme.ink2)
                }
            }
            .toggleStyle(.trailingSwitch)
        }
        .padding(.horizontal, 6)
        .padding(.top, 12)

        // A meeting still to come today, if one is: Join stays a click away.
        if let next = model.calendar.nextMeeting, !next.isHappening(at: model.calendar.now) {
            divider
            compactNextMeeting(next)
        }
    }

    /// Now's title: the meeting's name when the engine matched one, else
    /// when this recording began.
    private func title(_ snap: ControlSnapshot) -> String {
        if let title = previewTitle ?? meetingTitle.flatMap({ $0.session == snap.sessionId ? $0.title : nil }) {
            return title
        }
        guard let started = snap.sessionStartedAt else { return "Recording" }
        return "Recording \(started.formatted(date: .omitted, time: .shortened))"
    }

    /// The state, said once: while recording, the live Huske mark carries both
    /// the red recording light and live level motion; paused and finishing get
    /// their quiet label.
    @ViewBuilder
    private func stateMark(_ snap: ControlSnapshot) -> some View {
        if snap.stopping {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Finishing…")
                    .font(.ui(11.5, .medium))
                    .foregroundStyle(Theme.ink2)
            }
        } else if snap.paused {
            HStack(spacing: 5) {
                Circle()
                    .fill(Theme.ink3)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text("Paused")
                    .font(.ui(11.5, .medium))
                    .foregroundStyle(Theme.ink2)
            }
        } else {
            LiveMark(snapshot: snap, size: 17)
                .accessibilityElement()
                .accessibilityLabel("Recording")
        }
    }

    @ViewBuilder
    private func clock(startedAt: Date?, dimmed: Bool) -> some View {
        if let startedAt {
            if rendering {
                clockText(Date().timeIntervalSince(startedAt), dimmed: dimmed)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    clockText(context.date.timeIntervalSince(startedAt), dimmed: dimmed)
                }
            }
        } else {
            clockText(0, dimmed: dimmed)
        }
    }

    private func clockText(_ interval: TimeInterval, dimmed: Bool) -> some View {
        Text(Self.format(interval))
            .font(.figures(36, .light))
            .tickingDigits(Self.format(interval))
            .kerning(-1.2)
            .foregroundStyle(dimmed ? Theme.ink3 : Theme.ink)
            .accessibilityLabel("Recording for \(Self.format(interval))")
    }

    /// "04:12", "1:02:09".
    static func format(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    // MARK: idle

    @ViewBuilder
    private var idle: some View {
        // No "Ready": ready is the calm default, and a blocked engine is
        // explained once, by the record control below.
        HStack(alignment: .center, spacing: 7) {
            LogoMark(size: 16, tiled: false)
            Text("Huske")
                .font(.ui(13, .semibold))
                .foregroundStyle(Theme.ink)
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .padding(.bottom, 10)

        PopoverRecordControl(phase: recordPhase, detail: recordDetail) {
            model.session.dismissFailure()
            model.startRecording()
        }

        let calendar = model.calendar
        if let next = calendar.nextMeeting {
            divider
            agenda(next: next, showHeader: true)
        } else if calendar.enabled, calendar.access.canRead {
            divider
            Text("No more meetings today")
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
                .padding(.horizontal, 6)
        }
    }

    /// Starting covers the launch and the first connect: the engine is busy
    /// but has not sent a snapshot yet, so the recording face cannot show.
    private var recordPhase: PopoverRecordControl.Phase {
        if let previewRecordPhase { return previewRecordPhase }
        if model.session.isBusy { return .starting }
        return model.engineReady ? .ready : .unavailable
    }

    /// What will be heard, or why nothing can be.
    private var recordDetail: String {
        switch model.engineState {
        case .ready: break
        case .missing: return "Install the recording engine to start"
        case .outdated: return "Update the engine to record"
        case .unusable: return "Huske can't run the selected engine"
        }
        if let previewSources { return previewSources }
        let includesMacAudio = model.config.string("system_audio_backend", default: "auto") != "off"
        if let report = model.devicesReport,
           let device = report.devices.first(where: { $0.index == report.resolvedIndex })?.name
        {
            return includesMacAudio ? "\(device) & Mac audio" : device
        }
        return includesMacAudio ? "Microphone & Mac audio" : "Your microphone"
    }

    // MARK: agenda (ADR 0016)

    /// While recording, an upcoming meeting takes one compact row with a small
    /// Join capsule instead of a full-width button bar.
    private func compactNextMeeting(_ next: MeetingEvent) -> some View {
        let calendar = model.calendar
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Next meeting")
                    .font(.ui(11, .semibold))
                    .foregroundStyle(Theme.ink3)
                Text(next.displayTitle)
                    .font(.ui(12.5, .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(MenuBarWords.whenLine(next, now: calendar.now))
                    .font(.figures(11.5))
                    .foregroundStyle(Theme.ink2)
            }
            Spacer(minLength: 6)
            if next.hasCallLink {
                Button("Join") {
                    model.calendar.perform(.join, on: next)
                    close()
                }
                .systemButtonStyle()
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private func agenda(next: MeetingEvent, showHeader: Bool) -> some View {
        let calendar = model.calendar
        VStack(alignment: .leading, spacing: 3) {
            if showHeader {
                Text(next.isHappening(at: calendar.now) ? "Happening now" : "Next meeting")
                    .font(.ui(11.5, .semibold))
                    .foregroundStyle(Theme.ink3)
            }
            Text(next.displayTitle)
                .font(.ui(13, .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text(MenuBarWords.whenLine(next, now: calendar.now))
                .font(.figures(12))
                .foregroundStyle(Theme.ink2)
        }
        .padding(.horizontal, 6)
        if next.hasCallLink {
            meetingButtons(next)
                .padding(.top, 10)
        }

        let later = calendar.laterToday.prefix(6)
        if !later.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Later today")
                    .font(.ui(11.5, .semibold))
                    .foregroundStyle(Theme.ink3)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
                ForEach(Array(later)) { meeting in
                    laterRow(meeting)
                }
            }
            .padding(.top, 12)
        }
    }

    /// Join, and Join and Record: the system's small push buttons at their
    /// own width. There is no Record here: the record control above is that
    /// button, and the engine names the recording after the meeting it
    /// overlaps.
    private func meetingButtons(_ meeting: MeetingEvent) -> some View {
        HStack(spacing: 8) {
            Button("Join") {
                model.calendar.perform(.join, on: meeting)
                close()
            }
            if model.calendar.recordingState != .recording {
                Button("Join and Record") {
                    model.calendar.perform(.joinAndRecord, on: meeting)
                    close()
                }
                .disabled(!model.engineReady)
            }
        }
        .systemButtonStyle()
        .controlSize(.small)
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private func laterRow(_ meeting: MeetingEvent) -> some View {
        if rendering {
            PopoverLaterLabel(meeting: meeting, hovering: false)
        } else {
            PopoverLaterRow(meeting: meeting) {
                laterActions(meeting)
            }
        }
    }

    @ViewBuilder
    private func laterActions(_ meeting: MeetingEvent) -> some View {
        let state = model.calendar.recordingState
        if meeting.hasCallLink {
            if state != .recording {
                Button("Join and Record") { model.calendar.perform(.joinAndRecord, on: meeting) }
            }
            Button("Join") { model.calendar.perform(.join, on: meeting) }
        }
        if state != .recording {
            Button(state == .paused ? "Resume Recording" : "Record") {
                model.calendar.perform(.record, on: meeting)
            }
            .disabled(model.binaryMissing)
        }
    }

    // MARK: footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 1) {
            PopoverMenuRow(symbol: "macwindow", title: "Open Huske") {
                close()
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            PopoverMenuRow(symbol: "folder", title: "Transcripts Folder") {
                close()
                MenuBarWords.openTranscripts(model)
            }
            PopoverMenuRow(symbol: "gearshape", title: "Settings…", shortcut: "⌘,") {
                close()
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
            PopoverMenuRow(symbol: "power", title: "Quit Huske", shortcut: "⌘Q", muted: true) {
                NSApp.terminate(nil)
            }
        }
    }

    private func close() {
        window?.close()
    }

    // MARK: last line

    /// The newest line of the newest transcript, and the meeting it names,
    /// read off the main actor. Nothing when there is none yet, it cannot be
    /// read, or it belongs to an earlier session.
    private func loadLast(from path: String?, sessionId: String?) async {
        guard let path, !rendering else {
            lastLine = nil
            return
        }
        let current = sessionId ?? ""
        let read = await Task.detached(priority: .utility) { () -> (line: String?, title: String?) in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8),
                  let document = TranscriptParser.parse(text)
            else { return (nil, nil) }
            // As Now does: a chunk from another session says nothing about this one.
            if !document.meta.sessionId.isEmpty, !current.isEmpty, document.meta.sessionId != current {
                return (nil, nil)
            }
            let last = document.runs.last { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return (last?.text.trimmingCharacters(in: .whitespacesAndNewlines), document.meta.meetingTitle)
        }.value
        guard !Task.isCancelled else { return }
        lastLine = read.line
        // A later chunk without the meeting keeps the name an earlier one
        // gave; `title(_:)` drops it once another session is recording.
        if let title = read.title, let sessionId { meetingTitle = (sessionId, title) }
    }
}

/// Finds the window this view lives in, so the popover can close itself
/// after an action that takes the user elsewhere (a MenuBarExtra window
/// has no dismiss of its own).
private struct MenuBarWindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if window !== nsView.window {
            DispatchQueue.main.async { window = nsView.window }
        }
    }
}

// MARK: - popover controls

/// A control inside the popover's glass: a fill, never glass of its own and
/// never a shadow. `signal` is Stop: the same capsule with a light wash of
/// the recording red, and its words in that red.
struct PopoverFillButtonStyle: ButtonStyle {
    enum Kind { case neutral, signal }

    var kind: Kind = .neutral

    func makeBody(configuration: Configuration) -> some View {
        FillBody(configuration: configuration, kind: kind)
    }

    private struct FillBody: View {
        let configuration: Configuration
        let kind: Kind

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        private var pressed: Bool { configuration.isPressed }

        var body: some View {
            configuration.label
                .font(.ui(13, .medium))
                .foregroundStyle(kind == .signal ? Theme.signal : Theme.ink)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .glassFill(fill, in: Capsule())
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.42)
                .pointingCursor(hovering: $hovering)
                .motion(Theme.easeFast, value: hovering)
                .motion(Theme.easeFast, value: pressed)
        }

        /// Deepens under the pointer and the press; never a rim.
        private var fill: Color {
            let dark = colorScheme == .dark
            switch kind {
            case .neutral:
                if pressed { return Color.primary.opacity(dark ? 0.17 : 0.13) }
                if hovering { return Color.primary.opacity(dark ? 0.13 : 0.10) }
                return Color.primary.opacity(dark ? 0.10 : 0.075)
            case .signal:
                if pressed { return Theme.signal.opacity(dark ? 0.30 : 0.24) }
                if hovering { return Theme.signal.opacity(dark ? 0.22 : 0.18) }
                return Theme.signal.opacity(dark ? 0.17 : 0.13)
            }
        }
    }
}

// MARK: - the record control

/// The idle popover's one primary control. The shutter is the iPhone
/// recorder's (a hairline ring cradling a flat signal-red disc), nested
/// concentric at the leading end of a borderless capsule well: the capsule's
/// radius is the shutter's plus its inset. Pressed, and while the engine
/// starts, the disc closes into Stop's rounded square, the morph the iPhone
/// shutter makes. The red is the only colour in the idle popover.
struct PopoverRecordControl: View {
    enum Phase: Equatable { case ready, starting, unavailable }

    let phase: Phase
    /// What will be heard ("MacBook Pro Microphone & Mac audio"), or why
    /// nothing can be.
    let detail: String
    let action: () -> Void

    @State private var hovering = false

    private var title: String { phase == .starting ? "Starting…" : "Start Recording" }

    var body: some View {
        Button(action: action) {
            // The style draws the face; this label only names the action.
            Text(title)
        }
        .buttonStyle(FaceStyle(
            phase: phase, title: title, detail: detail, hovering: hovering && phase == .ready))
        .pointingCursor(hovering: $hovering)
        // Outside the cursor modifier, so it reads the disabled state: no
        // hand while the engine starts or can't.
        .disabled(phase != .ready)
        .motion(Theme.easeFast, value: hovering)
        .motion(Theme.morph, value: phase)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
    }

    private var help: String {
        switch phase {
        case .ready: return "Start recording (⌘R)"
        case .starting: return "Huske is starting the recording engine"
        case .unavailable: return detail
        }
    }

    private struct FaceStyle: ButtonStyle {
        let phase: Phase
        let title: String
        let detail: String
        let hovering: Bool

        func makeBody(configuration: Configuration) -> some View {
            Face(
                phase: phase, title: title, detail: detail,
                hovering: hovering, pressed: configuration.isPressed)
        }
    }

    private struct Face: View {
        let phase: Phase
        let title: String
        let detail: String
        let hovering: Bool
        let pressed: Bool

        @Environment(\.colorScheme) private var colorScheme

        /// Shutter diameter and its inset in the capsule: 34 + 2 × 8 = 50 pt
        /// tall, so the capsule's 25 pt radius is concentric with the ring.
        private static let shutter: CGFloat = 34
        private static let inset: CGFloat = 8

        private var look: RecordShutter.Look {
            switch phase {
            case .starting: return .closed
            case .unavailable: return .unlit
            case .ready: return pressed ? .pressed : .open
            }
        }

        var body: some View {
            HStack(spacing: 11) {
                RecordShutter(
                    look: look, size: Self.shutter, lifted: hovering, spinning: phase == .starting)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.ui(13, .semibold))
                            .foregroundStyle(phase == .unavailable ? Theme.ink2 : Theme.ink)
                            .contentTransition(.opacity)
                        Spacer(minLength: 8)
                        if phase == .ready {
                            // Plain, as the footer's ⌘, and ⌘Q: no keycap.
                            Text("⌘R")
                                .font(.figures(11.5))
                                .foregroundStyle(Theme.ink3)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(detail)
                        .font(.ui(11.5))
                        .foregroundStyle(phase == .unavailable ? Theme.warn : Theme.ink2)
                        .lineLimit(1)
                        // A long device name gives way in the middle, so
                        // "& Mac audio" (what else is heard) stays.
                        .truncationMode(.middle)
                }
            }
            .padding(.leading, Self.inset)
            .padding(.trailing, 16)
            .padding(.vertical, Self.inset)
            .glassFill(well, in: Capsule())
            .contentShape(Capsule())
            .motion(Theme.easeFast, value: pressed)
        }

        /// A borderless well on the popover's glass; it deepens under the
        /// pointer and the press, never with a rim.
        private var well: Color {
            let dark = colorScheme == .dark
            if pressed { return Color.primary.opacity(dark ? 0.13 : 0.085) }
            if hovering { return Color.primary.opacity(dark ? 0.10 : 0.06) }
            return Color.primary.opacity(dark ? 0.065 : 0.035)
        }
    }
}

/// The record shutter, as on the iPhone at menu-bar scale: a hairline ring
/// around a flat signal-red disc. No gloss, no glow and no inner dot: the
/// colour is the signal. `closed` is Stop's rounded square; `unlit` is the
/// shutter with no engine behind it.
struct RecordShutter: View {
    enum Look: Equatable { case open, pressed, closed, unlit }

    var look: Look
    var size: CGFloat = 34
    /// Under the pointer: the ring catches more light.
    var lifted = false
    /// The ring turns while the engine starts.
    var spinning = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.screenRendering) private var rendering

    var body: some View {
        let ring = max(1.5, (size * 0.052 * 4).rounded() / 4)
        let gap = (size * 0.08 * 4).rounded() / 4
        let open = size - 2 * (ring + gap)
        let side: CGFloat
        let corner: CGFloat
        switch look {
        case .open, .unlit:
            side = open
            corner = open / 2
        case .pressed:
            side = open * 0.86
            corner = side / 2
        case .closed:
            side = (open * 0.54).rounded()
            corner = (side * 0.28).rounded()
        }
        return ZStack {
            Circle()
                .strokeBorder(ringColor, lineWidth: ring)
            if spinning {
                TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || rendering)) { context in
                    let turn = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1.2) / 1.2
                    Circle()
                        .trim(from: 0, to: 0.24)
                        .stroke(Theme.ink2, style: StrokeStyle(lineWidth: ring, lineCap: .round))
                        .padding(ring / 2)
                        .rotationEffect(.degrees(turn * 360 - 90))
                }
                .transition(.opacity)
            }
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(look == .unlit ? Theme.ink3.opacity(0.5) : Theme.signal)
                .frame(width: side, height: side)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var ringColor: Color {
        let dark = colorScheme == .dark
        if look == .unlit { return Color.primary.opacity(dark ? 0.14 : 0.10) }
        if look == .closed { return Color.primary.opacity(dark ? 0.16 : 0.11) }
        return Color.primary.opacity(lifted ? (dark ? 0.36 : 0.26) : (dark ? 0.24 : 0.16))
    }
}

/// A native-feeling popover footer row: full-width concentric highlight,
/// aligned monochrome symbol, crisp title and optional keyboard hint.
private struct PopoverMenuRow: View {
    let symbol: String
    let title: String
    var shortcut: String? = nil
    var muted: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(hovering ? Theme.ink : (muted ? Theme.ink3 : Theme.ink2))
                    .frame(width: 16)
                Text(title)
                    .font(.ui(12.5))
                    .foregroundStyle(muted && !hovering ? Theme.ink2 : Theme.ink)
                Spacer(minLength: 8)
                if let shortcut {
                    Text(shortcut)
                        .font(.figures(11))
                        .foregroundStyle(Theme.ink3)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .glassFill(
                hovering ? Color.primary.opacity(isDark ? 0.10 : 0.07) : Color.clear,
                in: Concentric.rect(minimum: Theme.radiusMD))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
    }
}

private struct PopoverLaterLabel: View {
    let meeting: MeetingEvent
    let hovering: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Text(meeting.start.formatted(date: .omitted, time: .shortened))
                .font(.figures(12))
                .foregroundStyle(Theme.ink3)
                .frame(width: 42, alignment: .leading)
            Text(meeting.displayTitle)
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "ellipsis")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.ink3)
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .glassFill(
            hovering ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06) : Color.clear,
            in: Concentric.rect(minimum: Theme.radiusMD))
        .contentShape(Rectangle())
    }
}

private struct PopoverLaterRow<MenuItems: View>: View {
    let meeting: MeetingEvent
    @ViewBuilder var menuItems: MenuItems
    @State private var hovering = false

    var body: some View {
        Menu {
            menuItems
        } label: {
            PopoverLaterLabel(meeting: meeting, hovering: hovering)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .pointingCursor(hovering: $hovering)
        .motion(Theme.easeFast, value: hovering)
    }
}
