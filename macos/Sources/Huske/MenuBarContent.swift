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

    static let width: CGFloat = 320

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
                        .font(.ui(12.5))
                        .foregroundStyle(Theme.ink2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(phone)
            }
            divider
            footer
        }
        .padding(16)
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
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.vertical, 12)
    }

    // MARK: recording

    @ViewBuilder
    private func recording(_ snap: ControlSnapshot) -> some View {
        Text(title(snap))
            .font(.ui(13.5, .semibold))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityAddTraits(.isHeader)
        HStack(alignment: .firstTextBaseline) {
            clock(startedAt: snap.sessionStartedAt)
            Spacer()
            stateMark(snap)
        }
        .padding(.top, 2)

        if let line = previewLine ?? lastLine {
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, 12)
            Text(line)
                .font(.reading(13.5))
                .foregroundStyle(Theme.ink2)
                .lineSpacing(3)
                .lineLimit(3)
                // The newest words matter; an overlong line loses its start.
                .truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .help("The last line Huske transcribed")
        }

        HStack(spacing: 8) {
            Button {
                model.session.pauseResume()
            } label: {
                Text(snap.paused ? "Resume" : "Pause").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(snap.stopping)
            Button {
                model.session.requestStop()
            } label: {
                // Red is recording's colour: the word that ends it wears it.
                Text("Stop").foregroundStyle(Theme.signal).frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(snap.stopping)
        }
        .padding(.top, 14)

        VStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { snap.screenshotsEnabled },
                set: { _ in model.session.toggleScreenshots() })
            ) {
                Text("Screenshots").font(.ui(12.5)).foregroundStyle(Theme.ink2)
            }
            .toggleStyle(.trailingSwitch)
            Toggle(isOn: Binding(
                get: { snap.distillEnabled },
                set: { _ in model.session.toggleDistill() })
            ) {
                Text("Transcript cleanup").font(.ui(12.5)).foregroundStyle(Theme.ink2)
            }
            .toggleStyle(.trailingSwitch)
        }
        .padding(.top, 14)

        // A meeting still to come today, if one is: Join stays a click away.
        if let next = model.calendar.nextMeeting, !next.isHappening(at: model.calendar.now) {
            divider
            agenda(next: next, showHeader: true)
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

    /// The state, said once: the clock running is "recording", so that is
    /// only the red dot; paused and finishing get their word.
    @ViewBuilder
    private func stateMark(_ snap: ControlSnapshot) -> some View {
        if snap.paused || snap.stopping {
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.ink3)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(MenuBarWords.state(snap))
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
            }
        } else {
            Circle()
                .fill(Theme.signal)
                .frame(width: 8, height: 8)
                // On the digits' middle, not their baseline.
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 12 }
                .accessibilityElement()
                .accessibilityLabel("Recording")
        }
    }

    @ViewBuilder
    private func clock(startedAt: Date?) -> some View {
        if let startedAt {
            if rendering {
                clockText(Date().timeIntervalSince(startedAt))
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    clockText(context.date.timeIntervalSince(startedAt))
                }
            }
        } else {
            clockText(0)
        }
    }

    private func clockText(_ interval: TimeInterval) -> some View {
        Text(Self.format(interval))
            .font(.figures(34, .light))
            .kerning(-1)
            .foregroundStyle(Theme.ink)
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
        HStack(alignment: .center, spacing: 8) {
            LogoMark(size: 18, tiled: false)
            Text("Huske")
                .font(.ui(13, .semibold))
                .foregroundStyle(Theme.ink)
            Spacer()
            Text(model.binaryMissing ? "Needs its engine" : "Not recording")
                .font(.ui(12))
                .foregroundStyle(Theme.ink3)
        }

        Button {
            model.startRecording()
        } label: {
            Text("Record").frame(maxWidth: .infinity)
        }
        .buttonStyle(StopButtonStyle())
        .disabled(model.binaryMissing)
        .padding(.top, 14)

        let calendar = model.calendar
        if let next = calendar.nextMeeting {
            divider
            agenda(next: next, showHeader: true)
        } else if calendar.enabled, calendar.access.canRead {
            divider
            Text("No more meetings today")
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink3)
        }
    }

    // MARK: agenda (ADR 0016)

    @ViewBuilder
    private func agenda(next: MeetingEvent, showHeader: Bool) -> some View {
        let calendar = model.calendar
        VStack(alignment: .leading, spacing: 4) {
            if showHeader {
                Text(next.isHappening(at: calendar.now) ? "Happening now" : "Next meeting")
                    .font(.ui(12, .semibold))
                    .foregroundStyle(Theme.ink3)
            }
            Text(next.displayTitle)
                .font(.ui(13, .medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text(MenuBarWords.whenLine(next, now: calendar.now))
                .font(.figures(12))
                .foregroundStyle(Theme.ink2)
        }
        meetingButtons(next)
            .padding(.top, 10)

        let later = calendar.laterToday.prefix(6)
        if !later.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Later today")
                    .font(.ui(12, .semibold))
                    .foregroundStyle(Theme.ink3)
                    .padding(.bottom, 2)
                ForEach(Array(later)) { meeting in
                    laterRow(meeting)
                }
            }
            .padding(.top, 14)
        }
    }

    /// Join and Record, Join, Record: the same choices the menu offers, as
    /// plain buttons; the popover's one lit button is Record (or Stop).
    @ViewBuilder
    private func meetingButtons(_ meeting: MeetingEvent) -> some View {
        let state = model.calendar.recordingState
        HStack(spacing: 8) {
            if meeting.hasCallLink {
                if state != .recording {
                    Button {
                        model.calendar.perform(.joinAndRecord, on: meeting)
                        close()
                    } label: {
                        // Its own width; the shorter choices share the rest.
                        Text("Join and Record").lineLimit(1).fixedSize()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.binaryMissing)
                }
                Button {
                    model.calendar.perform(.join, on: meeting)
                    close()
                } label: {
                    Text("Join").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            if state != .recording {
                Button {
                    model.calendar.perform(.record, on: meeting)
                } label: {
                    Text(state == .paused ? "Resume" : "Record").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(model.binaryMissing)
            }
        }
    }

    @ViewBuilder
    private func laterRow(_ meeting: MeetingEvent) -> some View {
        let label = HStack(spacing: 10) {
            Text(meeting.start.formatted(date: .omitted, time: .shortened))
                .font(.figures(12.5))
                .foregroundStyle(Theme.ink3)
                .frame(width: 44, alignment: .leading)
            Text(meeting.displayTitle)
                .font(.ui(12.5))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        if rendering {
            label
        } else {
            Menu {
                laterActions(meeting)
            } label: {
                label
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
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
        HStack(spacing: 4) {
            Button("Open Huske") {
                close()
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            .buttonStyle(LinkButtonStyle(fontSize: 12.5, tint: Theme.ink2, hoverTint: Theme.ink))
            Spacer()
            IconButton(symbol: "folder", help: "Open transcripts folder") {
                close()
                MenuBarWords.openTranscripts(model)
            }
            IconButton(symbol: "power", help: "Quit Huske") {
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
