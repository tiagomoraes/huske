# Contract: Calendar snapshot

**Status**: v1
**Writer**: Huske.app (`HuskeKit/Calendar/CalendarSnapshot.swift`)
**Reader**: the engine's transcription worker (`huske/meetings.py`)
**Decision**: [ADR 0016](../../../docs/adr/0016-calendar-via-eventkit.md)

The snapshot is how the engine learns which meeting a transcript belongs to,
without ever touching EventKit itself. The app writes it. The engine only
reads it.

## Location

The location is the engine config key `calendar_snapshot_path` (default
`~/huske/calendar/events.json`). The app reads that key from
`huske config show --json`, and writes the snapshot **only when the key is
present**. An engine that predates this contract never sees calendar data on
disk.

## Writing rules

- Write atomically: write a sibling temp file, then `rename` it into place.
- Set file mode `0600` and directory mode `0700`.
- Rewrite after every calendar change, every settings change that affects the
  set of events, and at least once an hour (the window moves).
- Remove the file when the person disconnects the calendar or turns calendar
  access off.

## Shape

UTF-8 JSON:

```json
{
  "version": 1,
  "generated_at": "2026-12-11T13:58:02Z",
  "window_start": "2026-12-04T00:00:00Z",
  "window_end": "2026-12-13T23:59:59Z",
  "events": [
    {
      "id": "8F2C…:2026-12-11T14:00:00Z",
      "title": "Weekly sync",
      "start": "2026-12-11T14:00:00Z",
      "end": "2026-12-11T14:45:00Z",
      "attendees": ["Ana Souza", "Bruno Lima"],
      "has_call_link": true
    }
  ]
}
```

| Key | Type | Notes |
|---|---|---|
| `version` | int | `1`. A reader ignores a snapshot whose version it does not know. |
| `generated_at` | ISO 8601 UTC | When the app wrote the file. Informational only. |
| `window_start`, `window_end` | ISO 8601 UTC | The range the app read. The past 7 days to the next 2 days. |
| `events[].id` | string | A stable occurrence id: `eventIdentifier` + `:` + the occurrence date. It does not change when an occurrence is moved. |
| `events[].title` | string | Can be empty. The reader skips events with an empty title. |
| `events[].start`, `end` | ISO 8601 UTC | `end` must be later than `start`. Otherwise the event is skipped. |
| `events[].attendees` | list[string] | Display names only, excluding the person using this Mac. A name falls back to the e-mail's local part, never the full address. At most 50. |
| `events[].has_call_link` | bool | Whether the event carries a recognized video-call link. The link itself is never written. |

### Which events are written

The snapshot contains only events that could plausibly be a conversation:

- not all-day;
- not cancelled;
- not declined by the person using this Mac;
- not on a calendar the person hid in Huske;
- at least one other attendee, **or** a call link.

### What is never written

E-mail addresses, call links, notes, locations, organizer details, calendar
names, and response states other than the declined filter above.

## Reading rules (engine)

A reader:

- is tolerant: an unreadable, missing, malformed or unknown-version snapshot
  means "no meeting". It is never an error that affects the transcript;
- ignores unknown keys;
- re-reads the file for every transcript it writes, so the latest snapshot
  wins. The file is small, a few hundred events at most.

### Matching a transcript to a meeting

Given a transcript window `[s, e]`:

1. Widen each event `[es, ee]` to `[es − 5 min, ee + 10 min]`. People join
   early and meetings run over.
2. A candidate is an event whose widened window overlaps `[s, e]` by at least
   `min(120 s, 50% of (e − s))`. A zero-length window uses `s` alone and must
   fall inside the widened window.
3. Choose, in this order:
   - the largest overlap with the **unwidened** event window;
   - an event with a call link;
   - the most attendees;
   - the earliest start;
   - the smallest `id`.

### Frontmatter it produces

These depend on `calendar_metadata` (default `title`). See
`specs/001-huske-recorder/contracts/transcript-format.md`.

| Mode | Keys |
|---|---|
| `off` | none |
| `title` | `meeting_title`, `meeting_id`, `meeting_start`, `meeting_end` |
| `attendees` | the above plus `meeting_attendees` (a YAML list of names) |

`meeting_start` and `meeting_end` are written as local ISO 8601 with an offset
and second precision, like `start_time`.
