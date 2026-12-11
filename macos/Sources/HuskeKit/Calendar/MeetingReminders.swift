// Plans the "your meeting starts soon" notifications (ADR 0016). Pure: the app
// hands it the meetings, the time and whether Huske is recording, and gets
// back the exact set of reminders that should be pending. MeetingNotifier
// makes the notification center match that set.
//
// Rules (after Yogurt's pre-call reminder):
// - fire `leadMinutes` before the start; a meeting found inside that window
//   (added late, Mac just woke) fires at once — the notifier makes sure that
//   happens only once;
// - meetings starting within one lead window of each other share a single
//   reminder ("Weekly sync + 1 more");
// - the copy says what Huske will actually do, because the engine often
//   records all day: "Huske is recording" vs. "Huske isn't recording";
// - a reminder is cleared 10 minutes after its meeting started.

import Foundation

/// What the engine is doing when a reminder is planned.
public enum RecordingState: Equatable, Sendable {
    case idle
    case recording
    case paused
}

/// The actions a reminder offers. The raw values are the notification
/// action identifiers.
public enum ReminderAction: String, Sendable, CaseIterable {
    /// Open the call link and make sure Huske records.
    case joinAndRecord = "huske.meeting.join-record"
    /// Open the call link only.
    case join = "huske.meeting.join"
    /// Make sure Huske records.
    case record = "huske.meeting.record"

    /// Only an action that says "record" may start a recording.
    public var records: Bool { self != .join }
}

/// Notification categories: which buttons a reminder shows.
///
/// One button at most. macOS folds two or more into a menu that only shows on
/// hover, which would hide "Join and record" behind a click. "Join" alone needs
/// no button: a plain click on a reminder with a call link already joins.
public enum ReminderCategory: String, Sendable, CaseIterable {
    /// A call link, Huske not recording: Join and record.
    case linkIdle = "huske.meeting.link.idle"
    /// A call link, Huske recording: Join.
    case linkRecording = "huske.meeting.link.recording"
    /// No link, Huske not recording: Record.
    case noLinkIdle = "huske.meeting.nolink.idle"
    /// No link, Huske recording: nothing to offer but the reminder itself.
    case noLinkRecording = "huske.meeting.nolink.recording"

    public var actions: [ReminderAction] {
        switch self {
        case .linkIdle: return [.joinAndRecord]
        case .linkRecording: return [.join]
        case .noLinkIdle: return [.record]
        case .noLinkRecording: return []
        }
    }
}

public struct PlannedReminder: Equatable, Sendable {
    public static let idPrefix = "huske.meeting."

    /// Deterministic: the same meeting at the same time always plans the same
    /// id, so re-planning replaces a reminder instead of duplicating it.
    public var id: String
    public var eventID: String
    public var eventStart: Date
    public var eventEnd: Date
    /// When to show it; at or before `now` means "show it now".
    public var fireDate: Date
    public var title: String
    public var body: String
    public var category: ReminderCategory
    public var joinURL: URL?

    // userInfo keys, read back when a reminder is clicked.
    public static let eventIDKey = "huskeEventID"
    public static let startKey = "huskeEventStart"
    public static let endKey = "huskeEventEnd"
    public static let urlKey = "huskeJoinURL"

    public var userInfo: [String: String] {
        var info = [
            Self.eventIDKey: eventID,
            Self.startKey: String(eventStart.timeIntervalSince1970),
            Self.endKey: String(eventEnd.timeIntervalSince1970),
        ]
        if let joinURL { info[Self.urlKey] = joinURL.absoluteString }
        return info
    }
}

/// What a clicked reminder refers to, read back from its userInfo.
public struct ReminderTarget: Equatable, Sendable {
    public var eventID: String
    public var start: Date
    public var end: Date
    public var joinURL: URL?

    public init(eventID: String, start: Date, end: Date, joinURL: URL?) {
        self.eventID = eventID
        self.start = start
        self.end = end
        self.joinURL = joinURL
    }

    public init?(userInfo: [AnyHashable: Any]) {
        guard let id = userInfo[PlannedReminder.eventIDKey] as? String,
              let start = (userInfo[PlannedReminder.startKey] as? String).flatMap(Double.init),
              let end = (userInfo[PlannedReminder.endKey] as? String).flatMap(Double.init)
        else { return nil }
        self.eventID = id
        self.start = Date(timeIntervalSince1970: start)
        self.end = Date(timeIntervalSince1970: end)
        self.joinURL = (userInfo[PlannedReminder.urlKey] as? String).flatMap(URL.init(string:))
    }
}

public enum MeetingReminderPlanner {
    /// How long after the start a reminder stays in Notification Center.
    public static let keepAfterStart: TimeInterval = 10 * 60
    /// Reminders are planned this far ahead; re-planning moves the window.
    public static let horizon: TimeInterval = 24 * 3_600
    public static let leadChoices = [1, 2, 3, 5, 10]
    public static let defaultLead = 3

    public static func identifier(eventID: String, start: Date) -> String {
        PlannedReminder.idPrefix + fnv1a("\(eventID)|\(Int64(start.timeIntervalSince1970))")
    }

    /// The reminders that should be pending. `meetings` are already filtered
    /// (MeetingAgenda.meetings).
    public static func plan(
        meetings: [MeetingEvent],
        now: Date,
        leadMinutes: Int,
        recording: RecordingState,
        time: (Date) -> String = defaultTime
    ) -> [PlannedReminder] {
        let lead = TimeInterval(max(0, leadMinutes) * 60)
        let upcoming = meetings
            .filter { $0.start > now && $0.start.addingTimeInterval(-lead) <= now.addingTimeInterval(horizon) }
            .filter(MeetingAgenda.isMeeting)
            .sorted(by: MeetingAgenda.earlierFirst)

        // Collisions: a meeting starting within one lead window (at least one
        // minute) of the group's first joins that group's reminder.
        let window = max(lead, 60)
        var groups: [[MeetingEvent]] = []
        for meeting in upcoming {
            if let first = groups.last?.first,
               meeting.start.timeIntervalSince(first.start) < window
            {
                groups[groups.count - 1].append(meeting)
            } else {
                groups.append([meeting])
            }
        }

        return groups.map { group in
            let first = group[0]
            let others = group.count - 1
            let title = others == 0
                ? first.displayTitle
                : "\(first.displayTitle) + \(others) more"
            let status: String
            switch recording {
            case .idle: status = "Huske isn't recording"
            case .recording: status = "Huske is recording"
            case .paused: status = "Huske is paused"
            }
            let category: ReminderCategory
            switch (first.hasCallLink, recording == .recording) {
            case (true, false): category = .linkIdle
            case (true, true): category = .linkRecording
            case (false, false): category = .noLinkIdle
            case (false, true): category = .noLinkRecording
            }
            return PlannedReminder(
                id: identifier(eventID: first.id, start: first.start),
                eventID: first.id,
                eventStart: first.start,
                eventEnd: first.end,
                fireDate: first.start.addingTimeInterval(-lead),
                title: title,
                body: "Starts at \(time(first.start)) · \(status)",
                category: category,
                joinURL: first.joinURL
            )
        }
    }

    /// Delivered reminders to clear: their meeting started more than
    /// `keepAfterStart` ago (or the time is unreadable).
    public static func expired(delivered: [(id: String, start: Date?)], now: Date) -> [String] {
        delivered.compactMap { item in
            guard item.id.hasPrefix(PlannedReminder.idPrefix) else { return nil }
            guard let start = item.start else { return item.id }
            return now.timeIntervalSince(start) > keepAfterStart ? item.id : nil
        }
    }

    public static func defaultTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// 64-bit FNV-1a, hex. Stable across launches (unlike `Hasher`).
    static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
