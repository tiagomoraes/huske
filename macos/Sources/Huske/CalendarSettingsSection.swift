import HuskeKit
import SwiftUI
import UserNotifications

/// Settings → Calendar (ADR 0016): connect the Mac's calendars, choose which
/// count, meeting reminders, the menu bar countdown, and whether transcripts
/// name their meeting.
struct CalendarSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var notifications: UNAuthorizationStatus?
    @State private var alertStyle: UNAlertStyle?
    @State private var connecting = false

    var body: some View {
        let calendar = model.calendar
        Section("Calendar") {
            if !calendar.supported {
                caption("Available when running the packaged Huske.app.")
            } else if calendar.enabled && calendar.access.canRead {
                connected
            } else {
                connect
            }
        }
        .task { await recheck() }
        // Back from System Settings: pick up what changed there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await recheck() }
        }
        if calendar.enabled && calendar.access.canRead {
            Section("Meetings") { meetingOptions }
            Section("Transcripts") { transcriptOptions }
        }
    }

    private func recheck() async {
        let calendar = model.calendar
        calendar.recheckAccess()
        await calendar.notifier.refreshAuthorization()
        notifications = calendar.notifier.authorization
        alertStyle = calendar.notifier.alertStyle
    }

    // MARK: connect

    @ViewBuilder
    private var connect: some View {
        let calendar = model.calendar
        switch calendar.access {
        case .denied, .restricted, .writeOnly:
            Text("Huske can't read your calendars.")
                .font(.system(size: 12))
            caption(
                "Turn on full access for Huske in System Settings → Privacy & Security → "
                    + "Calendars, then come back.")
            HStack(spacing: 8) {
                Button("Open Privacy Settings") { calendar.openPrivacySettings() }
                Button("Check Again") {
                    calendar.recheckAccess()
                    if calendar.access.canRead { Task { await calendar.connect() } }
                }
            }
            .controlSize(.small)
        default:
            HStack(spacing: 8) {
                Button("Connect Calendar") {
                    connecting = true
                    Task {
                        await calendar.connect()
                        await recheck()
                        connecting = false
                    }
                }
                .disabled(connecting)
                if connecting { ProgressView().controlSize(.small) }
            }
            caption(
                "Huske reads the calendars already on this Mac — iCloud, Google, Exchange, "
                    + "anything in System Settings → Internet Accounts. There is nothing to sign "
                    + "in to. It shows your next meeting in the menu bar, reminds you to record, "
                    + "and names meetings in transcripts.")
        }
    }

    // MARK: connected

    @ViewBuilder
    private var connected: some View {
        @Bindable var calendar = model.calendar
        LabeledContent("Calendars") {
            Button("Disconnect") { calendar.disconnect() }
                .controlSize(.small)
        }
        if calendar.calendars.isEmpty {
            caption("No calendars on this Mac yet.")
        } else {
            ForEach(groupedSources, id: \.self) { source in
                VStack(alignment: .leading, spacing: 4) {
                    if !source.isEmpty {
                        Text(source)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.fgMuted)
                    }
                    ForEach(calendar.calendars.filter { $0.source == source }) { info in
                        Toggle(isOn: shownBinding(info.id)) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: info.colorHex) ?? Theme.fgFaint)
                                    .frame(width: 8, height: 8)
                                Text(info.title)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
        }
        // There is no separate ICS link setting: a calendar subscribed in
        // Calendar is an EventKit calendar like any other.
        caption(
            "Missing one? Add its account in Internet Accounts, or subscribe to its "
                + "calendar link in Calendar → File → New Calendar Subscription.")
        Button("Open Internet Accounts") { calendar.openInternetAccounts() }
            .controlSize(.small)
        Toggle("Only meetings with a call link", isOn: $calendar.onlyWithCallLink)
        if let error = calendar.snapshotError {
            Text("Couldn't save the meetings for transcripts: \(error)")
                .font(.system(size: 11))
                .foregroundStyle(Theme.err)
        }
    }

    private var groupedSources: [String] {
        var seen: [String] = []
        for info in model.calendar.calendars where !seen.contains(info.source) {
            seen.append(info.source)
        }
        return seen
    }

    private func shownBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !model.calendar.hiddenCalendarIDs.contains(id) },
            set: { shown in
                if shown {
                    model.calendar.hiddenCalendarIDs.remove(id)
                } else {
                    model.calendar.hiddenCalendarIDs.insert(id)
                }
            })
    }

    // MARK: meetings

    @ViewBuilder
    private var meetingOptions: some View {
        @Bindable var calendar = model.calendar
        Toggle("Remind me before meetings", isOn: $calendar.remindersEnabled)
        if calendar.remindersEnabled {
            Picker("When", selection: $calendar.reminderLeadMinutes) {
                ForEach(MeetingReminderPlanner.leadChoices, id: \.self) { minutes in
                    Text(minutes == 1 ? "1 minute before" : "\(minutes) minutes before").tag(minutes)
                }
            }
            caption(
                "Click a reminder to join the call. Only its Join and record button starts "
                    + "recording.")
            if notifications == .denied {
                Text("Notifications are off for Huske.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.err)
                Button("Open Notification Settings") { MeetingNotifier.openSettings() }
                    .controlSize(.small)
            } else if alertStyle == .banner {
                // Banners vanish after a few seconds — easy to miss a meeting.
                caption(
                    "Reminders leave the screen after a few seconds. To keep them until you "
                        + "answer, set Huske's alert style to Persistent (Alerts on macOS 14).")
                Button("Open Notification Settings") { MeetingNotifier.openSettings() }
                    .controlSize(.small)
            }
        }
        Toggle("Show the next meeting in the menu bar", isOn: $calendar.menuBarCountdown)
        caption("From 15 minutes before it starts, next to the Huske mark.")
    }

    // MARK: transcripts

    @ViewBuilder
    private var transcriptOptions: some View {
        if model.calendar.engineNamesMeetings {
            Picker("Name meetings in transcripts", selection: metadataBinding) {
                Text("Off").tag("off")
                Text("Meeting name").tag("title")
                Text("Name and attendees").tag("attendees")
            }
            caption(
                "Added to each transcript's frontmatter, so search finds a meeting by its name"
                    + (metadataBinding.wrappedValue == "attendees" ? " or who was in it" : "")
                    + ". It syncs with your transcripts. E-mail addresses and call links are "
                    + "never written.")
        } else {
            caption("Naming meetings in transcripts needs a newer engine. Update huske to turn it on.")
        }
    }

    private var metadataBinding: Binding<String> {
        Binding(
            get: { model.config.string("calendar_metadata", default: "title") },
            set: { model.config.set("calendar_metadata", to: .string($0)) })
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Theme.fgMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension Color {
    init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7,
              let value = Int(hex.dropFirst(), radix: 16)
        else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}
