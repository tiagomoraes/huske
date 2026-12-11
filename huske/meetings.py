"""Name the meeting a transcript belongs to, from Huske.app's calendar snapshot.

Huske.app reads the Mac's calendars through EventKit and writes a small,
privacy-minimal snapshot (titles and attendee names, never e-mails or links)
to ``calendar_snapshot_path``. The transcription worker calls
:func:`meeting_frontmatter` for every transcript it writes. Whatever goes
wrong — no snapshot, a malformed one, an unknown version — the answer is
"no meeting", never an error.

Contract: ``specs/003-calendar/contracts/calendar-snapshot.md``.
Decision: ``docs/adr/0015-calendar-via-eventkit.md``.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Literal

log = logging.getLogger(__name__)

CalendarMetadata = Literal["off", "title", "attendees"]

SNAPSHOT_VERSION = 1
# People join early and meetings run over: widen each event by this much.
EARLY_GRACE = timedelta(minutes=5)
LATE_GRACE = timedelta(minutes=10)
# A transcript belongs to a meeting when they overlap by this much (or by half
# the transcript, whichever is smaller).
MIN_OVERLAP_SECONDS = 120.0
MAX_ATTENDEES = 50
# The snapshot is a few hundred events at most; refuse anything absurd.
_MAX_SNAPSHOT_BYTES = 4 * 1024 * 1024


@dataclass(frozen=True, slots=True)
class Meeting:
    id: str
    title: str
    start: datetime
    end: datetime
    attendees: tuple[str, ...] = ()
    has_call_link: bool = False


def _parse_time(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        # Python 3.11 accepts a trailing "Z" in fromisoformat.
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        # The contract says UTC; a naive value is read as UTC, not local.
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


def _parse_event(raw: Any) -> Meeting | None:
    if not isinstance(raw, dict):
        return None
    event_id = raw.get("id")
    title = raw.get("title")
    if not isinstance(event_id, str) or not event_id:
        return None
    if not isinstance(title, str) or not title.strip():
        return None
    start = _parse_time(raw.get("start"))
    end = _parse_time(raw.get("end"))
    if start is None or end is None or end <= start:
        return None
    names: list[str] = []
    attendees = raw.get("attendees")
    if isinstance(attendees, list):
        for name in attendees:
            if isinstance(name, str) and name.strip() and "@" not in name:
                names.append(" ".join(name.split()))
            if len(names) >= MAX_ATTENDEES:
                break
    return Meeting(
        id=event_id,
        title=" ".join(title.split()),
        start=start,
        end=end,
        attendees=tuple(names),
        has_call_link=raw.get("has_call_link") is True,
    )


def load_snapshot(path: Path | None) -> list[Meeting]:
    """The snapshot's meetings; ``[]`` for anything unreadable."""
    if path is None:
        return []
    try:
        if not path.is_file() or path.stat().st_size > _MAX_SNAPSHOT_BYTES:
            return []
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        log.debug("calendar snapshot unreadable (%s): %s", path, exc)
        return []
    if not isinstance(data, dict) or data.get("version") != SNAPSHOT_VERSION:
        return []
    events = data.get("events")
    if not isinstance(events, list):
        return []
    meetings = [m for m in (_parse_event(e) for e in events) if m is not None]
    return meetings


def _overlap_seconds(a_start: datetime, a_end: datetime, b_start: datetime, b_end: datetime) -> float:
    return max(0.0, (min(a_end, b_end) - max(a_start, b_start)).total_seconds())


def match_meeting(meetings: list[Meeting], start: datetime, end: datetime) -> Meeting | None:
    """The meeting a transcript window ``[start, end]`` belongs to, if any.

    Each meeting is widened by the grace periods; a candidate must overlap the
    window by ``min(120 s, half the window)``. Ties go to the larger overlap
    with the *unwidened* meeting, then a call link, then more attendees, then
    the earlier start, then the smaller id.
    """
    if start.tzinfo is None or end.tzinfo is None:
        return None
    if end < start:
        start, end = end, start
    length = (end - start).total_seconds()
    need = min(MIN_OVERLAP_SECONDS, length / 2.0)
    candidates: list[tuple[float, Meeting]] = []
    for m in meetings:
        wide_start = m.start - EARLY_GRACE
        wide_end = m.end + LATE_GRACE
        if length <= 0:
            if not (wide_start <= start <= wide_end):
                continue
        elif _overlap_seconds(start, end, wide_start, wide_end) < need:
            continue
        candidates.append((_overlap_seconds(start, end, m.start, m.end), m))
    if not candidates:
        return None
    _, best = min(
        candidates,
        key=lambda c: (
            -c[0],
            0 if c[1].has_call_link else 1,
            -len(c[1].attendees),
            c[1].start,
            c[1].id,
        ),
    )
    return best


def _local_iso(when: datetime, like: datetime) -> str:
    """``when`` in the transcript's own timezone, second precision."""
    tz = like.tzinfo
    return when.astimezone(tz).isoformat(timespec="seconds")


def meeting_frontmatter(
    snapshot_path: Path | str | None,
    mode: str,
    start: datetime,
    end: datetime,
) -> dict[str, str | list[str]]:
    """The ``meeting_*`` keys for a transcript, per ``calendar_metadata``.

    ``{}`` when the mode is ``off``, there is no snapshot, or nothing matches.
    """
    if mode not in ("title", "attendees") or not snapshot_path:
        return {}
    meeting = match_meeting(load_snapshot(Path(snapshot_path)), start, end)
    if meeting is None:
        return {}
    keys: dict[str, str | list[str]] = {
        "meeting_title": meeting.title,
        "meeting_id": meeting.id,
        "meeting_start": _local_iso(meeting.start, start),
        "meeting_end": _local_iso(meeting.end, start),
    }
    if mode == "attendees" and meeting.attendees:
        keys["meeting_attendees"] = list(meeting.attendees)
    return keys
