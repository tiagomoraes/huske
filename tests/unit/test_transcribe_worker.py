"""Tests for the transcription worker process wrapper."""

from __future__ import annotations

import os
import signal
import time
from pathlib import Path
from typing import Any

import numpy as np
import soundfile as sf

from huske.transcribe import worker
from huske.transcribe.engines.base import Segment


def _sigint_ignoring_child(ready_q: Any) -> None:
    worker._configure_worker_signal_handlers()
    ready_q.put(os.getpid())
    time.sleep(5.0)


def test_worker_child_ignores_sigint_until_parent_stops_it() -> None:
    ready_q: Any = worker._ctx.Queue()
    proc: Any = worker._ctx.Process(target=_sigint_ignoring_child, args=(ready_q,))
    proc.start()
    try:
        pid = ready_q.get(timeout=5.0)
        os.kill(pid, signal.SIGINT)

        proc.join(timeout=0.75)

        assert proc.is_alive()
    finally:
        if proc.is_alive():
            proc.terminate()
            proc.join(timeout=2.0)
        if proc.is_alive():
            proc.kill()
            proc.join(timeout=2.0)
        try:
            ready_q.cancel_join_thread()
        except (OSError, ValueError):
            pass
        try:
            ready_q.close()
        except (OSError, ValueError):
            pass


def test_whisper_energy_gate_rejects_low_level_noise() -> None:
    from huske.transcribe.engines.whisper import _EnergyGate

    sr = 16_000
    audio = np.full(sr * 2, 0.0005, dtype=np.float32)
    gate = _EnergyGate(audio, sr)

    assert not gate.has_signal(0.5, 1.0)


def test_whisper_energy_gate_accepts_speech_above_noise_floor() -> None:
    from huske.transcribe.engines.whisper import _EnergyGate

    sr = 16_000
    audio = np.full(sr * 2, 0.0005, dtype=np.float32)
    start = int(0.8 * sr)
    end = int(1.2 * sr)
    t = np.arange(end - start, dtype=np.float32) / sr
    audio[start:end] += (0.02 * np.sin(2 * np.pi * 220 * t)).astype(np.float32)
    gate = _EnergyGate(audio, sr)

    assert gate.has_signal(0.9, 1.1)
    assert not gate.has_signal(0.1, 0.2)


def test_whisper_energy_gate_keeps_continuous_speech_like_audio() -> None:
    from huske.transcribe.engines.whisper import _EnergyGate

    sr = 16_000
    t = np.arange(sr * 2, dtype=np.float32) / sr
    audio = (0.02 * np.sin(2 * np.pi * 220 * t)).astype(np.float32)
    gate = _EnergyGate(audio, sr)

    assert gate.has_signal(0.5, 1.0)


def _fake_chunk(tmp_path: Path) -> Any:
    from datetime import datetime
    from types import SimpleNamespace

    now = datetime(2026, 6, 3, 12, 0, 0)
    return SimpleNamespace(
        chunk_seq=1,
        session_id="sess",
        audio_paths={"microphone": tmp_path / "m.wav"},
        audio_path=tmp_path / "m.wav",
        audio_sources=["microphone"],
        start_time=now,
        end_time=now,
        expected_duration_seconds=900.0,
        actual_duration_seconds=900.0,
        gap_seconds=0.0,
        is_partial=False,
    )


def test_chunk_to_job_carries_idle_unload_config(tmp_path: Path) -> None:
    from huske.config import RuntimeConfig

    cfg = RuntimeConfig(whisper_idle_unload=True, whisper_idle_unload_seconds=45.0)
    job = worker.chunk_to_job(_fake_chunk(tmp_path), cfg)

    assert job["whisper_idle_unload"] is True
    assert job["whisper_idle_unload_seconds"] == 45.0


def test_chunk_to_job_idle_unload_defaults_on(tmp_path: Path) -> None:
    from huske.config import RuntimeConfig

    job = worker.chunk_to_job(_fake_chunk(tmp_path), RuntimeConfig())

    assert job["whisper_idle_unload"] is True
    assert job["whisper_idle_unload_seconds"] == 120.0


def test_chunk_to_job_carries_engine_selection(tmp_path: Path) -> None:
    from huske.config import RuntimeConfig

    cfg = RuntimeConfig(asr_engine="parakeet", echo_dedup="annotate")
    job = worker.chunk_to_job(_fake_chunk(tmp_path), cfg)

    assert job["asr_engine"] == "parakeet"
    assert job["parakeet_model"] == "mlx-community/parakeet-tdt-0.6b-v3"
    assert job["echo_dedup"] == "annotate"


def _speechlike(seconds: float, seed: int, sr: int = 16_000) -> np.ndarray:
    from scipy.signal import butter, lfilter

    rng = np.random.default_rng(seed)
    x = rng.standard_normal(int(seconds * sr)).astype(np.float32)
    b, a = butter(4, 3500 / (sr / 2))
    y = lfilter(b, a, x).astype(np.float32)
    return (y / (np.sqrt(np.mean(y**2)) + 1e-9) * 0.1).astype(np.float32)


def _room_echo(system: np.ndarray, *, gain: float = 0.8, sr: int = 16_000) -> np.ndarray:
    from scipy.signal import fftconvolve

    rir = np.zeros(int(0.12 * sr), dtype=np.float32)
    delay = int(0.008 * sr)
    rir[delay] = 1.0
    rir[delay + int(0.02 * sr)] = 0.4
    return fftconvolve(system, rir * gain)[: len(system)].astype(np.float32)


def test_mark_echoes_uses_acoustic_backstop_for_garbled_text() -> None:
    system = _speechlike(6.0, seed=21)
    mic = _room_echo(system)
    segs = [
        Segment(0.5, 4.5, "noisy unrelated words from microphone ASR", "microphone"),
        Segment(0.5, 4.5, "clean system transcript", "system"),
    ]

    worker._mark_echoes(segs, {"microphone": mic, "system": system}, "drop")

    assert segs[0].echo is True


def test_mark_echoes_off_skips_text_and_acoustic_marking() -> None:
    system = _speechlike(6.0, seed=22)
    mic = _room_echo(system)
    phrase = "the same phrase appears on both sources"
    segs = [
        Segment(0.5, 4.5, phrase, "microphone"),
        Segment(0.5, 4.5, phrase, "system"),
    ]

    worker._mark_echoes(segs, {"microphone": mic, "system": system}, "off")

    assert segs[0].echo is False


class _FakeQueue:
    """Minimal in_q stand-in recording the timeout each .get() was called with."""

    def __init__(self, result: Any = None, *, raise_empty: bool = False) -> None:
        self._result = result
        self._raise_empty = raise_empty
        self.timeouts: list[Any] = []

    def get(self, timeout: Any = None) -> Any:
        import queue as _queue

        self.timeouts.append(timeout)
        if self._raise_empty:
            raise _queue.Empty
        return self._result


def test_next_message_blocks_untimed_when_model_not_resident() -> None:
    q = _FakeQueue(result={"job": 1})
    msg = worker._next_message(q, model_resident=False, idle_unload=True, idle_unload_seconds=99.0)
    assert msg == {"job": 1}
    assert q.timeouts == [None]  # no timeout — nothing resident to reclaim


def test_next_message_untimed_when_idle_unload_disabled() -> None:
    q = _FakeQueue(result={"job": 2})
    msg = worker._next_message(q, model_resident=True, idle_unload=False, idle_unload_seconds=5.0)
    assert msg == {"job": 2}
    assert q.timeouts == [None]


def test_next_message_returns_job_arriving_within_idle_window() -> None:
    q = _FakeQueue(result={"job": 3})
    msg = worker._next_message(q, model_resident=True, idle_unload=True, idle_unload_seconds=5.0)
    assert msg == {"job": 3}
    assert q.timeouts == [5.0]  # waited with the idle timeout


def test_next_message_signals_unload_when_idle_window_elapses() -> None:
    q = _FakeQueue(raise_empty=True)
    msg = worker._next_message(q, model_resident=True, idle_unload=True, idle_unload_seconds=0.01)
    assert msg is worker._IDLE_TIMEOUT
    assert q.timeouts == [0.01]


# --- kept-audio compression (_compress_kept_audio) -------------------------


def _write_wav(path: Path, *, seconds: float = 1.0, sr: int = 48000) -> None:
    t = np.linspace(0, seconds, int(sr * seconds), endpoint=False)
    sig = (0.2 * np.sin(2 * np.pi * 220 * t)).astype(np.float32)
    sf.write(str(path), sig, sr, subtype="PCM_16")


def test_compress_kept_audio_opus_replaces_wav(tmp_path: Path) -> None:
    wav = tmp_path / "0001_091500_microphone.wav"
    _write_wav(wav)
    original = wav.stat().st_size

    worker._compress_kept_audio(wav, "opus")

    out = wav.with_suffix(".opus")
    assert out.exists() and not wav.exists()  # WAV replaced by the compressed copy
    assert out.stat().st_size < original  # smaller
    data, sr = sf.read(str(out))
    assert sr == 48000 and len(data) > 0  # still decodable


def test_compress_kept_audio_flac_replaces_wav(tmp_path: Path) -> None:
    wav = tmp_path / "0001_091500_system.wav"
    _write_wav(wav)
    worker._compress_kept_audio(wav, "flac")
    assert wav.with_suffix(".flac").exists() and not wav.exists()


def test_compress_kept_audio_unknown_format_is_noop(tmp_path: Path) -> None:
    wav = tmp_path / "x.wav"
    _write_wav(wav, seconds=0.1)
    worker._compress_kept_audio(wav, "mp3")  # unsupported → leave the WAV
    assert wav.exists()


def test_compress_kept_audio_keeps_original_on_failure(tmp_path: Path) -> None:
    bad = tmp_path / "bad.wav"
    bad.write_bytes(b"not a real wav")  # soundfile.read will raise
    worker._compress_kept_audio(bad, "opus")
    assert bad.exists()  # best-effort: never lose the recording
    assert not bad.with_suffix(".opus").exists()  # no partial output left behind


def test_chunk_to_job_carries_language_and_dictionary(tmp_path: Path) -> None:
    from huske.config import RuntimeConfig

    cfg = RuntimeConfig(
        language="pt-BR",
        vocabulary=["OKR"],
        vocabulary_replacements={"husky": "Huske"},
        parakeet_word_boost=True,
    )
    job = worker.chunk_to_job(_fake_chunk(tmp_path), cfg)
    assert job["language"] == "pt"
    assert job["vocabulary"] == ["OKR"]
    assert job["vocabulary_replacements"] == {"husky": "Huske"}
    assert job["parakeet_word_boost"] is True


def test_chunk_to_job_carries_the_resolved_model(tmp_path: Path) -> None:
    from huske.config import RuntimeConfig

    job = worker.chunk_to_job(_fake_chunk(tmp_path), RuntimeConfig(asr_model="whisper-large-v3-turbo-q4"))
    assert job["asr_engine"] == "whisper"
    assert job["asr_repo"] == "mlx-community/whisper-large-v3-turbo-q4"
    assert job["asr_label"] == "mlx-whisper:large-v3-turbo-q4"


def test_job_model_reads_old_job_shapes() -> None:
    assert worker._job_model(
        {"asr_engine": "whisper", "config_model": "large-v3-turbo"}
    ) == ("whisper", "mlx-community/whisper-large-v3-turbo", "mlx-whisper:large-v3-turbo")
    assert worker._job_model(
        {"asr_engine": "parakeet", "config_model": "base",
         "parakeet_model": "mlx-community/parakeet-tdt-0.6b-v3"}
    ) == ("parakeet", "mlx-community/parakeet-tdt-0.6b-v3", "parakeet:tdt-0.6b-v3")


def test_chunk_to_job_carries_calendar_settings(tmp_path: Path) -> None:
    from huske.config import RuntimeConfig

    snapshot = tmp_path / "events.json"
    cfg = RuntimeConfig(calendar_metadata="attendees", calendar_snapshot_path=snapshot)
    job = worker.chunk_to_job(_fake_chunk(tmp_path), cfg)

    assert job["calendar_metadata"] == "attendees"
    assert job["calendar_snapshot_path"] == str(snapshot)


def test_calendar_settings_default_to_titles_from_the_app_snapshot() -> None:
    from huske.config import RuntimeConfig

    cfg = RuntimeConfig()
    assert cfg.calendar_metadata == "title"
    assert cfg.calendar_snapshot_path == Path.home() / "huske" / "calendar" / "events.json"


def test_extra_frontmatter_keeps_string_lists_only() -> None:
    clean = worker._extra_frontmatter(
        {"title": "x", "meeting_attendees": ["Ana", "Bruno"], "bad": ["Ana", 3], "nested": {"a": 1}, 7: "x"}
    )
    assert clean == {"title": "x", "meeting_attendees": ["Ana", "Bruno"]}


def test_job_frontmatter_never_overrides_job_keys(tmp_path: Path) -> None:
    import json
    from datetime import UTC, datetime, timedelta

    snapshot = tmp_path / "events.json"
    snapshot.write_text(
        json.dumps(
            {
                "version": 1,
                "events": [
                    {
                        "id": "E",
                        "title": "Weekly",
                        "start": "2026-12-11T14:00:00Z",
                        "end": "2026-12-11T15:00:00Z",
                        "attendees": [],
                    }
                ],
            }
        ),
        encoding="utf-8",
    )
    start = datetime(2026, 12, 11, 14, 10, tzinfo=UTC)
    job = {
        "extra_frontmatter": {"meeting_title": "Set by the job"},
        "calendar_metadata": "title",
        "calendar_snapshot_path": str(snapshot),
    }
    extra = worker._job_frontmatter(job, start, start + timedelta(minutes=5))
    assert extra is not None
    assert extra["meeting_title"] == "Set by the job"
    assert extra["meeting_id"] == "E"

    # A job from an older engine (no calendar fields) is unchanged.
    assert worker._job_frontmatter({"extra_frontmatter": {"title": "t"}}, start, start) == {"title": "t"}
    assert worker._job_frontmatter({}, start, start) is None


def test_worker_skips_aec_when_system_channel_is_silent(
    tmp_path: Path, monkeypatch: Any
) -> None:
    """A silent system channel carries no echo, so WebRTC AEC3 must not run."""
    from datetime import datetime

    from tests.unit._inbox_fakes import FakeEngine, InlineWorker, install_fake_asr, silence, tone

    engine = FakeEngine()
    install_fake_asr(monkeypatch, engine)

    aec_calls: list[int] = []
    import huske.transcribe.aec as aec_mod

    monkeypatch.setattr(
        aec_mod,
        "remove_echo",
        lambda mic, sys_, **kw: (aec_calls.append(1), (mic, "stub"))[1],
    )

    mic_wav = tmp_path / "mic.wav"
    sys_wav = tmp_path / "sys.wav"
    sf.write(str(mic_wav), tone(2.0), 16_000, subtype="PCM_16")
    sf.write(str(sys_wav), silence(2.0), 16_000, subtype="PCM_16")

    now = datetime(2026, 6, 3, 12, 0, 0).astimezone()
    job = {
        "chunk_seq": 1,
        "session_id": "20260603T120000_abcd1234",
        "audio_paths": {"microphone": str(mic_wav), "system": str(sys_wav)},
        "audio_sources": ["microphone", "system"],
        "start_time": now.isoformat(),
        "end_time": now.isoformat(),
        "expected_duration_seconds": 2.0,
        "actual_duration_seconds": 2.0,
        "gap_seconds": 0.0,
        "incomplete": False,
        "output_root": str(tmp_path / "transcripts"),
        "asr_engine": "cohere",
        "asr_repo": "fake/repo",
        "asr_label": "fake:test",
        "language": None,
        "keep_audio": False,
        "skip_silence": True,
        "echo_cancel": True,
    }
    w = InlineWorker()
    w.start()
    try:
        w.submit(job)
        res = w.poll_result(timeout=10.0)
    finally:
        w.stop()

    assert res is not None and res["ok"] is True
    assert aec_calls == []
    assert engine.calls == 1  # only mic transcribed; silent system skipped


def test_worker_keeps_aec_when_system_has_loud_non_speech_audio(
    tmp_path: Path, monkeypatch: Any
) -> None:
    """Loud non-speech speaker audio still needs AEC on the mic, even though system skips ASR."""
    from datetime import datetime

    from tests.unit._inbox_fakes import FakeEngine, InlineWorker, install_fake_asr, tone

    engine = FakeEngine()
    install_fake_asr(monkeypatch, engine)

    aec_calls: list[int] = []
    import huske.transcribe.aec as aec_mod

    monkeypatch.setattr(
        aec_mod,
        "remove_echo",
        lambda mic, sys_, **kw: (aec_calls.append(1), (mic, "stub"))[1],
    )

    rng = np.random.default_rng(3)
    loud_noise = (rng.standard_normal(16_000 * 2) * 10 ** (-25.0 / 20.0)).astype(np.float32)
    mic_wav = tmp_path / "mic.wav"
    sys_wav = tmp_path / "sys.wav"
    sf.write(str(mic_wav), tone(2.0), 16_000, subtype="PCM_16")
    sf.write(str(sys_wav), loud_noise, 16_000, subtype="PCM_16")

    now = datetime(2026, 6, 3, 12, 0, 0).astimezone()
    job = {
        "chunk_seq": 1,
        "session_id": "20260603T120000_abcd1234",
        "audio_paths": {"microphone": str(mic_wav), "system": str(sys_wav)},
        "audio_sources": ["microphone", "system"],
        "start_time": now.isoformat(),
        "end_time": now.isoformat(),
        "expected_duration_seconds": 2.0,
        "actual_duration_seconds": 2.0,
        "gap_seconds": 0.0,
        "incomplete": False,
        "output_root": str(tmp_path / "transcripts"),
        "asr_engine": "cohere",
        "asr_repo": "fake/repo",
        "asr_label": "fake:test",
        "language": None,
        "keep_audio": False,
        "skip_silence": True,
        "echo_cancel": True,
    }
    w = InlineWorker()
    w.start()
    try:
        w.submit(job)
        res = w.poll_result(timeout=10.0)
    finally:
        w.stop()

    assert res is not None and res["ok"] is True
    assert aec_calls == [1]  # AEC still ran to clean speaker bleed from mic
    assert engine.calls == 1  # system white noise still skipped for ASR


def test_worker_does_not_load_model_or_arm_idle_on_silent_chunk(
    tmp_path: Path, monkeypatch: Any
) -> None:
    """An all-silent chunk skips transcription and leaves model_resident False."""
    from datetime import datetime

    from tests.unit._inbox_fakes import FakeEngine, InlineWorker, install_fake_asr, silence

    engine = FakeEngine()
    install_fake_asr(monkeypatch, engine)

    seen_resident: list[bool] = []
    real_next = worker._next_message

    def spy_next(in_q: Any, model_resident: bool, idle_unload: bool, secs: float) -> Any:
        seen_resident.append(model_resident)
        return real_next(in_q, model_resident, idle_unload, secs)

    monkeypatch.setattr(worker, "_next_message", spy_next)

    mic_wav = tmp_path / "silent.wav"
    sf.write(str(mic_wav), silence(3.0), 16_000, subtype="PCM_16")
    now = datetime(2026, 6, 3, 12, 0, 0).astimezone()
    job = {
        "chunk_seq": 1,
        "session_id": "20260603T120000_abcd1234",
        "audio_paths": {"microphone": str(mic_wav)},
        "audio_sources": ["microphone"],
        "start_time": now.isoformat(),
        "end_time": now.isoformat(),
        "expected_duration_seconds": 3.0,
        "actual_duration_seconds": 3.0,
        "gap_seconds": 0.0,
        "incomplete": False,
        "output_root": str(tmp_path / "transcripts"),
        "asr_engine": "cohere",
        "asr_repo": "fake/repo",
        "asr_label": "fake:test",
        "language": None,
        "keep_audio": False,
        "skip_silence": True,
        "whisper_idle_unload": True,
        "whisper_idle_unload_seconds": 10.0,
    }
    w = InlineWorker()
    w.start()
    try:
        w.submit(job)
        res = w.poll_result(timeout=10.0)
    finally:
        w.stop()

    assert res is not None and res["ok"] is True
    assert res["skipped_empty"] is True
    assert engine.calls == 0
    assert not mic_wav.exists()
    assert seen_resident == [False, False]  # never armed idle-unload for an unloaded model
