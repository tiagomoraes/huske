---
status: accepted
date: 2026-12-11
---

# Calendar: EventKit in Huske.app, meetings in transcript frontmatter

## Context

Huske records conversations, but a transcript knows nothing about the meeting
it came from. To find "what did we decide in the weekly sync" you have to know
the date and time. People also forget to start (or resume) recording when a
call begins.

Meeting apps solve both problems with the calendar. We studied
[Yogurt](https://github.com/frigadehq/yogurt), which is MIT-licensed and
Electron-based:

- **On a Mac it reads EventKit** through a small Swift helper, so it sees every
  account the Mac already has (iCloud, Google, Exchange, CalDAV through
  Internet Accounts). There is no OAuth: "You do not sign into a calendar
  account."
- **Windows and Linux paste a private ICS link.** It is re-fetched every
  5 minutes and the URL is sealed in the keychain.
- **A reminder 3 minutes before a meeting** offers "Join and record". It only
  appears for events that are not declined, are not solo, have an `https` call
  link and have another attendee. Overlapping meetings get one reminder. The
  reminder closes 10 minutes after the start. Clicking it re-reads the event
  before acting on it.
- **The menu bar** shows the next meeting and offers Join / Record.
- **Event ids survive edits.** A recurring occurrence is identified by
  `eventIdentifier` plus `occurrenceDate`, which does not change when the
  occurrence is moved. `calendarItemExternalIdentifier` deduplicates the same
  meeting when it sits on two calendars. `EKEventStoreChanged` is debounced by
  one second.

Huske differs from Yogurt in two ways:

1. **The engine often runs all day.** It starts at login, and speech gating
   means silence is not recorded. "Start recording" is frequently already
   true, so a reminder must say what will actually happen.
2. **Transcripts are the product.** They sync to Git and are searched through
   the MCP service. Naming the meeting in each transcript matters more than
   the reminder.

## Decision

1. **Source: EventKit, read by Huske.app.**
   - The macOS privacy permission (TCC) belongs to the app bundle. The app
     therefore owns the `EKEventStore`, the permission prompt
     (`requestFullAccessToEvents`, macOS 14+) and the change notifications.
   - The engine never touches EventKit. A Homebrew CLI or a `uv` tool could
     not get the permission anyway.
   - The bundle declares `NSCalendarsFullAccessUsageDescription` and
     `NSCalendarsUsageDescription`. `Huske.entitlements` gains
     `com.apple.security.personal-information.calendars`, which the hardened
     runtime requires.
   - Calendar code lives in `HuskeKit/Calendar/`. The logic is pure (link
     extraction, eligibility, deduplication, reminder planning, the snapshot
     encoding) and is tested without EventKit. `EventKitCalendarSource` is a
     thin adapter.
2. **No OAuth providers.**
   - Google's `calendar.readonly` is a sensitive scope. Shipping it means
     Google's app verification (a privacy policy, a demo video, weeks of
     review), or an "unverified app" screen with a 100-user cap.
   - Google's device flow, the one Huske already uses for GitHub, does not
     cover Calendar scopes, so it would be a loopback redirect with PKCE.
   - Microsoft 365 would be a second flow, through Graph.
   - All of this goes against Huske's local-first stance. We revisit it only
     if people cannot add their work account to the Mac's Calendar.
   - A private ICS link needs nothing from Huske. Subscribed in Calendar
     (File → New Calendar Subscription), it becomes an EventKit calendar like
     any other, and Settings → Calendar says so.
3. **The menu bar agenda.** `MenuBarContent` shows the next meeting, its
   countdown, and the rest of today's meetings:
   - "Join" opens the call link.
   - "Join and record" / "Record" make sure the engine records: start it if
     it is idle, resume it if it is paused.
   - A countdown next to the glyph ("in 4m · Weekly") is opt-in. It is off by
     default, in keeping with the quiet-instrument design.
4. **Reminders are user notifications** (`UNUserNotificationCenter`), not a
   custom floating panel.
   - They are scheduled ahead with time-interval triggers, so the system
     delivers them on time even when the app is idle or App-Napped.
   - Each reminder has a deterministic identifier, so re-planning replaces it
     instead of duplicating it. The app re-plans on calendar changes, settings
     changes, recording-state changes, wake from sleep, and every 5 minutes.
   - The default lead time is 3 minutes (at the start since the 2026-12-21
     amendment). The rules are Yogurt's:
     - not declined, not all-day, not cancelled;
     - has another attendee or a call link;
     - one reminder per collision ("Weekly sync + 1 more");
     - an event found inside its lead window fires at once, but only once;
     - delivered reminders are cleared 10 minutes after the start.
   - The copy depends on recording state: "Huske is recording" vs. "Join and
     record".
   - **Only a button that says "record" starts a recording.** A plain click on
     the notification opens the call link, or Huske if there is no link.
   - **One button at most.** macOS folds two or more actions into a menu that
     appears only on hover, which would bury "Join and record". "Join" needs
     no button, since a plain click already joins. (Replaced by three choices
     in the 2026-12-21 amendment.)
   - Before acting, the app re-reads the event. If it has moved or been
     cancelled, the app does nothing.
   - Banners vanish after a few seconds, which is why Yogurt uses a floating
     panel. When Huske's notifications are banners, Settings suggests the
     Persistent alert style instead: same effect, the user's choice, no second
     notification system. A panel comes back only if that proves too easy to
     miss.
5. **Meetings in transcript frontmatter (engine).**
   - The app writes a **calendar snapshot**: events from the past 7 days to
     the next 2 days, titles and attendee names only. It never contains
     e-mails, call links, notes or locations.
   - The file is written atomically with mode `0600` to
     `calendar_snapshot_path` (default `~/huske/calendar/events.json`). The
     app writes it only when the engine's config reports that key, which
     means the engine knows how to read it.
   - When the worker writes a transcript, live or imported, it matches the
     chunk's time window against the snapshot and adds additive keys:
     `meeting_title`, `meeting_id`, `meeting_start`, `meeting_end`, and
     `meeting_attendees` in the `attendees` mode.
   - The new config key `calendar_metadata` takes `off`, `title` (the default)
     or `attendees`. With no snapshot nothing is added, so connecting a
     calendar in the app is the opt-in.
   - Contract: `specs/003-calendar/contracts/calendar-snapshot.md` and
     `transcript-format.md`.
   - The MCP service folds the meeting title and attendees into each passage
     title, which is FTS-indexed, so "the meeting with Ana" is searchable.

## Amendment (2026-12-21) — a reminder at the start, with three choices

People asked for a notification when a meeting starts and Huske isn't
recording, offering to join and record, only record, or only join, with Join
and record as the obvious choice; and, when Huske is already recording, only
to join.

**When.** The When menu gains **At the start** (lead 0), now the first choice
and the default. A stored choice is kept. The old default of 3 minutes was
never written to the defaults, so people who never changed it move to the
start, while anyone who chose a lead keeps it. A meeting found up to 5 minutes
after its start, because the Mac woke or Huske launched, still gets its
reminder, at once. The copy says when, as of the moment it shows: "Starts at
14:30", "Starting now" or "Started at 14:30", then what Huske is doing.

**What macOS does with several actions.** We tested this on macOS 27.2 with a
throwaway app, in both alert styles:

- Banners (Temporary) and alerts (Persistent) look the same. Neither shows a
  button until the pointer is over the notification.
- With one action, hovering shows it as a named button. With two or more,
  hovering shows a single **Options** button whose menu lists the actions in
  the category's order.
- Expanding the notification (its chevron) lists every action as a
  full-width button, again in that order.
- Action icons are not drawn anywhere, and there is no API to mark an action
  as the primary one. `.destructive` only colours it red, which is wrong here.

**Decision.** The one-button rule traded the choice for one fewer click. People
asked for the choice, so a reminder with a call link, while Huske is not
recording (or is paused), offers **Join and record**, **Record only** and
**Join only**, in that order. That makes Join and record the first item in the
Options menu and the top button of the expanded notification. "Only" tells the
two single acts apart from Join and record when they share a menu; on its own a
button keeps the plain verb. So the other cases are unchanged:

- a link while recording offers **Join**, as a direct button;
- no link while idle offers **Record**;
- no link while recording offers nothing.

A plain click on the reminder still joins the call (or opens Huske), and
**only an action that says record starts a recording**.

**Recording state when it fires.** A reminder is scheduled ahead, so its
buttons were chosen when it was planned. The app now re-plans the moment
recording starts, stops, pauses or resumes, by observing the session, instead
of on the next 30-second tick. A pending reminder is replaced and fires with
the right buttons. One already shown keeps its buttons, and that is harmless:
Join and record while Huske records just joins.

**Showing once.** A ledger of which reminders were handed to Notification
Center, and when each shows, is now kept across launches. A reminder shows
once, even after it is clicked or closed (which takes it out of Notification
Center) while its meeting is still planned. Before, clicking Join and record a
few minutes ahead started a recording, and the re-plan that followed showed the
reminder again.

## Consequences

- **Data stays local.** Calendar data never leaves the Mac except as the
  frontmatter keys above, which sync with the transcripts. That is why the
  default is `title`, attendee names need the explicit `attendees` mode, and
  e-mails are never written anywhere.
- **No protocol change.** The control socket is unchanged. The snapshot is a
  file contract between the app and the engine, versioned by `"version": 1`.
- **Older engines.** An engine that predates this change has no
  `calendar_snapshot_path` key, so the app writes no snapshot. Reminders and
  the agenda still work.
- **Freshness.** It is whatever the Mac's Calendar has. Google accounts
  refresh every 5–15 minutes, and iCloud and Exchange push changes. A meeting
  created a minute before it starts may miss its reminder. That is
  acceptable.
- **Dev builds.** `swift run` has no bundle. EventKit and notifications are
  disabled there, the same way the login item is, and the Calendar settings
  say so.

## Considered and rejected

- **The engine reads EventKit through pyobjc.** The privacy permission would
  belong to whichever Python runs the engine (Homebrew, `uv`, a venv), not to
  Huske.app. That is a confusing permission prompt and breaks on every
  upgrade.
- **The app pushes the current meeting over the control socket.** A chunk's
  time window is only known when the chunk closes, and imports and crash
  recovery run without a live app connection. A snapshot file serves all
  three.
- **Notifications fired only by in-app timers.** That gives richer timing,
  but App Nap can delay timers in a menu-bar-only app, and reminders would
  stop whenever Huske is not running. Pre-scheduled requests avoid both.
- **Copying Yogurt's armed auto-start** (record when the call app takes the
  mic). Huske's engine already gates on speech, so starting it at the click
  is enough. Mic-based arming can come with the speaker-names work, which
  needs the same call-app detection.
- **Starting and stopping by the calendar alone.** Starting when a slot begins,
  with no click, would record people nobody asked, and would override a
  deliberate pause. Stopping when it ends would cut meetings that overrun. The
  engine already records only speech, so starting and stopping stay deliberate
  acts.
- **Reminders on the iPhone.** Local notifications do not dedupe across
  devices, so every meeting would ring twice. In-person meetings already get a
  "Record" reminder on the Mac. Revisit when the iPhone can tell the Mac is
  not around.
- **Attendees as speaker names.** The body labels sources (`mic`, `system`),
  not people, and naming speakers is the job of the call-window work on
  `feature/detect-speakers` (its own ADR). `meeting_attendees` is there for it
  to use. Guessing "the one other attendee is `system`" in a 1:1 would write
  wrong names into synced transcripts whenever anything else plays.
