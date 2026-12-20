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
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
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
            .buttonStyle(SecondaryButtonStyle(size: .large))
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
            .buttonStyle(SubtleSignalButtonStyle(size: .large))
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
        HStack(alignment: .center, spacing: 7) {
            LogoMark(size: 16, tiled: false)
            Text("Huske")
                .font(.ui(13, .semibold))
                .foregroundStyle(Theme.ink)
            Spacer()
            Text(model.binaryMissing ? "Needs engine" : "Ready")
                .font(.ui(11.5))
                .foregroundStyle(model.binaryMissing ? Theme.warn : Theme.ink3)
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .padding(.bottom, 10)

        PopoverRecordTile(
            subtitle: idleSubtitle,
            disabled: model.binaryMissing
        ) {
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

    private var idleSubtitle: String {
        if model.binaryMissing { return "Install the recording engine to start" }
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
                .buttonStyle(SecondaryButtonStyle(size: .small))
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
        meetingButtons(next)
            .padding(.top, 10)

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

    /// Join and Record, Join, Record: compact frosted capsules.
    @ViewBuilder
    private func meetingButtons(_ meeting: MeetingEvent) -> some View {
        let state = model.calendar.recordingState
        HStack(spacing: 6) {
            if meeting.hasCallLink {
                if state != .recording {
                    Button {
                        model.calendar.perform(.joinAndRecord, on: meeting)
                        close()
                    } label: {
                        Text("Join and Record").lineLimit(1).fixedSize()
                    }
                    .buttonStyle(SecondaryButtonStyle(size: .small))
                    .disabled(model.binaryMissing)
                }
                Button {
                    model.calendar.perform(.join, on: meeting)
                    close()
                } label: {
                    Text("Join").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(size: .small))
            }
            if state != .recording {
                Button {
                    model.calendar.perform(.record, on: meeting)
                } label: {
                    Text(state == .paused ? "Resume" : "Record").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(size: .small))
                .disabled(model.binaryMissing)
            }
        }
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

/// The idle primary control: a calm translucent hardware-style tile where only
/// the circular record light carries signal red.
private struct PopoverRecordTile: View {
    let subtitle: String
    let disabled: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    Circle()
                        .fill(Theme.signal)
                        .overlay(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.22), Color.clear],
                                        startPoint: .top,
                                        endPoint: .bottom))
                        )
                        .shadow(color: Theme.signal.opacity(isDark ? 0.25 : 0.28), radius: 5, y: 1.5)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                }
                .frame(width: 30, height: 30)
                .scaleEffect(!reduceMotion && hovering ? 1.04 : 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Start Recording")
                        .font(.ui(13, .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(subtitle)
                        .font(.ui(11.5))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 6)

                Text("⌘R")
                    .font(.figures(11, .medium))
                    .foregroundStyle(Theme.ink3)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(isDark ? 0.08 : 0.06))
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tileFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tileBorder, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PopoverPressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .hoverTracking($hovering)
        .motion(Theme.easeFast, value: hovering)
        .help("Start recording (⌘R)")
    }

    private var tileFill: Color {
        if isDark {
            return Color.white.opacity(hovering ? 0.115 : 0.065)
        } else {
            return hovering ? Color.black.opacity(0.065) : Color.black.opacity(0.038)
        }
    }

    private var tileBorder: AnyShapeStyle {
        if isDark {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color.white.opacity(hovering ? 0.22 : 0.14), Color.white.opacity(0.04)],
                    startPoint: .top,
                    endPoint: .bottom))
        } else {
            return AnyShapeStyle(Color.black.opacity(hovering ? 0.12 : 0.08))
        }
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
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(isDark ? 0.10 : 0.07) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverTracking($hovering)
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
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
        .hoverTracking($hovering)
        .motion(Theme.easeFast, value: hovering)
    }
}

private struct PopoverPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .motion(Theme.easeFast, value: configuration.isPressed)
    }
}
