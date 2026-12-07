"""Skipping silence before ASR: detection, compaction and timestamp mapping."""

from __future__ import annotations

from typing import Any

import numpy as np
import pytest

from huske.transcribe.engines.base import Segment
from huske.transcribe.speech_crop import (
    PAD_AFTER_SECONDS,
    PAD_BEFORE_SECONDS,
    CropPlan,
    Span,
    plan_speech_crop,
)
from huske.transcribe.worker import _transcribe_source

SR = 16000


def _tone(seconds: float, level_db: float = -25.0, freq: float = 220.0) -> np.ndarray:
    t = np.arange(round(seconds * SR)) / SR
    amp = 10 ** (level_db / 20.0) * np.sqrt(2.0)
    return (amp * np.sin(2 * np.pi * freq * t)).astype(np.float32)


def _noise(seconds: float, level_db: float = -70.0, seed: int = 0) -> np.ndarray:
    rng = np.random.default_rng(seed)
    return (rng.normal(0.0, 10 ** (level_db / 20.0), round(seconds * SR))).astype(np.float32)


def _with_speech(total: float, bursts: list[tuple[float, float]], floor_db: float = -70.0):
    audio = _noise(total, floor_db)
    for start, end in bursts:
        a, b = round(start * SR), round(end * SR)
        audio[a:b] += _tone(end - start)[: b - a]
    return audio


def test_silent_source_has_nothing_to_transcribe() -> None:
    plan = plan_speech_crop(_noise(60.0), SR)
    assert plan is not None
    assert plan.spans == ()


def test_digital_silence_has_nothing_to_transcribe() -> None:
    plan = plan_speech_crop(np.zeros(SR * 30, dtype=np.float32), SR)
    assert plan is not None and plan.spans == ()


def test_dense_speech_is_transcribed_whole() -> None:
    audio = _with_speech(30.0, [(0.5, 29.5)])
    assert plan_speech_crop(audio, SR) is None


def test_voiced_regions_are_kept_with_padding() -> None:
    audio = _with_speech(120.0, [(10.0, 20.0), (80.0, 95.0)])
    plan = plan_speech_crop(audio, SR)
    assert plan is not None
    assert len(plan.spans) == 2
    first, second = plan.spans
    assert first.start / SR == pytest.approx(10.0 - PAD_BEFORE_SECONDS, abs=0.05)
    assert first.end / SR == pytest.approx(20.0 + PAD_AFTER_SECONDS, abs=0.05)
    assert second.start / SR == pytest.approx(80.0 - PAD_BEFORE_SECONDS, abs=0.05)
    assert plan.kept_seconds < 30.0
    compact = plan.compact(audio)
    assert compact.size == plan.kept_samples
    # The speech itself is all there.
    voiced = np.sum(np.abs(audio[round(10 * SR) : round(20 * SR)]))
    assert np.sum(np.abs(compact[: first.length])) >= voiced


def test_close_regions_merge_and_clicks_are_dropped() -> None:
    audio = _with_speech(120.0, [(10.0, 12.0), (13.0, 15.0), (60.0, 60.03)])
    plan = plan_speech_crop(audio, SR)
    assert plan is not None
    assert len(plan.spans) == 1  # the two close runs merged, the click dropped
    assert plan.spans[0].start / SR == pytest.approx(9.5, abs=0.05)
    assert plan.spans[0].end / SR == pytest.approx(15.8, abs=0.05)


def test_quiet_speech_in_a_quiet_room_is_kept() -> None:
    audio = _noise(90.0, -75.0)
    audio[round(40 * SR) : round(45 * SR)] += _tone(5.0, level_db=-48.0)
    plan = plan_speech_crop(audio, SR)
    assert plan is not None and len(plan.spans) == 1


def test_timestamps_map_back_to_the_source() -> None:
    plan = CropPlan(
        spans=(Span(start=10 * SR, end=20 * SR, offset=0), Span(start=80 * SR, end=95 * SR, offset=10 * SR)),
        total_samples=120 * SR,
        sample_rate=SR,
    )
    assert plan.to_source(2.0, 4.0) == pytest.approx((12.0, 14.0))
    assert plan.to_source(12.0, 13.5) == pytest.approx((82.0, 83.5))
    # A segment starting on the seam starts in the later span; one ending on
    # it ends in the earlier span.
    assert plan.to_source(10.0, 11.0)[0] == pytest.approx(80.0)
    assert plan.to_source(9.0, 10.0)[1] == pytest.approx(20.0)
    # A segment spanning the seam covers both sides (and the cut between).
    assert plan.to_source(9.0, 11.0) == pytest.approx((19.0, 81.0))
    # Past the end clamps to the last span's end.
    assert plan.to_source(30.0, 40.0) == pytest.approx((95.0, 95.0))


class _RecordingEngine:
    model_label = "fake"

    def __init__(self) -> None:
        self.calls: list[int] = []

    def transcribe(self, audio: Any) -> list[Segment]:
        self.calls.append(int(audio.size))
        return [Segment(start=1.0, end=2.0, text="olá")]


def test_worker_feeds_only_the_voiced_audio_and_restores_times() -> None:
    audio = _with_speech(120.0, [(80.0, 95.0)])
    engine = _RecordingEngine()
    segs = _transcribe_source(engine, audio, "system", skip_silence=True)
    assert engine.calls and engine.calls[0] < audio.size // 4
    assert segs[0].source == "system"
    assert segs[0].start == pytest.approx(80.0 - PAD_BEFORE_SECONDS + 1.0, abs=0.05)


def test_worker_skips_a_silent_source_without_calling_the_engine() -> None:
    engine = _RecordingEngine()
    assert _transcribe_source(engine, _noise(60.0), "system", skip_silence=True) == []
    assert engine.calls == []


def test_worker_transcribes_whole_when_disabled() -> None:
    audio = _with_speech(120.0, [(80.0, 95.0)])
    engine = _RecordingEngine()
    segs = _transcribe_source(engine, audio, "microphone", skip_silence=False)
    assert engine.calls == [audio.size]
    assert segs[0].start == 1.0 and segs[0].source == "microphone"
