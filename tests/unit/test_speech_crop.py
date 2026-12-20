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


def test_loud_stationary_noises_above_minus_42db_are_discarded() -> None:
    """Steady white, fan, pink noise, hum, and hiss above -42 dBFS produce no spans.

    Strong brown rumble is deliberately not on this list: inside the voice band
    it looks like a voiced spectral tilt, and the only check that told it apart
    (a whole-spectrum voice ratio) also discarded real speech spoken over
    rumble. The crop keeps such audio (as before this detector existed); the
    capture VAD still never opens a chunk on steady rumble alone.
    """
    from scipy.signal import butter, lfilter

    rng = np.random.default_rng(99)
    dur = 30.0
    n = round(dur * SR)

    white = (rng.standard_normal(n) * 10 ** (-30.0 / 20.0)).astype(np.float32)

    b_fan, a_fan = butter(2, 1200.0 / (SR / 2))
    fan = lfilter(b_fan, a_fan, rng.standard_normal(n))
    fan = (fan / np.sqrt(np.mean(fan**2)) * 10 ** (-30.0 / 20.0)).astype(np.float32)

    b_pink, a_pink = butter(1, 500.0 / (SR / 2))
    pink = lfilter(b_pink, a_pink, rng.standard_normal(n))
    pink = (pink / np.sqrt(np.mean(pink**2)) * 10 ** (-30.0 / 20.0)).astype(np.float32)

    t = np.arange(n, dtype=np.float64) / SR
    hum = (0.04 * np.sin(2 * np.pi * 60.0 * t)).astype(np.float32)

    b_hi, a_hi = butter(4, 4500.0 / (SR / 2), btype="high")
    hiss = lfilter(b_hi, a_hi, rng.standard_normal(n))
    hiss = (hiss / np.sqrt(np.mean(hiss**2)) * 10 ** (-30.0 / 20.0)).astype(np.float32)

    for label, sig in [
        ("white", white),
        ("fan", fan),
        ("pink", pink),
        ("hum", hum),
        ("hiss", hiss),
    ]:
        plan = plan_speech_crop(sig, SR)
        assert plan is not None and plan.spans == (), f"{label} noise should be skipped"


def test_speech_over_loud_fan_noise_is_kept_and_fan_stretches_dropped() -> None:
    from scipy.signal import butter, lfilter

    rng = np.random.default_rng(17)
    n = SR * 60
    b, a = butter(2, 1200.0 / (SR / 2))
    fan = lfilter(b, a, rng.standard_normal(n))
    fan = (fan / np.sqrt(np.mean(fan**2)) * 10 ** (-35.0 / 20.0)).astype(np.float32)

    # 4 s of harmonic voice at -22 dBFS placed at t=25..29 s.
    t = np.arange(SR * 4, dtype=np.float64) / SR
    voice = (
        0.06 * np.sin(2 * np.pi * 220.0 * t)
        + 0.04 * np.sin(2 * np.pi * 440.0 * t)
        + 0.02 * np.sin(2 * np.pi * 660.0 * t)
    ).astype(np.float32)
    audio = fan.copy()
    audio[SR * 25 : SR * 29] += voice

    plan = plan_speech_crop(audio, SR)
    assert plan is not None
    assert len(plan.spans) == 1
    assert plan.kept_seconds < 10.0  # >50 s of fan noise cropped out
    assert plan.spans[0].start / SR == pytest.approx(25.0 - PAD_BEFORE_SECONDS, abs=0.1)
    assert plan.spans[0].end / SR == pytest.approx(29.0 + PAD_AFTER_SECONDS, abs=0.1)


def test_scattered_short_clicks_never_merge_into_voiced_span() -> None:
    """Repeated 30 ms blips spaced 0.4 s apart must not accumulate into a fake span."""
    audio = _noise(20.0, -70.0)
    for sec in np.arange(1.0, 19.0, 0.4):
        a = round(float(sec) * SR)
        b = a + round(0.03 * SR)
        audio[a:b] += _tone(0.03, level_db=-20.0)[: b - a]
    plan = plan_speech_crop(audio, SR)
    assert plan is not None and plan.spans == ()


def test_wav_and_chunk_has_speech(tmp_path: Any) -> None:
    import soundfile as sf

    from huske.transcribe.speech_crop import chunk_has_speech, wav_has_speech

    silent_48k = tmp_path / "silent.wav"
    sf.write(str(silent_48k), np.zeros(48000 * 3, dtype=np.float32), 48000, subtype="PCM_16")
    assert wav_has_speech(silent_48k) is False

    voiced_48k = tmp_path / "voiced.wav"
    t = np.arange(48000 * 3, dtype=np.float32) / 48000
    sig = (0.15 * np.sin(2 * np.pi * 220.0 * t)).astype(np.float32)
    sf.write(str(voiced_48k), sig, 48000, subtype="PCM_16")
    assert wav_has_speech(voiced_48k) is True

    # Missing file fails open so normal error paths still run.
    assert wav_has_speech(tmp_path / "missing.wav") is True

    assert chunk_has_speech({"microphone": silent_48k, "system": silent_48k}) is False
    assert chunk_has_speech({"microphone": silent_48k, "system": voiced_48k}) is True
    assert chunk_has_speech({}) is False


def _harmonic_voice(sr: int, seconds: float, level_db: float) -> np.ndarray:
    t = np.arange(round(sr * seconds), dtype=np.float64) / sr
    voice = (
        0.06 * np.sin(2 * np.pi * 220.0 * t)
        + 0.04 * np.sin(2 * np.pi * 440.0 * t)
        + 0.02 * np.sin(2 * np.pi * 660.0 * t)
    )
    return (voice / np.sqrt(np.mean(voice**2)) * 10 ** (level_db / 20.0)).astype(np.float32)


def test_speech_over_louder_rumble_is_kept() -> None:
    """Sub-band rumble louder than the speaker must not make the crop drop them."""
    from scipy.signal import butter, lfilter

    rng = np.random.default_rng(31)
    n = SR * 20
    b, a = butter(4, 60.0 / (SR / 2))
    rumble = lfilter(b, a, rng.standard_normal(n))
    audio = (rumble / np.sqrt(np.mean(rumble**2)) * 10 ** (-35.0 / 20.0)).astype(np.float32)
    audio[SR * 8 : SR * 13] += _harmonic_voice(SR, 5.0, -42.0)

    plan = plan_speech_crop(audio, SR)
    assert plan is not None and len(plan.spans) == 1
    assert plan.spans[0].start / SR == pytest.approx(8.0 - PAD_BEFORE_SECONDS, abs=0.1)
    assert plan.spans[0].end / SR == pytest.approx(13.0 + PAD_AFTER_SECONDS, abs=0.1)


def test_wav_with_hiss_above_the_asr_band_still_has_speech(tmp_path: Any) -> None:
    """48 kHz chunk WAVs carry 8-24 kHz hiss that 16 kHz ASR audio never sees."""
    import soundfile as sf
    from scipy.signal import butter, lfilter

    from huske.transcribe.speech_crop import wav_has_speech

    sr = 48000
    rng = np.random.default_rng(32)
    b, a = butter(4, 10000.0 / (sr / 2), btype="high")
    hiss = lfilter(b, a, rng.standard_normal(sr * 3))
    audio = (hiss / np.sqrt(np.mean(hiss**2)) * 10 ** (-35.0 / 20.0)).astype(np.float32)
    audio += _harmonic_voice(sr, 3.0, -40.0)
    path = tmp_path / "hiss_and_voice.wav"
    sf.write(str(path), audio, sr, subtype="PCM_16")
    assert wav_has_speech(path) is True
