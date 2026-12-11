// Value types for the calendar (ADR 0015). EventKit is read in
// EventKitCalendarSource; everything downstream — the agenda, reminders, the
// engine snapshot — works on these plain values so it can be tested without a
// calendar database.

import Foundation

/// Someone invited to a meeting, other than the person using this Mac.
public struct MeetingAttendee: Equatable, Hashable, Sendable {
    public var name: String?
    public var email: String?

    public init(name: String?, email: String?) {
        self.name = name
        self.email = email
    }

    /// A name to show or to write to the engine snapshot — never a full
    /// e-mail address: an unnamed attendee falls back to the address's local
    /// part ("ana.souza").
    public var displayName: String? {
        if let name = Self.clean(name), !name.contains("@") { return name }
        if let email = Self.clean(email), let at = email.firstIndex(of: "@") {
            let local = String(email[..<at])
            return local.isEmpty ? nil : local
        }
        if let name = Self.clean(name), let at = name.firstIndex(of: "@") {
            let local = String(name[..<at])
            return local.isEmpty ? nil : local
        }
        return nil
    }

    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.isEmpty ? nil : flat
    }
}

/// One calendar on this Mac (an iCloud, Google or Exchange calendar…).
public struct CalendarInfo: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// The account it belongs to ("iCloud", "Google", "you@company.com").
    public var source: String
    /// `#RRGGBB`, when the calendar has a color.
    public var colorHex: String?

    public init(id: String, title: String, source: String, colorHex: String? = nil) {
        self.id = id
        self.title = title
        self.source = source
        self.colorHex = colorHex
    }
}

/// Whether Huske may read the calendars.
public enum CalendarAccess: Equatable, Sendable {
    /// Never asked: "Connect" shows the system prompt.
    case notDetermined
    case granted
    /// Turned off in System Settings → Privacy & Security → Calendars.
    case denied
    /// A device policy forbids it.
    case restricted
    /// Only "add events" was allowed — not enough to read them.
    case writeOnly
    /// This build can't use the calendar at all (a `swift run` binary has no
    /// bundle, so no usage description and no privacy permission).
    case unavailable

    public var canRead: Bool { self == .granted }
}

/// One occurrence of a meeting.
public struct MeetingEvent: Equatable, Hashable, Sendable, Identifiable {
    /// Stable across edits: the event's identifier, plus the occurrence date
    /// for a repeating event (which does not change when one occurrence is
    /// moved).
    public var id: String
    /// The server's identifier, the same on every calendar the meeting sits
    /// on — used to show a meeting once when two calendars carry it.
    public var externalID: String?
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    /// An `https` video-call link found in the event (see MeetingLink).
    public var joinURL: URL?
    /// Everyone invited except the person using this Mac.
    public var attendees: [MeetingAttendee]
    /// The person using this Mac declined it.
    public var declined: Bool
    public var calendarID: String

    public init(
        id: String,
        externalID: String? = nil,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        joinURL: URL? = nil,
        attendees: [MeetingAttendee] = [],
        declined: Bool = false,
        calendarID: String = ""
    ) {
        self.id = id
        self.externalID = externalID
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.joinURL = joinURL
        self.attendees = attendees
        self.declined = declined
        self.calendarID = calendarID
    }

    public var hasCallLink: Bool { joinURL != nil }

    /// The title with its whitespace and control characters flattened, or
    /// "Meeting" for an untitled event.
    public var displayTitle: String {
        let flat = title.unicodeScalars
            .map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }
            .joined()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return flat.isEmpty ? "Meeting" : flat
    }

    public func isHappening(at now: Date) -> Bool { start <= now && now < end }
}
