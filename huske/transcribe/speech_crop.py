"""Skip the silent stretches of a source before it reaches the ASR model.

A chunk is speech-gated on the *combined* signal, so each per-source WAV can
still be mostly silence: the system channel while nobody remote talks, the
echo-cancelled mic while you listen, the pause before a chunk closes, or steady
ambient noise (fans, AC hum, hiss) that triggered an energy gate. The models
pay for that silence anyway — Whisper runs its encoder on every 30 s window and
can hallucinate on long quiet stretches, Parakeet/Cohere decode every window.

:func:`plan_speech_crop` finds the voiced regions of one mono source with a
voice-band (150-3800 Hz) energy + spectral-flatness detector, pads them
generously (the cut must never clip a word), and returns a :class:`CropPlan`
that

* builds the compact audio the engine transcribes (regions back to back — the
  padding keeps real room tone between them), and
* maps the engine's timestamps back onto the source's own timeline, so the
  transcript, echo marking and wall-clock stamps are unchanged.

:func:`wav_has_speech` / :func:`chunk_has_speech` run the exact same detector
directly over WAV files in pure NumPy (no resampling, no Metal/GPU), letting
the live loop and inbox skip completely silent chunks before waking up the ASR
worker or running echo cancellation.

It errs toward keeping audio: when less than :data:`MIN_SAVED_FRACTION` of the
source would go, it returns ``None`` and the source is transcribed whole. A
source with no voiced frame at all gets a plan with no spans — nothing to
transcribe.
"""

from __future__ import annotations

import bisect
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import numpy.typing as npt

NDArrayF32 = npt.NDArray[np.float32]

#: Analysis frame for the voice detector.
FRAME_SECONDS = 0.03
#: Voice formant band (Hz) and core harmonic sub-band (Hz).
VOICE_LOW_HZ = 150.0
VOICE_HIGH_HZ = 3800.0
VOICE_CORE_HIGH_HZ = 1000.0
#: The voice-band share is measured against VOICE_LOW_HZ..ANALYSIS_HIGH_HZ, not
#: the whole spectrum, so rumble/DC below the band and hiss above 8 kHz (absent
#: from 16 kHz ASR audio, present in 48 kHz chunk WAVs) can't veto speech.
ANALYSIS_HIGH_HZ = 8000.0
#: A frame is voiced above max(ABSOLUTE_GATE_DB, noise floor + MARGIN_DB) when
#: it also passes the voice-band spectral check. When most frames are already
#: voice-like (continuous speech where even p10 is speech), the gate is capped
#: at MAX_GATE_DB so steady speech never raises the gate over normal voices.
#: -58 dBFS on the voice-band level matches the earlier -55 dBFS whole-band
#: gate: band-limiting reads speech ~2-3 dB lower, and very quiet speakers must
#: not fall under the bar just because the level is measured in-band.
ABSOLUTE_GATE_DB = -58.0
MARGIN_DB = 6.0
MAX_GATE_DB = -42.0
#: The noise floor is this percentile of the frame levels.
NOISE_PERCENTILE = 10.0
#: Spectral voice-likeness gates: reject low-end hum, high-frequency hiss, and
#: broadband/pink/fan/brown stationary noise even above -42 dBFS.
MIN_VOICE_RATIO = 0.45
MAX_FLATNESS_BAND = 0.40
MAX_FLATNESS_LOW = 0.45
#: Frames whose full voice-band flatness is this peaky carry unmistakable
#: harmonic formants (e.g. high-F2 vowels like "i" in "Hi"), even when energy
#: shifts above 1 kHz.
STRONG_FORMANT_FLATNESS = 0.14
#: Minimum contiguous voiced run before padding/merging, so isolated 1-2 frame
#: stochastic noise dips or lone clicks never merge into fake speech regions.
MIN_RUN_SECONDS = 0.09
#: Audio kept around each voiced run, so onsets and trailing syllables survive.
PAD_BEFORE_SECONDS = 0.5
PAD_AFTER_SECONDS = 0.8
#: Regions closer than this (after padding) are merged into one.
MERGE_GAP_SECONDS = 1.5
#: A region needs at least this much voiced audio; a lone transient is dropped.
MIN_VOICED_SECONDS = 0.15
#: Below this saving the source is transcribed whole (no plan).
MIN_SAVED_FRACTION = 0.2
MIN_SAVED_SECONDS = 3.0

_EPS = 1e-10
_POWER_EPS = 1e-18
#: Streaming block size (seconds) for :func:`wav_has_speech`.
_SCAN_BLOCK_SECONDS = 30.0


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


def _spectral_flatness_2d(power: npt.NDArray[np.float64]) -> npt.NDArray[np.float64]:
    """Per-frame Wiener entropy along axis=1 (0 = tonal/harmonic, 1 = flat noise)."""
    p = power + _POWER_EPS
    mean = np.mean(p, axis=1)
    geom = np.exp(np.mean(np.log(p), axis=1))
    out: npt.NDArray[np.float64] = np.where(mean > _POWER_EPS, geom / np.maximum(mean, _POWER_EPS), 1.0)
    return out


def frame_voice_features(
    audio: NDArrayF32, sample_rate: int
) -> tuple[npt.NDArray[np.float64], npt.NDArray[np.bool_]]:
    """Return ``(voice_band_levels_db, spectral_ok)`` per :data:`FRAME_SECONDS` frame."""
    frame = max(1, round(sample_rate * FRAME_SECONDS))
    n = audio.size // frame
    if n == 0:
        return np.zeros(0, dtype=np.float64), np.zeros(0, dtype=bool)
    blocks = audio[: n * frame].reshape(n, frame).astype(np.float64)
    rms = np.sqrt(np.mean(np.square(blocks), axis=1))

    if frame < 64 or sample_rate < 4000:
        levels: npt.NDArray[np.float64] = 20.0 * np.log10(np.maximum(rms, _EPS))
        return levels, np.ones(n, dtype=bool)

    win = np.hanning(frame)
    spec = np.abs(np.fft.rfft(blocks * win, axis=1)) ** 2
    freqs = np.fft.rfftfreq(frame, 1.0 / sample_rate)
    band = (freqs >= VOICE_LOW_HZ) & (freqs <= VOICE_HIGH_HZ)
    low = (freqs >= VOICE_LOW_HZ) & (freqs <= VOICE_CORE_HIGH_HZ)
    if not np.any(band) or not np.any(low):
        levels = 20.0 * np.log10(np.maximum(rms, _EPS))
        return levels, np.ones(n, dtype=bool)

    analysis = (freqs >= VOICE_LOW_HZ) & (freqs <= ANALYSIS_HIGH_HZ)
    total_e = np.sum(spec, axis=1) + _POWER_EPS
    band_spec = spec[:, band]
    band_e = np.sum(band_spec, axis=1)
    # Level: the voice-band share of the whole frame. Voice check: the share of
    # the analysis range only, so out-of-band rumble/hiss can't veto it.
    ratio = band_e / (np.sum(spec[:, analysis], axis=1) + _POWER_EPS)

    flat_band = _spectral_flatness_2d(band_spec)
    flat_low = _spectral_flatness_2d(spec[:, low])

    band_rms = rms * np.sqrt(np.maximum(band_e / total_e, 0.0))
    levels = 20.0 * np.log10(np.maximum(band_rms, _EPS))
    spectral_ok: npt.NDArray[np.bool_] = (
        (ratio >= MIN_VOICE_RATIO)
        & (flat_band <= MAX_FLATNESS_BAND)
        & ((flat_low <= MAX_FLATNESS_LOW) | (flat_band <= STRONG_FORMANT_FLATNESS))
    )
    return levels, spectral_ok


def frame_levels_db(audio: NDArrayF32, sample_rate: int) -> npt.NDArray[np.float64]:
    """Voice-band RMS level of each :data:`FRAME_SECONDS` frame, in dBFS."""
    levels, _ = frame_voice_features(audio, sample_rate)
    return levels


def voiced_frames(
    levels_db: npt.NDArray[np.float64],
    spectral_ok: npt.NDArray[np.bool_] | None = None,
) -> npt.NDArray[np.bool_]:
    """Which frames clear the adaptive voice gate."""
    if levels_db.size == 0:
        return np.zeros(0, dtype=bool)
    noise = float(np.percentile(levels_db, NOISE_PERCENTILE))
    raw_gate = max(ABSOLUTE_GATE_DB, noise + MARGIN_DB)
    if spectral_ok is None:
        gate = min(MAX_GATE_DB, raw_gate)
        mask: npt.NDArray[np.bool_] = levels_db >= gate
        return mask
    # Cap at MAX_GATE_DB only when most frames are genuinely voice-like
    # (continuous uninterrupted speech where even p10 is speech), not when p10
    # is loud steady noise (fan, pink/brown noise).
    gate = min(MAX_GATE_DB, raw_gate) if float(np.mean(spectral_ok)) >= 0.5 else raw_gate
    mask = spectral_ok & (levels_db >= gate)
    return mask


def _spans_from_mask(
    mask: npt.NDArray[np.bool_],
    *,
    total: int,
    sample_rate: int,
    frame: int,
) -> tuple[Span, ...]:
    pad_before = round(PAD_BEFORE_SECONDS * sample_rate)
    pad_after = round(PAD_AFTER_SECONDS * sample_rate)
    merge_gap = round(MERGE_GAP_SECONDS * sample_rate)
    min_run_frames = max(1, round(MIN_RUN_SECONDS / FRAME_SECONDS))
    min_voiced = round(MIN_VOICED_SECONDS * sample_rate)

    # Runs of voiced frames -> filter out brief noise blips BEFORE padding and
    # merging, then pad and merge close runs into spans.
    edges = np.flatnonzero(np.diff(np.concatenate(([0], mask.astype(np.int8), [0]))))
    regions: list[list[int]] = []  # [start, end, voiced_samples]
    for run_start, run_end in zip(edges[0::2], edges[1::2], strict=True):
        run_frames = int(run_end) - int(run_start)
        if run_frames < min_run_frames:
            continue
        start = max(0, int(run_start) * frame - pad_before)
        end = min(total, int(run_end) * frame + pad_after)
        voiced = run_frames * frame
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
    return tuple(spans)


def plan_speech_crop(audio: NDArrayF32, sample_rate: int = 16000) -> CropPlan | None:
    """The voiced spans of ``audio``, or ``None`` to transcribe it whole."""
    total = int(audio.size)
    if total == 0:
        return None
    frame = max(1, round(sample_rate * FRAME_SECONDS))
    levels, spectral_ok = frame_voice_features(audio, sample_rate)
    if levels.size == 0:
        return None  # shorter than a frame: not worth planning

    mask = voiced_frames(levels, spectral_ok)
    spans = _spans_from_mask(mask, total=total, sample_rate=sample_rate, frame=frame)
    kept_samples = sum(s.length for s in spans)
    saved = total - kept_samples
    if spans and (saved < MIN_SAVED_FRACTION * total or saved < MIN_SAVED_SECONDS * sample_rate):
        return None
    return CropPlan(spans=spans, total_samples=total, sample_rate=sample_rate)


def wav_has_speech(path: str | Path) -> bool:
    """Fast streaming voice check over a WAV file without resampling or Metal.

    Returns ``False`` only when the audio is affirmatively read and contains no
    voiced spans. Fails open (returns ``True``) on unreadable files or clips
    shorter than one analysis frame so normal error/short-clip paths stay intact.
    """
    import soundfile as sf

    try:
        with sf.SoundFile(str(path)) as handle:
            sr = int(handle.samplerate)
            total = int(handle.frames)
            if total == 0:
                return False
            frame = max(1, round(sr * FRAME_SECONDS))
            if total < frame:
                return True
            block_frames = max(frame, (round(sr * _SCAN_BLOCK_SECONDS) // frame) * frame)
            all_levels: list[npt.NDArray[np.float64]] = []
            all_spectral: list[npt.NDArray[np.bool_]] = []
            carry = np.zeros(0, dtype=np.float32)
            while True:
                raw = handle.read(block_frames, dtype="float32", always_2d=True)
                if len(raw) == 0:
                    break
                mono = (
                    raw.mean(axis=1, dtype=np.float32)
                    if raw.shape[1] > 1
                    else np.ascontiguousarray(raw[:, 0], dtype=np.float32)
                )
                data = np.concatenate([carry, mono]) if carry.size else mono
                whole = (data.size // frame) * frame
                if whole:
                    lv, sp = frame_voice_features(data[:whole], sr)
                    if lv.size:
                        all_levels.append(lv)
                        all_spectral.append(sp)
                carry = data[whole:]
    except Exception:
        return True

    if not all_levels:
        return True
    levels = np.concatenate(all_levels)
    spectral = np.concatenate(all_spectral)
    mask = voiced_frames(levels, spectral)
    spans = _spans_from_mask(mask, total=total, sample_rate=sr, frame=frame)
    return bool(spans)


def chunk_has_speech(audio_paths: Mapping[str, str | Path]) -> bool:
    """True when at least one source WAV in a chunk contains voiced speech."""
    if not audio_paths:
        return False
    return any(wav_has_speech(p) for p in audio_paths.values())
