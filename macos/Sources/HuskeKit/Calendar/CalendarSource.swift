// Where meetings come from. The app reads the Mac's calendars through
// EventKit (ADR 0016) — every account in System Settings → Internet Accounts
// (iCloud, Google, Exchange, CalDAV), with no sign-in of Huske's own. Demo
// mode, screen renders and tests use StaticCalendarSource instead.

import EventKit
import Foundation

@MainActor
public protocol CalendarSource: AnyObject {
    var access: CalendarAccess { get }
    /// Shows the system prompt the first time; afterwards just reports.
    func requestAccess() async -> CalendarAccess
    func calendars() -> [CalendarInfo]
    /// Meetings overlapping `[from, to]`, cancelled events left out.
    func events(from: Date, to: Date) -> [MeetingEvent]
    /// Called (on the main actor) after the calendar database changes —
    /// coalesced, so a sync burst is one call.
    func setChangeHandler(_ handler: @escaping @MainActor () -> Void)
}

/// Whether this build can use the calendar. A `swift run` binary has no app
/// bundle and no usage description, and asking for access without one
/// terminates the process.
public enum CalendarSupport {
    public static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
            && Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil
    }
}

@MainActor
public final class EventKitCalendarSource: CalendarSource {
    private let store = EKEventStore()
    private var handler: (@MainActor () -> Void)?
    private var pending: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    public init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.storeChanged() }
        }
    }

    public var access: CalendarAccess {
        Self.access(for: EKEventStore.authorizationStatus(for: .event))
    }

    public func requestAccess() async -> CalendarAccess {
        guard access == .notDetermined else { return access }
        // The completion form: the async one sends the main-actor store to a
        // nonisolated method, which Swift 6 rejects with SDKs that don't mark
        // EKEventStore Sendable. `@Sendable` keeps the handler off the main
        // actor, since EventKit calls it on its own queue.
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            store.requestFullAccessToEvents { @Sendable _, _ in done.resume() }
        }
        // A store created before access was granted sees no calendars until
        // it is reset.
        store.reset()
        return access
    }

    public func calendars() -> [CalendarInfo] {
        guard access.canRead else { return [] }
        return store.calendars(for: .event)
            .map { calendar in
                CalendarInfo(
                    id: calendar.calendarIdentifier,
                    title: calendar.title,
                    source: calendar.source?.title ?? "",
                    colorHex: Self.hex(calendar.cgColor))
            }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    public func events(from: Date, to: Date) -> [MeetingEvent] {
        guard access.canRead, to > from else { return [] }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.status != .canceled }
            .map(Self.meeting(from:))
    }

    public func setChangeHandler(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    private func storeChanged() {
        // A sync arrives as a burst of notifications: answer once, a second
        // after the last one.
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.handler?()
        }
    }

    // MARK: mapping

    static func access(for status: EKAuthorizationStatus) -> CalendarAccess {
        switch status {
        case .fullAccess: return .granted
        case .writeOnly: return .writeOnly
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    static func meeting(from event: EKEvent) -> MeetingEvent {
        let own = event.eventIdentifier ?? event.calendarItemIdentifier
        // A repeating event shares one identifier across its occurrences; the
        // occurrence date tells them apart and stays put when one is moved.
        let repeats = event.hasRecurrenceRules || event.isDetached
        let id: String
        if repeats {
            let slot = event.occurrenceDate ?? event.startDate ?? Date(timeIntervalSince1970: 0)
            id = own + ":" + occurrenceFormatter.string(from: slot)
        } else {
            id = own
        }
        let people = event.attendees ?? []
        let me = people.first(where: \.isCurrentUser)
        let others = people.filter { !$0.isCurrentUser && $0.participantType != .room && $0.participantType != .resource }
        let external = event.calendarItemExternalIdentifier
        return MeetingEvent(
            id: id,
            externalID: (external?.isEmpty ?? true) ? nil : external,
            title: event.title ?? "",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            joinURL: MeetingLink.find(inAny: [event.url?.absoluteString, event.location, event.notes]),
            attendees: others.prefix(100).map { participant in
                MeetingAttendee(name: participant.name, email: email(of: participant))
            },
            declined: me?.participantStatus == .declined,
            calendarID: event.calendar?.calendarIdentifier ?? "")
    }

    private static func email(of participant: EKParticipant) -> String? {
        let url = participant.url.absoluteString
        guard url.lowercased().hasPrefix("mailto:") else { return nil }
        let address = String(url.dropFirst("mailto:".count))
        return address.removingPercentEncoding ?? address
    }

    private static let occurrenceFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    private static func hex(_ color: CGColor?) -> String? {
        guard let color,
              let rgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let parts = rgb.components, parts.count >= 3
        else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(parts[0]), byte(parts[1]), byte(parts[2]))
    }
}

/// A fixed calendar: demo mode, screen renders, tests.
@MainActor
public final class StaticCalendarSource: CalendarSource {
    public var access: CalendarAccess
    public var calendarList: [CalendarInfo]
    public var meetings: [MeetingEvent]
    private var handler: (@MainActor () -> Void)?

    public init(access: CalendarAccess = .granted, calendars: [CalendarInfo] = [], meetings: [MeetingEvent] = []) {
        self.access = access
        self.calendarList = calendars
        self.meetings = meetings
    }

    public func requestAccess() async -> CalendarAccess {
        if access == .notDetermined { access = .granted }
        return access
    }

    public func calendars() -> [CalendarInfo] { access.canRead ? calendarList : [] }

    public func events(from: Date, to: Date) -> [MeetingEvent] {
        guard access.canRead else { return [] }
        return meetings.filter { $0.end > from && $0.start < to }
    }

    public func setChangeHandler(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    /// Tests: pretend the calendar database changed.
    public func simulateChange() { handler?() }

    /// A believable day for demo mode and screen renders, relative to `now`.
    public static func demo(now: Date = Date()) -> StaticCalendarSource {
        let work = CalendarInfo(id: "demo-work", title: "Work", source: "Google", colorHex: "#C8873A")
        let home = CalendarInfo(id: "demo-home", title: "Home", source: "iCloud", colorHex: "#5B8C6A")
        func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }
        let meetings = [
            MeetingEvent(
                id: "demo-standup", title: "Product standup", start: at(-50), end: at(-35),
                joinURL: URL(string: "https://meet.google.com/abc-defg-hij"),
                attendees: [.init(name: "Ana Souza", email: nil), .init(name: "Bruno Lima", email: nil)],
                calendarID: work.id),
            MeetingEvent(
                id: "demo-weekly", title: "Weekly sync", start: at(12), end: at(57),
                joinURL: URL(string: "https://zoom.us/j/1234567890"),
                attendees: [
                    .init(name: "Ana Souza", email: nil), .init(name: "Carla Dias", email: nil),
                    .init(name: "Diego Rocha", email: nil),
                ],
                calendarID: work.id),
            MeetingEvent(
                id: "demo-interview", title: "Interview: backend engineer", start: at(120), end: at(165),
                attendees: [.init(name: "Eva Martins", email: nil)],
                calendarID: work.id),
            MeetingEvent(
                id: "demo-architect", title: "Call with the architect", start: at(240), end: at(270),
                joinURL: URL(string: "https://facetime.apple.com/join#v=1&p=demo"),
                attendees: [.init(name: "Fábio Nunes", email: nil)],
                calendarID: home.id),
        ]
        return StaticCalendarSource(access: .granted, calendars: [work, home], meetings: meetings)
    }
}
