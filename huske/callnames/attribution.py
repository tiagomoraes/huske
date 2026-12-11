"""Who said a ``system`` line, from what the call app showed while it was said.

A port of Yogurt's ``app/src/main/callNames/attribute.ts`` (MIT,
https://github.com/frigadehq/yogurt). Never a guess: a line gets a name only
when the app marked that one person as talking for most of it, or when the
call has just one other person. Anything else — nobody marked, several at
once, the app not read — leaves the line as plain ``system``.

Pure functions over plain data, so the transcription worker (which owns the
segments) can run them without the watcher or any macOS API.
"""

from __future__ import annotations

import re
import unicodedata
from bisect import bisect_left, bisect_right
from collections.abc import Iterable, Mapping, Sequence
from dataclasses import dataclass
from typing import Any

#: A reading stands until the next one, but never longer than this: a stuck
#: app never keeps naming someone.
HOLD_MS = 2000.0
#: A name needs more than this share of the line.
MOST = 0.5

# A talking mark that stays on a tile while others come and go is not talking
# (Yogurt #112: an 8-person Meet left its mark on two tiles all along — the
# person's own and a pinned one — and the third came and went with whoever
# spoke). Over the readings around a line, a name marked in nearly all of
# them, in a stretch where two or more are marked most of the time, is
# dropped. One person marked alone for minutes is someone giving a talk, and
# stays.
STEADY_SPAN_MS = 150_000.0
STEADY_MIN = 40
STEADY_SHARE = 0.8
CROWDED_SHARE = 0.5

#: How long a name may be, in characters, once cleaned.
MAX_NAME_CHARS = 60

_SUFFIX = re.compile(r"^(jr|sr|ii|iii|iv|phd|md|esq)\.?$")
_FAMILY_GIVEN = re.compile(r"^([^,@]+),\s*([^,@]+)$")
# The transcript line head is `[HH:MM:SS · system · Name]`: a name must never
# carry the characters that delimit it.
_UNSAFE = re.compile(r"[\[\]·•|\x00-\x1f\x7f]")


@dataclass(frozen=True, slots=True)
class CallReading:
    """One reading of the call app, on the chunk's own clock.

    ``ms`` is milliseconds from the chunk's ``start_time``, with the app's own
    lag already taken off (see ``CallWatcher.readings_for``).
    """

    ms: float
    #: Who the app marks as talking right now.
    speaking: tuple[str, ...] = ()
    #: Everyone the app shows in the call, the person using Huske too.
    participants: tuple[str, ...] = ()
    #: The person using Huske, when the app says which one they are.
    me: str | None = None
    #: False: the app could not be read at this moment.
    ok: bool = True
    #: The most people the app showed in the last minute: a stage showing two
    #: of a bigger call is no call of two.
    most: int | None = None
    #: Which call app (``meet``, ``teams``, ``discord``).
    app: str | None = None

    def to_wire(self) -> dict[str, Any]:
        out: dict[str, Any] = {"ms": round(self.ms, 1)}
        if self.speaking:
            out["s"] = list(self.speaking)
        if self.participants:
            out["p"] = list(self.participants)
        if self.me:
            out["me"] = self.me
        if not self.ok:
            out["ok"] = False
        if self.most is not None:
            out["most"] = self.most
        if self.app:
            out["app"] = self.app
        return out

    @classmethod
    def from_wire(cls, raw: Any) -> CallReading | None:
        if not isinstance(raw, Mapping):
            return None
        try:
            ms = float(raw["ms"])
        except (KeyError, TypeError, ValueError):
            return None
        most = raw.get("most")
        me = raw.get("me")
        app = raw.get("app")
        return cls(
            ms=ms,
            speaking=_names(raw.get("s")),
            participants=_names(raw.get("p")),
            me=clean_name(me) if isinstance(me, str) else None,
            ok=raw.get("ok", True) is not False,
            most=int(most) if isinstance(most, int) and not isinstance(most, bool) else None,
            app=app if isinstance(app, str) and app else None,
        )


def _names(raw: Any) -> tuple[str, ...]:
    if not isinstance(raw, list):
        return ()
    out: list[str] = []
    for item in raw:
        if isinstance(item, str):
            name = clean_name(item)
            if name:
                out.append(name)
    return tuple(out)


def clean_name(raw: str) -> str | None:
    """A name safe to write in a line head, or ``None``.

    Collapses whitespace, drops the characters that delimit a line head, and
    refuses anything empty, letterless, or too long to be a name.
    """
    flat = " ".join(_UNSAFE.sub(" ", unicodedata.normalize("NFKC", raw)).split())
    if not flat or len(flat) > MAX_NAME_CHARS:
        return None
    if not any(ch.isalpha() for ch in flat):
        return None
    return flat


def norm(name: str) -> str:
    """A name for comparing only.

    Exchange and Outlook write "Okafor, Riley" where call apps write "Riley
    Okafor", so a bare "family, given" comma is flipped and the two compare
    equal. Only the bare two-part form is flipped: an email, more than one
    comma, or a name suffix ("Okafor, Jr.") is left as it is.
    """
    flat = " ".join(unicodedata.normalize("NFKC", name).split()).lower()
    m = _FAMILY_GIVEN.match(flat)
    if not m:
        return flat
    family, given = m.group(1).strip(), m.group(2).strip()

    def plain(part: str) -> bool:
        return 0 < len(part) and len(part.split(" ")) <= 3

    if plain(family) and plain(given) and not _SUFFIX.match(given):
        return f"{given} {family}"
    return flat


def _is_me(name: str, reading: CallReading, mine: frozenset[str]) -> bool:
    n = norm(name)
    return (reading.me is not None and norm(reading.me) == n) or n in mine


def _my_keys(my_names: Iterable[str]) -> frozenset[str]:
    return frozenset(norm(n) for n in my_names if n and n.strip())


def _steady_marks(
    readings: Sequence[CallReading], times: Sequence[float], at_ms: float, mine: frozenset[str]
) -> set[str]:
    lo = bisect_left(times, at_ms - STEADY_SPAN_MS)
    hi = bisect_right(times, at_ms + STEADY_SPAN_MS)
    seen = [r for r in readings[lo:hi] if r.ok and r.participants]
    if len(seen) < STEADY_MIN:
        return set()
    marked: dict[str, int] = {}
    crowded = 0
    for r in seen:
        others = {norm(p) for p in r.speaking if not _is_me(p, r, mine)}
        if len(others) >= 2:
            crowded += 1
        for p in others:
            marked[p] = marked.get(p, 0) + 1
    if crowded < CROWDED_SHARE * len(seen):
        return set()
    return {p for p, n in marked.items() if n >= STEADY_SHARE * len(seen)}


def _first_forms(names: Iterable[str]) -> list[str]:
    """Each person once, in the form first written."""
    out: dict[str, str] = {}
    for name in names:
        out.setdefault(norm(name), name)
    return list(out.values())


def _who_at(reading: CallReading, mine: frozenset[str], steady: set[str]) -> str | None:
    """Who the other side was at one reading, or ``None`` when it can't be told."""
    if not reading.ok:
        return None
    people = _first_forms(reading.participants)
    roster = {norm(p) for p in people}
    # A floating speaker tile can name someone before (or after) the roster
    # refreshes: that is no evidence of a call of two.
    outside = any(
        not _is_me(p, reading, mine) and norm(p) not in roster for p in reading.speaking
    )
    # One other person in the call: the call's sound can only be them,
    # whoever the app marks.
    if len(people) == 2 and (reading.most or 2) <= 2 and not outside:
        own = [p for p in people if _is_me(p, reading, mine)]
        if len(own) == 1:
            return next(p for p in people if not _is_me(p, reading, mine))
    others = _first_forms(
        p for p in reading.speaking if not _is_me(p, reading, mine) and norm(p) not in steady
    )
    return others[0] if len(others) == 1 else None


def _sorted(readings: Iterable[CallReading]) -> tuple[list[CallReading], list[float]]:
    ordered = sorted(readings, key=lambda r: r.ms)
    return ordered, [r.ms for r in ordered]


def name_for(
    start_ms: float,
    end_ms: float,
    readings: Sequence[CallReading],
    my_names: Iterable[str] = (),
) -> str | None:
    """The name for a ``system`` line spoken over ``[start_ms, end_ms]``, or ``None``."""
    ordered, times = _sorted(readings)
    return _name_for(start_ms, end_ms, ordered, times, _my_keys(my_names))


def _name_for(
    start_ms: float,
    end_ms: float,
    ordered: Sequence[CallReading],
    times: Sequence[float],
    mine: frozenset[str],
) -> str | None:
    if not ordered:
        return None
    n = len(ordered)

    def held(i: int) -> tuple[float, float]:
        nxt = times[i + 1] if i + 1 < n else float("inf")
        return times[i], min(nxt, times[i] + HOLD_MS)

    steady = _steady_marks(ordered, times, (start_ms + end_ms) / 2, mine)
    # A line too short to measure: whoever it was the moment it started.
    if end_ms <= start_ms:
        i = bisect_right(times, start_ms) - 1
        if i < 0:
            return None
        a, b = held(i)
        return _who_at(ordered[i], mine, steady) if a <= start_ms < b else None

    spent: dict[str, float] = {}
    forms: dict[str, str] = {}
    # Only readings that can overlap the line: from the one that may still be
    # held at its start up to its end.
    first = max(0, bisect_left(times, start_ms - HOLD_MS) - 1)
    last = bisect_left(times, end_ms)
    for i in range(first, min(last, n)):
        a, b = held(i)
        overlap = min(b, end_ms) - max(a, start_ms)
        if overlap <= 0:
            continue
        who = _who_at(ordered[i], mine, steady)
        if who:
            key = norm(who)
            forms.setdefault(key, who)
            spent[key] = spent.get(key, 0.0) + overlap
    if not spent:
        return None
    # Ties keep the first one heard, like a stable sort would.
    best = max(spent.items(), key=lambda kv: kv[1])
    return forms[best[0]] if best[1] > MOST * (end_ms - start_ms) else None


def others_in(readings: Iterable[CallReading], my_names: Iterable[str] = ()) -> list[str]:
    """Everyone seen in the call but the person using Huske, each once, in the order first seen."""
    mine = _my_keys(my_names)
    seen: dict[str, str] = {}
    me_marked: set[str] = set()
    for r in readings:
        if not r.ok:
            continue
        if r.me:
            me_marked.add(norm(r.me))
        for p in r.participants:
            if not _is_me(p, r, mine):
                seen.setdefault(norm(p), p)
    # Someone marked "me" in a later reading is never one of the others.
    return [name for key, name in seen.items() if key not in me_marked]


@dataclass(frozen=True, slots=True)
class Attribution:
    """What naming a chunk's lines found: for its frontmatter."""

    #: The names given to lines, in the order first heard.
    speakers: tuple[str, ...]
    #: Everyone else the call app showed during the chunk.
    participants: tuple[str, ...]
    #: The call app most of the readings came from, if any.
    app: str | None
    #: Lines of the other side, and how many got a name (counts for the log).
    lines: int
    named: int


def attribute_segments(
    segments: list[dict[str, Any]],
    readings: Sequence[CallReading],
    my_names: Iterable[str] = (),
    *,
    duration_ms: float | None = None,
) -> Attribution:
    """Put a ``speaker`` on each ``system`` segment the readings name.

    ``segments`` are the worker's dicts (``start``/``end`` in seconds from the
    chunk start, ``source``, ``echo``); they are changed in place. Mic lines
    are the person using Huske and never get a name here.
    """
    mine = _my_keys(my_names)
    ordered, times = _sorted(readings)
    speakers: dict[str, str] = {}
    lines = named = 0
    for seg in segments:
        if seg.get("source") != "system" or seg.get("echo"):
            continue
        if not (seg.get("text") or "").strip():
            continue
        lines += 1
        start = float(seg.get("start", 0.0)) * 1000.0
        end = float(seg.get("end", seg.get("start", 0.0))) * 1000.0
        name = _name_for(start, end, ordered, times, mine)
        if name:
            seg["speaker"] = name
            speakers.setdefault(norm(name), name)
            named += 1
    window = ordered
    if duration_ms is not None:
        lo = bisect_left(times, 0.0)
        hi = bisect_right(times, duration_ms)
        window = ordered[lo:hi]
    apps: dict[str, int] = {}
    for r in window:
        if r.ok and r.app:
            apps[r.app] = apps.get(r.app, 0) + 1
    app = max(apps.items(), key=lambda kv: kv[1])[0] if apps else None
    # Everyone the call showed during this chunk, named on a line or not.
    participants = others_in(window, my_names)
    return Attribution(
        speakers=tuple(speakers.values()),
        participants=tuple(participants),
        app=app,
        lines=lines,
        named=named,
    )


def readings_from_wire(raw: Any) -> list[CallReading]:
    """The readings a job carries, dropping anything malformed."""
    if not isinstance(raw, list):
        return []
    out: list[CallReading] = []
    for item in raw:
        reading = CallReading.from_wire(item)
        if reading is not None:
            out.append(reading)
    return out
