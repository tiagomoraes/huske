// Plans the "your meeting starts soon" notifications (ADR 0016). Pure: the app
// hands it the meetings, the time and whether Huske is recording, and gets
// back the exact set of reminders that should be pending. MeetingNotifier
// makes the notification center match that set.
//
// Rules (after Yogurt's pre-call reminder):
// - fire `leadMinutes` before the start, or at the start (lead 0, the
//   default); a meeting found after that moment (added late, Mac just woke,
//   Huske just launched) fires at once, up to `startedGrace` after its start —
//   `ReminderLedger` makes sure each reminder shows only once;
// - meetings starting within one lead window (at least a minute) of each
//   other share a single reminder ("Weekly sync + 1 more");
// - the copy and the buttons say what Huske will actually do, because the
//   engine often records all day: "Huske is recording" vs. "Huske isn't
//   recording";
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

/// Notification categories: which buttons a reminder shows, first to last.
///
/// macOS (checked on 27.2, banners and Persistent alike) shows no buttons until
/// the pointer is over a notification. Then one action appears as a named
/// button, while two or more fold into a single "Options" menu, listed in this
/// order; the expanded notification (its chevron) lists them as full-width
/// buttons, also in this order. There is no way to mark one as the primary.
/// So "Join and record" always comes first, and a plain click on a reminder
/// with a call link joins it (never records). A reminder for a meeting Huske
/// is already recording offers only Join, as a direct button.
public enum ReminderCategory: String, Sendable, CaseIterable {
    /// A call link, Huske not recording: Join and record, Record only, Join only.
    case linkIdle = "huske.meeting.link.idle"
    /// A call link, Huske recording: Join.
    case linkRecording = "huske.meeting.link.recording"
    /// No link, Huske not recording: Record.
    case noLinkIdle = "huske.meeting.nolink.idle"
    /// No link, Huske recording: nothing to offer but the reminder itself.
    case noLinkRecording = "huske.meeting.nolink.recording"

    public var actions: [ReminderAction] {
        switch self {
        case .linkIdle: return [.joinAndRecord, .record, .join]
        case .linkRecording: return [.join]
        case .noLinkIdle: return [.record]
        case .noLinkRecording: return []
        }
    }

    /// The button title. "Only" sets Record and Join apart from "Join and
    /// record" when they sit in the same menu; alone, the plain verb reads
    /// better.
    public func title(of action: ReminderAction) -> String {
        let alongside = actions.count > 1
        switch action {
        case .joinAndRecord: return "Join and record"
        case .record: return alongside ? "Record only" : "Record"
        case .join: return alongside ? "Join only" : "Join"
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

/// Which reminders Huske handed to Notification Center, and when each shows,
/// so that a reminder shows once. Without it, a reminder clicked or closed
/// (and so gone from Notification Center) whose meeting is still planned —
/// before its start, or within `startedGrace` after — would show again at the
/// next re-plan, and a re-plan follows right after "Join and record" starts a
/// recording. Codable: the app keeps it across launches, so relaunching Huske
/// doesn't repeat a reminder either.
public struct ReminderLedger: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// When the reminder shows (or showed).
        public var showsAt: Date
        public var eventStart: Date
    }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    /// Its moment has come: it was shown, or is being shown now.
    public func hasShown(_ id: String, now: Date) -> Bool {
        guard let entry = entries[id] else { return false }
        return entry.showsAt <= now
    }

    /// The planned reminders to hand to Notification Center now (adding or
    /// replacing a pending one), and the ledger updated to match. A reminder
    /// whose moment has passed is shown at once, once; one already shown or in
    /// Notification Center is left alone. Entries for reminders no longer
    /// planned are dropped while still pending, and kept after showing until
    /// their meeting is `keepAfterStart` old.
    public mutating func reconcile(plan: [PlannedReminder], delivered: Set<String>, now: Date)
        -> [PlannedReminder]
    {
        var schedule: [PlannedReminder] = []
        for reminder in plan {
            if hasShown(reminder.id, now: now) { continue }
            if delivered.contains(reminder.id) {
                entries[reminder.id] = Entry(showsAt: now, eventStart: reminder.eventStart)
                continue
            }
            entries[reminder.id] = Entry(
                showsAt: max(reminder.fireDate, now), eventStart: reminder.eventStart)
            schedule.append(reminder)
        }
        let planned = Set(plan.map(\.id))
        entries = entries.filter { id, entry in
            if entry.showsAt > now { return planned.contains(id) }
            return now.timeIntervalSince(entry.eventStart) <= MeetingReminderPlanner.keepAfterStart
        }
        return schedule
    }

    public mutating func removeAll() {
        entries = [:]
    }
}

public enum MeetingReminderPlanner {
    /// How long after the start a reminder stays in Notification Center.
    public static let keepAfterStart: TimeInterval = 10 * 60
    /// A meeting found this long after its start (Mac woke, Huske launched)
    /// still gets its reminder, at once.
    public static let startedGrace: TimeInterval = 5 * 60
    /// Reminders are planned this far ahead; re-planning moves the window.
    public static let horizon: TimeInterval = 24 * 3_600
    /// Minutes before the start; 0 is "at the start".
    public static let leadChoices = [0, 1, 2, 3, 5, 10]
    public static let defaultLead = 0

    /// The lead to use given what is stored. A stored choice is kept; nothing
    /// stored (never changed, or from before "at the start" existed — the old
    /// default of 3 was never written) gets the default.
    public static func lead(stored: Int?) -> Int {
        guard let stored, leadChoices.contains(stored) else { return defaultLead }
        return stored
    }

    /// The When menu's words for a lead.
    public static func leadLabel(_ minutes: Int) -> String {
        switch minutes {
        case ...0: return "At the start"
        case 1: return "1 minute before"
        default: return "\(minutes) minutes before"
        }
    }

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
            .filter {
                $0.start > now.addingTimeInterval(-startedGrace)
                    && $0.start.addingTimeInterval(-lead) <= now.addingTimeInterval(horizon)
            }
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
            // Said as of when it shows: before the start, at it, or after
            // (found late).
            let when: String
            if first.start <= now {
                when = "Started at \(time(first.start))"
            } else if lead == 0 {
                when = "Starting now"
            } else {
                when = "Starts at \(time(first.start))"
            }
            return PlannedReminder(
                id: identifier(eventID: first.id, start: first.start),
                eventID: first.id,
                eventStart: first.start,
                eventEnd: first.end,
                fireDate: first.start.addingTimeInterval(-lead),
                title: title,
                body: "\(when) · \(status)",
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
