"""Skip the silent stretches of a source before it reaches the ASR model.

A chunk is speech-gated on the *combined* signal, so each per-source WAV can
still be mostly silence: the system channel while nobody remote talks, the
echo-cancelled mic while you listen, the up-to-a-minute pause before a chunk
closes. The models pay for that silence anyway — Whisper runs its encoder on
every 30 s window and can hallucinate on long quiet stretches, Parakeet decodes
every window — and the energy gate only drops the result afterwards.

:func:`plan_speech_crop` finds the voiced regions of one 16 kHz mono source
with a coarse energy detector, pads them generously (the cut must never clip a
word), and returns a :class:`CropPlan` that

* builds the compact audio the engine transcribes (regions back to back — the
  padding keeps real room tone between them), and
* maps the engine's timestamps back onto the source's own timeline, so the
  transcript, echo marking and wall-clock stamps are unchanged.

It errs toward keeping audio: when less than :data:`MIN_SAVED_FRACTION` of the
source would go, it returns ``None`` and the source is transcribed whole. A
source with no voiced frame at all gets a plan with no spans — nothing to
transcribe. Pure numpy; runs in the worker after echo cancellation.
"""

from __future__ import annotations

import bisect
from dataclasses import dataclass

import numpy as np
import numpy.typing as npt

NDArrayF32 = npt.NDArray[np.float32]

#: Analysis frame for the energy detector.
FRAME_SECONDS = 0.03
#: A frame is voiced above max(ABSOLUTE_GATE_DB, noise floor + MARGIN_DB),
#: capped at MAX_GATE_DB so a source that is nearly all speech (whose "quiet"
#: percentile is itself speech) never raises the gate over normal voices.
ABSOLUTE_GATE_DB = -55.0
MARGIN_DB = 9.0
MAX_GATE_DB = -42.0
#: The noise floor is this percentile of the frame levels.
NOISE_PERCENTILE = 10.0
#: Audio kept around each voiced run, so onsets and trailing syllables survive.
PAD_BEFORE_SECONDS = 0.5
PAD_AFTER_SECONDS = 0.8
#: Regions closer than this (after padding) are merged into one.
MERGE_GAP_SECONDS = 1.5
#: A region needs at least this much voiced audio; a lone click is dropped.
MIN_VOICED_SECONDS = 0.15
#: Below this saving the source is transcribed whole (no plan).
MIN_SAVED_FRACTION = 0.2
MIN_SAVED_SECONDS = 3.0

_EPS = 1e-10


@dataclass(frozen=True)
class Span:
    """``source[start:end]`` sits at ``compact[offset:offset + end - start]``."""

    start: int
    end: int
    offset: int

    @property
    def length(self) -> int:
        return self.end - self.start


@dataclass(frozen=True)
class CropPlan:
    """The voiced spans of one source and the compact audio built from them."""

    spans: tuple[Span, ...]
    total_samples: int
    sample_rate: int

    @property
    def kept_samples(self) -> int:
        return sum(s.length for s in self.spans)

    @property
    def kept_seconds(self) -> float:
        return self.kept_samples / self.sample_rate

    @property
    def total_seconds(self) -> float:
        return self.total_samples / self.sample_rate

    def compact(self, audio: NDArrayF32) -> NDArrayF32:
        """The spans of ``audio`` back to back."""
        if not self.spans:
            return np.zeros(0, dtype=np.float32)
        return np.ascontiguousarray(
            np.concatenate([audio[s.start : s.end] for s in self.spans]), dtype=np.float32
        )

    def to_source(self, start: float, end: float) -> tuple[float, float]:
        """Map a ``[start, end]`` (seconds, compact timeline) onto the source.

        A time exactly on the seam between two spans belongs to the later span
        for ``start`` and to the earlier one for ``end``, so a segment never
        swallows the silence that was cut out next to it.
        """
        src_start = self._map(start, after_seam=True)
        src_end = self._map(end, after_seam=False)
        return src_start, max(src_end, src_start)

    def _map(self, seconds: float, *, after_seam: bool) -> float:
        if not self.spans:
            return seconds
        sr = self.sample_rate
        pos = max(0.0, seconds * sr)
        offsets = [s.offset for s in self.spans]
        if after_seam:
            index = bisect.bisect_right(offsets, pos) - 1
        else:
            index = bisect.bisect_left(offsets, pos) - 1
        index = min(max(index, 0), len(self.spans) - 1)
        span = self.spans[index]
        inside = min(max(pos - span.offset, 0.0), float(span.length))
        return (span.start + inside) / sr


def frame_levels_db(audio: NDArrayF32, sample_rate: int) -> npt.NDArray[np.float64]:
    """RMS level of each :data:`FRAME_SECONDS` frame, in dBFS."""
    frame = max(1, round(sample_rate * FRAME_SECONDS))
    n = audio.size // frame
    if n == 0:
        return np.zeros(0, dtype=np.float64)
    blocks = audio[: n * frame].reshape(n, frame).astype(np.float64)
    rms = np.sqrt(np.mean(np.square(blocks), axis=1))
    levels: npt.NDArray[np.float64] = 20.0 * np.log10(np.maximum(rms, _EPS))
    return levels


def voiced_frames(levels_db: npt.NDArray[np.float64]) -> npt.NDArray[np.bool_]:
    """Which frames clear the adaptive gate."""
    if levels_db.size == 0:
        return np.zeros(0, dtype=bool)
    noise = float(np.percentile(levels_db, NOISE_PERCENTILE))
    gate = min(MAX_GATE_DB, max(ABSOLUTE_GATE_DB, noise + MARGIN_DB))
    mask: npt.NDArray[np.bool_] = levels_db >= gate
    return mask


def plan_speech_crop(audio: NDArrayF32, sample_rate: int = 16000) -> CropPlan | None:
    """The voiced spans of ``audio``, or ``None`` to transcribe it whole."""
    total = int(audio.size)
    if total == 0:
        return None
    frame = max(1, round(sample_rate * FRAME_SECONDS))
    mask = voiced_frames(frame_levels_db(audio, sample_rate))
    if mask.size == 0:
        return None  # shorter than a frame: not worth planning

    pad_before = round(PAD_BEFORE_SECONDS * sample_rate)
    pad_after = round(PAD_AFTER_SECONDS * sample_rate)
    merge_gap = round(MERGE_GAP_SECONDS * sample_rate)
    min_voiced = round(MIN_VOICED_SECONDS * sample_rate)

    # Runs of voiced frames -> padded sample ranges, each with its voiced length.
    edges = np.flatnonzero(np.diff(np.concatenate(([0], mask.astype(np.int8), [0]))))
    regions: list[list[int]] = []  # [start, end, voiced_samples]
    for run_start, run_end in zip(edges[0::2], edges[1::2], strict=True):
        start = max(0, int(run_start) * frame - pad_before)
        end = min(total, int(run_end) * frame + pad_after)
        voiced = (int(run_end) - int(run_start)) * frame
        if regions and start - regions[-1][1] < merge_gap:
            regions[-1][1] = max(regions[-1][1], end)
            regions[-1][2] += voiced
        else:
            regions.append([start, end, voiced])

    kept = [r for r in regions if r[2] >= min_voiced]
    spans: list[Span] = []
    offset = 0
    for start, end, _ in kept:
        spans.append(Span(start=start, end=end, offset=offset))
        offset += end - start

    saved = total - offset
    if spans and (saved < MIN_SAVED_FRACTION * total or saved < MIN_SAVED_SECONDS * sample_rate):
        return None
    return CropPlan(spans=tuple(spans), total_samples=total, sample_rate=sample_rate)
