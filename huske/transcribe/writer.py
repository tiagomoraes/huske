"""Render Transcript objects as Markdown + YAML frontmatter, atomic write."""

from __future__ import annotations

import os
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

import yaml

from huske import __version__
from huske.models import FrontmatterValue, Transcript

_DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]


def _heading(t: Transcript) -> str:
    day = _DAYS[t.start_time.weekday()]
    return (
        f"# {t.start_time.strftime('%H:%M')} – {t.end_time.strftime('%H:%M')} "  # noqa: RUF001
        f"({day} {t.start_time.date().isoformat()})"
    )


def render_transcript(t: Transcript) -> str:
    """Return the full file contents as a string."""
    front: dict[str, object] = {
        "session_id": t.session_id,
        "chunk_seq": t.chunk_seq,
        "date": t.date,
        "start_time": t.start_time.isoformat(timespec="seconds"),
        "end_time": t.end_time.isoformat(timespec="seconds"),
        "duration_seconds": int(t.duration_seconds),
        "duration_actual_seconds": round(float(t.actual_duration_seconds), 3),
        "gap_seconds": round(float(t.gap_seconds), 3),
        "audio_sources": list(t.audio_sources),
        "model": t.model,
        "language": t.language,
        "incomplete": bool(t.incomplete),
        "huske_version": t.huske_version,
    }
    # Additive keys (imported recordings, meetings). Never shadow a core key,
    # and drop empty values so an absent title/device leaves no `null` behind.
    for key, value in (t.extra_frontmatter or {}).items():
        if key in front or value is None or value == "" or value == []:
            continue
        front[key] = list(value) if isinstance(value, (list, tuple)) else value
    body = t.body.strip() if t.body and t.body.strip() else "_(no speech detected)_"

    # One line per value: the app and the MCP service read this block with
    # line-based parsers, and PyYAML would fold a long meeting title at 80.
    fm = yaml.safe_dump(front, sort_keys=False, allow_unicode=True, width=1_000_000).rstrip("\n")
    return f"---\n{fm}\n---\n\n{_heading(t)}\n\n{body}\n"


def write_transcript(t: Transcript, target: Path, *, overwrite: bool = False) -> Path:
    """Atomically write the rendered transcript at ``target``.

    Returns the actual path written. By default this may differ from
    ``target`` if a collision was detected — live chunks never overwrite.
    ``overwrite=True`` replaces ``target`` instead: imported recordings have a
    deterministic session id, so a retry must rewrite the same files rather
    than leave disambiguated duplicates behind.
    """

    from huske.paths import disambiguate_if_collides  # local import dodges cycle

    target.parent.mkdir(parents=True, exist_ok=True)
    final = target if overwrite else disambiguate_if_collides(target)
    rendered = render_transcript(t)

    tmp = final.with_suffix(final.suffix + ".tmp")
    tmp.write_text(rendered, encoding="utf-8")
    os.replace(tmp, final)
    return final


def write_transcript_if_nonempty(
    t: Transcript, target: Path, *, overwrite: bool = False
) -> Path | None:
    """Write ``t`` only when it contains substantive transcript text.

    The renderer still understands empty transcripts for compatibility with
    older files and direct callers, but the live transcription pipeline should
    not turn an ASR result containing only whitespace into a persisted chunk.
    """
    if not t.body or not t.body.strip():
        return None
    return write_transcript(t, target, overwrite=overwrite)


def build_transcript_from_segments(
    *,
    session_id: str,
    chunk_seq: int,
    start_time: datetime,
    end_time: datetime,
    expected_duration_seconds: float,
    actual_duration_seconds: float,
    gap_seconds: float,
    audio_sources: list[str],
    model: str,
    language: str,
    incomplete: bool,
    text: str,
    segments: list[dict[str, Any]] | None = None,
    extra_frontmatter: dict[str, FrontmatterValue] | None = None,
) -> Transcript:
    return Transcript(
        session_id=session_id,
        chunk_seq=chunk_seq,
        start_time=start_time,
        end_time=end_time,
        duration_seconds=int(expected_duration_seconds),
        actual_duration_seconds=actual_duration_seconds,
        gap_seconds=gap_seconds,
        audio_sources=audio_sources,
        model=model,
        language=language,
        incomplete=incomplete,
        body=text,
        huske_version=__version__,
        segments=segments,
        extra_frontmatter=extra_frontmatter or None,
    )


_SOURCE_LABEL = {"microphone": "mic", "system": "system"}

# Cap so long single-source monologues still get periodic timestamp anchors
# rather than collapsing every interior segment behind one head timestamp.
_MAX_RUN_DURATION_SECONDS = 90.0


def _label_for(source: str, *, echo: bool = False, speaker: str | None = None) -> str:
    label = _SOURCE_LABEL.get(source, source)
    # Echo-annotation mode keeps the mic copy of speaker bleed but tags it so a
    # reader (and downstream tooling) can tell it apart from real mic speech.
    if echo:
        return f"{label} · echo"
    # A system line the call app named (huske/callnames, ADR 0015).
    return f"{label} · {speaker}" if speaker else label


def body_from_source_segments(
    chunk_start: datetime, segments: list[dict[str, Any]]
) -> str:
    """Render source segments as paragraphs prefixed with ``[HH:MM:SS · source]``.

    ``segments`` is a list of dicts with at least ``start`` (seconds offset
    inside the chunk's WAV), ``text``, and ``source``. Empty/whitespace-only
    text is skipped. Consecutive segments from the same source are grouped into
    a single paragraph so Whisper's internal segment boundaries do not dominate
    the rendered transcript; a run is also broken when it exceeds
    ``_MAX_RUN_DURATION_SECONDS`` so long monologues keep periodic timestamp
    anchors. Empty/missing ``source`` never merges with a neighboring run.
    A segment's optional ``speaker`` (a name from the call window) is written
    after the source — ``[HH:MM:SS · system · Ana Ruiz]`` — and a change of
    speaker starts a new run.
    Returns ``""`` if nothing remains. The live pipeline skips persistence in
    that case; the renderer still supports the legacy no-speech placeholder.
    """
    blocks: list[str] = []
    current_source: str | None = None
    current_echo: bool = False
    current_speaker: str | None = None
    current_ts: str | None = None
    current_run_start: float | None = None
    current_parts: list[str] = []

    def flush_current() -> None:
        nonlocal current_source, current_echo, current_speaker, current_ts
        nonlocal current_run_start, current_parts
        if current_source is None or current_ts is None or not current_parts:
            return
        source = _label_for(current_source, echo=current_echo, speaker=current_speaker)
        text = " ".join(current_parts)
        blocks.append(f"[{current_ts} · {source}] {text}")
        current_source = None
        current_echo = False
        current_speaker = None
        current_ts = None
        current_run_start = None
        current_parts = []

    for seg in segments:
        text = (seg.get("text") or "").strip()
        if not text:
            continue
        offset = float(seg.get("start", 0.0))
        ts = (chunk_start + timedelta(seconds=offset)).strftime("%H:%M:%S")
        source = str(seg.get("source", ""))
        echo = bool(seg.get("echo", False))
        raw_speaker = seg.get("speaker")
        speaker = raw_speaker if isinstance(raw_speaker, str) and raw_speaker else None
        run_too_long = (
            current_run_start is not None
            and offset - current_run_start > _MAX_RUN_DURATION_SECONDS
        )
        if (
            not source
            or current_source != source
            or echo != current_echo
            or speaker != current_speaker
            or run_too_long
        ):
            flush_current()
            current_source = source
            current_echo = echo
            current_speaker = speaker
            current_ts = ts
            current_run_start = offset
        current_parts.append(text)
    flush_current()
    return "\n\n".join(blocks)
