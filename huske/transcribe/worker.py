"""Transcription worker subprocess.

Why a subprocess? The ASR backends (Parakeet / Whisper) do Metal-bound
inference that releases the GIL, but the model loads (~hundreds of MB to GPU)
and audio decoding happen on the Python side and would still hitch the audio
drainer if run in-process. A spawn subprocess also keeps the worker's MLX state
isolated from PortAudio in the parent.

The worker is engine-agnostic: it builds one ``TranscriptionEngine`` (see
``huske.transcribe.engines``) per session from the job's ``asr_engine`` field,
transcribes each per-source WAV, tags the segments with their source,
de-duplicates cross-channel echo, and writes a Markdown transcript only when
the result contains text.
"""

from __future__ import annotations

import multiprocessing as mp
import os
import queue
import signal
import threading
import time
import traceback
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from huske.models import FrontmatterValue
from huske.transcribe.vocabulary import Vocabulary

# Use spawn on macOS to keep PortAudio out of the child.
_ctx = mp.get_context("spawn")


@dataclass
class TranscribeJob:
    chunk_seq: int
    session_id: str
    audio_paths: dict[str, str]  # source -> WAV path
    start_time: str  # ISO 8601
    end_time: str
    expected_duration_seconds: float
    actual_duration_seconds: float
    gap_seconds: float
    audio_sources: list[str]
    incomplete: bool
    output_root: str
    config_model: str
    config_compute_type: str
    config_device: str
    language: str | None
    keep_audio: bool
    keep_audio_format: str = "wav"


@dataclass
class TranscribeResult:
    chunk_seq: int
    ok: bool
    transcript_path: str | None
    error: str | None
    skipped_empty: bool = False


# format -> (libsndfile container, subtype, file extension)
_KEEP_AUDIO_SPECS: dict[str, tuple[str, str | None, str]] = {
    "opus": ("OGG", "OPUS", ".opus"),
    "flac": ("FLAC", None, ".flac"),
}


_COMPRESS_BLOCK = 65_536


def _compress_kept_audio(wav_path: Path, fmt: str) -> None:
    """Transcode a finished chunk WAV to a compressed sibling, then drop the WAV.

    The ASR engine has already read the WAV, so the codec is irrelevant to the
    transcript — this only shrinks what ``--keep-audio`` leaves on disk. Encoded
    with libsndfile via ``soundfile`` (no extra dependency). Streams in blocks
    so a long chunk is never fully decoded into RAM. Best-effort: on any
    failure the original WAV is kept and any partial output removed.
    """
    spec = _KEEP_AUDIO_SPECS.get(fmt)
    if spec is None:
        return
    container, subtype, ext = spec
    out = wav_path.with_suffix(ext)
    try:
        import soundfile as sf

        with sf.SoundFile(str(wav_path)) as src:
            kwargs: dict[str, Any] = {
                "mode": "w",
                "samplerate": src.samplerate,
                "channels": src.channels,
                "format": container,
            }
            if subtype is not None:
                kwargs["subtype"] = subtype
            with sf.SoundFile(str(out), **kwargs) as dst:
                while True:
                    block = src.read(_COMPRESS_BLOCK)
                    if len(block) == 0:
                        break
                    dst.write(block)
        wav_path.unlink(missing_ok=True)
    except Exception:
        out.unlink(missing_ok=True)  # drop any half-written file; keep the WAV


def cleanup_chunk_audio(
    audio_paths: dict[str, str] | dict[str, Path],
    *,
    keep_audio: bool,
    keep_audio_format: str = "wav",
) -> None:
    """Drop or compress per-source WAVs once a chunk is done (or skipped as silence)."""
    if not keep_audio:
        for p in audio_paths.values():
            try:
                Path(p).unlink(missing_ok=True)
            except OSError:
                pass
    elif keep_audio_format != "wav":
        for p in audio_paths.values():
            _compress_kept_audio(Path(p), keep_audio_format)


_SENTINEL = "__STOP__"
_READY_MSG = "__READY__"


def _configure_worker_signal_handlers() -> None:
    """Let the parent process own terminal Ctrl+C shutdown."""
    signal.signal(signal.SIGINT, signal.SIG_IGN)


# How often the worker checks that the process that started it still exists.
PARENT_POLL_SECONDS = 1.0


def _parent_is_gone(parent_pid: int) -> bool:
    """True once the process that started this worker no longer exists.

    A child whose parent dies is re-parented (to launchd on macOS), so its
    parent pid stops being the one captured at start. Polling ``getppid`` is
    the portable way to notice; macOS has no ``PR_SET_PDEATHSIG``.
    """
    return os.getppid() != parent_pid


def _exit_orphaned() -> None:
    """Leave now. Not ``sys.exit``: that only raises in the watcher thread,
    and a flag would not be seen by a main thread inside a minutes-long MLX
    transcribe call. Nobody is left to read a result or a status code."""
    os._exit(0)


def _watch_parent(
    parent_pid: int,
    *,
    interval: float = PARENT_POLL_SECONDS,
    is_gone: Callable[[int], bool] = _parent_is_gone,
    on_orphaned: Callable[[], None] = _exit_orphaned,
    sleep: Callable[[float], None] = time.sleep,
) -> threading.Thread:
    """Exit this worker when its parent dies (daemon thread).

    Without it, killing ``huske inbox process`` (or ``huske run``) left the
    worker re-parented and transcribing for nobody at full CPU, holding the
    Metal heap and the dead parent's stdout/stderr pipes open — which also
    kept whoever was reading those pipes waiting forever.
    """

    def watch() -> None:
        while not is_gone(parent_pid):
            sleep(interval)
        on_orphaned()

    thread = threading.Thread(target=watch, name="huske-asr-parent-watch", daemon=True)
    thread.start()
    return thread


# Returned by ``_next_message`` when the idle window elapsed with no new job.
_IDLE_TIMEOUT = object()


def _next_message(
    in_q: Any,
    model_resident: bool,
    idle_unload: bool,
    idle_unload_seconds: float,
) -> Any:
    """Block for the next job message off ``in_q``.

    When the model is resident and idle-unload is enabled, wait at most
    ``idle_unload_seconds`` and return ``_IDLE_TIMEOUT`` if nothing arrives, so
    the caller can drop the model and keep waiting. Otherwise block
    indefinitely — there is no point timing out when nothing is resident to
    free, and a queued backlog keeps the model warm by arriving in time.
    """
    if model_resident and idle_unload:
        try:
            return in_q.get(timeout=idle_unload_seconds)
        except queue.Empty:
            return _IDLE_TIMEOUT
    return in_q.get()


def _ordered_sources(audio_paths: dict[str, str], audio_sources: list[str]) -> list[str]:
    """Sources to transcribe, in ``audio_sources`` order then any extras.

    Stable ordering keeps the merged transcript deterministic across runs and
    makes concurrent same-start segments break ties by source, not dict order.
    """
    ordered: list[str] = []
    for s in audio_sources or []:
        if s in audio_paths and s not in ordered:
            ordered.append(s)
    for s in audio_paths:
        if s not in ordered:
            ordered.append(s)
    return ordered


def _mark_echoes(
    segments: list[Any],
    arrays: dict[str, Any],
    echo_mode: str,
    *,
    cleaned_mic: Any | None = None,
) -> None:
    """Apply text and audio-level echo marking in-place."""
    if echo_mode == "off":
        return

    from huske.transcribe.dedup import mark_cross_channel_echoes

    mark_cross_channel_echoes(segments)
    if "microphone" not in arrays or "system" not in arrays:
        return

    from huske.transcribe.aec import mark_acoustic_echoes

    mark_acoustic_echoes(
        segments,
        arrays["microphone"],
        arrays["system"],
        cleaned_mic=cleaned_mic,
    )


_UNSET = object()


def _transcribe_source(
    engine: Any,
    audio: Any,
    source: str,
    skip_silence: bool,
    *,
    plan: Any = _UNSET,
) -> list[Any]:
    """Transcribe one source, feeding the engine only its voiced stretches.

    With ``skip_silence`` the silent parts are cut out first (see
    ``speech_crop``) and the segments mapped back onto the source's timeline; a
    source with no speech at all is not transcribed (nor is the model loaded
    for it). Without, or when there is little to cut, the whole source goes in.
    """
    if plan is _UNSET:
        plan = None
        if skip_silence:
            from huske.transcribe.engines.base import TARGET_SAMPLE_RATE
            from huske.transcribe.speech_crop import plan_speech_crop

            plan = plan_speech_crop(audio, TARGET_SAMPLE_RATE)
    if plan is not None and not plan.spans:
        return []
    segments = list(engine.transcribe(plan.compact(audio) if plan is not None else audio))
    for seg in segments:
        if plan is not None:
            seg.start, seg.end = plan.to_source(seg.start, seg.end)
        seg.source = source
    return segments


def _job_id_echo(job_data: dict[str, Any]) -> dict[str, str]:
    """``{"job_id": …}`` when the job carried one, else ``{}``.

    Live chunk jobs have no ``job_id`` and are matched by ``chunk_seq``; jobs
    from the engine inbox carry a string id because their ``chunk_seq`` values
    (1…N per imported recording) can collide with the live session's.
    """
    job_id = job_data.get("job_id")
    return {"job_id": job_id} if isinstance(job_id, str) else {}


def _extra_frontmatter(raw: Any) -> dict[str, FrontmatterValue] | None:
    """Sanitize a job's additive frontmatter: string keys; scalar values or
    lists of strings (``meeting_attendees``)."""
    if not isinstance(raw, dict):
        return None
    clean: dict[str, FrontmatterValue] = {}
    for key, value in raw.items():
        if not isinstance(key, str):
            continue
        if isinstance(value, (str, int, float, bool)):
            clean[key] = value
        elif isinstance(value, list) and all(isinstance(v, str) for v in value):
            clean[key] = list(value)
    return clean or None


def _name_call_lines(
    job_data: dict[str, Any], seg_dicts: list[dict[str, Any]]
) -> tuple[dict[str, FrontmatterValue] | None, dict[str, Any] | None]:
    """Name the chunk's ``system`` lines from the call window (ADR 0015).

    Returns the frontmatter keys to add and counts for the engine's log (never
    names: the log may be pasted into an issue). Never raises: a transcript is
    written unnamed rather than not at all.
    """
    raw = job_data.get("call_readings")
    if not raw:
        return None, None
    try:
        from huske.callnames.attribution import attribute_segments, readings_from_wire

        readings = readings_from_wire(raw)
        if not readings:
            return None, None
        names = job_data.get("my_names")
        my_names = [n for n in names if isinstance(n, str)] if isinstance(names, list) else []
        seconds = float(job_data.get("actual_duration_seconds") or 0.0)
        found = attribute_segments(
            seg_dicts, readings, my_names, duration_ms=seconds * 1000.0 if seconds > 0 else None
        )
    except Exception as exc:  # pragma: no cover - defensive
        return None, {"error": f"{type(exc).__name__}: {exc}"}
    front: dict[str, FrontmatterValue] = {}
    if found.app:
        front["call_app"] = found.app
    if found.speakers:
        front["speakers"] = list(found.speakers)
    if found.participants:
        front["participants"] = list(found.participants)
    counts = {"app": found.app, "lines": found.lines, "named": found.named}
    return front or None, counts


def _job_frontmatter(
    job_data: dict[str, Any], start_time: Any, end_time: Any
) -> dict[str, FrontmatterValue] | None:
    """The job's own additive keys plus the meeting the calendar names.

    The meeting lookup (ADR 0016) never fails a transcript: any problem means
    no ``meeting_*`` keys. Keys the job already set win.
    """
    extra = _extra_frontmatter(job_data.get("extra_frontmatter")) or {}
    mode = job_data.get("calendar_metadata")
    snapshot = job_data.get("calendar_snapshot_path")
    if isinstance(mode, str) and isinstance(snapshot, str) and snapshot:
        try:
            from huske.meetings import meeting_frontmatter

            for key, value in meeting_frontmatter(snapshot, mode, start_time, end_time).items():
                extra.setdefault(key, value)
        except Exception:  # pragma: no cover - defensive: never lose a transcript
            pass
    return extra or None


def _job_model(job_data: dict[str, Any]) -> tuple[str, str, str]:
    """``(family, repo, label)`` from a job; older job shapes still work."""
    family = str(job_data.get("asr_engine", "cohere"))
    repo = job_data.get("asr_repo")
    label = job_data.get("asr_label")
    if isinstance(repo, str) and repo and isinstance(label, str) and label:
        return family, repo, label
    from huske.transcribe.catalog import resolve_model

    class _Legacy:
        asr_model = None
        asr_engine = family
        model = job_data.get("config_model", "base")
        parakeet_model = job_data.get("parakeet_model") or ""

    spec = resolve_model(_Legacy())
    return spec.family, spec.repo, spec.label


def asr_job_fields(cfg: Any) -> dict[str, Any]:
    """The model, language and dictionary fields every ASR job carries.

    Shared by live chunks (``chunk_to_job``) and the engine inbox, so a phone
    recording is transcribed exactly like a live one.
    """
    from huske.transcribe.catalog import resolve_model

    spec = resolve_model(cfg)
    return {
        "asr_engine": spec.family,
        "asr_repo": spec.load_from,
        "asr_label": spec.label,
        # Legacy fields, kept so an older worker could still read the job.
        "config_model": cfg.model,
        "parakeet_model": cfg.parakeet_model,
        "language": cfg.language,
        **Vocabulary.from_runtime_config(cfg).to_job(),
        "parakeet_word_boost": cfg.parakeet_word_boost,
        "cohere_transcript_mode": str(getattr(cfg, "cohere_transcript_mode", "clean")),
        "skip_silence": bool(getattr(cfg, "asr_skip_silence", True)),
    }


def _worker_main(
    in_q: Any,
    out_q: Any,
    footprint: dict[str, Any] | None = None,
    parent_pid: int | None = None,
) -> None:
    """Subprocess entry point. Loops on jobs until sentinel arrives.

    ``parent_pid`` is the pid of the process that spawned this worker; when
    given, the worker exits as soon as that process is gone. (Left out when
    the loop runs on a thread, as the tests do.)
    """
    _configure_worker_signal_handlers()
    if parent_pid is not None:
        _watch_parent(parent_pid)

    from huske.proctitle import set_process_title

    set_process_title("huske-asr")

    # Defer heavy imports until inside the subprocess.
    from datetime import datetime as _dt
    from pathlib import Path as _Path

    import mlx.core as mx

    from huske.mlx_runtime import configure_mlx_limits, mlx_memory_mb, reclaim_mlx, rss_mb

    limits = footprint or {}
    cache_limit_mb = int(limits.get("metal_cache_limit_mb", 512))
    memory_limit_mb = int(limits.get("metal_memory_limit_mb", 8192))
    recycle_idle = bool(limits.get("recycle_idle_process", True))

    # Force the Metal context to initialize *before* the parent process can
    # start the Core Audio tap. If the worker's first Metal allocation happens
    # after the parent has loaded the Core Audio Tap framework, the spawned
    # subprocess gets silently killed (SIGKILL with no Python traceback) the
    # moment the backend tries to load model weights. The mechanism appears to
    # be Mach-port / framework state inherited across spawn. Eagerly touching
    # Metal here keeps the worker alive for the rest of the session. On a cold
    # M-series chip, this can take 20-40 s as Metal compiles its kernels for the
    # first time; the parent's ``wait_ready`` timeout has to be sized to match.
    mx.eval(mx.zeros(1))
    configure_mlx_limits(
        cache_limit_mb=cache_limit_mb,
        memory_limit_mb=memory_limit_mb,
        wired_limit_mb=0,
    )
    out_q.put(_READY_MSG)

    from huske.models import AudioChunk
    from huske.paths import transcript_filename
    from huske.transcribe.engines import Segment, build_engine
    from huske.transcribe.engines.base import load_mono_16k
    from huske.transcribe.writer import (
        body_from_source_segments,
        build_transcript_from_segments,
        write_transcript_if_nonempty,
    )

    # The engine persists for the worker's lifetime; ``unload`` drops only its
    # resident model so the next job reloads it (idle-unload). Rebuilt only if
    # the job's engine selection changes (it never does mid-session).
    engine: Any = None
    engine_key: tuple[str, str, str] | None = None
    model_resident = False
    idle_unload = False
    idle_unload_seconds = 120.0

    while True:
        msg = _next_message(in_q, model_resident, idle_unload, idle_unload_seconds)
        if msg is _IDLE_TIMEOUT:
            # Genuinely idle past the window — reclaim the model until the next
            # job. Safe even if nothing is loaded (no-op). Recycle exits the
            # process so macOS can take the Metal heap back; the parent respawns.
            if engine is not None:
                engine.unload()
            reclaim_mlx()
            model_resident = False
            if recycle_idle:
                try:
                    out_q.put({"event": "idle_recycle"})
                except Exception:
                    pass
                return
            continue
        if msg == _SENTINEL:
            return
        if not isinstance(msg, dict):
            continue
        job_data = msg
        idle_unload = bool(job_data.get("whisper_idle_unload", False))
        idle_unload_seconds = float(job_data.get("whisper_idle_unload_seconds", 120.0))
        try:
            asr_engine, asr_repo, asr_label = _job_model(job_data)
            language = job_data["language"]

            key = (asr_engine, asr_repo, asr_label)
            if engine is None or key != engine_key:
                engine = build_engine(
                    asr_engine,
                    repo=asr_repo,
                    label=asr_label,
                    language=language,
                    compute_type=job_data.get("config_compute_type", "int8"),
                )
                engine_key = key
            # Language and dictionary are per job: an imported recording can
            # carry its own language. Never reloads the model.
            vocabulary = Vocabulary.from_job(job_data)
            set_options = getattr(engine, "set_options", None)
            if callable(set_options):
                set_options(
                    language=language,
                    vocabulary=vocabulary,
                    word_boost=bool(job_data.get("parakeet_word_boost", False)),
                    transcript_mode=str(job_data.get("cohere_transcript_mode", "clean")),
                )

            audio_paths: dict[str, str] = dict(job_data["audio_paths"])
            sources = _ordered_sources(audio_paths, job_data.get("audio_sources") or [])

            # Load each source as 16 kHz mono (the worker owns audio I/O so it
            # can cancel echo before transcription).
            arrays = {src: load_mono_16k(audio_paths[src]) for src in sources}

            # Pre-plan speech cropping for ``system`` and check whether the
            # far-end carries any acoustic energy at all. When ``system`` is
            # genuinely silent (RMS < -55 dBFS), skip WebRTC AEC3 — there is no
            # speaker output to echo. When ``system`` carries loud non-speech
            # audio (e.g. ambient noise on speakers), AEC still cleans the mic
            # even though ``system`` itself is skipped for ASR.
            skip_silence = bool(job_data.get("skip_silence", True))
            plans: dict[str, Any] = {}
            sys_has_aec_signal = False
            if "system" in arrays and arrays["system"].size:
                import numpy as np

                sys_rms = float(np.sqrt(np.mean(np.square(arrays["system"], dtype=np.float64))))
                sys_has_aec_signal = sys_rms >= 10 ** (-55.0 / 20.0)
                if skip_silence:
                    from huske.transcribe.engines.base import TARGET_SAMPLE_RATE
                    from huske.transcribe.speech_crop import plan_speech_crop

                    plans["system"] = plan_speech_crop(arrays["system"], TARGET_SAMPLE_RATE)

            # Acoustic echo cancellation: remove the system audio that bled into
            # the mic over speakers, using the clean system channel as the
            # far-end reference, *before* transcription. WebRTC AEC3 by default
            # (coherence suppression as the fallback). Self-gating — with
            # headphones there is no echo path and the mic passes through. The
            # transcript-level dedup below is the backstop.
            orig_mic = arrays.get("microphone")
            cleaned_mic = None
            if (
                job_data.get("echo_cancel", True)
                and (sys_has_aec_signal or not skip_silence)
                and "microphone" in arrays
                and "system" in arrays
                and arrays["microphone"].size
                and arrays["system"].size
            ):
                from huske.transcribe.aec import remove_echo

                arrays["microphone"], _echo_method = remove_echo(
                    arrays["microphone"],
                    arrays["system"],
                    method=str(job_data.get("echo_canceller", "auto")),
                )
                cleaned_mic = arrays["microphone"]

            if skip_silence:
                from huske.transcribe.engines.base import TARGET_SAMPLE_RATE
                from huske.transcribe.speech_crop import plan_speech_crop

                for source in sources:
                    if source not in plans:
                        plans[source] = plan_speech_crop(arrays[source], TARGET_SAMPLE_RATE)

            # Arm idle-unload only when at least one source actually has audio
            # to transcribe (before the first transcribe loads weights, so a
            # mid-job throw still reaches the unload path next iteration).
            any_to_transcribe = any(
                not (plans.get(source) is not None and not plans[source].spans)
                and arrays[source].size > 0
                for source in sources
            )
            if any_to_transcribe:
                model_resident = True

            merged: list[Segment] = []
            for source in sources:
                merged.extend(
                    _transcribe_source(
                        engine,
                        arrays[source],
                        source,
                        skip_silence,
                        plan=plans[source] if skip_silence else None,
                    )
                )

            # Stable sort: ties (same start) preserve source order.
            merged.sort(key=lambda s: (s.start, s.source))

            echo_mode = job_data.get("echo_dedup", "drop")
            mark_arrays = dict(arrays)
            if orig_mic is not None:
                mark_arrays["microphone"] = orig_mic
            _mark_echoes(merged, mark_arrays, echo_mode, cleaned_mic=cleaned_mic)

            seg_dicts: list[dict[str, Any]] = []
            for s in merged:
                if s.echo and echo_mode == "drop":
                    continue
                seg_dicts.append(
                    {
                        "start": s.start,
                        "end": s.end,
                        # The dictionary's deterministic pass: "heard as X →
                        # write Y" replacements and distinctive casing.
                        "text": vocabulary.apply(s.text),
                        "source": s.source,
                        "echo": s.echo,
                        "confidence": s.confidence,
                    }
                )

            start_time = _dt.fromisoformat(job_data["start_time"])
            end_time = _dt.fromisoformat(job_data["end_time"])

            # Names from the call window go on system lines before rendering.
            call_front, call_counts = _name_call_lines(job_data, seg_dicts)
            extra = _job_frontmatter(job_data, start_time, end_time)
            if call_front:
                extra = {**call_front, **(extra or {})}

            body = body_from_source_segments(start_time, seg_dicts)

            transcript = build_transcript_from_segments(
                session_id=job_data["session_id"],
                chunk_seq=job_data["chunk_seq"],
                start_time=start_time,
                end_time=end_time,
                expected_duration_seconds=job_data["expected_duration_seconds"],
                actual_duration_seconds=job_data["actual_duration_seconds"],
                gap_seconds=job_data["gap_seconds"],
                audio_sources=job_data["audio_sources"],
                model=engine.model_label,
                language=language or "auto",
                incomplete=job_data["incomplete"],
                text=body,
                segments=seg_dicts or None,
                extra_frontmatter=extra,
            )

            output_root = _Path(job_data["output_root"])
            day = output_root / start_time.date().isoformat()
            primary_path = next(iter(audio_paths.values()))
            chunk_proxy = AudioChunk(
                chunk_seq=transcript.chunk_seq,
                session_id=transcript.session_id,
                start_time=transcript.start_time,
                expected_duration_seconds=transcript.duration_seconds,
                audio_path=_Path(primary_path),
            )
            target = day / transcript_filename(chunk_proxy).name
            # Imported recordings (engine inbox) carry a deterministic session
            # id, so a retry must rewrite the same file, not disambiguate it.
            written = write_transcript_if_nonempty(
                transcript, target, overwrite=bool(job_data.get("overwrite", False))
            )

            # Audio cleanup. Without --keep-audio, drop the per-source WAVs.
            # With it, transcode each WAV to the configured (compressed) format
            # and remove the WAV so retained audio stays small.
            cleanup_chunk_audio(
                audio_paths,
                keep_audio=bool(job_data.get("keep_audio", False)),
                keep_audio_format=str(job_data.get("keep_audio_format", "wav")),
            )

            mem = mlx_memory_mb()
            out_q.put(
                {
                    "chunk_seq": job_data["chunk_seq"],
                    "ok": True,
                    "transcript_path": str(written) if written is not None else None,
                    "skipped_empty": written is None,
                    "error": None,
                    "rss_mb": rss_mb(),
                    **mem,
                    **({"call_names": call_counts} if call_counts else {}),
                    **_job_id_echo(job_data),
                }
            )
        except Exception as exc:
            tb = traceback.format_exc()
            out_q.put(
                {
                    "chunk_seq": job_data.get("chunk_seq", -1),
                    "ok": False,
                    "transcript_path": None,
                    "error": f"{exc}\n{tb}",
                    **_job_id_echo(job_data),
                }
            )
        finally:
            # Release the transient Metal buffer pool after every job so the
            # decode/encode working set doesn't stay pinned through the idle gap.
            reclaim_mlx()


class TranscriptionWorker:
    """Manages the transcription subprocess + job/result queues."""

    SENTINEL = _SENTINEL

    def __init__(
        self,
        *,
        metal_cache_limit_mb: int = 512,
        metal_memory_limit_mb: int = 8192,
        recycle_idle_process: bool = True,
    ) -> None:
        self._footprint = {
            "metal_cache_limit_mb": metal_cache_limit_mb,
            "metal_memory_limit_mb": metal_memory_limit_mb,
            "recycle_idle_process": recycle_idle_process,
        }
        self._in_q: Any = _ctx.Queue()
        self._out_q: Any = _ctx.Queue()
        self._proc: Any = None

    def start(self) -> None:
        if self._proc is not None and self._proc.is_alive():
            return
        if self._proc is not None:
            self._close_queues()
            self._in_q = _ctx.Queue()
            self._out_q = _ctx.Queue()
        self._proc = _ctx.Process(
            target=_worker_main,
            # Our pid, taken here rather than `getppid()` in the child: a
            # parent that dies during the child's startup is still noticed.
            args=(self._in_q, self._out_q, self._footprint, os.getpid()),
            name="huske-worker",
        )
        self._proc.start()

    def ensure_ready(self, timeout: float = 90.0) -> bool:
        """Restart the child if it recycled or died, then wait for Metal init."""
        if self._proc is not None and self._proc.is_alive():
            return True
        self.start()
        return self.wait_ready(timeout=timeout)

    def wait_ready(self, timeout: float = 90.0) -> bool:
        """Block until the worker has finished its eager Metal init.

        Returns True on readiness, False on timeout or worker death. Capture
        must not start until this returns True — see ``_worker_main`` for
        the rationale.
        """
        import time

        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                msg = self._out_q.get(timeout=0.5)
                if msg == _READY_MSG:
                    return True
            except queue.Empty:
                if self._proc is None or not self._proc.is_alive():
                    return False
        return False

    def submit(self, job: dict[str, Any]) -> None:
        if self._proc is None or not self._proc.is_alive():
            if not self.ensure_ready():
                raise RuntimeError("transcription worker failed to restart")
        self._in_q.put(job)

    @property
    def pid(self) -> int | None:
        if self._proc is None or not self._proc.is_alive():
            return None
        pid = getattr(self._proc, "pid", None)
        return int(pid) if isinstance(pid, int) and pid > 0 else None

    def poll_result(self, timeout: float = 0.0) -> dict[str, Any] | None:
        try:
            msg = self._out_q.get(timeout=timeout)
        except queue.Empty:
            return None
        if isinstance(msg, dict):
            return msg
        return None

    def stop(self, drain_timeout: float = 60.0) -> None:
        if self._proc is None:
            return
        try:
            self._in_q.put(_SENTINEL)
        except (ValueError, OSError):
            # Queue already closed — nothing to signal.
            pass
        self._proc.join(timeout=drain_timeout)
        if self._proc.is_alive():
            self._proc.terminate()
            self._proc.join(timeout=2.0)
            if self._proc.is_alive():
                self._proc.kill()
                self._proc.join(timeout=2.0)
        self._proc = None
        self._close_queues()

    def _close_queues(self) -> None:
        # Drain leftovers and close both queues so the multiprocessing
        # resource_tracker doesn't warn about leaked semaphores at shutdown.
        for q in (self._in_q, self._out_q):
            try:
                while True:
                    q.get_nowait()
            except (queue.Empty, OSError, EOFError, ValueError):
                pass
            try:
                q.cancel_join_thread()
            except Exception:
                pass
            try:
                q.close()
            except Exception:
                pass

    @property
    def queue_depth(self) -> int:
        # NOTE: mp.Queue.qsize() raises NotImplementedError on macOS, so this
        # returns 0 there. The orchestrator tracks the true in-flight count via
        # `pending_chunks` (run_loop) and drives the UI from that; this property
        # is kept for Linux/tests and rough display only.
        try:
            return int(self._in_q.qsize())
        except (NotImplementedError, OSError):
            return 0

    @property
    def alive(self) -> bool:
        return self._proc is not None and self._proc.is_alive()


def chunk_to_job(
    chunk: Any,  # AudioChunk
    cfg: Any,  # RuntimeConfig
) -> dict[str, Any]:
    if chunk.audio_paths:
        audio_paths = {s: str(p) for s, p in chunk.audio_paths.items()}
    else:
        # Recovery path: only the legacy single audio_path is known. Tag it
        # under the first source label so the worker can still process it.
        primary = chunk.audio_sources[0] if chunk.audio_sources else "microphone"
        audio_paths = {primary: str(chunk.audio_path)}
    return {
        "chunk_seq": chunk.chunk_seq,
        "session_id": chunk.session_id,
        "audio_paths": audio_paths,
        "start_time": chunk.start_time.isoformat(),
        "end_time": (chunk.end_time or chunk.start_time).isoformat(),
        "expected_duration_seconds": float(chunk.expected_duration_seconds),
        "actual_duration_seconds": float(chunk.actual_duration_seconds or 0.0),
        "gap_seconds": float(chunk.gap_seconds),
        "audio_sources": list(chunk.audio_sources),
        "incomplete": bool(chunk.is_partial),
        "output_root": str(cfg.output_root),
        **asr_job_fields(cfg),
        "config_compute_type": cfg.compute_type,
        "config_device": cfg.device,
        "echo_cancel": cfg.echo_cancel,
        "echo_canceller": cfg.echo_canceller,
        "echo_dedup": cfg.echo_dedup,
        "keep_audio": cfg.keep_audio,
        "keep_audio_format": cfg.keep_audio_format,
        "whisper_idle_unload": cfg.whisper_idle_unload,
        "whisper_idle_unload_seconds": cfg.whisper_idle_unload_seconds,
        **calendar_job_fields(cfg),
    }


def calendar_job_fields(cfg: Any) -> dict[str, Any]:
    """Where the worker finds the calendar snapshot, and what to take from it."""
    return {
        "calendar_metadata": getattr(cfg, "calendar_metadata", "off"),
        "calendar_snapshot_path": str(getattr(cfg, "calendar_snapshot_path", "") or ""),
    }
