"""Runs ``huske-callwatch`` and keeps what it reads (ADR 0015).

The helper is a small Swift program that Huske.app carries in
``Contents/Helpers`` (next to ``huske-apple-llm``). It watches which call apps
hold the microphone; while one does, it reads that app's call window through
macOS Accessibility about twice a second and prints one JSON line per
reading: who the app shows in the call and who it marks as talking. Nothing
is clicked or changed in the call app, and no audio is involved.

This module keeps the last few minutes of readings in memory and hands the
ones covering a chunk to its transcription job, on the chunk's own clock.
Readings are never written to disk, and the engine log gets counts only — no
names — because logs end up pasted into issues.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import threading
import time
from collections import deque
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import IO, Any

from huske.callnames.attribution import CallReading, clean_name

HELPER_NAME = "huske-callwatch"
HELPER_ENV = "HUSKE_CALLWATCH_HELPER"
#: Huske.app's bundle identifier.
HUSKE_BUNDLE_ID = "cloud.tiagomoraes.huske"
_APP_LOCATIONS = (
    Path("/Applications/Huske.app"),
    Path.home() / "Applications" / "Huske.app",
)

#: How often the helper reads a call window while one holds the mic.
READ_EVERY_MS = 400
#: The apps mark a person as talking a little after they start (Zoom: about
#: 0.75 to 1.2 s, per Yogurt), and a chunk's clock is stamped when its first
#: audio block is handled, ~0.1 s after that audio was heard. A reading at
#: wall time t therefore describes the chunk at about t - lag.
APP_LAG_MS: dict[str, float] = {"meet": 650.0, "teams": 650.0, "discord": 450.0}
DEFAULT_LAG_MS = 650.0
#: How far back the people seen count for the call's size: a stage showing two
#: people of a bigger call is no call of two.
RECENT_MS = 60_000.0
#: Readings around a chunk that still matter to it: a reading is held up to
#: 2 s, and the steady-mark rule looks 150 s each side of a line.
CONTEXT_MS = 150_000.0
#: A restart after the helper dies waits this long, doubling to the cap.
_BACKOFF_START = 2.0
_BACKOFF_CAP = 300.0
#: A helper that ran this long resets the backoff.
_HEALTHY_RUN = 300.0


def find_helper() -> Path | None:
    """Path to an executable ``huske-callwatch``, or ``None``."""
    override = os.environ.get(HELPER_ENV)
    if override:
        path = Path(override).expanduser()
        return path if path.is_file() and os.access(path, os.X_OK) else None
    for app in _APP_LOCATIONS:
        candidate = app / "Contents" / "Helpers" / HELPER_NAME
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return candidate
    found = shutil.which(HELPER_NAME)
    return Path(found) if found else None


@dataclass(frozen=True, slots=True)
class _Stamped:
    """A reading on the wall clock (epoch ms), before it is put on a chunk's clock."""

    t: float
    reading: CallReading


#: What the helper is doing, in words the app and the log can show.
STATUS_TEXT: dict[str, str] = {
    "starting": "starting",
    "idle": "no call app on the microphone",
    "in-call": "reading the call window",
    "no-call-window": "a call app is on the microphone, but no call window was found",
    "not-trusted": "Huske needs Accessibility permission to read speaker names",
    "unsupported": "speaker names need macOS 14.2 or later",
    "stopped": "stopped",
    "failed": "the speaker-name helper keeps failing",
}


@dataclass(frozen=True, slots=True)
class ResponsibleApp:
    """The app macOS asks about Accessibility for the helper.

    macOS checks the app "responsible" for a process, not the process itself:
    Huske.app when it started the engine, Terminal for ``huske run`` typed
    there, or whichever other copy of Huske started it. A copy signed
    differently from the one switched on in System Settings is not allowed,
    though the list shows "Huske" on — so the advice names the app. The helper
    reports it with ``not-trusted`` (and ``status``); older helpers don't.
    """

    name: str
    path: str
    bundle_id: str | None = None

    @classmethod
    def from_wire(cls, raw: object) -> ResponsibleApp | None:
        if not isinstance(raw, dict):
            return None
        name, path, bundle_id = raw.get("name"), raw.get("path"), raw.get("bundleID")
        if not isinstance(name, str) or not name.strip() or not isinstance(path, str) or not path:
            return None
        return cls(
            name.strip(), path, bundle_id if isinstance(bundle_id, str) and bundle_id else None
        )

    @property
    def is_huske(self) -> bool:
        return self.bundle_id == HUSKE_BUNDLE_ID

    @property
    def is_installed_huske(self) -> bool:
        """Huske.app where it is installed (Applications)."""
        return self.is_huske and Path(self.path) in _APP_LOCATIONS

    @property
    def short_path(self) -> str:
        """``path`` with the home folder as ``~``, for messages that may be pasted."""
        home = str(Path.home())
        if self.path == home or self.path.startswith(home + "/"):
            return "~" + self.path[len(home) :]
        return self.path


_SETTINGS_PATH = "System Settings → Privacy & Security → Accessibility"


def trust_advice(app: ResponsibleApp | None) -> str:
    """What to do when the helper may not read call windows — words only, no names.

    Shown as the engine's sticky warning (the CLI and older apps show it as
    is), so it names the app that has to be allowed whenever that isn't the
    installed Huske.app.
    """
    if app is None or app.is_installed_huske:
        return (
            f"Speaker names need Accessibility: allow Huske in {_SETTINGS_PATH}, "
            "or turn off call names."
        )
    if app.is_huske:
        return (
            "Speaker names need Accessibility for the copy of Huske that started recording, "
            f"at {app.short_path}. If Huske is already on in {_SETTINGS_PATH}, that switch "
            "is for another copy: quit this one and open the Huske you allowed."
        )
    return (
        f"Speaker names need Accessibility for {app.name}, which started recording: "
        f"start recording from Huske.app instead, or allow {app.name} in {_SETTINGS_PATH}."
    )


def parse_line(raw: str) -> tuple[str, Any] | None:
    """One line from the helper.

    ``("reading", (stamped, by_mute))`` for a reading of a call window, or
    ``("status", {"status": ..., "kind": ..., "responsible": ...})`` when what
    the helper is doing changes. ``None`` for anything else.
    """
    try:
        msg = json.loads(raw)
    except (ValueError, TypeError):
        return None
    if not isinstance(msg, dict):
        return None
    t = msg.get("t")
    if not isinstance(t, (int, float)) or isinstance(t, bool):
        return None
    status = msg.get("status")
    if isinstance(status, str):
        kind = msg.get("kind")
        return "status", {
            "status": status,
            "kind": kind if isinstance(kind, str) else None,
            "responsible": ResponsibleApp.from_wire(msg.get("responsible")),
        }
    kind = msg.get("kind")
    if not isinstance(kind, str) or not kind:
        return None
    if msg.get("error"):
        return "reading", (_Stamped(float(t), CallReading(ms=0.0, ok=False, app=kind)), False)

    def names(key: str) -> tuple[str, ...]:
        raw_names = msg.get(key)
        if not isinstance(raw_names, list):
            return ()
        cleaned = (clean_name(x) for x in raw_names if isinstance(x, str))
        return tuple(dict.fromkeys(n for n in cleaned if n))

    me_raw = msg.get("me")
    reading = CallReading(
        ms=0.0,
        speaking=names("speaking"),
        participants=names("participants"),
        me=clean_name(me_raw) if isinstance(me_raw, str) else None,
        ok=True,
        app=kind,
    )
    # `byMute`: the helper named the one other person not muted (Teams
    # meetings mark nobody). Only trusted while the whole call is in view.
    by_mute = msg.get("byMute") is True
    return "reading", (_Stamped(float(t), reading), by_mute)


class CallWatcher:
    """Owns one ``huske-callwatch`` process and the readings it sends."""

    def __init__(
        self,
        helper: Path,
        *,
        my_names: Sequence[str] = (),
        keep_seconds: float = 20 * 60.0,
        log: Any = None,
        on_status: Callable[[str], None] | None = None,
        popen: Callable[..., subprocess.Popen[str]] = subprocess.Popen,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self._helper = helper
        self._my_names = [n for n in my_names if n and n.strip()]
        self._keep_ms = keep_seconds * 1000.0
        self._log = log
        self._on_status = on_status
        self._popen = popen
        self._clock = clock
        self._readings: deque[_Stamped] = deque()
        self._lock = threading.Lock()
        self._proc: subprocess.Popen[str] | None = None
        self._thread: threading.Thread | None = None
        self._stopping = threading.Event()
        self._status = "stopped"
        self._status_kind: str | None = None
        self._responsible: ResponsibleApp | None = None
        self._read_count = 0

    # ------------------------------------------------------------------ life

    @property
    def status(self) -> str:
        return self._status

    @property
    def status_kind(self) -> str | None:
        """The call app the last status was about (``meet``, ``teams``, ``discord``)."""
        return self._status_kind

    @property
    def responsible(self) -> ResponsibleApp | None:
        """The app macOS asks about Accessibility, once the helper said it isn't allowed."""
        return self._responsible

    @property
    def running(self) -> bool:
        return self._thread is not None and self._thread.is_alive()

    def start(self) -> None:
        if self.running:
            return
        self._stopping.clear()
        self._set_status("starting", None)
        self._thread = threading.Thread(target=self._run, name="huske-callwatch", daemon=True)
        self._thread.start()

    def stop(self, timeout: float = 3.0) -> None:
        self._stopping.set()
        proc = self._proc
        if proc is not None:
            _close_quietly(proc.stdin)
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                proc.kill()
        if self._thread is not None:
            self._thread.join(timeout=timeout)
        self._thread = None
        self._set_status("stopped", None)

    def _args(self) -> list[str]:
        args = [str(self._helper), "watch", "--every", str(READ_EVERY_MS)]
        for name in self._my_names:
            args += ["--me", name]
        return args

    def _run(self) -> None:
        backoff = _BACKOFF_START
        while not self._stopping.is_set():
            began = time.monotonic()
            try:
                proc = self._popen(
                    self._args(),
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    bufsize=1,
                )
            except OSError as exc:
                self._note("call_names_helper_failed", error=str(exc))
                self._set_status("failed", None)
                return
            self._proc = proc
            try:
                assert proc.stdout is not None
                for line in proc.stdout:
                    self._ingest(line)
                    if self._stopping.is_set():
                        break
            finally:
                _close_quietly(proc.stdin)
                try:
                    proc.wait(timeout=2.0)
                except subprocess.TimeoutExpired:
                    proc.kill()
                self._proc = None
            if self._stopping.is_set():
                return
            # The helper ended on its own: start it again, slower each time.
            ran = time.monotonic() - began
            if ran >= _HEALTHY_RUN:
                backoff = _BACKOFF_START
            self._note("call_names_helper_exited", code=proc.returncode, ran_s=round(ran, 1))
            self._set_status("failed", None)
            if self._stopping.wait(backoff):
                return
            backoff = min(_BACKOFF_CAP, backoff * 2)

    # -------------------------------------------------------------- readings

    def _ingest(self, line: str) -> None:
        parsed = parse_line(line)
        if parsed is None:
            return
        what, payload = parsed
        if what == "status":
            if payload["responsible"] is not None:
                # set before the status, so `on_status` sees it
                self._responsible = payload["responsible"]
            self._set_status(payload["status"], payload["kind"])
            return
        stamped, by_mute = payload
        with self._lock:
            reading = stamped.reading
            if reading.ok:
                # The most people seen lately stands for the call's size
                # (Yogurt #83: a screen share shows "0 of 13").
                recent = [
                    r.reading
                    for r in self._readings
                    if r.reading.ok and stamped.t - r.t <= RECENT_MS
                ]
                most = max([len(reading.participants)] + [len(r.participants) for r in recent])
                speaking = reading.speaking
                if by_mute and most > len(reading.participants):
                    speaking = ()
                reading = CallReading(
                    ms=0.0,
                    speaking=speaking,
                    participants=reading.participants,
                    me=reading.me,
                    ok=True,
                    most=most,
                    app=reading.app,
                )
            self._readings.append(_Stamped(stamped.t, reading))
            self._read_count += 1
            cutoff = stamped.t - self._keep_ms
            while self._readings and self._readings[0].t < cutoff:
                self._readings.popleft()
        if self._status != "in-call":
            self._set_status("in-call", reading.app)

    def readings_for(self, start: datetime, end: datetime | None) -> list[dict[str, Any]]:
        """The readings covering a chunk, on its clock, ready for its job.

        ``ms`` counts from ``start`` with the app's lag taken off, so a line at
        ``seg.start`` seconds lines up with the readings at ``seg.start * 1000``.
        """
        start_ms = start.timestamp() * 1000.0
        end_ms = (end or start).timestamp() * 1000.0
        lo = start_ms - CONTEXT_MS
        hi = end_ms + CONTEXT_MS
        with self._lock:
            picked = [r for r in self._readings if lo <= r.t <= hi]
        out: list[dict[str, Any]] = []
        for stamped in picked:
            lag = APP_LAG_MS.get(stamped.reading.app or "", DEFAULT_LAG_MS)
            r = stamped.reading
            out.append(
                CallReading(
                    ms=stamped.t - start_ms - lag,
                    speaking=r.speaking,
                    participants=r.participants,
                    me=r.me,
                    ok=r.ok,
                    most=r.most,
                    app=r.app,
                ).to_wire()
            )
        return out

    @property
    def my_names(self) -> list[str]:
        return list(self._my_names)

    # ----------------------------------------------------------------- notes

    def _set_status(self, status: str, kind: str | None) -> None:
        if status == self._status and kind == self._status_kind:
            return
        self._status = status
        self._status_kind = kind
        self._note("call_names_status", state=status, app=kind)
        if self._on_status is not None:
            try:
                self._on_status(status)
            except Exception:  # pragma: no cover - a UI hook must not kill the reader
                pass

    def _note(self, event: str, **fields: Any) -> None:
        if self._log is not None:
            try:
                self._log.info(event, **fields)
            except Exception:  # pragma: no cover
                pass


def _close_quietly(stream: IO[str] | None) -> None:
    if stream is None:
        return
    try:
        stream.close()
    except OSError:
        pass
