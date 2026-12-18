"""Capture coordinator: runs mic + system audio in parallel.

Preferred mode (``capture_sync``, macOS 14.4+): one Core Audio aggregate device
holds the microphone (clock source) and a system-output tap, so both channels
arrive together, sample-aligned on one clock — what echo cancellation needs
(see ``synced_capture.py``, ADR 0012). If that cannot be built, or it stops
delivering, capture falls back to independent streams: the microphone through
sounddevice, and system audio through the Core Audio tap or ScreenCaptureKit.
Each source is forwarded separately to the chunker so they can be transcribed
independently.

Threads:
  - PortAudio audio thread (sounddevice-managed) calls ``_mic_callback`` directly
    for every input block. Mono conversion + peak-level update + push-to-ring-buffer
    happen here. No Python loop is involved — the audio thread is high-priority
    and not subject to GIL contention from our other Python threads.
  - The system-audio backend supplies mono frames through its internal queue.
  - Our ``_mixer_loop`` thread drains both ring buffers at fixed cadence and forwards
    each one to the chunker (the BlockSink) with its source tag — no mixing on disk.
    Per-source peaks for the UI are tracked at push time on each source's audio thread.

If system audio capture fails (permission missing, framework unavailable) the
coordinator degrades to mic-only and surfaces a sticky warning.
"""

from __future__ import annotations

import threading
from collections import deque
from collections.abc import Callable
from datetime import datetime
from typing import Protocol

import numpy as np
import numpy.typing as npt
import sounddevice as sd

from huske.capture.devices import (
    DeviceInfo,
    DeviceResolution,
    resolve_input_device_with_fallback,
)
from huske.capture.synced_capture import SyncedCaptureError, SyncedCaptureStream
from huske.capture.system_audio import (
    SystemAudioPermissionError,
    SystemAudioStream,
)
from huske.capture.system_audio_tap import (
    CoreAudioTapPermissionError,
    CoreAudioTapStream,
)
from huske.capture.system_audio_tap import (
    is_supported as is_tap_supported,
)
from huske.config import RuntimeConfig

NDArrayF32 = npt.NDArray[np.float32]

SystemAudioBackendInstance = SystemAudioStream | CoreAudioTapStream
SystemAudioPermissionLike = SystemAudioPermissionError | CoreAudioTapPermissionError


class BlockSink(Protocol):
    def write_block(
        self,
        block: NDArrayF32,
        source: str = "microphone",
        now: datetime | None = None,
        is_speech: bool = True,
    ) -> None: ...


_MIXER_BLOCK_SECONDS = 0.05  # 50 ms — well below any chunk-rotation timing concern
# A synced aggregate that has not delivered a callback this long after start
# (or that stops delivering for this long) is abandoned for separate streams.
_SYNCED_STALL_SECONDS = 3.0


def open_synced_capture(
    mic_name: str | None,
    on_event: Callable[[str, str], None],
) -> SyncedCaptureStream:
    """Build + start mic and system capture on one aggregate clock.

    Module-level so tests can replace it (real construction touches the HAL
    and may block on a privacy prompt). Raises on any failure.
    """
    from huske.capture import coreaudio_hal

    mic = coreaudio_hal.find_input_device(mic_name)
    if mic is None:
        raise SyncedCaptureError(f"no Core Audio input device matches {mic_name!r}")
    stream = SyncedCaptureStream(mic, on_event=on_event)
    stream.start()
    return stream


class _SourceBuffer:
    """Thread-safe append-only mono float32 buffer with a max-frame cap.

    Backpressure: if the buffer would exceed its cap, we drop the oldest frames
    and emit a 'warn' once. This protects against a stalled consumer.
    """

    def __init__(self, max_frames: int) -> None:
        self._max = max_frames
        self._chunks: deque[NDArrayF32] = deque()
        self._n = 0
        self._lock = threading.Lock()
        self._dropped_warn = False

    def push(self, block: NDArrayF32) -> bool:
        """Append `block` (mono float32). Returns True iff frames had to be dropped."""
        dropped = False
        with self._lock:
            self._chunks.append(block)
            self._n += block.shape[0]
            while self._n > self._max and self._chunks:
                old = self._chunks.popleft()
                self._n -= old.shape[0]
                dropped = True
        return dropped

    def take(self, n: int) -> NDArrayF32:
        """Pop up to n mono samples. Returns a mono float32 array of length min(n, available)."""
        with self._lock:
            if self._n == 0 or n <= 0:
                return np.zeros(0, dtype=np.float32)
            taken: list[NDArrayF32] = []
            remaining = n
            while remaining > 0 and self._chunks:
                head = self._chunks[0]
                if head.shape[0] <= remaining:
                    taken.append(head)
                    remaining -= head.shape[0]
                    self._chunks.popleft()
                    self._n -= head.shape[0]
                else:
                    taken.append(head[:remaining])
                    self._chunks[0] = head[remaining:]
                    self._n -= remaining
                    remaining = 0
            return np.concatenate(taken) if taken else np.zeros(0, dtype=np.float32)

    @property
    def available(self) -> int:
        with self._lock:
            return self._n


class CaptureCoordinator:
    """Drives mic (sounddevice) + system (SCStream) capture and feeds a chunker."""

    def __init__(
        self,
        cfg: RuntimeConfig,
        mic_device_index: int | None,
        sink: BlockSink,
        *,
        on_event: Callable[[str, str], None] | None = None,
        system_audio: bool = True,
        on_warning: Callable[[str, str], None] | None = None,
        on_warning_clear: Callable[[str], None] | None = None,
    ) -> None:
        self._cfg = cfg
        self._mic_device_index = mic_device_index
        self._sink = sink
        self._on_event = on_event or (lambda _s, _m: None)
        self._on_warning = on_warning or (lambda _k, _m: None)
        self._on_warning_clear = on_warning_clear or (lambda _k: None)
        self._system_audio_enabled = system_audio

        sr = cfg.sample_rate
        # ~3 seconds of headroom per source — generous; mixer should drain every 50 ms.
        max_frames = sr * 3
        self._mic_buf = _SourceBuffer(max_frames=max_frames)
        self._sys_buf = _SourceBuffer(max_frames=max_frames)

        self._mic_stream: sd.InputStream | None = None
        self._mixer_thread: threading.Thread | None = None
        self._system_stream: SystemAudioBackendInstance | None = None
        # Synced mode: one aggregate delivers mic + system on one clock and
        # replaces both ``_mic_stream`` and ``_system_stream``.
        self._synced: SyncedCaptureStream | None = None
        self._synced_started_at: float | None = None
        self._synced_resamplers: tuple[object, object] | None = None
        self._synced_lock = threading.Lock()
        # Serializes every change to which streams are open: start, stop, the
        # mixer thread's synced -> separate fallback, a mic switch from the app,
        # and the main loop's mic doctor (reclaim). Without it a fallback and a
        # reclaim racing after a Bluetooth mic dropped left the aggregate *and*
        # separate streams running: the mic was fed twice and the orphaned
        # system tap overflowed for minutes. Re-entrant because a mic switch on
        # the aggregate rebuilds it through the same helpers.
        self._topology_lock = threading.RLock()
        self._stop = threading.Event()
        self._paused = threading.Event()
        self._pause_lock = threading.Lock()

        self._mic_last: datetime | None = None
        self._sys_last: datetime | None = None
        self._mic_peak = 0.0
        self._sys_peak = 0.0
        self._peak_lock = threading.Lock()
        self._mic_active = False
        self._sys_active = False

        # Per-source voice-activity gates for speech-gated segmentation.
        # Tracking mic and system noise floors independently ensures a noisy
        # room microphone never masks a quiet remote speaker on the digital
        # system channel (or vice versa). None when speech-gating is off.
        self._mic_vad = None
        self._sys_vad = None
        if getattr(cfg, "speech_gated", False):
            from huske.capture.vad import EnergyVAD

            self._mic_vad = EnergyVAD(
                sample_rate=cfg.sample_rate,
                block_seconds=_MIXER_BLOCK_SECONDS,
            )
            self._sys_vad = EnergyVAD(
                sample_rate=cfg.sample_rate,
                block_seconds=_MIXER_BLOCK_SECONDS,
            )

    # ------------------------------------------------------------------ status

    @property
    def last_callback_at(self) -> datetime | None:
        candidates = [t for t in (self._mic_last, self._sys_last) if t is not None]
        return max(candidates) if candidates else None

    @property
    def mic_last_callback_at(self) -> datetime | None:
        """Last mic-only callback — system audio keeps `last_callback_at`
        fresh even when the mic stream is dead, so mic health needs its own
        timestamp."""
        return self._mic_last

    def peak_levels_db(self) -> tuple[float, float]:
        """Return (mic_db, system_db) peak since last call. dBFS, floor -120."""
        with self._peak_lock:
            mp, sp = self._mic_peak, self._sys_peak
            self._mic_peak = 0.0
            self._sys_peak = 0.0
        return (_to_db(mp), _to_db(sp))

    @property
    def mic_active(self) -> bool:
        return self._mic_active

    @property
    def system_active(self) -> bool:
        return self._sys_active

    @property
    def mic_device_index(self) -> int | None:
        return self._mic_device_index

    @property
    def synced(self) -> bool:
        """True while mic + system come from one aggregate clock."""
        return self._synced is not None

    @property
    def paused(self) -> bool:
        return self._paused.is_set()

    def pause(self) -> None:
        """Temporarily stop forwarding captured audio to the chunker."""
        with self._pause_lock:
            self._paused.set()
            self._clear_buffers()
            with self._peak_lock:
                self._mic_peak = 0.0
                self._sys_peak = 0.0

    def resume(self) -> None:
        """Resume forwarding newly captured audio to the chunker."""
        with self._pause_lock:
            self._clear_buffers()
            self._drain_system(discard=True)
            self._paused.clear()

    # ----------------------------------------------------------------- startup

    def start(self) -> None:
        with self._topology_lock:
            self._start_locked()

    def _start_locked(self) -> None:
        if self._want_synced() and self._start_synced(self._mic_device_index):
            self._mixer_thread = threading.Thread(
                target=self._mixer_loop, name="huske-mixer", daemon=True
            )
            self._mixer_thread.start()
            return
        self._start_separate()
        self._mixer_thread = threading.Thread(
            target=self._mixer_loop, name="huske-mixer", daemon=True
        )
        self._mixer_thread.start()

    # ------------------------------------------------------------ synced mode

    def _want_synced(self) -> bool:
        cfg = self._cfg
        return (
            bool(getattr(cfg, "capture_sync", False))
            and self._system_audio_enabled
            and cfg.system_audio_backend in ("auto", "tap")
            and is_tap_supported()
        )

    def _start_synced(self, device_index: int | None) -> bool:
        """Try to capture mic + system from one aggregate. False → use separate."""
        mic_name: str | None = None
        if device_index is not None:
            try:
                mic_name = str(sd.query_devices(device_index)["name"])
            except Exception:
                return False
        try:
            stream = open_synced_capture(mic_name, self._on_event)
        except Exception as exc:
            self._on_event(
                "warn",
                f"synced mic+system capture unavailable ({exc}); using separate streams",
            )
            return False
        resamplers: tuple[object, object] | None = None
        if stream.sample_rate != self._cfg.sample_rate:
            try:
                import soxr

                resamplers = (
                    soxr.ResampleStream(stream.sample_rate, self._cfg.sample_rate, 1, dtype="float32"),
                    soxr.ResampleStream(stream.sample_rate, self._cfg.sample_rate, 1, dtype="float32"),
                )
            except Exception as exc:
                stream.stop()
                self._on_event("warn", f"synced capture rate {stream.sample_rate} Hz unusable: {exc}")
                return False
        import time as _time

        with self._synced_lock:
            self._synced = stream
            self._synced_resamplers = resamplers
            self._synced_started_at = _time.monotonic()
        self._mic_device_index = device_index
        self._mic_active = True
        self._sys_active = True
        self._on_warning_clear("system_audio")
        self._on_warning_clear("system_audio_backend")
        return True

    def _stop_synced(self) -> None:
        with self._synced_lock:
            stream, self._synced = self._synced, None
            self._synced_resamplers = None
            self._synced_started_at = None
        if stream is not None:
            try:
                stream.stop()
            except Exception:
                pass

    def _synced_stalled(self) -> bool:
        stream = self._synced
        started = self._synced_started_at
        if stream is None or started is None:
            return False
        import time as _time

        last = stream.last_callback_at
        if last is None:
            return _time.monotonic() - started > _SYNCED_STALL_SECONDS
        age = (datetime.now().astimezone() - last).total_seconds()
        return age > _SYNCED_STALL_SECONDS

    def _fall_back_from_synced(self, reason: str) -> None:
        """Abandon the aggregate and continue on independent streams.

        Runs on the mixer thread. Waits for any other topology change (a mic
        reclaim may be rebuilding the aggregate right now), then re-checks:
        only a stream that is *still* stalled is abandoned.
        """
        with self._topology_lock:
            if self._stop.is_set() or self._synced is None or not self._synced_stalled():
                return
            self._fall_back_from_synced_locked(reason)

    def _fall_back_from_synced_locked(self, reason: str) -> None:
        self._on_event("warn", f"synced capture {reason}; switching to separate streams")
        with self._pause_lock:
            was_paused = self._paused.is_set()
            self._paused.set()
            self._clear_buffers()
        self._stop_synced()
        self._mic_active = False
        self._sys_active = False
        try:
            self._start_separate()
        except RuntimeError as exc:
            self._on_event("error", f"capture fallback failed: {exc}")
        with self._pause_lock:
            if not was_paused:
                self._paused.clear()

    def _drain_synced(self, *, discard: bool) -> None:
        stream = self._synced
        if stream is None:
            return
        resamplers = self._synced_resamplers
        for mic, sys_, when in stream.drain_available():
            self._mic_last = when
            self._sys_last = when
            if discard:
                continue
            if resamplers is not None:
                mic = resamplers[0].resample_chunk(mic)  # type: ignore[attr-defined]
                sys_ = resamplers[1].resample_chunk(sys_)  # type: ignore[attr-defined]
                n = min(len(mic), len(sys_))
                mic, sys_ = mic[:n], sys_[:n]
            if mic.size == 0:
                continue
            mp = float(np.abs(mic).max())
            sp = float(np.abs(sys_).max()) if sys_.size else 0.0
            with self._peak_lock:
                if mp > self._mic_peak:
                    self._mic_peak = mp
                if sp > self._sys_peak:
                    self._sys_peak = sp
            self._mic_buf.push(np.asarray(mic, dtype=np.float32))
            self._sys_buf.push(np.asarray(sys_, dtype=np.float32))

    # ---------------------------------------------------------- separate mode

    def _start_separate(self) -> None:
        # Mic — uses sounddevice's callback API so PortAudio drives delivery
        # from its own real-time audio thread. This is robust against Python
        # GIL contention and macOS scheduler preemption that would otherwise
        # cause input buffer overflows under heavy CPU load (e.g., during
        # initial Whisper model loading in the worker subprocess).
        try:
            self._mic_stream = sd.InputStream(
                device=self._mic_device_index,
                channels=1,
                samplerate=self._cfg.sample_rate,
                blocksize=self._cfg.block_size,
                dtype="float32",
                latency="high",
                callback=self._mic_callback,
            )
            self._mic_stream.start()
            self._mic_active = True
            self._on_event("info", "microphone capture started")
        except Exception as exc:
            self._on_event("error", f"mic capture failed: {exc}")
            self._mic_active = False

        # System audio.
        if self._system_audio_enabled and self._cfg.system_audio_backend != "off":
            self._start_system_audio()

        if not self._mic_active and not self._sys_active:
            raise RuntimeError(
                "No audio source available — mic failed and system audio unavailable."
            )

    def _start_system_audio(self) -> None:
        backend = self._cfg.system_audio_backend
        order: list[str]
        if backend == "tap":
            order = ["tap"]
        elif backend == "sck":
            order = ["sck"]
        else:  # auto
            order = ["tap", "sck"] if is_tap_supported() else ["sck"]

        last_error: Exception | None = None
        tap_error: Exception | None = None
        for choice in order:
            try:
                if choice == "tap":
                    self._system_stream = CoreAudioTapStream(
                        sample_rate=self._cfg.sample_rate,
                        on_event=self._on_event,
                    )
                else:
                    self._system_stream = SystemAudioStream(
                        sample_rate=self._cfg.sample_rate,
                        on_event=self._on_event,
                    )
                self._system_stream.start()
                self._sys_active = True
                self._on_warning_clear("system_audio")
                if choice == "tap":
                    self._on_warning_clear("system_audio_backend")
                elif backend == "auto" and tap_error is not None:
                    self._on_warning(
                        "system_audio_backend",
                        "Core Audio tap failed; using ScreenCaptureKit fallback. "
                        "System audio may stop during screen sharing.",
                    )
                else:
                    self._on_warning_clear("system_audio_backend")
                return
            except (SystemAudioPermissionError, CoreAudioTapPermissionError) as exc:
                last_error = exc
                if choice == "tap":
                    tap_error = exc
                self._on_event(
                    "warn",
                    f"system audio backend '{choice}' unavailable: {exc}",
                )
                self._system_stream = None
                continue
            except Exception as exc:
                last_error = exc
                if choice == "tap":
                    tap_error = exc
                self._on_event(
                    "error", f"system audio backend '{choice}' failed: {exc}"
                )
                self._system_stream = None
                continue

        # Every backend in `order` failed.
        if isinstance(last_error, SystemAudioPermissionError):
            self._on_warning(
                "system_audio",
                "ScreenCaptureKit system audio needs Screen Recording permission. "
                "System Settings → Privacy & Security → Screen Recording.",
            )
        elif isinstance(last_error, CoreAudioTapPermissionError):
            self._on_warning(
                "system_audio",
                "Core Audio tap unavailable — falling back to mic-only.",
            )
        else:
            self._on_warning(
                "system_audio",
                "System audio capture failed — mic-only mode.",
            )
        self._sys_active = False

    def swap_mic_device(self, new_device_index: int) -> bool:
        """Switch the live microphone input to ``new_device_index``.

        Stops the existing ``sd.InputStream`` before opening the new one —
        macOS Core Audio is unreliable when two input streams on different
        physical devices are open at the same time (especially while the
        system-audio aggregate device is also alive), so we serialize the
        teardown and the open. If the new device fails to open we try to
        revert to the old one; if that also fails we leave the coordinator
        in mic-off mode and surface a warning.
        """
        with self._topology_lock:
            if self._stop.is_set():
                return False
            return self._swap_mic_device_locked(new_device_index)

    def _swap_mic_device_locked(self, new_device_index: int) -> bool:
        if self._synced is not None:
            return self._swap_synced_mic(new_device_index)
        if new_device_index == self._mic_device_index and self._mic_stream is not None:
            return True

        old_stream = self._mic_stream
        old_index = self._mic_device_index

        with self._pause_lock:
            was_paused = self._paused.is_set()
            self._paused.set()
            self._mic_stream = None
            self._mic_active = False
            self._clear_buffers()
            with self._peak_lock:
                self._mic_peak = 0.0

        if old_stream is not None:
            try:
                old_stream.stop()
                old_stream.close()
            except Exception:
                pass

        new_stream: sd.InputStream | None = None
        try:
            new_stream = sd.InputStream(
                device=new_device_index,
                channels=1,
                samplerate=self._cfg.sample_rate,
                blocksize=self._cfg.block_size,
                dtype="float32",
                latency="high",
                callback=self._mic_callback,
            )
            new_stream.start()
        except Exception as exc:
            self._on_event("error", f"mic switch failed: {exc}")
            new_stream = None

        if new_stream is None and old_index is not None:
            # Try to fall back to the previous device.
            try:
                fallback = sd.InputStream(
                    device=old_index,
                    channels=1,
                    samplerate=self._cfg.sample_rate,
                    blocksize=self._cfg.block_size,
                    dtype="float32",
                    latency="high",
                    callback=self._mic_callback,
                )
                fallback.start()
            except Exception as exc:
                self._on_event(
                    "error", f"mic switch failed and old device unavailable: {exc}"
                )
                with self._pause_lock:
                    if not was_paused:
                        self._paused.clear()
                return False
            with self._pause_lock:
                self._mic_stream = fallback
                self._mic_device_index = old_index
                self._mic_active = True
                if not was_paused:
                    self._paused.clear()
            return False

        if new_stream is None:
            with self._pause_lock:
                if not was_paused:
                    self._paused.clear()
            return False

        with self._pause_lock:
            self._mic_stream = new_stream
            self._mic_device_index = new_device_index
            self._mic_active = True
            if not was_paused:
                self._paused.clear()
        self._on_event("info", "microphone capture switched")
        return True

    def _swap_synced_mic(self, new_device_index: int) -> bool:
        """Rebuild the synced aggregate around another microphone."""
        if new_device_index == self._mic_device_index:
            return True
        with self._pause_lock:
            was_paused = self._paused.is_set()
            self._paused.set()
            self._clear_buffers()
            with self._peak_lock:
                self._mic_peak = 0.0
        self._stop_synced()
        ok = self._start_synced(new_device_index)
        if not ok:
            # Keep recording on independent streams with the requested mic.
            self._mic_device_index = new_device_index
            self._mic_active = False
            self._sys_active = False
            try:
                self._start_separate()
            except RuntimeError as exc:
                self._on_event("error", f"mic switch failed: {exc}")
            ok = self._mic_active
        with self._pause_lock:
            if not was_paused:
                self._paused.clear()
        if ok:
            self._on_event("info", "microphone capture switched")
        return ok

    def reclaim_mic(self, requested_name: str | None) -> DeviceResolution | None:
        """Re-scan audio devices and move mic capture onto the best one.

        PortAudio snapshots the device list once at initialization, so a
        microphone that appears after startup (e.g. Bluetooth earbuds that
        connect shortly after login) is invisible to ``sd.query_devices()``.
        Refreshing the snapshot requires re-initializing PortAudio, which is
        only safe while no PortAudio stream is open — the system-audio
        backends don't use PortAudio, so closing the mic stream first is
        sufficient. Capture then reopens on whatever the refreshed
        resolution yields.

        Returns the post-refresh :class:`DeviceResolution` (``fallback_used``
        tells the caller whether the requested device was claimed), or
        ``None`` when no mic could be opened at all — capture continues
        system-audio-only and the caller may retry later. Also ``None``, without
        touching anything, while another topology change is in flight (the
        mixer falling back from the aggregate, a mic switch): the caller's next
        attempt sees the result of that change.
        """
        if not self._topology_lock.acquire(blocking=False):
            return None
        try:
            if self._stop.is_set():
                return None
            return self._reclaim_mic_locked(requested_name)
        finally:
            self._topology_lock.release()

    def _reclaim_mic_locked(self, requested_name: str | None) -> DeviceResolution | None:
        old_stream = self._mic_stream
        with self._pause_lock:
            was_paused = self._paused.is_set()
            self._paused.set()
            self._mic_stream = None
            self._mic_active = False
            self._clear_buffers()
            with self._peak_lock:
                self._mic_peak = 0.0

        if old_stream is not None:
            try:
                old_stream.stop()
                old_stream.close()
            except Exception:
                pass
        was_synced = self._synced is not None
        if was_synced:
            self._stop_synced()
            self._sys_active = False

        try:
            sd._terminate()
            sd._initialize()
        except Exception as exc:
            self._on_event("warn", f"audio device rescan failed: {exc}")

        resolution = resolve_input_device_with_fallback(requested_name)
        if (was_synced or self._want_synced()) and resolution.device is not None:
            if self._system_stream is not None:
                # Moving from separate to synced: the aggregate brings its own tap.
                try:
                    self._system_stream.stop()
                except Exception:
                    pass
                self._system_stream = None
                self._sys_active = False
            if self._start_synced(resolution.device.index):
                with self._pause_lock:
                    if not was_paused:
                        self._paused.clear()
                self._on_warning_clear("microphone")
                return resolution
        if was_synced and self._system_stream is None and self._system_audio_enabled:
            # Synced rebuild failed: system audio needs its own stream again.
            self._start_system_audio()
        new_stream = self._open_mic_stream(resolution.device)

        if new_stream is None and resolution.device is not None and not resolution.fallback_used:
            # The requested device is visible but would not open (Bluetooth
            # devices briefly refuse streams while (re)negotiating). Fall back
            # to the system default and report fallback so the caller retries.
            fallback = resolve_input_device_with_fallback(None)
            new_stream = self._open_mic_stream(fallback.device)
            resolution = DeviceResolution(
                device=fallback.device,
                requested_name=requested_name,
                fallback_used=True,
                warning=(
                    f"Configured microphone '{requested_name}' found but not "
                    "openable yet; using "
                    f"'{fallback.device.name if fallback.device else 'none'}'."
                ),
            )

        with self._pause_lock:
            self._mic_stream = new_stream
            self._mic_device_index = (
                resolution.device.index
                if new_stream is not None and resolution.device is not None
                else None
            )
            self._mic_active = new_stream is not None
            if not was_paused:
                self._paused.clear()

        if new_stream is None:
            self._on_warning(
                "microphone",
                "Microphone unavailable — capturing system audio only.",
            )
            return None

        self._on_warning_clear("microphone")
        return resolution

    def _open_mic_stream(self, device: DeviceInfo | None) -> sd.InputStream | None:
        """Open + start an input stream on ``device``, or None on failure."""
        if device is None:
            return None
        try:
            stream = sd.InputStream(
                device=device.index,
                channels=1,
                samplerate=self._cfg.sample_rate,
                blocksize=self._cfg.block_size,
                dtype="float32",
                latency="high",
                callback=self._mic_callback,
            )
            stream.start()
            return stream
        except Exception as exc:
            self._on_event("error", f"mic reopen failed: {exc}")
            return None

    def stop(self, timeout: float = 5.0) -> None:
        self._stop.set()
        # Wait out a fallback or reclaim in flight so nothing it opens leaks,
        # but join the mixer only after releasing: it may be queued on the lock.
        with self._topology_lock:
            self._stop_synced()
            if self._mic_stream is not None:
                try:
                    self._mic_stream.stop()
                    self._mic_stream.close()
                except Exception:
                    pass
                self._mic_stream = None
            if self._system_stream is not None:
                try:
                    self._system_stream.stop(timeout=timeout)
                except Exception:
                    pass
                self._system_stream = None
        if self._mixer_thread is not None:
            self._mixer_thread.join(timeout=timeout)
            self._mixer_thread = None

    # ------------------------------------------------------------------ inner

    def _mic_callback(
        self,
        indata: NDArrayF32,
        frames: int,
        time_info: object,
        status: object,
    ) -> None:
        """Called by sounddevice on the PortAudio audio thread for every block.

        Must not block, allocate large structures, or hold the GIL for long.
        Errors are swallowed (raising would crash the audio thread).
        """
        try:
            # `status` carries CallbackFlags. Only warn on real overflows;
            # `priming_output` and similar startup flags are not interesting.
            if getattr(status, "input_overflow", False):
                # Don't call back into self._on_event from the audio thread —
                # that may take locks held by slower threads. Just record it.
                self._on_event("warn", "mic buffer overflow")

            now = datetime.now().astimezone()
            self._mic_last = now

            if self._paused.is_set():
                return

            if indata.ndim == 1:
                mono = indata
            elif indata.shape[1] == 1:
                mono = indata[:, 0]
            else:
                mono = indata.mean(axis=1).astype(np.float32, copy=False)

            if mono.size == 0:
                return

            peak = float(np.abs(mono).max())
            with self._peak_lock:
                if peak > self._mic_peak:
                    self._mic_peak = peak

            # Must copy: sounddevice reuses the buffer for the next callback.
            self._mic_buf.push(np.asarray(mono, dtype=np.float32).copy())
        except Exception:
            # Never propagate — would crash PortAudio's audio thread.
            return

    def _mixer_loop(self) -> None:
        sr = self._cfg.sample_rate
        block_frames = max(1, round(sr * _MIXER_BLOCK_SECONDS))

        while not self._stop.is_set():
            if self._synced is not None and self._synced_stalled():
                self._fall_back_from_synced("stopped delivering audio")
                continue
            if self._paused.is_set():
                self._drain_system(discard=True)
                self._clear_buffers()
                self._stop.wait(_MIXER_BLOCK_SECONDS)
                continue

            # Pull system samples first (they arrive in larger irregular chunks).
            self._drain_system()

            # Mic is our reference clock — its callback fires at a steady rate
            # (set by PortAudio's blocksize). System audio arrives irregularly,
            # so we drain whatever's available alongside each mic tick and pad
            # with trailing silence to keep the per-source WAVs frame-aligned
            # on the same clock — otherwise a system source that starts late
            # (or has a backend gap) would land at offset 0 in its WAV instead
            # of at the wall-clock position when its audio actually arrived.
            if not self._mic_active:
                # System-only fallback: drain at fixed cadence (no mic clock to
                # align to, so don't pad — first-block timing is ~50 ms accurate).
                avail = min(self._sys_buf.available, block_frames)
                if avail < block_frames // 4:
                    self._stop.wait(_MIXER_BLOCK_SECONDS)
                    continue
                sys_part = self._sys_buf.take(avail)
                if sys_part.size:
                    is_speech = (
                        self._sys_vad.is_speech(sys_part) if self._sys_vad is not None else True
                    )
                    with self._pause_lock:
                        if self._paused.is_set():
                            continue
                        self._sink.write_block(
                            sys_part,
                            source="system",
                            now=datetime.now().astimezone(),
                            is_speech=is_speech,
                        )
                continue

            mic_avail = self._mic_buf.available
            if mic_avail < block_frames:
                # Wait briefly for more mic data; if stop or device dies, exit.
                self._stop.wait(_MIXER_BLOCK_SECONDS / 2)
                continue

            mic_part = self._mic_buf.take(block_frames)
            sys_part = self._sys_buf.take(block_frames)
            self._emit_aligned_pair(mic_part, sys_part)

        # Drain remaining buffered audio on shutdown.
        while self._mic_buf.available > 0 or self._sys_buf.available > 0:
            mic_part = self._mic_buf.take(self._mic_buf.available)
            sys_part = self._sys_buf.take(self._sys_buf.available)
            if mic_part.size == 0 and sys_part.size == 0:
                break
            self._emit_aligned_pair(mic_part, sys_part)

    def _emit_aligned_pair(
        self, mic_part: NDArrayF32, sys_part: NDArrayF32
    ) -> None:
        """Forward one mixer tick's mic + system frames to the chunker.

        ``mic_part`` is the reference frame count for this tick. ``sys_part``
        is padded with trailing silence to match — keeping the per-source
        WAVs aligned on the mic clock so segment offsets reported by Whisper
        map to absolute wall-clock time via ``chunk_start + segment.start``.
        Both writes share a single captured ``now`` so they cannot land in
        different chunks if the tick crosses a rotation boundary.
        """
        if self._sys_active:
            sys_part = _pad_to_length(sys_part, mic_part.shape[0])

        # One speech verdict per tick across the active sources so both
        # per-source WAVs rotate together, while each source keeps its own
        # adaptive noise floor. Computed on the mixer thread (single-threaded
        # — no lock needed on the VAD instances).
        is_speech = True
        if self._mic_vad is not None and self._sys_vad is not None:
            mic_speech = self._mic_vad.is_speech(mic_part) if mic_part.size else False
            sys_speech = (
                self._sys_vad.is_speech(sys_part)
                if self._sys_active and sys_part.size
                else False
            )
            is_speech = mic_speech or sys_speech

        with self._pause_lock:
            if self._paused.is_set():
                return
            now = datetime.now().astimezone()
            if mic_part.size:
                self._sink.write_block(
                    mic_part, source="microphone", now=now, is_speech=is_speech
                )
            if self._sys_active and sys_part.size:
                self._sink.write_block(
                    sys_part, source="system", now=now, is_speech=is_speech
                )

    def _drain_system(self, *, discard: bool = False) -> None:
        if self._synced is not None:
            self._drain_synced(discard=discard)
            return
        if self._system_stream is None:
            return
        for block, when in self._system_stream.drain_available():
            self._sys_last = when
            if discard:
                continue
            if block.size:
                peak = float(np.abs(block).max())
                with self._peak_lock:
                    if peak > self._sys_peak:
                        self._sys_peak = peak
            self._sys_buf.push(block)

    def _clear_buffers(self) -> None:
        self._mic_buf.take(self._mic_buf.available)
        self._sys_buf.take(self._sys_buf.available)


def _to_db(x: float) -> float:
    if x <= 1e-6:
        return -120.0
    return float(20.0 * np.log10(min(x, 1.0)))


def _pad_to_length(part: NDArrayF32, target: int) -> NDArrayF32:
    """Trailing-pad ``part`` with zeros so its length matches ``target``.

    If ``target`` is 0 (no reference) or ``part`` is already long enough,
    returns ``part`` unchanged.
    """
    if target <= 0 or part.shape[0] >= target:
        return part
    pad = np.zeros(target - part.shape[0], dtype=np.float32)
    return np.concatenate([part, pad])
