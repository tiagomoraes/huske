import HuskeKit
import SwiftUI

/// Quick controls in the system menu bar — mirrors the Python helper's menu,
/// plus a shortcut back into the app.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            statusLine
            if let phoneLine {
                Text(phoneLine)
            }
            Divider()
            agenda
            if model.session.isBusy, let snap = model.session.snapshot {
                Button(snap.paused ? "Resume Recording" : "Pause Recording") {
                    model.session.pauseResume()
                }
                Button(snap.screenshotsEnabled ? "Disable Screenshots" : "Enable Screenshots") {
                    model.session.toggleScreenshots()
                }
                Button(
                    snap.distillEnabled ? "Turn Off Transcript Cleanup" : "Turn On Transcript Cleanup"
                ) {
                    model.session.toggleDistill()
                }
                Divider()
                Button("Stop Recording") {
                    model.session.requestStop()
                }
                .disabled(snap.stopping)
            } else {
                Button("Start Recording") {
                    model.startRecording()
                }
                .disabled(model.binaryMissing)
            }
            Divider()
            Button("Open Transcripts Folder") {
                if model.session.isBusy {
                    model.session.send(.openTranscripts)
                } else if let root = model.transcripts.root {
                    NSWorkspace.shared.open(root)
                }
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
            let now = calendar.now
            Text(nextLine(next, now: now))
            meetingActions(next)
            ForEach(calendar.laterToday.prefix(6)) { meeting in
                Menu(laterLine(meeting)) {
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
                Button("Join and Record") { model.calendar.perform(.joinAndRecord, on: meeting) }
                Button("Join") { model.calendar.perform(.join, on: meeting) }
            }
        }
        if !recording {
            Button(model.calendar.recordingState == .paused ? "Resume Recording" : "Record") {
                model.calendar.perform(.record, on: meeting)
            }
            .disabled(model.binaryMissing)
        }
    }

    private func nextLine(_ meeting: MeetingEvent, now: Date) -> String {
        let when = MeetingAgenda.relative(start: meeting.start, end: meeting.end, now: now)
        let time = meeting.start.formatted(date: .omitted, time: .shortened)
        let lead = when == "now" ? "Now" : "\(time), \(when)"
        return "\(lead) · \(meeting.displayTitle)"
    }

    private func laterLine(_ meeting: MeetingEvent) -> String {
        "\(meeting.start.formatted(date: .omitted, time: .shortened)) · \(meeting.displayTitle)"
    }

    /// "iPhone: 1 recording transcribing" while phone recordings are moving.
    private var phoneLine: String? {
        let active = model.phoneSync.activeRecordings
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
            verb = "queued"
        }
        return "iPhone: \(active.count) \(noun) \(verb)"
    }

    @ViewBuilder
    private var statusLine: some View {
        if let snap = model.session.snapshot, model.session.isBusy {
            let state =
                snap.stopping
                ? "finishing…"
                : (snap.paused ? "paused" : (snap.recording ? "recording" : "idle"))
            Text(
                "\(state) · chunk \(String(format: "%03d", snap.currentChunkSeq)) · queue \(snap.queueDepth)"
            )
        } else {
            Text("not recording")
        }
    }
}
