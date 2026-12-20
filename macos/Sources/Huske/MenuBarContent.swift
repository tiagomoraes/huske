import AppKit
import HuskeKit
import SwiftUI

// MARK: - menu (the `.menu` style MenuBarExtra)

/// Quick controls in the system menu bar: mirrors the Python helper's menu,
/// plus a shortcut back into the app.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            statusLine
            if let phoneLine = MenuBarWords.phoneLine(model.phoneSync.activeRecordings) {
                Text(phoneLine)
            }
            Divider()
            agenda
            if model.session.isBusy, let snap = model.session.snapshot {
                Button(snap.paused ? "Resume recording" : "Pause recording") {
                    model.session.pauseResume()
                }
                Button(snap.screenshotsEnabled ? "Turn screenshots off" : "Turn screenshots on") {
                    model.session.toggleScreenshots()
                }
                Button(snap.distillEnabled ? "Turn transcript cleanup off" : "Turn transcript cleanup on") {
                    model.session.toggleDistill()
                }
                Divider()
                Button("Stop recording") {
                    model.session.requestStop()
                }
                .disabled(snap.stopping)
            } else {
                Button("Start recording") {
                    model.startRecording()
                }
                .disabled(model.binaryMissing)
            }
            Divider()
            Button("Open transcripts folder") {
                MenuBarWords.openTranscripts(model)
            }
            Button("Open Huske") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            Divider()
            Button("Quit Huske") {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: agenda (ADR 0016)

    /// The meeting happening now (or next), then the rest of today. Hidden
    /// until a calendar is connected.
    @ViewBuilder
    private var agenda: some View {
        let calendar = model.calendar
        if let next = calendar.nextMeeting {
            Text(MenuBarWords.nextLine(next, now: calendar.now))
            meetingActions(next)
            ForEach(calendar.laterToday.prefix(6)) { meeting in
                Menu(MenuBarWords.laterLine(meeting)) {
                    meetingActions(meeting)
                }
            }
            Divider()
        } else if calendar.enabled, calendar.access.canRead {
            Text("No more meetings today")
            Divider()
        }
    }

    @ViewBuilder
    private func meetingActions(_ meeting: MeetingEvent) -> some View {
        let recording = model.calendar.recordingState == .recording
        if meeting.hasCallLink {
            if recording {
                Button("Join") { model.calendar.perform(.join, on: meeting) }
            } else {
                Button("Join and record") { model.calendar.perform(.joinAndRecord, on: meeting) }
                Button("Join") { model.calendar.perform(.join, on: meeting) }
            }
        }
        if !recording {
            Button(model.calendar.recordingState == .paused ? "Resume recording" : "Record") {
                model.calendar.perform(.record, on: meeting)
            }
            .disabled(model.binaryMissing)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let snap = model.session.snapshot, model.session.isBusy {
            Text(
                "\(MenuBarWords.state(snap)) · chunk \(String(format: "%03d", snap.currentChunkSeq)) "
                    + "· queue \(snap.queueDepth)")
        } else {
            Text("Not recording")
        }
    }
}

/// Words and small actions both menu bar faces share.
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

/// The menu bar extra as a small glass window: the session's time, what is
/// being recorded, the last line Huske wrote down, and the controls. When
/// nothing is recording, Record and the day's meetings.
///
/// Meant for `MenuBarExtra { MenuBarPopover() } .menuBarExtraStyle(.window)`.
/// The window draws the glass; this view draws none of its own.
struct MenuBarPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.screenRendering) private var rendering

    /// Offscreen renders: stands in for the last transcribed line.
    var previewLine: String?

    @State private var lastLine: String?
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
        .animation(Theme.ease, value: session.isBusy)
        .task(id: session.snapshot?.lastSavedPath) {
            await loadLastLine(from: session.snapshot?.lastSavedPath)
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.vertical, 12)
    }

    // MARK: recording

    @ViewBuilder
    private func recording(_ snap: ControlSnapshot) -> some View {
        let state = MenuBarWords.state(snap)
        HStack(alignment: .firstTextBaseline) {
            clock(startedAt: snap.sessionStartedAt)
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(snap.paused || snap.stopping ? Theme.ink3 : Theme.signal)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(state)
                    .font(.ui(12))
                    .foregroundStyle(Theme.ink2)
            }
        }
        Text(title(snap))
            .font(.ui(13, .medium))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.top, 6)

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

        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                Button(snap.paused ? "Resume" : "Pause") { model.session.pauseResume() }
                    .buttonStyle(PopoverPillStyle())
                    .disabled(snap.stopping)
                Button("Stop") { model.session.requestStop() }
                    .buttonStyle(PopoverPillStyle(kind: .stop))
                    .disabled(snap.stopping)
            }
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

    /// The meeting being recorded, when the calendar says one is happening;
    /// otherwise when this recording began.
    private func title(_ snap: ControlSnapshot) -> String {
        if let meeting = model.calendar.nextMeeting, meeting.isHappening(at: model.calendar.now) {
            return meeting.displayTitle
        }
        if let started = snap.sessionStartedAt {
            return "Recording since \(started.formatted(date: .omitted, time: .shortened))"
        }
        return "Recording"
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

        Button("Record") { model.startRecording() }
            .buttonStyle(PopoverPillStyle(kind: .record))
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

    /// Join and record, Join, Record: the same choices the menu offers.
    @ViewBuilder
    private func meetingButtons(_ meeting: MeetingEvent) -> some View {
        let state = model.calendar.recordingState
        HStack(spacing: 8) {
            if meeting.hasCallLink {
                if state != .recording {
                    Button("Join and record") {
                        model.calendar.perform(.joinAndRecord, on: meeting)
                        close()
                    }
                    // Its own width; the shorter choices share the rest.
                    .buttonStyle(PopoverPillStyle(stretches: false))
                    .disabled(model.binaryMissing)
                }
                Button("Join") {
                    model.calendar.perform(.join, on: meeting)
                    close()
                }
                .buttonStyle(PopoverPillStyle())
            }
            if state != .recording {
                Button(state == .paused ? "Resume" : "Record") {
                    model.calendar.perform(.record, on: meeting)
                }
                .buttonStyle(PopoverPillStyle())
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
                Button("Join and record") { model.calendar.perform(.joinAndRecord, on: meeting) }
            }
            Button("Join") { model.calendar.perform(.join, on: meeting) }
        }
        if state != .recording {
            Button(state == .paused ? "Resume recording" : "Record") {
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

    /// The newest line of the newest transcript, read off the main actor.
    /// Nothing when there is none yet, or it cannot be read.
    private func loadLastLine(from path: String?) async {
        guard let path, !rendering else {
            lastLine = nil
            return
        }
        let line = await Task.detached(priority: .utility) { () -> String? in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8),
                  let document = TranscriptParser.parse(text)
            else { return nil }
            let last = document.runs.last { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return last?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        guard !Task.isCancelled else { return }
        lastLine = line
    }
}

/// The popover's buttons: soft capsules side by side, as wide as they can be.
/// Stop reads in the signal red; Record is lit with it. Red means recording.
private struct PopoverPillStyle: ButtonStyle {
    enum Kind { case plain, stop, record }
    var kind: Kind = .plain
    /// Takes all the width it is offered (shared with its neighbours).
    var stretches = true

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind, stretches: stretches)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let kind: Kind
        let stretches: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.ui(12.5, .medium))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .fixedSize(horizontal: !stretches, vertical: false)
                .frame(maxWidth: stretches ? .infinity : nil)
                .padding(.vertical, 7)
                .padding(.horizontal, stretches ? 10 : 14)
                .background {
                    ZStack {
                        Capsule().fill(fill)
                        // Hover and press deepen the wash one step each.
                        if kind != .record, hovering || configuration.isPressed {
                            Capsule().fill(Theme.selection)
                        }
                        if kind != .record, configuration.isPressed {
                            Capsule().fill(Theme.selection)
                        }
                    }
                }
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.45)
                .hoverTracking($hovering)
                .animation(Theme.easeFast, value: hovering)
        }

        private var foreground: Color {
            switch kind {
            case .plain: return Theme.ink
            case .stop: return Theme.signal
            case .record: return .white
            }
        }

        private var fill: Color {
            switch kind {
            case .record:
                return Theme.signal.opacity(configuration.isPressed ? 0.8 : (hovering ? 0.92 : 1))
            case .plain, .stop:
                return Theme.selection
            }
        }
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
