"""Tests for huske.meetings — matching transcripts to calendar meetings (ADR 0015)."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import pytest

from huske.meetings import Meeting, load_snapshot, match_meeting, meeting_frontmatter

T0 = datetime(2026, 12, 11, 14, 0, tzinfo=UTC)
BRT = timezone(timedelta(hours=-3))


def _event(**overrides: Any) -> dict[str, Any]:
    base: dict[str, Any] = {
        "id": "EVT-1:2026-12-11T14:00:00Z",
        "title": "Weekly sync",
        "start": "2026-12-11T14:00:00Z",
        "end": "2026-12-11T14:45:00Z",
        "attendees": ["Ana Souza", "Bruno Lima"],
        "has_call_link": True,
    }
    base.update(overrides)
    return base


def _write(path: Path, events: list[dict[str, Any]], **top: Any) -> Path:
    doc: dict[str, Any] = {
        "version": 1,
        "generated_at": "2026-12-11T13:58:02Z",
        "window_start": "2026-12-04T00:00:00Z",
        "window_end": "2026-12-13T23:59:59Z",
        "events": events,
    }
    doc.update(top)
    path.write_text(json.dumps(doc), encoding="utf-8")
    return path


def _meeting(mid: str, start: datetime, minutes: int, **kw: Any) -> Meeting:
    return Meeting(id=mid, title=mid, start=start, end=start + timedelta(minutes=minutes), **kw)


# --- loading ----------------------------------------------------------------


def test_load_snapshot_reads_events(tmp_path: Path) -> None:
    meetings = load_snapshot(_write(tmp_path / "events.json", [_event()]))
    assert meetings == [
        Meeting(
            id="EVT-1:2026-12-11T14:00:00Z",
            title="Weekly sync",
            start=T0,
            end=T0 + timedelta(minutes=45),
            attendees=("Ana Souza", "Bruno Lima"),
            has_call_link=True,
        )
    ]


@pytest.mark.parametrize(
    "content",
    [
        "",
        "not json",
        "[]",
        json.dumps({"version": 2, "events": [_event()]}),
        json.dumps({"version": 1, "events": "nope"}),
        json.dumps({"events": [_event()]}),
    ],
)
def test_load_snapshot_tolerates_bad_files(tmp_path: Path, content: str) -> None:
    path = tmp_path / "events.json"
    path.write_text(content, encoding="utf-8")
    assert load_snapshot(path) == []


def test_load_snapshot_missing_file_or_none(tmp_path: Path) -> None:
    assert load_snapshot(tmp_path / "absent.json") == []
    assert load_snapshot(None) == []
    assert load_snapshot(tmp_path) == []  # a directory


def test_load_snapshot_skips_invalid_events(tmp_path: Path) -> None:
    events = [
        _event(id=""),
        _event(id="no-title", title="   "),
        _event(id="bad-time", start="yesterday"),
        _event(id="backwards", start="2026-12-11T15:00:00Z", end="2026-12-11T14:00:00Z"),
        "not an object",
        _event(id="ok"),
    ]
    meetings = load_snapshot(_write(tmp_path / "events.json", events))
    assert [m.id for m in meetings] == ["ok"]


def test_load_snapshot_never_keeps_email_like_attendees(tmp_path: Path) -> None:
    event = _event(attendees=["Ana Souza", "bruno@example.com", "", 7, "  Carla   Dias "])
    (meeting,) = load_snapshot(_write(tmp_path / "events.json", [event]))
    assert meeting.attendees == ("Ana Souza", "Carla Dias")


def test_load_snapshot_ignores_unknown_keys(tmp_path: Path) -> None:
    event = _event(location="Room 4", url="https://zoom.us/j/1")
    meetings = load_snapshot(_write(tmp_path / "events.json", [event], extra="x"))
    assert len(meetings) == 1


# --- matching ---------------------------------------------------------------


def test_match_chunk_inside_meeting() -> None:
    m = _meeting("weekly", T0, 45)
    assert match_meeting([m], T0 + timedelta(minutes=5), T0 + timedelta(minutes=20)) == m


def test_no_match_far_from_any_meeting() -> None:
    m = _meeting("weekly", T0, 45)
    assert match_meeting([m], T0 + timedelta(hours=2), T0 + timedelta(hours=2, minutes=10)) is None


def test_match_uses_early_grace() -> None:
    m = _meeting("weekly", T0, 45)
    # Chatting 4 minutes before the start, for 3 minutes.
    start = T0 - timedelta(minutes=4)
    assert match_meeting([m], start, start + timedelta(minutes=3)) == m


def test_match_uses_late_grace_for_overruns() -> None:
    m = _meeting("weekly", T0, 45)
    start = T0 + timedelta(minutes=47)
    assert match_meeting([m], start, start + timedelta(minutes=6)) == m
    late = T0 + timedelta(minutes=56)
    assert match_meeting([m], late, late + timedelta(minutes=10)) is None


def test_long_chunk_needs_two_minutes_of_overlap() -> None:
    m = _meeting("weekly", T0, 45)
    # A 15-minute chunk that touches the widened window for only 90 s.
    end = T0 - timedelta(minutes=5) + timedelta(seconds=90)
    assert match_meeting([m], end - timedelta(minutes=15), end) is None
    end = T0 - timedelta(minutes=5) + timedelta(seconds=150)
    assert match_meeting([m], end - timedelta(minutes=15), end) == m


def test_short_chunk_needs_half_its_length() -> None:
    m = _meeting("weekly", T0, 45)
    wide_end = T0 + timedelta(minutes=55)
    # 60 s chunk, 20 s inside: not enough. 40 s inside: enough.
    assert (
        match_meeting([m], wide_end - timedelta(seconds=20), wide_end + timedelta(seconds=40))
        is None
    )
    assert (
        match_meeting([m], wide_end - timedelta(seconds=40), wide_end + timedelta(seconds=20)) == m
    )


def test_zero_length_window_is_a_point() -> None:
    m = _meeting("weekly", T0, 45)
    assert match_meeting([m], T0 + timedelta(minutes=1), T0 + timedelta(minutes=1)) == m
    assert match_meeting([m], T0 + timedelta(hours=1), T0 + timedelta(hours=1)) is None


def test_largest_real_overlap_wins_back_to_back() -> None:
    first = _meeting("first", T0, 30)
    second = _meeting("second", T0 + timedelta(minutes=30), 30)
    # 14:20-14:35: 10 min of `first`, 5 min of `second`.
    got = match_meeting([second, first], T0 + timedelta(minutes=20), T0 + timedelta(minutes=35))
    assert got == first
    got = match_meeting([first, second], T0 + timedelta(minutes=28), T0 + timedelta(minutes=40))
    assert got == second


def test_ties_prefer_call_link_then_attendees_then_start_then_id() -> None:
    plain = _meeting("a-plain", T0, 30)
    linked = _meeting("b-linked", T0, 30, has_call_link=True)
    window = (T0 + timedelta(minutes=5), T0 + timedelta(minutes=10))
    assert match_meeting([plain, linked], *window) == linked

    few = _meeting("c-few", T0, 30, has_call_link=True, attendees=("Ana",))
    many = _meeting("d-many", T0, 30, has_call_link=True, attendees=("Ana", "Bruno"))
    assert match_meeting([few, many], *window) == many

    x = _meeting("x", T0, 30)
    y = _meeting("y", T0, 30)
    assert match_meeting([y, x], *window) == x


def test_naive_window_never_matches() -> None:
    m = _meeting("weekly", T0, 45)
    naive = datetime(2026, 12, 11, 14, 5)
    assert match_meeting([m], naive, naive + timedelta(minutes=5)) is None


# --- frontmatter ------------------------------------------------------------


def test_frontmatter_title_mode(tmp_path: Path) -> None:
    path = _write(tmp_path / "events.json", [_event()])
    start = datetime(2026, 12, 11, 11, 5, tzinfo=BRT)  # 14:05 UTC
    keys = meeting_frontmatter(path, "title", start, start + timedelta(minutes=10))
    assert keys == {
        "meeting_title": "Weekly sync",
        "meeting_id": "EVT-1:2026-12-11T14:00:00Z",
        "meeting_start": "2026-12-11T11:00:00-03:00",
        "meeting_end": "2026-12-11T11:45:00-03:00",
    }


def test_frontmatter_attendees_mode(tmp_path: Path) -> None:
    path = _write(tmp_path / "events.json", [_event()])
    start = T0 + timedelta(minutes=5)
    keys = meeting_frontmatter(path, "attendees", start, start + timedelta(minutes=10))
    assert keys["meeting_attendees"] == ["Ana Souza", "Bruno Lima"]


def test_frontmatter_attendees_mode_without_attendees(tmp_path: Path) -> None:
    path = _write(tmp_path / "events.json", [_event(attendees=[])])
    start = T0 + timedelta(minutes=5)
    keys = meeting_frontmatter(path, "attendees", start, start + timedelta(minutes=10))
    assert "meeting_attendees" not in keys
    assert keys["meeting_title"] == "Weekly sync"


@pytest.mark.parametrize("mode", ["off", "bogus", ""])
def test_frontmatter_off_or_unknown_mode(tmp_path: Path, mode: str) -> None:
    path = _write(tmp_path / "events.json", [_event()])
    start = T0 + timedelta(minutes=5)
    assert meeting_frontmatter(path, mode, start, start + timedelta(minutes=10)) == {}


def test_frontmatter_without_snapshot(tmp_path: Path) -> None:
    start = T0 + timedelta(minutes=5)
    assert meeting_frontmatter(None, "title", start, start) == {}
    assert meeting_frontmatter(tmp_path / "absent.json", "title", start, start) == {}
