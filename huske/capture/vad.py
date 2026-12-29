"""Lightweight voice-activity detection for speech-gated segmentation.

This is a coarse, low-CPU gate that runs on the mixer thread per ~50 ms block
with pure NumPy (no model download, no Metal/GPU). Its jobs are:

1. Decide when a chunk may open (speech started) without opening on steady
   ambient noise (fans, AC hum, hiss, white/pink noise) or brief clicks.
2. Feed the "how long since speech" timer that splits files on a real pause.

Each block is evaluated in the human voice formant band (150-3800 Hz):

* **Voice-band RMS** against an **adaptive noise floor** (fast drop when the
  room gets quieter, faster rise on spectrally flat non-speech noise such as a
  laptop fan ramping up, and very slow rise during speech so a monologue never
  drags the floor up).
* **Voice-band energy ratio & spectral flatness** (Wiener entropy across
  150-3800 Hz and 150-1000 Hz) to reject broadband hiss, fan/AC noise, low-end
  rumble, and high-frequency transients while keeping voiced speech and quiet
  voices.
* **Onset debounce & hangover** to reject lone clicks while bridging micro-gaps
  between words and unvoiced consonants.
"""

from __future__ import annotations

import math

import numpy as np
import numpy.typing as npt

NDArrayF32 = npt.NDArray[np.float32]

_EPS = 1e-9
_POWER_EPS = 1e-18

#: Voice formant band used for capture gating (Hz). Covers fundamental + F1/F2
#: formants while excluding <150 Hz AC hum/desk rumble and >3800 Hz hiss.
VOICE_LOW_HZ = 150.0
VOICE_HIGH_HZ = 3800.0
#: Core voiced harmonic sub-band (Hz) — differentiates voiced vowels from
#: low-passed fan/pink noise that rolls off above ~1 kHz.
VOICE_CORE_HIGH_HZ = 1000.0
#: The voice-band share is measured against VOICE_LOW_HZ..ANALYSIS_HIGH_HZ, not
#: the whole spectrum: rumble/DC below the band and hiss above 8 kHz (which the
#: 16 kHz ASR audio never contains) must not outweigh speech that sits clearly
#: above the in-band noise.
ANALYSIS_HIGH_HZ = 8000.0


def _to_db(x: float) -> float:
    return 20.0 * math.log10(max(x, _EPS))


def _spectral_flatness(power: npt.NDArray[np.float64]) -> float:
    """Wiener entropy of a non-empty power-spectrum slice (0 = tonal, 1 = flat noise)."""
    p = power + _POWER_EPS
    mean = float(np.mean(p))
    if mean <= _POWER_EPS:
        return 1.0
    return float(math.exp(float(np.mean(np.log(p)))) / mean)


class EnergyVAD:
    """Adaptive voice-band speech/non-speech classifier over mono float32 blocks."""

    def __init__(
        self,
        *,
        sample_rate: int = 48000,
        margin_db: float = 9.0,
        absolute_gate_db: float = -58.0,
        attack_seconds: float = 0.15,
        hangover_seconds: float = 0.5,
        block_seconds: float = 0.05,
        floor_attack: float = 0.5,
        floor_release: float = 0.0015,
        noise_floor_release: float = 0.08,
        min_voice_ratio: float = 0.45,
        max_flatness_band: float = 0.45,
        max_flatness_low: float = 0.45,
        strong_formant_flatness: float = 0.14,
    ) -> None:
        # Gate is max(absolute floor, noise floor + margin) — the absolute floor
        # keeps near-digital-silence from ever counting as speech. -58 dBFS on
        # the voice-band level is the same physical bar as the old -55 dBFS on
        # the whole-band RMS: band-limiting reads speech ~2-3 dB lower.
        self._sample_rate = max(1, int(sample_rate))
        self._margin_db = margin_db
        self._absolute_gate_db = absolute_gate_db
        # Onset debounce: speech must clear the gate for this many consecutive
        # blocks before it counts. A lone transient (keyboard click, fan tick,
        # a chair creak) is rejected, so it can't keep resetting the
        # silence-split timer and stop a real pause from ever being detected.
        self._attack_blocks = max(1, round(attack_seconds / block_seconds))
        self._hangover_blocks = max(1, round(hangover_seconds / block_seconds))
        # Asymmetric floor tracker: drop quickly toward a new (lower) quiet
        # level, rise slowly during speech so sustained speech doesn't drag the
        # floor up, and rise faster on confirmed non-speech noise (e.g. a fan
        # spinning up) so steady noise re-calibrates in ~1 s instead of ~30 s.
        self._floor_attack = floor_attack
        self._floor_release = floor_release
        self._noise_floor_release = noise_floor_release
        self._min_voice_ratio = min_voice_ratio
        self._max_flatness_band = max_flatness_band
        self._max_flatness_low = max_flatness_low
        self._strong_formant_flatness = strong_formant_flatness
        self._floor = 10 ** (absolute_gate_db / 20.0)
        self._above = 0
        self._hang = 0
        # Cached Hann window and FFT band masks for the most recent block size.
        self._fft_cache_n = 0
        self._hann: npt.NDArray[np.float64] | None = None
        self._band_mask: npt.NDArray[np.bool_] | None = None
        self._low_mask: npt.NDArray[np.bool_] | None = None
        self._analysis_mask: npt.NDArray[np.bool_] | None = None

    def _voice_features(self, block: NDArrayF32) -> tuple[float, bool]:
        """Return ``(voice_band_rms, spectral_ok)`` for ``block``."""
        x = block.astype(np.float64, copy=False)
        rms = float(np.sqrt(np.mean(np.square(x))))
        if rms <= _EPS:
            return 0.0, False

        n = int(x.size)
        # Need enough frequency resolution to separate the 150-1000 Hz sub-band.
        if n < 128 or self._sample_rate < 4000:
            return rms, True

        if n != self._fft_cache_n:
            freqs = np.fft.rfftfreq(n, 1.0 / self._sample_rate)
            self._hann = np.hanning(n)
            self._band_mask = (freqs >= VOICE_LOW_HZ) & (freqs <= VOICE_HIGH_HZ)
            self._low_mask = (freqs >= VOICE_LOW_HZ) & (freqs <= VOICE_CORE_HIGH_HZ)
            self._analysis_mask = (freqs >= VOICE_LOW_HZ) & (freqs <= ANALYSIS_HIGH_HZ)
            self._fft_cache_n = n

        assert self._hann is not None
        assert self._band_mask is not None
        assert self._low_mask is not None
        assert self._analysis_mask is not None
        if not np.any(self._band_mask) or not np.any(self._low_mask):
            return rms, True

        spec = np.abs(np.fft.rfft(x * self._hann)) ** 2
        total_e = float(np.sum(spec))
        if total_e <= _POWER_EPS:
            return 0.0, False

        band_spec = spec[self._band_mask]
        band_e = float(np.sum(band_spec))
        # Level: the voice-band share of the whole block. Voice check: the share
        # of the analysis range only, so out-of-band rumble/hiss can't veto it.
        band_rms = rms * math.sqrt(max(band_e / total_e, 0.0))
        analysis_e = float(np.sum(spec[self._analysis_mask]))
        voice_ratio = band_e / analysis_e if analysis_e > _POWER_EPS else 0.0

        if voice_ratio < self._min_voice_ratio:
            return band_rms, False

        flat_band = _spectral_flatness(band_spec)
        if flat_band > self._max_flatness_band:
            return band_rms, False

        if flat_band > self._strong_formant_flatness:
            flat_low = _spectral_flatness(spec[self._low_mask])
            if flat_low > self._max_flatness_low:
                return band_rms, False

        return band_rms, True

    def is_speech(self, block: NDArrayF32) -> bool:
        if block.size == 0:
            # No samples this tick: treat as continuation of the prior verdict
            # via hangover, else silence.
            self._above = 0
            if self._hang > 0:
                self._hang -= 1
                return True
            return False

        band_rms, spectral_ok = self._voice_features(block)

        # Update the adaptive noise floor before thresholding.
        if band_rms < self._floor:
            self._floor += (band_rms - self._floor) * self._floor_attack
        elif not spectral_ok:
            self._floor += (band_rms - self._floor) * self._noise_floor_release
        else:
            self._floor += (band_rms - self._floor) * self._floor_release

        gate_db = max(self._absolute_gate_db, _to_db(self._floor) + self._margin_db)
        above = spectral_ok and _to_db(band_rms) >= gate_db

        self._above = self._above + 1 if above else 0
        if self._above >= self._attack_blocks:
            self._hang = self._hangover_blocks
            return True
        if self._hang > 0:
            self._hang -= 1
            return True
        return False
