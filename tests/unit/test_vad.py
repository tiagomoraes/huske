"""Tests for the energy-based voice-activity detector."""

from __future__ import annotations

import numpy as np

from huske.capture.vad import EnergyVAD


def _blocks(audio: np.ndarray, sr: int, block_s: float) -> list[np.ndarray]:
    n = max(1, round(sr * block_s))
    return [audio[i : i + n] for i in range(0, len(audio) - n + 1, n)]


def _speech_fraction(audio: np.ndarray, sr: int = 48000, block_s: float = 0.05) -> float:
    vad = EnergyVAD(block_seconds=block_s)
    flags = [vad.is_speech(b) for b in _blocks(audio, sr, block_s)]
    return sum(flags) / len(flags) if flags else 0.0


def test_silence_is_not_speech() -> None:
    sr = 48000
    silence = np.zeros(sr * 3, dtype=np.float32)
    assert _speech_fraction(silence, sr) == 0.0


def test_low_level_noise_is_not_speech() -> None:
    sr = 48000
    rng = np.random.default_rng(0)
    noise = (rng.standard_normal(sr * 3) * 0.002).astype(np.float32)
    # A faint, steady noise floor must not register as speech (it would keep a
    # chunk open forever). Allow a tiny transient at the very start.
    assert _speech_fraction(noise, sr) < 0.05


def test_tone_burst_is_speech() -> None:
    sr = 48000
    t = np.arange(sr * 2, dtype=np.float32) / sr
    tone = (0.2 * np.sin(2 * np.pi * 200 * t)).astype(np.float32)
    assert _speech_fraction(tone, sr) > 0.9


def test_detects_silence_gap_between_speech() -> None:
    sr = 48000
    block_s = 0.05
    t = np.arange(sr, dtype=np.float32) / sr
    tone = (0.2 * np.sin(2 * np.pi * 200 * t)).astype(np.float32)
    gap = np.zeros(sr * 3, dtype=np.float32)  # 3 s of silence
    audio = np.concatenate([tone, gap, tone])

    vad = EnergyVAD(block_seconds=block_s, hangover_seconds=0.3)
    flags = [vad.is_speech(b) for b in _blocks(audio, sr, block_s)]

    # Longest run of non-speech should approximate the 3 s gap.
    longest = cur = 0
    for f in flags:
        cur = 0 if f else cur + 1
        longest = max(longest, cur)
    assert 2.0 <= longest * block_s <= 3.5


def test_hangover_bridges_micro_gaps() -> None:
    # A short inter-word gap (< hangover) stays "speech" so words aren't chopped.
    sr = 48000
    block_s = 0.05
    vad = EnergyVAD(block_seconds=block_s, hangover_seconds=0.4)
    t = np.arange(sr // 2, dtype=np.float32) / sr
    tone = (0.2 * np.sin(2 * np.pi * 200 * t)).astype(np.float32)
    for b in _blocks(tone, sr, block_s):
        vad.is_speech(b)
    # One 0.2 s silent block right after speech — within the hangover window.
    short_gap = np.zeros(round(sr * 0.2), dtype=np.float32)
    assert vad.is_speech(short_gap) is True


def test_loud_broadband_and_fan_noise_are_not_speech() -> None:
    from scipy.signal import butter, lfilter

    sr = 48000
    rng = np.random.default_rng(7)
    n = sr * 5

    white = (rng.standard_normal(n) * 10 ** (-30.0 / 20.0)).astype(np.float32)
    assert _speech_fraction(white, sr) == 0.0

    b_fan, a_fan = butter(2, 1200.0 / (sr / 2))
    fan = lfilter(b_fan, a_fan, rng.standard_normal(n))
    fan = (fan / np.sqrt(np.mean(fan**2)) * 10 ** (-30.0 / 20.0)).astype(np.float32)
    assert _speech_fraction(fan, sr) < 0.02

    b_brown, a_brown = butter(1, 150.0 / (sr / 2))
    brown = lfilter(b_brown, a_brown, rng.standard_normal(n))
    brown = (brown / np.sqrt(np.mean(brown**2)) * 10 ** (-30.0 / 20.0)).astype(np.float32)
    # Rumble looks voiced inside the voice band, so its onset may read as
    # speech for about a second until the noise floor catches up (as any noise
    # onset did with the plain energy gate) — but steady rumble never does.
    vad = EnergyVAD(sample_rate=sr, block_seconds=0.05)
    flags = [vad.is_speech(blk) for blk in _blocks(brown, sr, 0.05)]
    assert not any(flags[30:])  # quiet again within 1.5 s and stays quiet

    t = np.arange(n, dtype=np.float64) / sr
    hum = (0.04 * np.sin(2 * np.pi * 60.0 * t)).astype(np.float32)
    assert _speech_fraction(hum, sr) == 0.0

    b_hi, a_hi = butter(4, 4500.0 / (sr / 2), btype="high")
    hiss = lfilter(b_hi, a_hi, rng.standard_normal(n))
    hiss = (hiss / np.sqrt(np.mean(hiss**2)) * 10 ** (-30.0 / 20.0)).astype(np.float32)
    assert _speech_fraction(hiss, sr) == 0.0


def test_speech_on_top_of_steady_fan_noise_is_detected() -> None:
    from scipy.signal import butter, lfilter

    sr = 48000
    rng = np.random.default_rng(11)
    b, a = butter(2, 1200.0 / (sr / 2))
    fan = lfilter(b, a, rng.standard_normal(sr * 4))
    fan = (fan / np.sqrt(np.mean(fan**2)) * 10 ** (-35.0 / 20.0)).astype(np.float32)

    # 2 s fan-only, then 2 s harmonic voice at -22 dBFS over the fan.
    t = np.arange(sr * 2, dtype=np.float64) / sr
    voice = (
        0.06 * np.sin(2 * np.pi * 200.0 * t)
        + 0.04 * np.sin(2 * np.pi * 400.0 * t)
        + 0.02 * np.sin(2 * np.pi * 600.0 * t)
    ).astype(np.float32)
    audio = fan.copy()
    audio[sr * 2 :] += voice

    vad = EnergyVAD(sample_rate=sr, block_seconds=0.05)
    flags = [vad.is_speech(blk) for blk in _blocks(audio, sr, 0.05)]
    mid = len(flags) // 2
    assert sum(flags[:mid]) / mid < 0.05  # fan-only stretch stays silent
    assert sum(flags[mid:]) / (len(flags) - mid) > 0.8  # voice detected cleanly


def _harmonic_voice(sr: int, seconds: float, level_db: float) -> np.ndarray:
    t = np.arange(round(sr * seconds), dtype=np.float64) / sr
    voice = (
        0.06 * np.sin(2 * np.pi * 200.0 * t)
        + 0.04 * np.sin(2 * np.pi * 400.0 * t)
        + 0.02 * np.sin(2 * np.pi * 600.0 * t)
    )
    return (voice / np.sqrt(np.mean(voice**2)) * 10 ** (level_db / 20.0)).astype(np.float32)


def _band_noise(sr: int, n: int, level_db: float, *, low: float | None, high: float | None, seed: int) -> np.ndarray:
    from scipy.signal import butter, lfilter

    rng = np.random.default_rng(seed)
    if low is None:
        b, a = butter(4, float(high or 0) / (sr / 2))
    else:
        b, a = butter(4, low / (sr / 2), btype="high")
    x = lfilter(b, a, rng.standard_normal(n))
    return (x / np.sqrt(np.mean(x**2)) * 10 ** (level_db / 20.0)).astype(np.float32)


def test_speech_over_louder_out_of_band_noise_is_detected() -> None:
    """Rumble below the voice band or hiss above 8 kHz must not veto clear speech.

    Both sit far below the speech *inside* the voice band; only a whole-spectrum
    voice ratio would call these frames non-speech (and then also drag the
    noise floor up over the speaker).
    """
    sr = 48000
    for noise in (
        _band_noise(sr, sr * 4, -35.0, low=None, high=60.0, seed=21),  # HVAC/desk rumble
        _band_noise(sr, sr * 4, -35.0, low=10000.0, high=None, seed=22),  # high hiss
    ):
        audio = noise.copy()
        audio[sr * 2 :] += _harmonic_voice(sr, 2.0, -42.0)
        vad = EnergyVAD(sample_rate=sr, block_seconds=0.05)
        flags = [vad.is_speech(blk) for blk in _blocks(audio, sr, 0.05)]
        mid = len(flags) // 2
        assert sum(flags[:mid]) / mid < 0.05  # the noise alone stays silent
        assert sum(flags[mid:]) / (len(flags) - mid) > 0.8  # the voice is caught
