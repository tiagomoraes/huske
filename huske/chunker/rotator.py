"""Chunk rotator: drives WAV writers, hands off at chunk boundaries.

Each chunk has one WAV per audio source ("microphone", "system"). Writers are
opened lazily on the first ``write_block`` per source, so a chunk where only
one source produced audio yields only one WAV.

Threading model: the ``CaptureCoordinator`` mixer thread (see
``capture.coordinator``) calls ``write_block`` once per drained source per
tick. Rotation is checked on every block. The coordinator also calls
``finalize_current`` on graceful stop.

Callbacks (``on_finalized``, ``on_event``) are invoked from the mixer
thread — implementations must be thread-safe.
"""

from __future__ import annotations

import struct
import threading
from collections import deque
from collections.abc import Callable
from datetime import datetime, timedelta
from pathlib import Path

import numpy as np
import numpy.typing as npt
import soundfile as sf

from huske import paths
from huske.config import RuntimeConfig
from huske.models import AudioChunk, ChunkState

#: Seconds of pre-speech audio buffered while idle so a chunk never clips the
#: opening syllable when speech-gating triggers after onset debounce.
DEFAULT_PRE_ROLL_SECONDS = 0.5
#: Seconds of room tone kept after the last speech block when trimming the long
#: trailing silence that accumulated while waiting for `silence_split_seconds`.
DEFAULT_TRAILING_SILENCE_SECONDS = 1.0
#: Minimum total voiced duration in a speech-gated chunk; shorter blips (coughs,
#: transient knocks) are discarded without queueing a transcription job.
DEFAULT_MIN_SPEECH_SECONDS = 0.25


def _truncate_wav_frames(path: Path, max_frames: int) -> bool:
    """Trim a closed RIFF/WAVE file in place to at most ``max_frames`` frames.

    Walks the RIFF subchunks so non-canonical headers (e.g. extra metadata
    chunks) are handled safely. Returns True iff the file was shortened.
    """
    if max_frames <= 0:
        return False
    try:
        with path.open("r+b") as fh:
            header = fh.read(12)
            if len(header) < 12 or header[:4] != b"RIFF" or header[8:12] != b"WAVE":
                return False
            block_align: int | None = None
            data_size_pos: int | None = None
            data_offset: int | None = None
            data_size: int | None = None
            while True:
                sub = fh.read(8)
                if len(sub) < 8:
                    break
                chunk_id = sub[:4]
                chunk_size = struct.unpack("<I", sub[4:8])[0]
                payload_pos = fh.tell()
                if chunk_id == b"fmt " and chunk_size >= 14:
                    fmt_bytes = fh.read(14)
                    block_align = struct.unpack_from("<H", fmt_bytes, 12)[0]
                elif chunk_id == b"data":
                    data_size_pos = payload_pos - 4
                    data_offset = payload_pos
                    data_size = chunk_size
                    break
                # Chunks are word-aligned (padded by 1 byte if odd size).
                fh.seek(payload_pos + chunk_size + (chunk_size & 1))

            if (
                block_align is None
                or block_align <= 0
                or data_size_pos is None
                or data_offset is None
                or data_size is None
            ):
                return False

            new_data_size = max_frames * block_align
            if new_data_size >= data_size:
                return False

            new_file_end = data_offset + new_data_size
            fh.truncate(new_file_end)
            fh.seek(data_size_pos)
            fh.write(struct.pack("<I", new_data_size))
            fh.seek(4)
            fh.write(struct.pack("<I", new_file_end - 8))
            return True
    except OSError:
        return False


class ChunkRotator:
    """Owns the current per-source WAV writers and the current chunk metadata."""

    def __init__(
        self,
        cfg: RuntimeConfig,
        session_id: str,
        on_finalized: Callable[[AudioChunk], None],
        on_event: Callable[[str, str], None] | None = None,
        default_audio_sources: list[str] | None = None,
        *,
        pre_roll_seconds: float = DEFAULT_PRE_ROLL_SECONDS,
        trailing_silence_seconds: float = DEFAULT_TRAILING_SILENCE_SECONDS,
        min_speech_seconds: float = DEFAULT_MIN_SPEECH_SECONDS,
    ) -> None:
        self._cfg = cfg
        self._session_id = session_id
        self._on_finalized = on_finalized
        self._on_event = on_event or (lambda _sev, _msg: None)
        self._default_audio_sources = list(default_audio_sources or ["microphone", "system"])

        self._lock = threading.Lock()
        self._writers: dict[str, sf.SoundFile] = {}
        self._chunk_paths: dict[str, Path] = {}
        self._frames_written: dict[str, int] = {}
        self._last_speech_frames: dict[str, int] = {}
        self._speech_frames_written: dict[str, int] = {}
        self._chunk_seq = 0
        self._chunk_started_at: datetime | None = None
        self._closed = False

        # Speech-gated segmentation state (see `write_block`).
        self._speech_gated = bool(cfg.speech_gated)
        self._silence_split_seconds = float(cfg.silence_split_seconds)
        self._last_speech_at: datetime | None = None
        self._pre_roll_max_frames = max(0, round(pre_roll_seconds * cfg.sample_rate))
        self._trailing_silence_frames = max(0, round(trailing_silence_seconds * cfg.sample_rate))
        self._min_speech_frames = max(0, round(min_speech_seconds * cfg.sample_rate))
        self._pre_roll: dict[str, deque[tuple[datetime, npt.NDArray[np.float32]]]] = {}
        self._pre_roll_frames: dict[str, int] = {}

    @property
    def current_chunk_seq(self) -> int:
        return self._chunk_seq

    @property
    def chunk_started_at(self) -> datetime | None:
        return self._chunk_started_at

    @property
    def next_rotation_at(self) -> datetime | None:
        if self._chunk_started_at is None:
            return None
        return self._chunk_started_at + timedelta(seconds=self._cfg.chunk_seconds)

    def write_block(
        self,
        block: npt.NDArray[np.float32],
        source: str = "microphone",
        now: datetime | None = None,
        is_speech: bool = True,
    ) -> None:
        """Append ``block`` (mono float32) to the writer for ``source``.

        With ``speech_gated`` on, ``is_speech`` (computed once per mixer tick on
        the combined signal) drives segmentation: a chunk opens on the first
        speech block, stays open across short gaps, and closes after
        ``silence_split_seconds`` of continuous silence — so a long quiet period
        produces no file and a conversation isn't cut at a fixed clock tick.
        ``chunk_seconds`` is then only a safety cap on an unbroken monologue.

        With ``speech_gated`` off, this is the legacy behavior: open
        immediately and rotate strictly when ``chunk_seconds`` elapses
        (``is_speech`` ignored).
        """
        if self._closed:
            return
        when = now or datetime.now().astimezone()

        with self._lock:
            if self._speech_gated:
                self._write_block_gated(block, source, when, is_speech)
            else:
                self._write_block_legacy(block, source, when)

    def _write_block_legacy(
        self, block: npt.NDArray[np.float32], source: str, when: datetime
    ) -> None:
        # Rotate first if the elapsed budget is exhausted — the boundary block
        # becomes the first block of the new chunk.
        if self._chunk_started_at is not None:
            elapsed = (when - self._chunk_started_at).total_seconds()
            if elapsed >= self._cfg.chunk_seconds:
                self._close_current(when)
        if self._chunk_started_at is None:
            self._open_new_chunk(when)
        self._append(source, block)

    def _write_block_gated(
        self,
        block: npt.NDArray[np.float32],
        source: str,
        when: datetime,
        is_speech: bool,
    ) -> None:
        if self._chunk_started_at is None:
            # Idle: don't record silence to disk, but keep a tiny pre-roll
            # buffer so the opening syllable isn't clipped by onset debounce.
            if not is_speech:
                self._push_pre_roll(source, when, block)
                return
            self._open_new_chunk_with_pre_roll(when)
        else:
            silence = (
                (when - self._last_speech_at).total_seconds()
                if self._last_speech_at is not None
                else 0.0
            )
            elapsed = (when - self._chunk_started_at).total_seconds()
            if silence >= self._silence_split_seconds:
                # A real pause in speech: finalize (trimming trailing silence)
                # and go idle. The next speech block starts a fresh chunk.
                self._close_current(when)
                if not is_speech:
                    self._push_pre_roll(source, when, block)
                    return
                self._open_new_chunk(when)
            elif elapsed >= self._cfg.chunk_seconds:
                # Safety cap on an unbroken monologue: rotate seamlessly, or go
                # idle if the cap was reached during silence.
                self._close_current(when)
                if not is_speech:
                    self._push_pre_roll(source, when, block)
                    return
                self._open_new_chunk(when)
            elif is_speech:
                self._last_speech_at = when

        self._append(source, block, is_speech=is_speech)

    def _append(
        self,
        source: str,
        block: npt.NDArray[np.float32],
        *,
        is_speech: bool = True,
    ) -> None:
        writer = self._writers.get(source)
        if writer is None:
            writer = self._open_writer_for_source(source)
        writer.write(block)
        n = int(block.shape[0])
        total = self._frames_written.get(source, 0) + n
        self._frames_written[source] = total
        if is_speech:
            self._last_speech_frames[source] = total
            self._speech_frames_written[source] = self._speech_frames_written.get(source, 0) + n

    def _push_pre_roll(
        self, source: str, when: datetime, block: npt.NDArray[np.float32]
    ) -> None:
        if self._pre_roll_max_frames <= 0 or block.shape[0] == 0:
            return
        q = self._pre_roll.get(source)
        if q is None:
            q = deque()
            self._pre_roll[source] = q
            self._pre_roll_frames[source] = 0
        q.append((when, block.copy()))
        self._pre_roll_frames[source] += int(block.shape[0])
        while len(q) > 1 and self._pre_roll_frames[source] > self._pre_roll_max_frames:
            _, dropped = q.popleft()
            self._pre_roll_frames[source] -= int(dropped.shape[0])

    def _clear_pre_roll(self) -> None:
        self._pre_roll.clear()
        self._pre_roll_frames.clear()

    def _open_new_chunk_with_pre_roll(self, when: datetime) -> None:
        pre_starts = [q[0][0] for q in self._pre_roll.values() if q]
        chunk_start = min(pre_starts) if pre_starts else when
        self._open_new_chunk(chunk_start, last_speech_at=when)
        buffered = [(src, list(q), self._pre_roll_frames.get(src, 0)) for src, q in self._pre_roll.items() if q]
        self._clear_pre_roll()
        max_pre_frames = max((frames for _, _, frames in buffered), default=0)
        for src, blocks, frames in buffered:
            # Keep multi-source WAVs sample-aligned when one source activated
            # partway through the idle pre-roll window.
            if frames < max_pre_frames:
                self._append(
                    src,
                    np.zeros(max_pre_frames - frames, dtype=np.float32),
                    is_speech=False,
                )
            for _ts, blk in blocks:
                self._append(src, blk, is_speech=False)

    def finalize_current(self, now: datetime | None = None) -> None:
        """Close the current chunk (e.g., on graceful stop). Safe to call multiple times."""
        when = now or datetime.now().astimezone()
        with self._lock:
            self._clear_pre_roll()
            if self._chunk_started_at is None:
                self._closed = True
                return
            self._close_current(when)
            self._closed = True

    def pause_current(self, now: datetime | None = None) -> bool:
        """Close the current chunk for a user pause, but allow later resume."""
        when = now or datetime.now().astimezone()
        with self._lock:
            self._clear_pre_roll()
            if self._closed or self._chunk_started_at is None:
                return False
            self._close_current(when)
            return True

    @property
    def closed(self) -> bool:
        return self._closed

    def set_default_audio_sources(self, sources: list[str]) -> None:
        """Update the default audio_sources tag for newly-opened chunks."""
        with self._lock:
            self._default_audio_sources = list(sources)

    # ------------------------------------------------------------------ inner

    def _open_new_chunk(
        self, when: datetime, *, last_speech_at: datetime | None = None
    ) -> None:
        self._chunk_seq += 1
        self._chunk_started_at = when
        # Reset the silence timer so a just-opened chunk never immediately
        # splits (matters for the max-cap seamless-rotation path).
        self._last_speech_at = last_speech_at if last_speech_at is not None else when
        self._writers = {}
        self._chunk_paths = {}
        self._frames_written = {}
        self._last_speech_frames = {}
        self._speech_frames_written = {}

    def _open_writer_for_source(self, source: str) -> sf.SoundFile:
        assert self._chunk_started_at is not None
        path = paths.audio_chunk_path(
            self._cfg,
            self._session_id,
            self._chunk_seq,
            self._chunk_started_at,
            source=source,
        )
        path.parent.mkdir(parents=True, exist_ok=True)
        writer = sf.SoundFile(
            str(path),
            mode="w",
            samplerate=self._cfg.sample_rate,
            channels=1,
            subtype="PCM_16",
        )
        self._writers[source] = writer
        self._chunk_paths[source] = path
        self._frames_written.setdefault(source, 0)
        return writer

    def _close_current(self, when: datetime) -> None:
        assert self._chunk_started_at is not None

        for writer in self._writers.values():
            writer.close()

        # In speech-gated mode, drop brief false-trigger blips (cough, knock)
        # before they ever reach the transcription worker.
        if self._speech_gated and self._min_speech_frames > 0:
            max_speech = max(self._speech_frames_written.values(), default=0)
            if max_speech < self._min_speech_frames:
                for p in self._chunk_paths.values():
                    p.unlink(missing_ok=True)
                self._chunk_seq = max(0, self._chunk_seq - 1)
                self._writers = {}
                self._chunk_paths = {}
                self._frames_written = {}
                self._last_speech_frames = {}
                self._speech_frames_written = {}
                self._chunk_started_at = None
                voiced_s = max_speech / float(self._cfg.sample_rate)
                self._on_event(
                    "info",
                    f"discarded brief non-speech audio ({voiced_s:.2f}s voiced)",
                )
                return

        # Trim trailing dead silence accumulated while waiting for
        # `silence_split_seconds`, keeping a short margin after the last speech
        # block across all sources so mic and system stay frame-aligned.
        trimmed = False
        if self._speech_gated:
            max_speech_end = max(self._last_speech_frames.values(), default=0)
            if max_speech_end > 0:
                keep_frames = max_speech_end + self._trailing_silence_frames
                for src, p in self._chunk_paths.items():
                    if self._frames_written.get(src, 0) > keep_frames:
                        if _truncate_wav_frames(p, keep_frames):
                            self._frames_written[src] = keep_frames
                            trimmed = True

        # Sources that actually received frames, ordered by `default_audio_sources`
        # (anything unexpected appended at the end).
        sources_used: list[str] = []
        for s in self._default_audio_sources:
            if s in self._chunk_paths:
                sources_used.append(s)
        for s in self._chunk_paths:
            if s not in sources_used:
                sources_used.append(s)

        max_frames = max(self._frames_written.values()) if self._frames_written else 0
        actual = max_frames / float(self._cfg.sample_rate)
        chunk_end = (
            self._chunk_started_at + timedelta(seconds=actual)
            if trimmed
            else when
        )

        primary_path = (
            self._chunk_paths[sources_used[0]]
            if sources_used
            else Path()
        )

        # In speech-gated mode a chunk closes on a real pause (or the cap), so
        # its natural length IS its full length — it is not a truncated
        # ("partial"/incomplete) chunk the way a short legacy fixed-interval
        # chunk would be. Setting expected == actual makes ``is_partial`` False
        # and reports the recorded length as ``duration_seconds``. Recovery
        # still marks its chunks incomplete explicitly.
        expected = actual if self._speech_gated else self._cfg.chunk_seconds

        chunk = AudioChunk(
            chunk_seq=self._chunk_seq,
            session_id=self._session_id,
            start_time=self._chunk_started_at,
            expected_duration_seconds=expected,
            audio_path=primary_path,
            audio_paths=dict(self._chunk_paths),  # type: ignore[arg-type]
            audio_sources=list(sources_used),  # type: ignore[arg-type]
            end_time=chunk_end,
            actual_duration_seconds=actual,
            state=ChunkState.FINALIZED,
        )

        self._writers = {}
        self._chunk_paths = {}
        self._frames_written = {}
        self._last_speech_frames = {}
        self._speech_frames_written = {}
        self._chunk_started_at = None

        names = ", ".join(p.name for p in chunk.audio_paths.values())
        self._on_event(
            "info",
            f"chunk {chunk.chunk_seq} finalized ({actual:.1f}s) → {names or chunk.audio_path.name}",
        )
        self._on_finalized(chunk)
