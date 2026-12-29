import Foundation
import XCTest

@testable import HuskeKit

// The calendar's pure logic (ADR 0016): call links, which events are
// meetings, the reminder plan, and the snapshot the engine reads.

private let t0 = Date(timeIntervalSince1970: 1_765_461_600) // 2025-12-11 14:00:00 UTC

private func minutes(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

private func meeting(
    _ id: String,
    at start: Double = 0,
    length: Double = 30,
    link: String? = "https://zoom.us/j/1",
    attendees: [String] = ["Ana Souza"],
    externalID: String? = nil,
    declined: Bool = false,
    allDay: Bool = false,
    calendar: String = "work",
    title: String? = nil
) -> MeetingEvent {
    MeetingEvent(
        id: id, externalID: externalID, title: title ?? id,
        start: minutes(start), end: minutes(start + length), isAllDay: allDay,
        joinURL: link.flatMap(URL.init(string:)),
        attendees: attendees.map { MeetingAttendee(name: $0, email: nil) },
        declined: declined, calendarID: calendar)
}

final class MeetingLinkTests: XCTestCase {
    func testFindsKnownCallHostsIncludingSubdomains() {
        XCTAssertEqual(
            MeetingLink.find(in: "Join: https://acme.zoom.us/j/123?pwd=x")?.absoluteString,
            "https://acme.zoom.us/j/123?pwd=x")
        XCTAssertEqual(
            MeetingLink.find(in: "Join with Google Meet: https://meet.google.com/abc-defg-hij.")?.absoluteString,
            "https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(
            MeetingLink.find(in: "<https://teams.microsoft.com/l/meetup-join/19%3a>")?.absoluteString,
            "https://teams.microsoft.com/l/meetup-join/19%3a")
        XCTAssertNotNil(MeetingLink.find(in: "https://meet.jit.si/huske-weekly"))
        XCTAssertNotNil(MeetingLink.find(in: "https://app.slack.com/huddle/T1/C2"))
    }

    func testIgnoresOtherLinksAndPlainHTTP() {
        XCTAssertNil(MeetingLink.find(in: "Agenda: https://docs.google.com/document/d/1"))
        XCTAssertNil(MeetingLink.find(in: "http://zoom.us/j/1"))
        XCTAssertNil(MeetingLink.find(in: "https://app.slack.com/client/T1/C2"))
        XCTAssertNil(MeetingLink.find(in: "https://notzoom.us/j/1"))
        XCTAssertNil(MeetingLink.find(in: nil))
        XCTAssertNil(MeetingLink.find(in: ""))
    }

    func testTheFirstCallLinkWinsAcrossFields() {
        let url = MeetingLink.find(inAny: [
            nil,
            "Room 4 — https://docs.google.com/x",
            "Notes https://meet.google.com/aaa-bbbb-ccc and https://zoom.us/j/2",
        ])
        XCTAssertEqual(url?.host, "meet.google.com")
        XCTAssertEqual(
            MeetingLink.find(inAny: ["https://zoom.us/j/9", "https://meet.google.com/x"])?.host, "zoom.us")
    }
}

final class MeetingAgendaTests: XCTestCase {
    func testAttendeeDisplayNameNeverExposesAnAddress() {
        XCTAssertEqual(MeetingAttendee(name: "  Ana   Souza ", email: "ana@x.com").displayName, "Ana Souza")
        XCTAssertEqual(MeetingAttendee(name: nil, email: "bruno.lima@x.com").displayName, "bruno.lima")
        XCTAssertEqual(MeetingAttendee(name: "carla@x.com", email: nil).displayName, "carla")
        XCTAssertNil(MeetingAttendee(name: "", email: nil).displayName)
    }

    func testDisplayTitleFlattensWhitespaceAndNamesUntitledEvents() {
        XCTAssertEqual(meeting("a", title: " Weekly\n\tsync ").displayTitle, "Weekly sync")
        XCTAssertEqual(meeting("a", title: "  ").displayTitle, "Meeting")
    }

    func testWhatCountsAsAMeeting() {
        XCTAssertTrue(MeetingAgenda.isMeeting(meeting("call")))
        XCTAssertTrue(MeetingAgenda.isMeeting(meeting("in-person", link: nil)))
        XCTAssertTrue(MeetingAgenda.isMeeting(meeting("webinar", attendees: [])))
        XCTAssertFalse(MeetingAgenda.isMeeting(meeting("focus", link: nil, attendees: [])))
        XCTAssertFalse(MeetingAgenda.isMeeting(meeting("declined", declined: true)))
        XCTAssertFalse(MeetingAgenda.isMeeting(meeting("holiday", allDay: true)))
        XCTAssertFalse(MeetingAgenda.isMeeting(meeting("broken", length: 0)))
    }

    func testCopiesOnTwoCalendarsShowOnce() {
        let personal = meeting("a", externalID: "X1", calendar: "personal")
        let work = meeting("b", externalID: "X1", calendar: "work")
        let moved = meeting("c", at: 60, externalID: "X1", calendar: "work") // another occurrence
        let shown = MeetingAgenda.deduplicated([personal, work, moved])
        XCTAssertEqual(shown.map(\.id), ["a", "c"])
        // A hidden calendar's copy doesn't count: the visible one stands.
        XCTAssertEqual(
            MeetingAgenda.deduplicated([personal, work], hiddenCalendarIDs: ["personal"]).map(\.id), ["b"])
        // Declined on any visible copy means declined.
        let declinedCopy = meeting("d", externalID: "X1", declined: true, calendar: "shared")
        XCTAssertEqual(MeetingAgenda.deduplicated([personal, declinedCopy]).first?.declined, true)
    }

    func testMeetingsHonourPreferences() {
        let events = [
            meeting("late", at: 60),
            meeting("early", at: 0),
            meeting("no-link", at: 30, link: nil),
            meeting("hidden", at: 10, calendar: "family"),
            meeting("focus", at: 20, link: nil, attendees: []),
        ]
        XCTAssertEqual(
            MeetingAgenda.meetings(events, preferences: .init(hiddenCalendarIDs: ["family"])).map(\.id),
            ["early", "no-link", "late"])
        XCTAssertEqual(
            MeetingAgenda.meetings(
                events, preferences: .init(hiddenCalendarIDs: ["family"], onlyWithCallLink: true)
            ).map(\.id),
            ["early", "late"])
        // The snapshot keeps in-person meetings even with "only with a call link".
        XCTAssertEqual(
            MeetingAgenda.snapshotMeetings(events, hiddenCalendarIDs: ["family"]).map(\.id),
            ["early", "no-link", "late"])
    }

    func testNextPrefersTheMeetingHappeningNow() {
        let list = [meeting("now", at: -10), meeting("soon", at: 5), meeting("done", at: -60)]
        XCTAssertEqual(MeetingAgenda.next(in: list, now: t0)?.id, "now")
        XCTAssertEqual(MeetingAgenda.next(in: list, now: minutes(25))?.id, "soon")
        XCTAssertNil(MeetingAgenda.next(in: [meeting("far", at: 3000)], now: t0, horizon: 3600))
    }

    func testRestOfDayStopsAtMidnight() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let list = [meeting("past", at: -120), meeting("now", at: -5), meeting("tonight", at: 9 * 60),
                    meeting("tomorrow", at: 11 * 60)]
        XCTAssertEqual(MeetingAgenda.restOfDay(in: list, now: t0, calendar: utc).map(\.id), ["now", "tonight"])
    }

    func testRelativeTimes() {
        XCTAssertEqual(MeetingAgenda.relative(start: minutes(4), end: minutes(30), now: t0), "in 4 min")
        XCTAssertEqual(MeetingAgenda.relative(start: minutes(3.2), end: minutes(30), now: t0), "in 4 min")
        XCTAssertEqual(MeetingAgenda.relative(start: minutes(65), end: minutes(90), now: t0), "in 1 h 5 min")
        XCTAssertEqual(MeetingAgenda.relative(start: minutes(120), end: minutes(150), now: t0), "in 2 h")
        XCTAssertEqual(MeetingAgenda.relative(start: minutes(-1), end: minutes(30), now: t0), "now")
        XCTAssertEqual(MeetingAgenda.compactCountdown(start: minutes(4), end: minutes(30), now: t0), "4m")
        XCTAssertEqual(MeetingAgenda.compactCountdown(start: minutes(65), end: minutes(90), now: t0), "1h 5m")
        XCTAssertEqual(MeetingAgenda.compactCountdown(start: minutes(-1), end: minutes(30), now: t0), "now")
    }
}

final class MeetingReminderPlannerTests: XCTestCase {
    private func plan(
        _ meetings: [MeetingEvent], now: Date = t0, lead: Int = 3, recording: RecordingState = .idle
    ) -> [PlannedReminder] {
        MeetingReminderPlanner.plan(
            meetings: meetings, now: now, leadMinutes: lead, recording: recording,
            time: { _ in "14:30" })
    }

    func testFiresLeadMinutesBeforeTheStart() {
        let reminders = plan([meeting("weekly", at: 30)])
        XCTAssertEqual(reminders.count, 1)
        XCTAssertEqual(reminders[0].fireDate, minutes(27))
        XCTAssertEqual(reminders[0].title, "weekly")
        XCTAssertEqual(reminders[0].body, "Starts at 14:30 · Huske isn't recording")
        XCTAssertEqual(reminders[0].category, .linkIdle)
        XCTAssertEqual(reminders[0].joinURL?.host, "zoom.us")
    }

    func testIdsAreStableAcrossReplansAndDifferPerOccurrence() {
        let a = plan([meeting("weekly", at: 30)])[0].id
        let b = plan([meeting("weekly", at: 30)], now: minutes(10), lead: 5, recording: .recording)[0].id
        let moved = plan([meeting("weekly", at: 45)])[0].id
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, moved)
        XCTAssertTrue(a.hasPrefix(PlannedReminder.idPrefix))
    }

    func testAMeetingFoundInsideItsLeadWindowFiresNow() {
        let reminders = plan([meeting("soon", at: 1)])
        XCTAssertEqual(reminders.count, 1)
        XCTAssertLessThanOrEqual(reminders[0].fireDate, t0)
    }

    func testLongStartedEndedAndFarMeetingsAreNotPlanned() {
        XCTAssertTrue(plan([meeting("started", at: -6), meeting("ended", at: -90)]).isEmpty)
        XCTAssertTrue(plan([meeting("tomorrow-ish", at: 25 * 60)]).isEmpty)
        XCTAssertEqual(plan([meeting("within-horizon", at: 23 * 60)]).count, 1)
    }

    func testAMeetingThatJustStartedStillFiresNow() {
        // Huske launched, or the Mac woke, a minute into the meeting.
        for lead in [0, 3] {
            let reminders = plan([meeting("weekly", at: -1)], lead: lead)
            XCTAssertEqual(reminders.count, 1, "lead \(lead)")
            XCTAssertLessThanOrEqual(reminders[0].fireDate, t0)
            XCTAssertEqual(reminders[0].body, "Started at 14:30 · Huske isn't recording")
            XCTAssertEqual(reminders[0].category, .linkIdle)
        }
        // Up to five minutes in, then no more.
        XCTAssertEqual(plan([meeting("weekly", at: -4.9)], lead: 0).count, 1)
        XCTAssertTrue(plan([meeting("weekly", at: -5)], lead: 0).isEmpty)
    }

    func testAtTheStartFiresWhenTheMeetingStarts() {
        let reminders = plan([meeting("weekly", at: 30)], lead: 0)
        XCTAssertEqual(reminders.count, 1)
        XCTAssertEqual(reminders[0].fireDate, minutes(30))
        XCTAssertEqual(reminders[0].body, "Starting now · Huske isn't recording")
        // Same id whatever the lead, so changing the setting replaces it.
        XCTAssertEqual(reminders[0].id, plan([meeting("weekly", at: 30)], lead: 3)[0].id)
    }

    func testAtTheStartGroupsMeetingsStartingWithinAMinute() {
        let reminders = plan(
            [meeting("a", at: 30), meeting("b", at: 30.5), meeting("c", at: 31), meeting("d", at: 60)],
            lead: 0)
        XCTAssertEqual(reminders.map(\.title), ["a + 1 more", "c", "d"])
        XCTAssertEqual(reminders.map(\.fireDate), [minutes(30), minutes(31), minutes(60)])
    }

    func testIneligibleEventsAreNotPlanned() {
        XCTAssertTrue(plan([
            meeting("declined", at: 30, declined: true),
            meeting("holiday", at: 30, allDay: true),
            meeting("focus", at: 30, link: nil, attendees: []),
        ]).isEmpty)
    }

    func testCollisionsShareOneReminder() {
        let reminders = plan([
            meeting("b-second", at: 31),
            meeting("a-first", at: 30),
            meeting("later", at: 60),
        ])
        XCTAssertEqual(reminders.map(\.title), ["a-first + 1 more", "later"])
        XCTAssertEqual(reminders[0].eventID, "a-first")
    }

    func testCopyAndActionsFollowRecordingState() {
        let withLink = meeting("call", at: 30)
        let inPerson = meeting("room", at: 90, link: nil)
        let recording = plan([withLink, inPerson], recording: .recording)
        XCTAssertEqual(recording.map(\.category), [.linkRecording, .noLinkRecording])
        XCTAssertTrue(recording[0].body.hasSuffix("Huske is recording"))
        XCTAssertEqual(ReminderCategory.linkRecording.actions, [.join])
        XCTAssertEqual(ReminderCategory.noLinkRecording.actions, [])

        let paused = plan([withLink, inPerson], recording: .paused)
        XCTAssertEqual(paused.map(\.category), [.linkIdle, .noLinkIdle])
        XCTAssertTrue(paused[0].body.hasSuffix("Huske is paused"))

        let idle = plan([withLink, inPerson], recording: .idle)
        XCTAssertEqual(idle.map(\.category), [.linkIdle, .noLinkIdle])
        XCTAssertTrue(idle[0].body.hasSuffix("Huske isn't recording"))
    }

    func testButtonsPerLinkAndRecordingState() {
        // A call link, idle: all three, Join and Record first.
        XCTAssertEqual(ReminderCategory.linkIdle.actions, [.joinAndRecord, .record, .join])
        // Recording already: only joining is left to offer.
        XCTAssertEqual(ReminderCategory.linkRecording.actions, [.join])
        // No link: recording is the only thing to offer, and only when idle.
        XCTAssertEqual(ReminderCategory.noLinkIdle.actions, [.record])
        XCTAssertEqual(ReminderCategory.noLinkRecording.actions, [])
    }

    func testJoinAndRecordLeadsWhereverItIsOffered() {
        // macOS keeps the category's order in the Options menu and the
        // expanded notification, and has no other way to mark a primary.
        for category in ReminderCategory.allCases where category.actions.contains(.joinAndRecord) {
            XCTAssertEqual(category.actions.first, .joinAndRecord, category.rawValue)
        }
        // Recording is never the only thing a reminder with a call link offers.
        XCTAssertTrue(ReminderCategory.linkIdle.actions.contains(.join))
    }

    func testButtonTitles() {
        XCTAssertEqual(
            ReminderCategory.linkIdle.actions.map(ReminderCategory.linkIdle.title(of:)),
            ["Join and Record", "Record Only", "Join Only"])
        XCTAssertEqual(ReminderCategory.linkRecording.actions.map(ReminderCategory.linkRecording.title(of:)), ["Join"])
        XCTAssertEqual(ReminderCategory.noLinkIdle.actions.map(ReminderCategory.noLinkIdle.title(of:)), ["Record"])
    }

    func testAtTheStartIsTheDefaultAndAStoredChoiceIsKept() {
        XCTAssertEqual(MeetingReminderPlanner.leadChoices.first, 0)
        XCTAssertEqual(MeetingReminderPlanner.defaultLead, 0)
        // Never changed: nothing stored (the old default of 3 was never written).
        XCTAssertEqual(MeetingReminderPlanner.lead(stored: nil), 0)
        for stored in [0, 1, 2, 3, 5, 10] {
            XCTAssertEqual(MeetingReminderPlanner.lead(stored: stored), stored)
        }
        XCTAssertEqual(MeetingReminderPlanner.lead(stored: 7), 0)
        XCTAssertEqual(MeetingReminderPlanner.lead(stored: -1), 0)
    }

    func testLeadLabels() {
        XCTAssertEqual(
            MeetingReminderPlanner.leadChoices.map(MeetingReminderPlanner.leadLabel),
            ["At the start", "1 minute before", "2 minutes before", "3 minutes before",
             "5 minutes before", "10 minutes before"])
    }

    func testOnlyRecordingActionsRecord() {
        XCTAssertTrue(ReminderAction.joinAndRecord.records)
        XCTAssertTrue(ReminderAction.record.records)
        XCTAssertFalse(ReminderAction.join.records)
    }

    func testUserInfoRoundTrips() {
        let reminder = plan([meeting("weekly", at: 30)])[0]
        let target = ReminderTarget(userInfo: reminder.userInfo)
        XCTAssertEqual(
            target,
            ReminderTarget(
                eventID: "weekly", start: minutes(30), end: minutes(60),
                joinURL: URL(string: "https://zoom.us/j/1")))
        XCTAssertNil(ReminderTarget(userInfo: ["huskeEventID": "x"]))
    }

    func testDeliveredRemindersExpireTenMinutesAfterTheStart() {
        let delivered: [(id: String, start: Date?)] = [
            (id: "huske.meeting.a", start: minutes(-11)),
            (id: "huske.meeting.b", start: minutes(-9)),
            (id: "huske.meeting.c", start: nil),
            (id: "someone.else", start: minutes(-60)),
        ]
        XCTAssertEqual(
            MeetingReminderPlanner.expired(delivered: delivered, now: t0),
            ["huske.meeting.a", "huske.meeting.c"])
    }
}

final class ReminderLedgerTests: XCTestCase {
    private func plan(
        _ meetings: [MeetingEvent], now: Date, lead: Int = 0, recording: RecordingState = .idle
    ) -> [PlannedReminder] {
        MeetingReminderPlanner.plan(
            meetings: meetings, now: now, leadMinutes: lead, recording: recording,
            time: { _ in "14:30" })
    }

    func testAReminderScheduledAheadIsReplacedUntilItShows() {
        var ledger = ReminderLedger()
        let weekly = meeting("weekly", at: 30)
        let first = ledger.reconcile(plan: plan([weekly], now: t0), delivered: [], now: t0)
        XCTAssertEqual(first.map(\.category), [.linkIdle])
        XCTAssertFalse(ledger.hasShown(first[0].id, now: t0))
        // Recording starts before the meeting: the pending reminder is
        // replaced, so it fires with only Join.
        let replanned = ledger.reconcile(
            plan: plan([weekly], now: minutes(10), recording: .recording), delivered: [], now: minutes(10))
        XCTAssertEqual(replanned.map(\.category), [.linkRecording])
        XCTAssertEqual(replanned.map(\.fireDate), [minutes(30)])
    }

    func testAClickedReminderIsNotShownAgain() {
        // Fired at the start; "Join and Record" took it out of Notification
        // Center and started a recording, which re-plans at once.
        var ledger = ReminderLedger()
        let weekly = meeting("weekly", at: 30)
        _ = ledger.reconcile(plan: plan([weekly], now: t0), delivered: [], now: t0)
        let afterClick = ledger.reconcile(
            plan: plan([weekly], now: minutes(30.5), recording: .recording), delivered: [], now: minutes(30.5))
        XCTAssertTrue(afterClick.isEmpty)
        // Same with a lead: shown at 27, clicked, re-planned before the start.
        var early = ReminderLedger()
        _ = early.reconcile(plan: plan([weekly], now: t0, lead: 3), delivered: [], now: t0)
        XCTAssertTrue(early.reconcile(
            plan: plan([weekly], now: minutes(28), lead: 3, recording: .recording),
            delivered: [], now: minutes(28)).isEmpty)
    }

    func testAReminderFoundLateShowsOnce() {
        var ledger = ReminderLedger()
        let weekly = meeting("weekly", at: -1)
        let now = ledger.reconcile(plan: plan([weekly], now: t0), delivered: [], now: t0)
        XCTAssertEqual(now.count, 1)
        XCTAssertTrue(ledger.hasShown(now[0].id, now: t0))
        // Closed by the person; the 5-minute re-plan still lists the meeting.
        XCTAssertTrue(ledger.reconcile(plan: plan([weekly], now: minutes(2)), delivered: [], now: minutes(2)).isEmpty)
    }

    func testOneInNotificationCenterIsLeftAlone() {
        var ledger = ReminderLedger()
        let reminder = plan([meeting("weekly", at: -1)], now: t0)
        XCTAssertTrue(ledger.reconcile(plan: reminder, delivered: [reminder[0].id], now: t0).isEmpty)
        XCTAssertTrue(ledger.hasShown(reminder[0].id, now: t0))
    }

    func testRelaunchingDoesNotRepeatAReminder() throws {
        var ledger = ReminderLedger()
        let weekly = meeting("weekly", at: 30)
        _ = ledger.reconcile(plan: plan([weekly], now: t0), delivered: [], now: t0)
        let saved = try JSONEncoder().encode(ledger)
        var relaunched = try JSONDecoder().decode(ReminderLedger.self, from: saved)
        XCTAssertEqual(relaunched, ledger)
        XCTAssertTrue(relaunched.reconcile(
            plan: plan([weekly], now: minutes(31)), delivered: [], now: minutes(31)).isEmpty)
    }

    func testACancelledMeetingIsForgottenUntilItComesBack() {
        var ledger = ReminderLedger()
        let weekly = meeting("weekly", at: 30)
        _ = ledger.reconcile(plan: plan([weekly], now: t0), delivered: [], now: t0)
        _ = ledger.reconcile(plan: [], delivered: [], now: minutes(5))
        XCTAssertTrue(ledger.entries.isEmpty)
        XCTAssertEqual(ledger.reconcile(plan: plan([weekly], now: minutes(6)), delivered: [], now: minutes(6)).count, 1)
    }

    func testShownEntriesAreDroppedOnceTheirMeetingIsOld() {
        var ledger = ReminderLedger()
        _ = ledger.reconcile(plan: plan([meeting("weekly", at: -1)], now: t0), delivered: [], now: t0)
        _ = ledger.reconcile(plan: [], delivered: [], now: minutes(8))
        XCTAssertEqual(ledger.entries.count, 1)
        _ = ledger.reconcile(plan: [], delivered: [], now: minutes(10))
        XCTAssertTrue(ledger.entries.isEmpty)
    }

    func testRemoveAllForgetsEverything() {
        var ledger = ReminderLedger()
        _ = ledger.reconcile(plan: plan([meeting("weekly", at: -1)], now: t0), delivered: [], now: t0)
        ledger.removeAll()
        XCTAssertEqual(ledger, ReminderLedger())
    }
}

final class CalendarSnapshotTests: XCTestCase {
    private func decode(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testShapeMatchesTheContract() throws {
        let event = MeetingEvent(
            id: "EVT:1", externalID: "X", title: " Weekly\nsync ", start: minutes(0), end: minutes(45),
            joinURL: URL(string: "https://zoom.us/j/1?pwd=secret"),
            attendees: [
                MeetingAttendee(name: "Ana Souza", email: "ana@acme.com"),
                MeetingAttendee(name: nil, email: "bruno.lima@acme.com"),
                MeetingAttendee(name: "Ana Souza", email: "ana2@acme.com"),
            ],
            calendarID: "work")
        let data = try CalendarSnapshot.encode(
            meetings: [event], windowStart: minutes(-60), windowEnd: minutes(60), generatedAt: t0)
        let doc = try decode(data)
        XCTAssertEqual(doc["version"] as? Int, 1)
        XCTAssertEqual(doc["generated_at"] as? String, "2025-12-11T14:00:00Z")
        XCTAssertEqual(doc["window_start"] as? String, "2025-12-11T13:00:00Z")
        let events = try XCTUnwrap(doc["events"] as? [[String: Any]])
        XCTAssertEqual(events.count, 1)
        let first = events[0]
        XCTAssertEqual(first["id"] as? String, "EVT:1")
        XCTAssertEqual(first["title"] as? String, "Weekly sync")
        XCTAssertEqual(first["start"] as? String, "2025-12-11T14:00:00Z")
        XCTAssertEqual(first["end"] as? String, "2025-12-11T14:45:00Z")
        XCTAssertEqual(first["attendees"] as? [String], ["Ana Souza", "bruno.lima"])
        XCTAssertEqual(first["has_call_link"] as? Bool, true)
        XCTAssertEqual(Set(first.keys), ["id", "title", "start", "end", "attendees", "has_call_link"])

        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("@"), "no e-mail address may reach the snapshot")
        XCTAssertFalse(text.contains("zoom.us"), "no call link may reach the snapshot")
    }

    func testSkipsWhatCannotNameATranscript() throws {
        let data = try CalendarSnapshot.encode(
            meetings: [meeting("ok"), meeting("declined", declined: true), meeting("allday", allDay: true),
                       meeting("broken", length: 0)],
            windowStart: t0, windowEnd: t0, generatedAt: t0)
        let events = try XCTUnwrap(try decode(data)["events"] as? [[String: Any]])
        XCTAssertEqual(events.compactMap { $0["id"] as? String }, ["ok"])
    }

    func testWriteIsPrivateAndAtomic() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("huske-calendar-\(UUID().uuidString)")
            .appendingPathComponent("calendar")
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let url = folder.appendingPathComponent("events.json")

        try CalendarSnapshot.write(Data("{\"version\":1}".utf8), to: url)
        try CalendarSnapshot.write(Data("{\"version\":1,\"events\":[]}".utf8), to: url)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{\"version\":1,\"events\":[]}")
        let fileMode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        let folderMode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        XCTAssertEqual(fileMode, 0o600)
        XCTAssertEqual(folderMode, 0o700)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(leftovers, ["events.json"])

        CalendarSnapshot.remove(at: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        CalendarSnapshot.remove(at: url) // already gone: fine
    }

    func testWindowCoversTheLastWeekAndTheNextTwoDays() {
        let window = CalendarSnapshot.window(around: t0)
        XCTAssertEqual(window.start, t0.addingTimeInterval(-7 * 86_400))
        XCTAssertEqual(window.end, t0.addingTimeInterval(2 * 86_400))
    }
}

@MainActor
final class StaticCalendarSourceTests: XCTestCase {
    func testAccessGatesEverything() async {
        let source = StaticCalendarSource(
            access: .notDetermined, calendars: [CalendarInfo(id: "w", title: "Work", source: "Google")],
            meetings: [meeting("weekly")])
        XCTAssertTrue(source.calendars().isEmpty)
        XCTAssertTrue(source.events(from: minutes(-60), to: minutes(60)).isEmpty)
        let access = await source.requestAccess()
        XCTAssertEqual(access, .granted)
        XCTAssertEqual(source.calendars().map(\.id), ["w"])
        XCTAssertEqual(source.events(from: minutes(-60), to: minutes(60)).map(\.id), ["weekly"])
        XCTAssertTrue(source.events(from: minutes(31), to: minutes(60)).isEmpty)
    }

    func testDemoDayHasAMeetingSoon() {
        let demo = StaticCalendarSource.demo(now: t0)
        let meetings = MeetingAgenda.meetings(
            demo.events(from: minutes(-600), to: minutes(600)), preferences: .init())
        XCTAssertEqual(MeetingAgenda.next(in: meetings, now: t0)?.displayTitle, "Weekly sync")
    }
}
