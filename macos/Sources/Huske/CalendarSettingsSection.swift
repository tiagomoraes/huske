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
        Section {
            if !calendar.supported {
                Text("Available in the packaged Huske.app.")
                    .foregroundStyle(Theme.ink2)
            } else if calendar.enabled && calendar.access.canRead {
                connected
            } else {
                connect
            }
        } header: {
            Text("Calendar")
        }
        .task { await recheck() }
        // Back from System Settings: pick up what changed there.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await recheck() }
        }
        // Until a calendar is connected, what it would drive stays in view
        // with its values, dimmed: connecting is the way in.
        if calendar.supported {
            let connected = calendar.enabled && calendar.access.canRead
            Section { meetingOptions } header: { Text("Meetings") }
                .disabled(!connected)
            Section { transcriptOptions } header: { Text("Transcripts") }
                .disabled(!connected)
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
            LabeledContent {
                Button("Open Privacy Settings") { calendar.openPrivacySettings() }
            } label: {
                Text("Huske can't read your calendars")
                Text("Turn on full access for Huske in System Settings → Privacy & Security → Calendars, then come back.")
            }
            HStack {
                Spacer()
                Button("Check Again") {
                    calendar.recheckAccess()
                    if calendar.access.canRead { Task { await calendar.connect() } }
                }
            }
        default:
            LabeledContent {
                HStack(spacing: 8) {
                    if connecting { ProgressView().controlSize(.small) }
                    Button("Connect") {
                        connecting = true
                        Task {
                            await calendar.connect()
                            await recheck()
                            connecting = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(connecting)
                }
            } label: {
                Text("Calendars on this Mac")
                Text(
                    "iCloud, Google, Exchange, anything in Internet Accounts, with nothing to sign "
                        + "in to. Huske shows your next meeting in the menu bar, reminds you to "
                        + "record, and names meetings in transcripts.")
            }
        }
    }

    // MARK: connected

    @ViewBuilder
    private var connected: some View {
        @Bindable var calendar = model.calendar
        LabeledContent {
            Button("Disconnect") { calendar.disconnect() }
        } label: {
            Text("Calendars")
            Text(calendar.calendars.isEmpty ? "No calendars on this Mac yet." : "The ones that count.")
        }
        ForEach(groupedSources, id: \.self) { source in
            VStack(alignment: .leading, spacing: 6) {
                if !source.isEmpty {
                    Text(source)
                        .font(.ui(11.5, .medium))
                        .foregroundStyle(Theme.ink2)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(calendar.calendars.filter { $0.source == source }) { info in
                    Toggle(isOn: shownBinding(info.id)) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(Color(hex: info.colorHex) ?? Theme.ink3)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(info.title)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .padding(.vertical, 2)
        }
        // There is no separate ICS link setting: a calendar subscribed in
        // Calendar is an EventKit calendar like any other.
        LabeledContent {
            Button("Internet Accounts…") { calendar.openInternetAccounts() }
        } label: {
            Text("Missing one?")
            Text("Add its account in Internet Accounts, or subscribe to its link in Calendar → File → New Calendar Subscription.")
        }
        Toggle("Only meetings with a call link", isOn: $calendar.onlyWithCallLink)
        if let error = calendar.snapshotError {
            SettingsNoticeRow(kind: .error, text: "Couldn't save the meetings for transcripts. \(error)")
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
        // macOS folds a reminder's buttons into its Options menu, so the
        // detail says where recording lives.
        FormToggle(
            "Remind me about meetings",
            detail: "Click a reminder to join the call. Huske records only when you choose Join "
                + "and record or Record only from its Options.",
            isOn: $calendar.remindersEnabled)
        Picker(selection: $calendar.reminderLeadMinutes) {
            ForEach(MeetingReminderPlanner.leadChoices, id: \.self) { minutes in
                Text(MeetingReminderPlanner.leadLabel(minutes)).tag(minutes)
            }
        } label: {
            SettingTitle("When")
        }
        .pickerStyle(.menu)
        .disabled(!calendar.remindersEnabled)
        // What stands between a reminder and the screen: only worth saying
        // while reminders are on.
        if calendar.remindersEnabled {
            if notifications == .denied {
                SettingsNoticeRow(
                    kind: .error,
                    text: "Notifications are off for Huske, so reminders can't show.",
                    actionTitle: "Notifications…"
                ) { MeetingNotifier.openSettings() }
            } else if alertStyle == .banner {
                // Banners vanish after a few seconds: easy to miss a meeting.
                SettingsNoticeRow(
                    kind: .info,
                    text: "Reminders leave the screen after a few seconds. To keep them until you "
                        + "answer, set Huske's alert style to Persistent (Alerts on macOS 14).",
                    actionTitle: "Notifications…"
                ) { MeetingNotifier.openSettings() }
            }
        }
        FormToggle(
            "Show the next meeting in the menu bar",
            detail: "From 15 minutes before it starts, next to the Huske mark.",
            isOn: $calendar.menuBarCountdown)
    }

    // MARK: transcripts

    @ViewBuilder
    private var transcriptOptions: some View {
        if model.calendar.engineNamesMeetings {
            Picker(selection: metadataBinding) {
                Text("Off").tag("off")
                Text("Meeting name").tag("title")
                Text("Name and attendees").tag("attendees")
            } label: {
                SettingTitle(
                    "Name meetings in transcripts",
                    explicit: model.config.isExplicit("calendar_metadata"))
                Text(
                    "Added to each transcript's frontmatter, so search finds a meeting by its name"
                        + (metadataBinding.wrappedValue == "attendees" ? " or who was in it" : "")
                        + ". It syncs with your transcripts. E-mail addresses and call links are "
                        + "never written.")
                    .dimsWhenDisabled()
            }
            .pickerStyle(.menu)
        } else {
            Text("Naming meetings in transcripts needs a newer engine. Update huske to turn it on.")
                .foregroundStyle(Theme.ink2)
                .dimsWhenDisabled()
        }
    }

    private var metadataBinding: Binding<String> {
        Binding(
            get: { model.config.string("calendar_metadata", default: "title") },
            set: { model.config.set("calendar_metadata", to: .string($0)) })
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
