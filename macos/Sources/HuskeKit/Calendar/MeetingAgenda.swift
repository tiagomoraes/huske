// Which calendar events are meetings worth showing, reminding about, and
// naming in transcripts — pure functions over MeetingEvent values.
//
// The rules follow Yogurt's (ADR 0015): an all-day event is not a meeting, a
// meeting you declined is not yours, and an event needs another person or a
// call link to be a conversation (a solo "Focus time" block is neither).

import Foundation

/// The person's calendar choices in Huske.
public struct CalendarPreferences: Equatable, Sendable {
    /// Calendars the person unticked in Huske's settings.
    public var hiddenCalendarIDs: Set<String>
    /// Show and remind only about meetings that have a call link.
    public var onlyWithCallLink: Bool

    public init(hiddenCalendarIDs: Set<String> = [], onlyWithCallLink: Bool = false) {
        self.hiddenCalendarIDs = hiddenCalendarIDs
        self.onlyWithCallLink = onlyWithCallLink
    }
}

public enum MeetingAgenda {
    /// One copy of a meeting that sits on several calendars. Copies share the
    /// server's identifier and times; a copy on a hidden calendar does not
    /// count, and if any visible copy was declined the meeting was.
    public static func deduplicated(
        _ events: [MeetingEvent], hiddenCalendarIDs: Set<String> = []
    ) -> [MeetingEvent] {
        var order: [String] = []
        var groups: [String: [MeetingEvent]] = [:]
        for event in events {
            let key: String
            if let external = event.externalID, !external.isEmpty {
                key = "x|\(external)|\(event.start.timeIntervalSince1970)|\(event.end.timeIntervalSince1970)"
            } else {
                key = "i|\(event.id)"
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(event)
        }
        return order.compactMap { key in
            let copies = groups[key] ?? []
            let visible = copies.filter { !hiddenCalendarIDs.contains($0.calendarID) }
            guard var first = visible.first else { return nil }
            if visible.contains(where: \.declined) { first.declined = true }
            return first
        }
    }

    /// Could this event be a conversation? Not all-day, not declined, a real
    /// time range, and another attendee or a call link.
    public static func isMeeting(_ event: MeetingEvent) -> Bool {
        guard !event.isAllDay, !event.declined, event.end > event.start else { return false }
        return !event.attendees.isEmpty || event.hasCallLink
    }

    /// The meetings to show and remind about, earliest first.
    public static func meetings(
        _ events: [MeetingEvent], preferences: CalendarPreferences
    ) -> [MeetingEvent] {
        deduplicated(events, hiddenCalendarIDs: preferences.hiddenCalendarIDs)
            .filter { isMeeting($0) && (!preferences.onlyWithCallLink || $0.hasCallLink) }
            .sorted(by: earlierFirst)
    }

    /// The meetings that may name a transcript (the engine snapshot): like
    /// `meetings`, but "only with a call link" is a display choice — an
    /// in-person meeting recorded on the iPhone still deserves its name.
    public static func snapshotMeetings(
        _ events: [MeetingEvent], hiddenCalendarIDs: Set<String>
    ) -> [MeetingEvent] {
        deduplicated(events, hiddenCalendarIDs: hiddenCalendarIDs)
            .filter(isMeeting)
            .sorted(by: earlierFirst)
    }

    /// The meeting happening now, else the next one to start, within
    /// `horizon`.
    public static func next(
        in meetings: [MeetingEvent], now: Date, horizon: TimeInterval = 7 * 86_400
    ) -> MeetingEvent? {
        meetings
            .filter { $0.end > now && $0.start < now.addingTimeInterval(horizon) }
            .sorted(by: earlierFirst)
            .first
    }

    /// The meetings that have not ended yet and start before the end of
    /// `now`'s day, earliest first.
    public static func restOfDay(
        in meetings: [MeetingEvent], now: Date, calendar: Calendar = .current
    ) -> [MeetingEvent] {
        guard let endOfDay = calendar.date(
            byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        else { return [] }
        return meetings
            .filter { $0.end > now && $0.start < endOfDay }
            .sorted(by: earlierFirst)
    }

    /// "now", "in 4 min", "in 1 h 5 min" — the start of a meeting relative to
    /// `now`, for the menu.
    public static func relative(start: Date, end: Date, now: Date) -> String {
        if start <= now { return now < end ? "now" : "ended" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }

    /// The compact form for the menu bar: "now", "4m", "1h 5m".
    public static func compactCountdown(start: Date, end: Date, now: Date) -> String {
        if start <= now { return now < end ? "now" : "" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "\(minutes)m" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(rest)m"
    }

    static func earlierFirst(_ a: MeetingEvent, _ b: MeetingEvent) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end < b.end }
        return a.id < b.id
    }
}
