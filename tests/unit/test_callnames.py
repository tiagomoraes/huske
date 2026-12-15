"""Speaker names from call windows (ADR 0015): attribution, the watcher, the job.

Every name is made up. The attribution rules are a port of Yogurt's
(``app/src/main/callNames/attribute.ts``, MIT).
"""

from __future__ import annotations

import io
import json
import os
import threading
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest

from huske.callnames import (
    CallReading,
    attribute_segments,
    clean_name,
    name_for,
    others_in,
    readings_from_wire,
)
from huske.callnames.attribution import norm
from huske.callnames.watcher import (
    APP_LAG_MS,
    HELPER_ENV,
    HUSKE_BUNDLE_ID,
    CallWatcher,
    ResponsibleApp,
    find_helper,
    parse_line,
    trust_advice,
)

ME = "Alex Morgan"


def r(ms: float, speaking=(), participants=(), me=None, ok=True, most=None, app="meet") -> CallReading:
    return CallReading(
        ms=ms,
        speaking=tuple(speaking),
        participants=tuple(participants),
        me=me,
        ok=ok,
        most=most,
        app=app,
    )


def every(start: float, end: float, step: float = 400.0, **kw: Any) -> list[CallReading]:
    out = []
    t = start
    while t < end:
        out.append(r(t, **kw))
        t += step
    return out


# ---------------------------------------------------------------- names


def test_clean_name_keeps_names_and_drops_what_delimits_a_line_head() -> None:
    assert clean_name("  Ana   Ruiz ") == "Ana Ruiz"
    assert clean_name("Ana [host] · Ruiz | x") == "Ana host Ruiz x"
    assert clean_name("ｊｏｓé") == "josé"  # NFKC
    assert clean_name("李雷") == "李雷"
    assert clean_name("xX_dana99_Xx") == "xX_dana99_Xx"
    for bad in ("", "   ", "12345", "···", "a" * 61):
        assert clean_name(bad) is None


def test_norm_flips_family_given_only_in_its_bare_form() -> None:
    assert norm("Okafor, Riley") == norm("Riley Okafor")
    assert norm("Okafor, Jr.") == "okafor, jr."
    assert norm("riley@example.com") == "riley@example.com"
    assert norm("Smith, Dana, PhD") == "smith, dana, phd"


# ----------------------------------------------------------- attribution


def test_the_one_marked_most_of_the_line_gets_it() -> None:
    readings = every(0, 4000, speaking=["Dana Smith"], participants=[ME, "Dana Smith", "Ann Lee"], me=ME)
    assert name_for(0, 4000, readings) == "Dana Smith"


def test_marked_for_less_than_half_of_the_line_names_nobody() -> None:
    readings = every(0, 1600, speaking=["Dana Smith"], participants=[ME, "Dana Smith", "Ann Lee"], me=ME)
    readings += every(1600, 4000, participants=[ME, "Dana Smith", "Ann Lee"], me=ME)
    assert name_for(0, 4000, readings) is None


def test_two_marked_at_once_or_only_me_marked_names_nobody() -> None:
    people = [ME, "Dana Smith", "Ann Lee"]
    both = every(0, 4000, speaking=["Dana Smith", "Ann Lee"], participants=people, me=ME)
    assert name_for(0, 4000, both) is None
    mine = every(0, 4000, speaking=[ME], participants=people, me=ME)
    assert name_for(0, 4000, mine) is None
    # me and one other marked: the other
    with_me = every(0, 4000, speaking=[ME, "Ann Lee"], participants=people, me=ME)
    assert name_for(0, 4000, with_me) == "Ann Lee"


def test_a_reading_never_holds_past_two_seconds() -> None:
    # one reading at the start, then nothing: only 2 s of a 6 s line
    readings = [r(0, speaking=["Dana Smith"], participants=[ME, "Dana Smith", "Ann Lee"], me=ME)]
    assert name_for(0, 6000, readings) is None
    assert name_for(0, 3000, readings) == "Dana Smith"


def test_an_unread_app_names_nobody() -> None:
    readings = every(0, 4000, ok=False)
    assert name_for(0, 4000, readings) is None


def test_a_call_of_two_names_the_other_whoever_is_marked() -> None:
    two = every(0, 4000, participants=[ME, "Dana Smith"], me=ME)
    assert name_for(0, 4000, two) == "Dana Smith"
    # me known only from Settings
    by_settings = every(0, 4000, participants=[ME, "Dana Smith"])
    assert name_for(0, 4000, by_settings, my_names=[ME]) == "Dana Smith"
    assert name_for(0, 4000, by_settings) is None
    # a stage showing two of a bigger call is no call of two
    bigger = every(0, 4000, participants=[ME, "Dana Smith"], me=ME, most=5)
    assert name_for(0, 4000, bigger) is None
    # someone marked who is not in the roster: no evidence of a call of two
    outside = every(0, 4000, speaking=["Bo Park"], participants=[ME, "Dana Smith"], me=ME)
    assert name_for(0, 4000, outside) == "Bo Park"


def test_a_mark_stuck_on_a_tile_in_a_crowded_call_is_dropped() -> None:
    people = [ME, "Dana Smith", "Ann Lee", "Bo Park"]
    readings = []
    for i in range(60):
        other = "Ann Lee" if i % 2 else "Bo Park"
        readings.append(r(i * 400.0, speaking=["Dana Smith", other], participants=people, me=ME))
    # Dana is marked all along with someone else: Dana is a pinned tile, not talking
    assert name_for(0, 400, readings) == "Bo Park"


def test_one_person_marked_alone_for_minutes_stays() -> None:
    people = [ME, "Dana Smith", "Ann Lee"]
    readings = every(0, 60_000, speaking=["Dana Smith"], participants=people, me=ME)
    assert name_for(20_000, 24_000, readings) == "Dana Smith"


def test_others_in_leaves_me_out_even_when_known_later() -> None:
    readings = [
        r(0, participants=["Dana Smith", ME]),
        r(400, participants=[ME, "Dana Smith", "Ann Lee"], me=ME),
        r(800, ok=False, participants=["Never Seen"]),
    ]
    assert others_in(readings) == ["Dana Smith", "Ann Lee"]
    assert others_in([r(0, participants=["Dana Smith", ME])], my_names=[ME]) == ["Dana Smith"]


def test_attribute_segments_names_only_the_other_sides_lines() -> None:
    people = [ME, "Dana Smith", "Ann Lee"]
    readings = every(0, 4000, speaking=["Dana Smith"], participants=people, me=ME)
    readings += every(4000, 8000, speaking=["Ann Lee"], participants=people, me=ME)
    segments: list[dict[str, Any]] = [
        {"start": 0.2, "end": 3.5, "source": "system", "text": "vamos começar"},
        {"start": 0.5, "end": 2.0, "source": "microphone", "text": "ok"},
        {"start": 1.0, "end": 2.0, "source": "microphone", "echo": True, "text": "vamos"},
        {"start": 4.2, "end": 7.5, "source": "system", "text": "eu concordo"},
        {"start": 7.6, "end": 7.9, "source": "system", "text": ""},
    ]
    found = attribute_segments(segments, readings, duration_ms=8000)
    assert segments[0]["speaker"] == "Dana Smith"
    assert segments[3]["speaker"] == "Ann Lee"
    assert all("speaker" not in s for s in segments[1:3] + segments[4:])
    assert found.speakers == ("Dana Smith", "Ann Lee")
    assert found.participants == ("Dana Smith", "Ann Lee")
    assert found.app == "meet"
    assert (found.lines, found.named) == (2, 2)


def test_attribute_segments_with_no_readings_changes_nothing() -> None:
    segments = [{"start": 0.0, "end": 2.0, "source": "system", "text": "olá"}]
    found = attribute_segments(segments, [])
    assert "speaker" not in segments[0]
    assert (found.app, found.speakers, found.participants, found.named) == (None, (), (), 0)


def test_the_wire_form_round_trips_and_drops_junk() -> None:
    reading = r(-150.5, speaking=["Dana Smith"], participants=[ME, "Dana Smith"], me=ME, most=3)
    back = readings_from_wire([reading.to_wire(), {"ms": "x"}, "junk", {"s": ["A"]}, None])
    assert back == [reading]
    assert readings_from_wire("nope") == []
    unread = CallReading.from_wire({"ms": 1, "ok": False})
    assert unread is not None and unread.ok is False


# ---------------------------------------------------------------- watcher


def test_parse_line_reads_status_readings_and_errors() -> None:
    assert parse_line('{"t": 1, "status": "idle"}') == (
        "status",
        {"status": "idle", "kind": None, "responsible": None},
    )
    kind, payload = parse_line(
        json.dumps(
            {
                "t": 1000,
                "kind": "teams",
                "speaking": ["Dana [x] Smith"],
                "participants": ["Dana [x] Smith", "", 7, ME],
                "me": ME,
                "byMute": True,
            }
        )
    )
    stamped, by_mute = payload
    assert kind == "reading" and by_mute is True
    assert stamped.t == 1000
    assert stamped.reading.speaking == ("Dana x Smith",)
    assert stamped.reading.participants == ("Dana x Smith", ME)
    assert stamped.reading.app == "teams"
    _, (unread, _) = parse_line('{"t": 5, "kind": "meet", "error": "no-names"}')
    assert unread.reading.ok is False
    for junk in ("", "nope", "[]", '{"kind": "meet"}', '{"t": true, "kind": "meet"}', '{"t": 1}'):
        assert parse_line(junk) is None


def _watcher(**kw: Any) -> CallWatcher:
    return CallWatcher(Path("/nonexistent/huske-callwatch"), my_names=[ME], **kw)


def test_readings_for_puts_readings_on_the_chunks_clock() -> None:
    w = _watcher()
    start = datetime(2026, 12, 11, 10, 0, 0, tzinfo=UTC)
    t0 = start.timestamp() * 1000
    for line in (
        {"t": t0 + 1000, "kind": "meet", "speaking": ["Dana Smith"], "participants": [ME, "Dana Smith"]},
        {"t": t0 + 1000, "kind": "discord", "speaking": [], "participants": [ME, "Bo Park"]},
        {"t": t0 - 400_000, "kind": "meet", "participants": [ME]},  # long before: outside the context
    ):
        w._ingest(json.dumps(line))
    out = w.readings_for(start, start + timedelta(seconds=30))
    assert [x["ms"] for x in out] == [1000 - APP_LAG_MS["meet"], 1000 - APP_LAG_MS["discord"]]
    assert out[0]["s"] == ["Dana Smith"]
    assert w.status == "in-call"


def test_by_mute_names_nobody_while_fewer_people_show_than_a_moment_ago() -> None:
    w = _watcher()
    base = 1_000_000.0
    people = [ME, "Anna Becker", "Jonas Weber", "Lena Hoffmann"]
    w._ingest(json.dumps({"t": base, "kind": "teams", "participants": people}))
    w._ingest(
        json.dumps(
            {
                "t": base + 400,
                "kind": "teams",
                "speaking": ["Lena Hoffmann"],
                "participants": [ME, "Lena Hoffmann", "Anna Becker"],
                "byMute": True,
            }
        )
    )
    last = w._readings[-1].reading
    assert last.speaking == ()
    assert last.most == 4


def test_old_readings_are_let_go() -> None:
    w = _watcher(keep_seconds=10)
    w._ingest(json.dumps({"t": 0, "kind": "meet", "participants": [ME]}))
    w._ingest(json.dumps({"t": 20_000, "kind": "meet", "participants": [ME]}))
    assert [s.t for s in w._readings] == [20_000]


def test_status_lines_reach_on_status() -> None:
    seen: list[str] = []
    w = _watcher(on_status=seen.append)
    w._ingest('{"t": 1, "status": "not-trusted", "kind": "meet"}')
    w._ingest('{"t": 2, "status": "not-trusted", "kind": "meet"}')  # no change, no call
    w._ingest('{"t": 3, "kind": "meet", "participants": ["Dana Smith"]}')
    assert seen == ["not-trusted", "in-call"]
    assert w.status_kind == "meet"


def test_not_trusted_carries_the_app_macos_asks() -> None:
    line = {
        "t": 1,
        "status": "not-trusted",
        "kind": "meet",
        "responsible": {
            "name": "Terminal",
            "path": "/System/Applications/Utilities/Terminal.app",
            "bundleID": "com.apple.Terminal",
        },
    }
    _, payload = parse_line(json.dumps(line))
    assert payload["responsible"] == ResponsibleApp(
        "Terminal", "/System/Applications/Utilities/Terminal.app", "com.apple.Terminal"
    )
    # read before on_status runs, so the warning can name it
    seen: list[ResponsibleApp | None] = []
    w = _watcher()
    w._on_status = lambda _status: seen.append(w.responsible)
    w._ingest(json.dumps(line))
    assert seen == [payload["responsible"]]


def test_responsible_from_wire_drops_junk() -> None:
    assert ResponsibleApp.from_wire(None) is None
    assert ResponsibleApp.from_wire("Huske") is None
    assert ResponsibleApp.from_wire({"name": "", "path": "/x"}) is None
    assert ResponsibleApp.from_wire({"name": "Huske"}) is None
    bare = ResponsibleApp.from_wire({"name": "job", "path": "/usr/local/bin/job", "bundleID": 7})
    assert bare == ResponsibleApp("job", "/usr/local/bin/job", None)


def test_trust_advice_names_the_app_to_allow() -> None:
    installed = ResponsibleApp("Huske", "/Applications/Huske.app", HUSKE_BUNDLE_ID)
    plain = trust_advice(None)
    assert plain == trust_advice(installed)
    assert "allow Huske in System Settings → Privacy & Security → Accessibility" in plain

    # A development or old copy: the list shows "Huske" on for the other one.
    dev = ResponsibleApp(
        "Huske", str(Path.home() / "code/huske/macos/dist/Huske.app"), HUSKE_BUNDLE_ID
    )
    other_copy = trust_advice(dev)
    assert "~/code/huske/macos/dist/Huske.app" in other_copy
    assert str(Path.home()) not in other_copy
    assert "another copy" in other_copy

    terminal = ResponsibleApp(
        "Terminal", "/System/Applications/Utilities/Terminal.app", "com.apple.Terminal"
    )
    from_terminal = trust_advice(terminal)
    assert "for Terminal" in from_terminal
    assert "Huske.app" in from_terminal and "allow Terminal" in from_terminal


class _FakeProc:
    def __init__(self, lines: list[str], done: threading.Event) -> None:
        def out():
            yield from lines
            done.set()

        self.stdout = out()
        self.stdin = io.StringIO()
        self.returncode = 0

    def wait(self, timeout: float | None = None) -> int:
        return 0

    def kill(self) -> None:  # pragma: no cover
        pass


def test_the_watcher_runs_the_helper_with_my_names_and_keeps_its_lines() -> None:
    done = threading.Event()
    calls: list[list[str]] = []

    def popen(args: list[str], **kw: Any) -> _FakeProc:
        calls.append(args)
        return _FakeProc(['{"t": 5, "kind": "discord", "participants": ["Bo Park", "Alex Morgan"]}\n'], done)

    w = _watcher(popen=popen)
    w.start()
    assert done.wait(5)
    w.stop()
    assert calls[0][1:] == ["watch", "--every", "400", "--me", ME]
    assert [s.reading.participants for s in w._readings] == [("Bo Park", ME)]
    assert w.status == "stopped"


def test_find_helper_honours_the_environment(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    helper = tmp_path / "huske-callwatch"
    helper.write_text("#!/bin/sh\n")
    monkeypatch.setenv(HELPER_ENV, str(helper))
    assert find_helper() is None  # not executable
    os.chmod(helper, 0o755)
    assert find_helper() == helper


# ------------------------------------------------------------------- job


def test_the_worker_names_lines_and_returns_counts_without_names() -> None:
    from huske.transcribe.worker import _name_call_lines

    people = [ME, "Dana Smith"]
    readings = [x.to_wire() for x in every(0, 5000, participants=people, me=ME, app="discord")]
    segs: list[dict[str, Any]] = [{"start": 0.5, "end": 3.0, "source": "system", "text": "salve"}]
    front, counts = _name_call_lines(
        {"call_readings": readings, "my_names": [ME], "actual_duration_seconds": 5.0}, segs
    )
    assert segs[0]["speaker"] == "Dana Smith"
    assert front == {"call_app": "discord", "speakers": ["Dana Smith"], "participants": ["Dana Smith"]}
    assert counts == {"app": "discord", "lines": 1, "named": 1}
    assert _name_call_lines({}, segs) == (None, None)
    assert _name_call_lines({"call_readings": ["junk"]}, segs) == (None, None)
