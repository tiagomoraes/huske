# Implementation Plan: Calendar — meeting agenda, reminders, and meeting names in transcripts

**Branch**: `feature/connect-calendar` | **Date**: 2026-12-11
**Decision**: [ADR 0016](../../docs/adr/0016-calendar-via-eventkit.md)
**Contracts**: [calendar-snapshot.md](contracts/calendar-snapshot.md),
[transcript-format.md](../001-huske-recorder/contracts/transcript-format.md)
(`meeting_*` keys)

**Status**: Phases 0–3 are implemented on this branch, with tests (Swift unit
tests, Python unit tests, and a Swift↔Python snapshot contract test in
`PythonInteropTests`). The manual Phase 0 spike on a notarized build is still
open. The "later" list is decided below.

## Summary

Huske.app reads the Mac's calendars through EventKit. That covers iCloud,
Google, Exchange and CalDAV through Internet Accounts, with no OAuth. It uses
them in three places:

1. **The menu bar agenda.** The next meeting, a countdown, and the rest of
   today's meetings, with Join / Join and record / Record.
2. **Reminders.** A user notification N minutes before an eligible meeting (3
   by default), with actions to join and record. Since the ADR's 2026-12-21
   amendment: at the start by default, with Join and record / Record only /
   Join only when idle and Join when recording.
3. **Meeting names in transcripts.** The app writes a privacy-minimal calendar
   snapshot. The engine's worker matches each transcript's time window against
   it and adds `meeting_*` frontmatter. The MCP service makes meeting titles
   and attendees searchable.

This is modelled on Yogurt's calendar and pre-call features (see the ADR for
what we took and what we left), adapted to Huske's always-on, speech-gated
engine.

## Constraints

- **Local-first.** No network and no accounts. Calendar data goes to disk only
  as the minimal snapshot (`0600`), and leaves the Mac only as the `meeting_*`
  keys, which sync with the transcripts.
- **ADR 0006.** The app does not re-implement pipeline logic. Matching
  meetings to transcripts happens in the engine, from a file contract.
- **No change to the control socket.** No `ControlProtocol.swift` mirroring is
  needed.
- **Dev builds** (`swift run`, no bundle) cannot use EventKit or notifications.
  They show why, and do nothing.
- **Demo mode and `--render-screens`** use a fixed fake calendar and never
  touch EventKit or the notification center.

## Phases

### Phase 0 — Decision and platform plumbing

- [x] ADR 0016, this plan, the snapshot contract.
- [x] `Huske.entitlements`: `com.apple.security.personal-information.calendars`.
- [x] `build-app.sh` Info.plist: `NSCalendarsFullAccessUsageDescription`,
      `NSCalendarsUsageDescription`.
- [ ] Manual spike on a notarized build, which needs a human at the Mac:
  - [ ] the permission prompt appears and the grant persists across launches;
  - [ ] a Google account in Internet Accounts shows up, and its refresh delay
        is measured;
  - [ ] the Google Meet / Zoom / Teams links are found in `url`, `location` or
        `notes`;
  - [ ] notification actions appear (banner "Options" and alert style) and
        reach the app when it is running and when it is not.

### Phase 1 — Event source and menu bar agenda (app)

`macos/Sources/HuskeKit/Calendar/`:

- `MeetingEvent.swift` holds the value types: `MeetingEvent`,
  `MeetingAttendee`, `CalendarInfo`, `CalendarAccess`.
- `MeetingLink.swift` holds `MeetingLink.find(in:)`. It finds an `https`
  video-call link: Zoom, Meet, Teams, Webex, Whereby, FaceTime, Jitsi,
  GoToMeeting, Around, Discord, Chime, Slack huddles.
- `MeetingAgenda.swift` is pure logic:
  - deduplicate copies of one meeting across calendars, by external id and
    times;
  - filter: hidden calendars, declined, all-day, "only with a call link";
  - eligibility for reminders;
  - `next(after:)` and `today(…)`.
- `CalendarSource.swift` defines the `CalendarSource` protocol.
  `EventKitCalendarSource` implements it: authorization status and request,
  calendars, events in a range, and `EKEventStoreChanged` debounced by 1 s.
  `StaticCalendarSource` is used for demo mode and tests.

`macos/Sources/Huske/`:

- `CalendarController.swift` is `@Observable @MainActor`. It holds:
  - the settings, in UserDefaults;
  - the access state, the calendars, the events in the window
    `[now − 7 d, now + 2 d]`;
  - a minute tick, only while a meeting is within the next hour;
  - reloads on store change and on wake.
- `MenuBarContent.swift` gets an agenda section (next meeting + today), with
  Join / Join and record / Record.
- `HuskeApp.swift` adds an opt-in countdown to the menu bar label.
- `AppSettingsView.swift` gets a "Calendar" section:
  - Connect, with the access status and an "Open Privacy Settings" button
    when access was denied;
  - a checkbox per calendar;
  - "Only meetings with a call link";
  - reminders on/off and the lead time;
  - the menu bar countdown;
  - "Add meetings to transcripts: Off / Meeting name / Name and attendees",
    which writes the engine's `calendar_metadata`.

### Phase 2 — Reminders (app)

- `HuskeKit/Calendar/MeetingReminders.swift` is the pure planner. Input:
  events, settings, now, whether a recording is active. Output: the reminders
  to schedule:
  - deterministic id `huske.meeting.<hash(id,start)>`;
  - fire date, title, body, category (with or without a link), userInfo;
  - the collision rule ("+ N more");
  - the immediate-fire rule for an event found inside its lead window;
  - the 10-minute cleanup of delivered reminders.
- `Huske/MeetingNotifier.swift` reconciles the plan with
  `UNUserNotificationCenter`:
  - add or replace planned reminders;
  - remove ours that are no longer planned;
  - never re-add one already delivered;
  - clear delivered ones that are older than 10 minutes past the start.
  It also registers the categories and actions, requests authorization the
  first time reminders are turned on, and is the delegate: `willPresent`
  shows the banner, `didReceive` routes to `CalendarController`.
- Actions:
  - `JOIN_RECORD` opens the link and makes sure the engine records.
  - `RECORD` makes sure the engine records.
  - The default click opens the link if there is one, else Huske. **Only a
    button that says "record" starts a recording.**
  - Every action re-reads the event first and does nothing if it was moved or
    cancelled.
- The app re-plans on calendar change, settings change, recording-state
  change, wake from sleep, and a 5-minute timer.

### Phase 3 — Meetings in transcripts (engine + app + service)

- Engine:
  - New config keys `calendar_metadata` (`off | title | attendees`, default
    `title`) and `calendar_snapshot_path` (default
    `~/huske/calendar/events.json`).
  - `huske/meetings.py` holds the tolerant snapshot loader, the matcher, and
    the frontmatter builder.
  - The jobs (`chunk_to_job`, inbox `_job`) carry the snapshot path and mode.
  - The worker merges the match into `extra_frontmatter` just before building
    the transcript. Recovered and imported recordings get it too.
  - `extra_frontmatter` accepts lists of strings (`meeting_attendees`).
- App:
  - `CalendarSnapshot.swift` is the pure encoder. The controller writes the
    snapshot atomically with mode `0600`, and only when the engine reports
    `calendar_snapshot_path`. It deletes the file on disconnect.
  - The transcript list and detail show `meeting_title`.
- Service: `services/huske_mcp` folds `meeting_title` and `meeting_attendees`
  into each passage title, which is FTS-indexed.
- Docs: `transcript-format.md`, `CONTEXT.md`, `docs/macos-app.md`, `README.md`,
  `CHANGELOG.md`.

### After Phase 3: the "later" list, decided

- **Floating reminder panel → not built.**
  - Reminders show their one button directly. macOS folds two or more into a
    hover-only menu, so "Join" was dropped; a plain click already joins.
    (Revisited in the ADR's 2026-12-21 amendment: three choices, Join and
    record first in the Options menu.)
  - When Huske's notifications are banners, Settings suggests the Persistent
    alert style and links to it.
  - Build a panel only if reminders still get missed with Persistent.
- **Auto-start / auto-stop by the calendar → rejected** (ADR 0016). A click
  starts recording, and the speech gate does the rest.
- **ICS link fallback → nothing to build.** A calendar subscribed in Calendar
  (File → New Calendar Subscription) is read through EventKit like any other.
  Settings → Calendar says so, next to an Internet Accounts button.
- **iPhone reminders → deferred.** Both devices would ring, and in-person
  meetings already get a "Record" reminder on the Mac.
- **Attendees as speaker names → `feature/detect-speakers`.** It can read
  `meeting_attendees`. A 1:1 guess here would write wrong names into synced
  transcripts.

## Testing

- **Swift (`HuskeKitTests`):**
  - `MeetingLinkTests`: hosts, `https` only, the first link wins, trailing
    punctuation;
  - `MeetingAgendaTests`: dedupe, filters, next/today;
  - `MeetingReminderPlannerTests`: lead time, immediate fire once, collision,
    copy by recording state, ids stable across re-plans, ineligible events;
  - `CalendarSnapshotTests`: shape, no e-mails or links, the filter, the
    window.
- **Python:**
  - `tests/unit/test_meetings.py`: loader tolerance, matching (grace, ties,
    no match, zero length), frontmatter per mode;
  - the worker path through `extra_frontmatter` with a list value;
  - config validation of the new keys.
- **Service:** the passage title includes the meeting, and the parser reads
  the attendee list.
- **CI baseline:** `pytest tests/unit`, the two integration tests, `ruff`,
  `mypy huske`, `swift build && swift test`, and the PythonInterop filter.
