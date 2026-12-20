"""Main orchestration: `huske run` and `huske recover`."""

from __future__ import annotations

import os
import signal
import subprocess
import sys
import threading
import time
from collections import deque
from collections.abc import Callable
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

from huske import __version__, logging_setup, paths
from huske.callnames.watcher import CallWatcher
from huske.capture.coordinator import CaptureCoordinator
from huske.capture.devices import (
    list_input_devices,
    match_input_device,
    resolve_input_device_with_fallback,
    validate_device,
)
from huske.chunker.rotator import ChunkRotator
from huske.config import RuntimeConfig, load_config, update_user_config
from huske.control import Command, CommandChannel
from huske.inbox.processor import InboxProcessor, is_inbox_job_id
from huske.ipc import ControlServer
from huske.ipc.protocol import ControlSnapshot, DeviceList, InputDeviceEntry
from huske.mlx_runtime import GatedDistiller, MetalGate, rss_bytes_by_pid
from huske.models import AudioChunk, AudioSource, RenderState, SessionState
from huske.output_readme import ensure_output_readme
from huske.recovery.scanner import (
    RecoveryReport,
    cleanup_session_dir,
    move_to_incomplete,
    scan_orphans,
)
from huske.screenshots import ScreenshotCapturer
from huske.session import RecordingSession
from huske.sync.worker import SyncStatus
from huske.transcribe.speech_crop import chunk_has_speech
from huske.transcribe.worker import TranscriptionWorker, chunk_to_job, cleanup_chunk_audio

_HEARTBEAT_TIMEOUT_SECONDS = 5.0
# How often the engine re-reads its processes' memory for the snapshot.
_RSS_REFRESH_SECONDS = 1.0

# Mic doctor: how long the mic stream may go without delivering audio (in
# awake/monotonic time, so sleep doesn't count) before we recycle it, and the
# minimum spacing between rescan/reopen attempts. Reopening tears the stream
# down for a moment, so both are deliberately coarse.
_MIC_RESTART_STALE_SECONDS = 30.0
_MIC_RECLAIM_INTERVAL_SECONDS = 30.0


def _print(msg: str) -> None:
    print(msg, flush=True)


def _make_asr_worker(cfg: RuntimeConfig) -> TranscriptionWorker:
    return TranscriptionWorker(
        metal_cache_limit_mb=cfg.metal_cache_limit_mb,
        metal_memory_limit_mb=cfg.metal_memory_limit_mb,
        recycle_idle_process=cfg.recycle_idle_process,
    )


def build_control_snapshot(
    state: RenderState,
    *,
    session_id: str,
    session_started_at: datetime,
    output_root: Path,
    input_device_name: str | None,
) -> ControlSnapshot:
    """Serialize the live render state into a v2 control-plane snapshot.

    Pure so the wire shape the native app depends on stays unit-testable
    without running a capture session.
    """
    peaks = state.peak_levels
    return ControlSnapshot(
        session_id=session_id,
        recording=state.recording,
        paused=state.paused,
        stopping=state.stopping,
        current_chunk_seq=state.current_chunk_seq,
        queue_depth=state.queue_depth,
        screenshots_enabled=state.screenshots_enabled,
        distill_enabled=state.distill_enabled,
        last_saved_name=state.last_saved.name if state.last_saved else None,
        peak_mic_db=round(float(peaks[0]), 1) if len(peaks) >= 1 else -120.0,
        peak_system_db=round(float(peaks[1]), 1) if len(peaks) >= 2 else -120.0,
        chunk_started_at=(
            state.chunk_started_at.isoformat() if state.chunk_started_at else None
        ),
        next_rotation_at=(
            state.next_rotation_at.isoformat() if state.next_rotation_at else None
        ),
        session_started_at=session_started_at.isoformat(),
        huske_version=__version__,
        output_root=str(output_root),
        last_saved_path=str(state.last_saved) if state.last_saved else None,
        screenshots_count=state.screenshots_count,
        input_device_name=input_device_name,
        warnings=dict(state.warnings),
        events=[
            {
                "ts": ev.timestamp.isoformat(),
                "severity": ev.severity,
                "message": ev.message,
            }
            for ev in list(state.events)
        ],
        asr_rss_mb=round(float(state.asr_rss_mb), 1),
        distill_rss_mb=round(float(state.distill_rss_mb), 1),
        engine_rss_mb=round(float(state.engine_rss_mb), 1),
        distill_label=state.distill_label,
    )


# ---------------------------------------------------------------------------
# huske run
# ---------------------------------------------------------------------------


def _my_names(cfg: RuntimeConfig) -> list[str]:
    """The names never given to the other side: config, then the Mac's full name."""
    names = list(cfg.my_names)
    try:
        import pwd

        full = pwd.getpwuid(os.getuid()).pw_gecos.split(",")[0].strip()
    except (KeyError, OSError, ImportError):
        full = ""
    if full and full.casefold() not in {n.casefold() for n in names}:
        names.append(full)
    return names


#: The sticky warning shown while a call app holds the mic and Huske may not
#: read its window. Words only — no names.
_CALL_NAMES_TRUST_WARNING = (
    "Speaker names need Accessibility: allow Huske in System Settings → Privacy & "
    "Security → Accessibility, or turn off call names."
)


def _start_call_names(cfg: RuntimeConfig, state: RenderState, log: Any) -> CallWatcher | None:
    """Start reading speaker names from call windows, when it can run here (ADR 0015)."""
    if not cfg.call_names or sys.platform != "darwin":
        return None
    from huske.callnames.watcher import find_helper

    helper = find_helper()
    if helper is None:
        log.info("call_names_unavailable", reason="no_helper")
        return None

    def on_status(status: str) -> None:
        # The helper says "not-trusted" only while a call app holds the mic.
        if status == "not-trusted":
            state.set_warning("call_names", _CALL_NAMES_TRUST_WARNING)
        else:
            state.clear_warning("call_names")

    watcher = CallWatcher(helper, my_names=_my_names(cfg), log=log, on_status=on_status)
    try:
        watcher.start()
    except Exception as exc:  # pragma: no cover - thread start failure
        log.warning("call_names_unavailable", reason=str(exc))
        return None
    return watcher


def run_session(
    config_path: Path | None = None,
    cli_overrides: dict[str, Any] | None = None,
) -> int:
    try:
        cfg = load_config(config_path=config_path, cli_overrides=cli_overrides)
    except ValueError as exc:
        _print(f"[error] config: {exc}")
        return 2

    # Eager directory + README.
    cfg.output_root.mkdir(parents=True, exist_ok=True)
    cfg.audio_root.mkdir(parents=True, exist_ok=True)
    cfg.logs_root.mkdir(parents=True, exist_ok=True)
    ensure_output_readme(cfg.output_root)

    # Session.
    session = RecordingSession(config=cfg)
    log_path = paths.logs_path(cfg, session.session_id)
    # Headless engine: structured console logs always on (the app or the
    # menu bar helper is the UI; the terminal shows plain progress lines).
    logging_setup.configure(log_path, level=cfg.log_level, console=True)
    log = logging_setup.get_logger("huske.run")
    log.info("starting", session_id=session.session_id, version_hint=__version__)

    # A configured `language` is only a promise on whisper, whose decoder takes a
    # language token. Parakeet infers the language per decode window and can
    # collapse code-switched speech into English; huske re-decodes windows it
    # catches, but say once, up front, that the setting is a hint here.
    from huske.transcribe.catalog import resolve_model

    asr_spec = resolve_model(cfg)
    _print(f"[huske] transcription model: {asr_spec.name} ({asr_spec.repo})")
    if cfg.language:
        support = asr_spec.language_support(cfg.language)
        if support == "unsupported":
            _print(
                f"[warn] {asr_spec.name} does not transcribe {cfg.language!r} — "
                "choose another model with `huske models use`"
            )
            log.warning("language_unsupported", language=cfg.language, model=asr_spec.id)
        elif support == "detected":
            _print(
                f"[warn] language={cfg.language!r} cannot be enforced by {asr_spec.name} — "
                "`huske models use whisper-large-v3-turbo` pins it"
            )
            log.warning("language_not_enforceable", language=cfg.language, model=asr_spec.id)

    # Resolve + validate input device.
    device_resolution = resolve_input_device_with_fallback(cfg.input_device)
    if device_resolution.warning:
        _print(f"[warn] {device_resolution.warning}")
        log.warning("device_resolution", message=device_resolution.warning)
    report = validate_device(device_resolution.device)
    if not report.ok:
        for issue in report.issues:
            _print(f"[error] {issue}")
        for s in report.suggestions:
            _print(f"  hint: {s}")
        return 3
    assert report.device is not None
    if report.suggestions:
        for s in report.suggestions:
            log.warning("device_suggestion", message=s)

    # We always mix down to mono — Whisper is mono and downmixing avoids extra work.
    cfg = cfg.model_copy(update={"channels": 1})

    # Worker. Block until the subprocess has eagerly initialized Metal —
    # if Core Audio capture starts first the worker dies silently on its
    # first Metal allocation. The cold-start cost is one-off per session
    # (~30 s on M-series) and replaces the same wait we would otherwise
    # see at the first chunk.
    worker = _make_asr_worker(cfg)
    worker.start()
    _print("[huske] warming up transcription engine (mlx Metal)…")
    if not worker.wait_ready(timeout=90.0):
        _print(
            "[error] transcription worker did not initialize within 90s — aborting"
        )
        worker.stop(drain_timeout=2.0)
        return 4

    # Render state.
    state = RenderState(
        session_id=session.session_id,
        output_root=cfg.output_root,
        recording=False,
        screenshots_enabled=False,
    )

    # The active microphone, mirrored for control-plane snapshots. A plain
    # mutable holder because closures below rebind it on live device swaps.
    active_mic = {"name": report.device.name}

    # Optional: publish immutable transcripts to a private Git repository.
    # Dependency-free, started non-blocking, and inert unless explicitly
    # enabled. Recording never waits on Git or the network.
    sync_worker = None
    if cfg.sync_enabled and cfg.sync_remote:
        from huske.sync.client import build_publisher, redact_remote
        from huske.sync.worker import SyncWorker

        try:
            sync_worker = SyncWorker(
                build_publisher(cfg),
                reconcile_on_start=True,
            )
            sync_worker.start()
            _print(f"[huske] cloud sync enabled → {redact_remote(cfg.sync_remote)}")
        except Exception as exc:
            log.warning("sync_worker_start_failed", error=str(exc))
            sync_worker = None

    # Optional background LLM correction of finished transcripts. It can be
    # toggled live and only handles this session; `huske distill` is the explicit
    # historical backfill. The isolated VPS service builds its own index from
    # the polished canonical Markdown.
    metal_gate = MetalGate()

    def _build_distill_worker() -> Any:
        from huske.distill.distiller import build_backend, build_distiller
        from huske.distill.providers import resolve_target
        from huske.distill.worker import DistillWorker

        target = resolve_target(cfg)
        backend = build_backend(cfg, target)
        # Local GPU models (built-in MLX, Ollama, a local server) share Metal
        # with ASR and wait for it; Apple Intelligence and cloud providers
        # don't touch our Metal heap, so gating them would only stall ASR.
        if target.provider.gpu_gated and not target.leaves_mac:
            backend = GatedDistiller(backend, metal_gate)
        return DistillWorker(cfg.output_root, build_distiller(cfg, backend=backend))

    def _distill_label() -> str:
        from huske.distill.providers import resolve_target

        try:
            target = resolve_target(cfg)
        except ValueError:
            return ""
        if target.name in ("mlx", "apple"):
            return target.provider.label
        return f"{target.provider.label} · {target.model or 'default model'}"

    distill_worker = None
    if cfg.distill_enabled:
        try:
            distill_worker = _build_distill_worker()
            distill_worker.start()
            _print(f"[huske] transcript cleanup on — {_distill_label()}")
        except Exception as exc:
            log.warning("distill_worker_start_failed", error=str(exc))
            state.set_warning("distill", f"cleanup unavailable: {exc}")
            distill_worker = None
    state.update(distill_enabled=distill_worker is not None, distill_label=_distill_label())
    if distill_worker is not None and cfg.distill_auto_manage and cfg.distill_backend == "ollama":
        # Make Ollama ready off the hot path so the worker (already running)
        # succeeds without the user pre-starting the daemon or pulling the model.
        # Best-effort: a failure leaves the worker's own graceful degradation.
        def _prepare_ollama() -> None:
            from huske.distill import ollama_manage
            from huske.distill.providers import resolve_target

            target = resolve_target(cfg)
            ollama_manage.ensure_ready(
                target.model or "",
                backend="ollama",
                endpoint=target.endpoint or "",
                auto_manage=True,
                emit=lambda sev, msg: state.push_event(sev, msg),  # type: ignore[arg-type]
                serve_log=cfg.logs_root / f"ollama_{session.session_id}.log",
            )

        threading.Thread(
            target=_prepare_ollama, name="huske-distill-prep", daemon=True
        ).start()

    def _on_written(path: Path) -> None:
        if sync_worker is not None:
            sync_worker.submit(str(path))
        if distill_worker is not None:
            distill_worker.submit(str(path))

    sync_status = SyncStatus()

    def _drain_sync() -> None:
        if sync_worker is None:
            return
        while True:
            evt = sync_worker.poll_event(timeout=0.0)
            if evt is None:
                break
            # A failure (or a transcript the repository holds a different copy
            # of) stays on screen as a sticky warning until a clean run clears
            # it; the activity feed gets one line per distinct problem.
            notice = sync_status.apply(evt)
            if notice.warning is None:
                state.clear_warning("sync")
            else:
                state.set_warning("sync", notice.warning)
            if notice.event is not None:
                on_event(*notice.event)
            if evt.get("ok"):
                log.info(
                    "cloud_sync",
                    changed=int(evt.get("changed", 0)),
                    updated=int(evt.get("updated", 0)),
                    conflicts=len(evt.get("conflicts") or []),
                    commit=evt.get("commit"),
                    pushed=evt.get("pushed"),
                )
            else:
                log.warning(
                    "cloud_sync_failed",
                    error=evt.get("error"),
                    attempts=evt.get("attempts"),
                    retryable=evt.get("retryable"),
                )

    def _drain_distill() -> None:
        if distill_worker is None:
            return
        while True:
            evt = distill_worker.poll_event(timeout=0.0)
            if evt is None:
                break
            if "reconcile" in evt:
                pending = int(evt.get("reconcile", 0))
                if pending:
                    on_event("info", f"cleanup: catching up {pending} transcript(s)")
            elif evt.get("ok"):
                # A success clears any prior "unavailable" sticky warning.
                state.clear_warning("distill")
                log.info(
                    "distilled",
                    path=evt.get("path"),
                    statements=evt.get("statements"),
                    skipped=evt.get("skipped", False),
                )
                # Polished `.md` is the published artifact — re-queue Git sync.
                if not evt.get("skipped") and sync_worker is not None:
                    polished = evt.get("path")
                    if polished:
                        sync_worker.submit(str(polished))
            elif evt.get("unavailable"):
                # Daemon down / no key / no consent — one sticky warning, not
                # per-chunk spam. The raw transcript stays as written.
                detail = str(evt.get("error", "")).splitlines()[0]
                state.set_warning("distill", f"cleanup unavailable, raw transcript kept: {detail}")
            else:
                detail = str(evt.get("error", "")).splitlines()[0]
                on_event("warn", f"cleanup failed, raw transcript kept: {detail}")

    def _on_tick() -> None:
        _pump_inbox()
        _pump_asr()
        _refresh_rss()
        _drain_sync()
        _drain_distill()

    # Recovery before starting new capture.
    rec_report = _do_recovery(cfg, worker, log)
    if rec_report.chunks_valid:
        state.push_event(
            "info",
            f"recovered {rec_report.chunks_valid} orphan chunk(s) from prior runs",
        )

    # Acquire lock.
    session.acquire_lock()
    session.state = SessionState.RECORDING

    # Wire chunker → worker.
    pending_chunks: set[int] = set()
    pending_lock = threading.Lock()
    asr_backlog: deque[dict[str, Any]] = deque()
    # Jobs holding the Metal gate, keyed by live `chunk_seq` (int) or by an
    # inbox job's `job_id` (str) — import chunk_seqs restart at 1 and would
    # collide with live ones.
    gated_seqs: set[int | str] = set()
    # The engine inbox (phone recordings, `huske import`): set up below once
    # `on_event` exists. Its jobs share this backlog and the Metal gate.
    inbox: InboxProcessor | None = None

    def _job_key(job: dict[str, Any]) -> int | str:
        job_id = job.get("job_id")
        if isinstance(job_id, str) and is_inbox_job_id(job_id):
            return job_id
        return int(job["chunk_seq"])

    def _pending_count() -> int:
        # True in-flight depth (queued + transcribing), thread-safe. Unlike
        # worker.queue_depth — whose mp.Queue.qsize() raises NotImplementedError
        # on macOS and reports 0 there — this is authoritative on every platform.
        with pending_lock:
            return len(pending_chunks)

    def _pump_asr() -> None:
        """Move backlog jobs onto the worker when the LLM is not holding Metal."""
        while True:
            # Drop completely silent live chunks in pure CPU before acquiring
            # the Metal gate or respawning an idle-recycled ASR subprocess.
            # Not when kept audio would be compressed: encoding a long chunk
            # here would stall this loop for seconds, so the worker (which
            # also skips silent sources) does it in its own process instead.
            skipped_live: dict[str, Any] | None = None
            with pending_lock:
                if asr_backlog:
                    head = asr_backlog[0]
                    compresses_kept_audio = bool(head.get("keep_audio")) and (
                        str(head.get("keep_audio_format", "wav")) != "wav"
                    )
                    if (
                        not is_inbox_job_id(head.get("job_id"))
                        and head.get("skip_silence", True)
                        and not head.get("_speech_checked")
                        and not compresses_kept_audio
                    ):
                        skipped_live = asr_backlog.popleft()
            if skipped_live is not None:
                if not chunk_has_speech(skipped_live.get("audio_paths") or {}):
                    seq = int(skipped_live["chunk_seq"])
                    cleanup_chunk_audio(
                        skipped_live.get("audio_paths") or {},
                        keep_audio=bool(skipped_live.get("keep_audio", False)),
                        keep_audio_format=str(skipped_live.get("keep_audio_format", "wav")),
                    )
                    with pending_lock:
                        pending_chunks.discard(seq)
                    state.update(queue_depth=_pending_count())
                    log.info("chunk_skipped_silence", chunk_seq=seq)
                    on_event("info", f"chunk {seq:03d} skipped (silence)")
                    continue
                skipped_live["_speech_checked"] = True
                with pending_lock:
                    asr_backlog.appendleft(skipped_live)

            with pending_lock:
                has_job = bool(asr_backlog)
            if not metal_gate.try_begin_asr(has_job):
                return
            with pending_lock:
                job = asr_backlog.popleft()
                key = _job_key(job)
                gated_seqs.add(key)
            try:
                worker.submit(job)
            except Exception as exc:
                metal_gate.finish_asr()
                with pending_lock:
                    gated_seqs.discard(key)
                    if isinstance(key, int):
                        pending_chunks.discard(key)
                if isinstance(key, str) and inbox is not None:
                    inbox.job_failed(key, f"transcription worker restart failed: {exc}")
                on_event("error", f"transcription worker restart failed: {exc}")
                return
            if isinstance(key, str) and inbox is not None:
                inbox.mark_submitted(key)

    # Memory figures are for display: once a second is plenty, the main loop
    # ticks at 8 Hz.
    rss_refreshed_at = [float("-inf")]

    def _refresh_rss() -> None:
        now = time.monotonic()
        if now - rss_refreshed_at[0] < _RSS_REFRESH_SECONDS:
            return
        rss_refreshed_at[0] = now
        parent_pid = os.getpid()
        pids = [parent_pid]
        asr_pid = worker.pid
        distill_pid = distill_worker.pid if distill_worker is not None else None
        if asr_pid:
            pids.append(asr_pid)
        if distill_pid:
            pids.append(distill_pid)
        found = rss_bytes_by_pid(pids)
        state.update(
            engine_rss_mb=found.get(parent_pid, 0) / (1024 * 1024),
            asr_rss_mb=found.get(asr_pid or -1, 0) / (1024 * 1024),
            distill_rss_mb=found.get(distill_pid or -1, 0) / (1024 * 1024),
        )

    # Speaker names from the call window (ADR 0015): started with capture.
    call_watch: CallWatcher | None = None

    def on_finalized(chunk: AudioChunk) -> None:
        job = chunk_to_job(chunk, cfg)
        if call_watch is not None:
            try:
                readings = call_watch.readings_for(chunk.start_time, chunk.end_time)
            except Exception as exc:  # never lose a chunk over names
                log.warning("call_names_readings_failed", error=str(exc))
                readings = []
            if readings:
                job["call_readings"] = readings
                job["my_names"] = call_watch.my_names
        with pending_lock:
            pending_chunks.add(chunk.chunk_seq)
            asr_backlog.append(job)
        state.update(queue_depth=_pending_count())
        state.push_event(
            "info",
            f"chunk {chunk.chunk_seq:03d} queued for transcription",
        )

    def on_result(seq: int) -> None:
        with pending_lock:
            pending_chunks.discard(seq)
            gated = seq in gated_seqs
            gated_seqs.discard(seq)
        if gated:
            metal_gate.finish_asr()

    def on_event(severity: str, message: str) -> None:
        state.push_event(severity, message)  # type: ignore[arg-type]
        log.info("capture_event", severity=severity, message=message)

    # Engine inbox. Take its lock now if free (a one-shot `huske inbox process`
    # may hold it; `_pump_inbox` retries every scan). Never fatal: recording
    # does not depend on it.
    try:
        inbox = InboxProcessor(cfg, background=True, on_event=on_event)
        if inbox.try_acquire():
            log.info("inbox_lock_acquired", inbox_root=str(cfg.inbox_root))
    except Exception as exc:
        log.warning("inbox_unavailable", error=str(exc))
        inbox = None

    def _release_inbox_gate(job_id: str) -> None:
        with pending_lock:
            gated = job_id in gated_seqs
            gated_seqs.discard(job_id)
        if gated:
            metal_gate.finish_asr()

    def _pump_inbox() -> None:
        """Queue the next inbox piece behind live chunks; detect lost jobs."""
        if inbox is None or stop_flag.is_set():
            return
        try:
            jobs = inbox.poll()
            for lost in inbox.check_worker(worker.alive):
                _release_inbox_gate(lost)
        except Exception as exc:
            log.warning("inbox_poll_failed", error=str(exc))
            return
        if jobs:
            with pending_lock:
                asr_backlog.extend(jobs)

    def _route_result(result: dict[str, Any]) -> bool:
        """Consume a worker result that belongs to the inbox, not live capture.

        Live `pending_chunks` / `on_result` never see these, so a colliding
        import chunk_seq cannot clear a live chunk's accounting.
        """
        counts = result.get("call_names")
        if isinstance(counts, dict):
            # Counts only: logs end up in issues, and names belong to the people.
            log.info("call_names_chunk", **{k: v for k, v in counts.items() if k != "names"})
        job_id = result.get("job_id")
        if not is_inbox_job_id(job_id):
            return False
        assert isinstance(job_id, str)
        _release_inbox_gate(job_id)
        if inbox is None:
            return True
        try:
            written = inbox.handle_result(result)
        except Exception as exc:
            log.warning("inbox_result_failed", error=str(exc))
            return True
        for tp in written:
            state.update(last_saved=tp)
            _on_written(tp)
        return True

    def _drop_inbox_backlog() -> None:
        """Stopping: unsubmitted inbox jobs must not hold up the drain."""
        with pending_lock:
            live = [j for j in asr_backlog if not is_inbox_job_id(j.get("job_id"))]
            asr_backlog.clear()
            asr_backlog.extend(live)

    rotator = ChunkRotator(
        cfg=cfg,
        session_id=session.session_id,
        on_finalized=on_finalized,
        on_event=on_event,
        default_audio_sources=["microphone", "system"],
    )

    capture = CaptureCoordinator(
        cfg=cfg,
        mic_device_index=report.device.index,
        sink=rotator,
        on_event=on_event,
        on_warning=lambda key, msg: state.set_warning(key, msg),
        on_warning_clear=lambda key: state.clear_warning(key),
    )

    stop_flag = threading.Event()

    def _signal_handler(signum: int, frame: object) -> None:
        if not stop_flag.is_set():
            on_event("info", "stop signal received — finalizing current chunk…")
            stop_flag.set()

    signal.signal(signal.SIGINT, _signal_handler)
    signal.signal(signal.SIGTERM, _signal_handler)

    capture.start()
    # Reflect the actual sources in the chunker's metadata default.
    actual_sources: list[AudioSource] = []
    if capture.mic_active:
        actual_sources.append("microphone")
    if capture.system_active:
        actual_sources.append("system")
    rotator.set_default_audio_sources(list(actual_sources))
    state.update(recording=True)
    if capture.system_active:
        call_watch = _start_call_names(cfg, state, log)
    if device_resolution.fallback_used and device_resolution.warning:
        # Sticky until the mic doctor in _main_loop reclaims the configured
        # device (it is often absent at login — e.g. Bluetooth earbuds that
        # connect a few seconds after the LaunchAgent starts us).
        state.set_warning("microphone", device_resolution.warning)

    screenshotter: ScreenshotCapturer | None = None
    if cfg.screenshots_enabled:
        cfg.screenshots_root.mkdir(parents=True, exist_ok=True)
        screenshotter = ScreenshotCapturer(
            cfg=cfg, session_id=session.session_id, on_event=on_event
        )
        screenshotter.start()
        state.update(
            screenshots_enabled=screenshotter.alive,
            screenshots_count=screenshotter.captures,
            last_screenshot_at=screenshotter.last_capture_at,
        )
        if screenshotter.alive:
            on_event(
                "info",
                f"screenshots every {cfg.screenshots_interval_seconds:g}s → {cfg.screenshots_root}",
            )

    exit_code = 0

    def _screenshot_status() -> tuple[bool, int, datetime | None]:
        if screenshotter is None:
            return False, 0, None
        return screenshotter.alive, screenshotter.captures, screenshotter.last_capture_at

    def _sync_screenshot_state() -> None:
        enabled, count, last = _screenshot_status()
        state.update(
            screenshots_enabled=enabled,
            screenshots_count=count,
            last_screenshot_at=last,
        )

    def _toggle_screenshots() -> None:
        nonlocal screenshotter
        if screenshotter is not None and screenshotter.alive:
            screenshotter.stop()
            _sync_screenshot_state()
            on_event("info", f"screenshots disabled ({screenshotter.captures} saved)")
            return

        cfg.screenshots_root.mkdir(parents=True, exist_ok=True)
        if screenshotter is None:
            screenshotter = ScreenshotCapturer(
                cfg=cfg, session_id=session.session_id, on_event=on_event
            )
        screenshotter.start()
        _sync_screenshot_state()
        if screenshotter.alive:
            on_event(
                "info",
                f"screenshots enabled every {cfg.screenshots_interval_seconds:g}s",
            )

    # Distillation toggles run off the main loop: turning on probes the LLM
    # daemon (a ~seconds network call) and turning off drains the worker — either
    # would stall the ~50 ms audio drainer if run inline. A non-blocking lock
    # serialises toggles so rapid presses don't race on `distill_worker`.
    distill_toggle_lock = threading.Lock()

    def _distill_toggle_run() -> None:
        nonlocal distill_worker
        try:
            if stop_flag.is_set():
                return
            if distill_worker is not None:
                w = distill_worker
                distill_worker = None  # stop submitting before the (slow) drain
                state.update(distill_enabled=False)
                state.clear_warning("distill")
                on_event("info", "cleanup off")
                w.stop(drain_timeout=15.0)
                return

            from huske.distill import ollama_manage
            from huske.distill.health import probe_postprocess
            from huske.distill.providers import resolve_target

            on_event("info", f"cleanup: checking {_distill_label()}…")
            if cfg.distill_backend == "ollama":
                target = resolve_target(cfg)
                r = ollama_manage.ensure_ready(
                    target.model or "",
                    backend="ollama",
                    endpoint=target.endpoint or "",
                    auto_manage=cfg.distill_auto_manage,
                    emit=on_event,
                    should_abort=stop_flag.is_set,
                    serve_log=cfg.logs_root / f"ollama_{session.session_id}.log",
                )
            else:
                r = probe_postprocess(cfg)
            if not r.ok:
                msg = f"cleanup unavailable: {r.detail}"
                state.set_warning("distill", msg)
                on_event("warn", msg + (f" — {r.hint}" if r.hint else ""))
                return
            if stop_flag.is_set():
                return
            try:
                worker = _build_distill_worker()
                worker.start()
            except Exception as exc:
                on_event("error", f"cleanup: could not start: {exc}")
                return
            distill_worker = worker
            state.update(distill_enabled=True)
            state.clear_warning("distill")
            on_event("info", f"cleanup on ({_distill_label()})")
        finally:
            distill_toggle_lock.release()

    def _toggle_distill() -> None:
        if not distill_toggle_lock.acquire(blocking=False):
            on_event("info", "cleanup: still switching — hold on")
            return
        threading.Thread(
            target=_distill_toggle_run, name="huske-distill-toggle", daemon=True
        ).start()

    def _toggle_pause() -> None:
        if state.paused:
            capture.resume()
            state.clear_warning("heartbeat")
            state.update(recording=True, paused=False)
            if call_watch is not None:
                call_watch.start()
            on_event("info", "recording resumed")
            return

        capture.pause()
        finalized = rotator.pause_current()
        # Nothing is recorded while paused, so nothing needs a name.
        if call_watch is not None:
            call_watch.stop()
        state.clear_warning("heartbeat")
        state.update(recording=False, paused=True, peak_levels=(-120.0, -120.0))
        msg = "recording paused"
        if finalized:
            msg += " — current chunk queued"
        on_event("info", msg)

    def _open_path(path: Path) -> None:
        if not path.exists():
            on_event("warn", f"path not found: {path}")
            return
        try:
            if sys.platform == "darwin":
                subprocess.Popen(["open", str(path)])
            elif sys.platform.startswith("linux"):
                subprocess.Popen(["xdg-open", str(path)])
            else:
                on_event("warn", f"open not supported on {sys.platform}")
        except OSError as exc:
            on_event("error", f"failed to open {path.name}: {exc}")

    def _open_transcripts() -> None:
        _open_path(cfg.output_root)

    def _open_latest_transcript() -> None:
        if state.last_saved is None:
            on_event("info", "no transcript saved yet")
            return
        _open_path(state.last_saved)

    def _stop() -> None:
        stop_flag.set()

    def _apply_mic_device(new_idx: int, new_name: str) -> bool:
        """Swap the live mic and persist the preference. Shared by the TUI
        picker and the IPC ``set_input_device`` command."""
        if not capture.swap_mic_device(new_idx):
            return False
        active_mic["name"] = new_name
        on_event("info", f"microphone → {new_name}")
        try:
            update_user_config({"input_device": new_name})
        except Exception as exc:
            on_event("warn", f"could not save mic preference: {exc}")
        return True

    def _set_input_device(arg: str | int | None) -> None:
        if arg is None:
            on_event("warn", "set_input_device requires a device name or index")
            return
        try:
            devices = list_input_devices()
        except Exception as exc:
            on_event("error", f"could not list input devices: {exc}")
            return
        if isinstance(arg, int):
            target = next((d for d in devices if d.index == arg), None)
        else:
            target = match_input_device(devices, arg)
        if target is None:
            on_event("warn", f"input device not found: {arg!r}")
            return
        if target.index == capture.mic_device_index:
            return
        if not _apply_mic_device(target.index, target.name):
            on_event("warn", f"could not switch microphone to {target.name}")

    def _broadcast_devices() -> None:
        if server is None:
            return
        try:
            devices = list_input_devices()
        except Exception as exc:
            on_event("error", f"could not list input devices: {exc}")
            return
        server.broadcast_devices(
            DeviceList(
                devices=tuple(
                    InputDeviceEntry(
                        index=d.index,
                        name=d.name,
                        channels=d.max_input_channels,
                        sample_rate=d.default_samplerate,
                    )
                    for d in devices
                ),
                current_index=capture.mic_device_index,
            )
        )

    commands = CommandChannel()
    dispatch: dict[Command, Callable[[], None]] = {
        Command.PAUSE_RESUME: _toggle_pause,
        Command.TOGGLE_SCREENSHOTS: _toggle_screenshots,
        Command.TOGGLE_DISTILL: _toggle_distill,
        Command.STOP: _stop,
        Command.OPEN_TRANSCRIPTS: _open_transcripts,
        Command.OPEN_LATEST_TRANSCRIPT: _open_latest_transcript,
    }

    def _pump_commands() -> None:
        for cmd, arg in commands.drain():
            if cmd is Command.SET_INPUT_DEVICE:
                _set_input_device(arg)
            elif cmd is Command.REQUEST_DEVICES:
                _broadcast_devices()
            else:
                handler = dispatch.get(cmd)
                if handler is not None:
                    handler()

    server: ControlServer | None = None
    helper_proc: subprocess.Popen[bytes] | None = None
    # Two ways to get a control socket:
    # - An external UI (the native macOS app) passes ``--control-socket PATH``:
    #   serve the protocol there and spawn no helper — the app owns presentation.
    # - Otherwise the socket exists solely to drive the menu bar helper, so it
    #   is only started when the menu bar is enabled. With `--no-menu-bar` we
    #   skip the whole IPC server — no helper process (~50-80 MB), no accept
    #   thread, and no socket file — the lightest possible recording footprint.
    external_socket = cfg.control_socket is not None
    if external_socket or (sys.platform == "darwin" and cfg.menu_bar_enabled):
        if cfg.control_socket is not None:
            socket_path = cfg.control_socket
        else:
            socket_dir = Path.home() / "Library" / "Application Support" / "huske"
            socket_path = (
                socket_dir / f"control-{paths.session_id_short(session.session_id)}.sock"
            )
        server = ControlServer(socket_path, commands, log)
        try:
            server.start()
            log.info("ipc_server_started", socket=str(socket_path))
        except OSError as exc:
            log.warning("ipc_server_failed", error=str(exc))
            server = None

        if server is not None and not external_socket:
            from huske.agent import resolve_huske_binary

            argv = [
                *resolve_huske_binary(),
                "menubar",
                "--attach",
                str(server.socket_path),
                "--style",
                cfg.menu_bar_label_style,
            ]
            helper_log = cfg.logs_root / f"menubar_{session.session_id}.log"
            helper_log.parent.mkdir(parents=True, exist_ok=True)
            try:
                helper_proc = subprocess.Popen(
                    argv,
                    stdout=subprocess.DEVNULL,
                    stderr=open(helper_log, "ab"),
                    start_new_session=True,
                )
                log.info("menubar_helper_started", pid=helper_proc.pid)
            except OSError as exc:
                log.warning("menubar_helper_failed", error=str(exc))
                helper_proc = None

    last_snap: ControlSnapshot | None = None

    def _publish_state() -> None:
        nonlocal last_snap
        if server is None:
            return
        snap = build_control_snapshot(
            state,
            session_id=session.session_id,
            session_started_at=session.started_at,
            output_root=cfg.output_root,
            input_device_name=active_mic["name"],
        )
        if snap == last_snap:
            return
        last_snap = snap
        server.broadcast_state(snap)

    def _session_loop() -> None:
        # Phase 1: normal recording — runs until Ctrl+C / SIGTERM sets stop_flag.
        _main_loop(
            cfg, state, rotator, capture, worker, stop_flag, log,
            on_result,
            screenshot_status=_screenshot_status,
            pump_commands=_pump_commands,
            publish_state=_publish_state,
            on_written=_on_written,
            on_tick=_on_tick,
            pending_count=_pending_count,
            mic_fallback=device_resolution.fallback_used,
            route_result=_route_result,
        )

        # Phase 2: stopping. Keep publishing state while we drain so the app
        # and menu bar helper show the countdown.
        state.update(recording=False, paused=False, stopping=True)
        _publish_state()

        on_event("info", "stopping capture…")
        capture.stop()
        # The last chunk's readings are taken when it is finalized just below.
        if screenshotter is not None:
            screenshotter.stop()
            _sync_screenshot_state()
            on_event("info", f"screenshots saved: {screenshotter.captures}")
        rotator.finalize_current()
        # Inbox work is resumable (its item goes back to `queued` on release),
        # so the drain waits only for live chunks — at most one inbox piece can
        # already be in the worker ahead of them.
        _drop_inbox_backlog()

        pending_count = _pending_count()
        on_event("info", f"draining {pending_count} transcription(s)…")
        state.update(queue_depth=pending_count)

        deadline = time.monotonic() + 600.0  # 10 min hard cap
        last_publish = 0.0
        while True:
            with pending_lock:
                if not pending_chunks:
                    break
            if time.monotonic() >= deadline:
                on_event("error", "drain timed out")
                break
            _pump_asr()
            with pending_lock:
                if not pending_chunks:
                    break
            result = worker.poll_result(timeout=0.1)
            if result is not None and result.get("event") == "idle_recycle":
                result = None
            if result is not None and _route_result(result):
                result = None
            if result is not None and "chunk_seq" not in result:
                result = None
            if result is not None:
                seq = result["chunk_seq"]
                on_result(seq)
                if result["ok"]:
                    transcript_path = result.get("transcript_path")
                    if transcript_path is not None:
                        tp = Path(transcript_path)
                        state.update(last_saved=tp)
                        on_event("info", f"chunk {seq:03d} → {tp.name}")
                        _on_written(tp)
                    elif result.get("skipped_empty"):
                        on_event("info", "no speech detected — nothing saved")
                    else:
                        on_event(
                            "error",
                            f"chunk {seq:03d} produced no transcript path",
                        )
                else:
                    on_event(
                        "error",
                        f"chunk {seq:03d} failed: {result['error'].splitlines()[0]}",
                    )
            elif not worker.alive:
                with pending_lock:
                    can_respawn = bool(asr_backlog)
                if can_respawn:
                    continue
                on_event("error", "worker exited unexpectedly")
                break

            now = time.monotonic()
            if now - last_publish >= 0.25:
                _on_tick()
                state.update(queue_depth=_pending_count())
                _publish_state()
                last_publish = now

        # Final publish so subscribers see "0 pending" before we tear down.
        state.update(queue_depth=0)
        _publish_state()

    try:
        _print(f"[huske] recording — Ctrl+C to stop. transcripts → {cfg.output_root}")
        _session_loop()
    except Exception as exc:
        log.error("run_failed", error=str(exc))
        exit_code = 1
    finally:
        if server is not None:
            server.stop(timeout=1.0)
        if call_watch is not None:
            call_watch.stop()
        if helper_proc is not None and helper_proc.poll() is None:
            try:
                helper_proc.terminate()
                helper_proc.wait(timeout=2.0)
            except subprocess.TimeoutExpired:
                helper_proc.kill()
        if screenshotter is not None and screenshotter.alive:
            screenshotter.stop(timeout=1.0)
        if distill_worker is not None:
            # Drain pending sidecars. The LLM may be slow, so allow a little
            # longer; daemon-thread leftovers die on exit.
            distill_worker.stop(drain_timeout=15.0)
        if sync_worker is not None:
            sync_worker.stop(drain_timeout=10.0)
        worker.stop(drain_timeout=5.0)
        if inbox is not None:
            # Requeue any in-progress item for the next run, then unlock.
            try:
                inbox.release()
            except Exception as exc:
                log.warning("inbox_release_failed", error=str(exc))
        session.release_lock()
        cleanup_session_dir(session.audio_root)
        session.state = SessionState.STOPPED
        log.info("stopped")

    return exit_code


def _main_loop(
    cfg: RuntimeConfig,
    state: RenderState,
    rotator: ChunkRotator,
    capture: CaptureCoordinator,
    worker: TranscriptionWorker,
    stop_flag: threading.Event,
    log: Any,
    on_result: Callable[[int], None],
    screenshot_status: Callable[[], tuple[bool, int, datetime | None]] | None = None,
    pump_commands: Callable[[], None] | None = None,
    publish_state: Callable[[], None] | None = None,
    on_written: Callable[[Path], None] | None = None,
    on_tick: Callable[[], None] | None = None,
    pending_count: Callable[[], int] | None = None,
    mic_fallback: bool = False,
    route_result: Callable[[dict[str, Any]], bool] | None = None,
) -> None:
    """Run the asyncio-free main loop: poll worker results, refresh state,
    publish control-plane snapshots, watch the capture heartbeat.

    ``route_result`` sees every worker result first and returns True when it
    consumed it (engine-inbox jobs); only the rest are live chunks.
    """

    def _depth() -> int:
        return pending_count() if pending_count is not None else worker.queue_depth

    # Mic-doctor bookkeeping. Staleness is measured in monotonic (awake) time
    # so waking from sleep gives the stream a grace period to resume on its
    # own before we recycle it.
    prev_mic_last = capture.mic_last_callback_at
    last_mic_progress = time.monotonic()
    last_mic_reclaim = time.monotonic()
    mic_ever_active = False

    while not stop_flag.is_set():
        if pump_commands is not None:
            pump_commands()
            if stop_flag.is_set():
                break

        # Heartbeat / sleep-wake monitor.
        last = capture.last_callback_at
        if not state.paused and last is not None:
            stale = (datetime.now().astimezone() - last).total_seconds()
            if stale > _HEARTBEAT_TIMEOUT_SECONDS:
                state.set_warning(
                    "heartbeat",
                    f"no audio for {stale:.0f}s — device may be asleep/disconnected",
                )
            else:
                state.clear_warning("heartbeat")

        # Mic doctor: while capture runs on a fallback microphone (the
        # configured one was absent at startup — e.g. Bluetooth earbuds that
        # connect shortly after login), or a mic that once worked stopped
        # delivering audio (device vanished after sleep/wake), periodically
        # refresh the device list and reopen on the best device available.
        mic_ever_active = mic_ever_active or capture.mic_active
        mic_last = capture.mic_last_callback_at
        if mic_last != prev_mic_last:
            prev_mic_last = mic_last
            last_mic_progress = time.monotonic()
        if not state.paused:
            mic_dead = mic_ever_active and (
                not capture.mic_active
                or time.monotonic() - last_mic_progress > _MIC_RESTART_STALE_SECONDS
            )
            if (
                ((mic_fallback and cfg.input_device) or mic_dead)
                and time.monotonic() - last_mic_reclaim >= _MIC_RECLAIM_INTERVAL_SECONDS
            ):
                last_mic_reclaim = time.monotonic()
                log.debug(
                    "mic_reclaim_attempt",
                    requested=cfg.input_device,
                    mic_fallback=mic_fallback,
                    mic_dead=mic_dead,
                )
                resolution = capture.reclaim_mic(cfg.input_device)
                if resolution is not None and resolution.device is not None:
                    if not resolution.fallback_used:
                        if mic_fallback:
                            state.push_event(
                                "info",
                                f"microphone reclaimed: '{resolution.device.name}'",
                            )
                            log.info("mic_reclaimed", device=resolution.device.name)
                        mic_fallback = False
                        state.clear_warning("microphone")
                    else:
                        # Landed on a fallback device — keep trying to claim
                        # the configured one on later ticks.
                        mic_fallback = bool(cfg.input_device)
                        if resolution.warning:
                            state.set_warning("microphone", resolution.warning)

        # Worker result drain (non-blocking).
        result = worker.poll_result(timeout=0.0)
        if result is not None and result.get("event") == "idle_recycle":
            result = None
        if result is not None and route_result is not None and route_result(result):
            result = None
        if result is not None and "chunk_seq" not in result:
            result = None
        if result is not None:
            seq = result["chunk_seq"]
            on_result(seq)
            if result["ok"]:
                transcript_path = result.get("transcript_path")
                if transcript_path is not None:
                    tp = Path(transcript_path)
                    state.update(last_saved=tp, queue_depth=_depth())
                    state.push_event("info", f"chunk {seq:03d} → {tp.name}")
                    if on_written is not None:
                        on_written(tp)
                elif result.get("skipped_empty"):
                    state.update(queue_depth=_depth())
                    state.push_event("info", "no speech detected — nothing saved")
                else:
                    state.push_event(
                        "error",
                        f"chunk {seq:03d} produced no transcript path",
                    )
            else:
                state.push_event(
                    "error",
                    f"chunk {seq:03d} failed: {result['error'].splitlines()[0]}",
                )

        if on_tick is not None:
            on_tick()

        # Render-state refresh (feeds the control-plane snapshot).
        peaks = capture.peak_levels_db()
        screenshot_fields: dict[str, object] = {}
        if screenshot_status is not None:
            screenshots_enabled, screenshots_count, last_screenshot_at = screenshot_status()
            screenshot_fields = {
                "screenshots_enabled": screenshots_enabled,
                "screenshots_count": screenshots_count,
                "last_screenshot_at": last_screenshot_at,
            }
        state.update(
            peak_levels=peaks,
            current_chunk_seq=rotator.current_chunk_seq,
            chunk_started_at=rotator.chunk_started_at,
            next_rotation_at=rotator.next_rotation_at,
            queue_depth=_depth(),
            **screenshot_fields,
        )

        if publish_state is not None:
            publish_state()

        time.sleep(0.125)  # 8 Hz


# ---------------------------------------------------------------------------
# huske recover
# ---------------------------------------------------------------------------


def run_recover(
    config_path: Path | None = None,
    cli_overrides: dict[str, Any] | None = None,
) -> int:
    try:
        cfg = load_config(config_path=config_path, cli_overrides=cli_overrides)
    except ValueError as exc:
        _print(f"[error] config: {exc}")
        return 2

    cfg.output_root.mkdir(parents=True, exist_ok=True)
    cfg.audio_root.mkdir(parents=True, exist_ok=True)
    cfg.logs_root.mkdir(parents=True, exist_ok=True)
    ensure_output_readme(cfg.output_root)

    log_path = cfg.logs_root / f"recover_{datetime.now().strftime('%Y%m%dT%H%M%S')}.log"
    logging_setup.configure(log_path, level=cfg.log_level, console=True)
    log = logging_setup.get_logger("huske.recover")

    worker = _make_asr_worker(cfg)
    worker.start()
    report = RecoveryReport()
    try:
        report = _do_recovery(cfg, worker, log)
    finally:
        # Drain results before exit.
        deadline = time.monotonic() + 600.0
        seen = 0
        while seen < report.chunks_valid and time.monotonic() < deadline:
            result = worker.poll_result(timeout=1.0)
            if result is None:
                if not worker.alive:
                    break
                continue
            seen += 1
            if result["ok"]:
                if result.get("transcript_path") is not None:
                    _print(
                        f"[ok]   chunk {result['chunk_seq']:03d} "
                        f"→ {result['transcript_path']}"
                    )
                elif result.get("skipped_empty"):
                    _print(
                        f"[skip] chunk {result['chunk_seq']:03d}: "
                        "no speech detected"
                    )
                else:
                    _print(
                        f"[fail] chunk {result['chunk_seq']:03d}: "
                        "worker produced no transcript path"
                    )
            else:
                _print(f"[fail] chunk {result['chunk_seq']:03d}: {result['error'].splitlines()[0]}")
        worker.stop(drain_timeout=5.0)

    _print(
        f"\n{report.chunks_valid} chunks transcribed, "
        f"{report.chunks_incomplete} moved to incomplete/ across "
        f"{report.sessions_scanned} session(s)."
    )
    return 0 if report.chunks_incomplete == 0 or report.chunks_valid > 0 else 1


def _do_recovery(
    cfg: RuntimeConfig, worker: TranscriptionWorker, log: Any
) -> RecoveryReport:
    report = RecoveryReport()
    orphans = scan_orphans(cfg)
    report.sessions_scanned = len(orphans)
    for sess in orphans:
        log.info("orphan_session", session_id=sess.session_id, chunks=len(sess.chunks))
        for chunk in sess.chunks:
            # Move any sibling WAVs that failed validity (truncated/empty) to
            # incomplete/, regardless of whether the chunk overall is valid.
            for bad in chunk.invalid_paths:
                target = move_to_incomplete(cfg, sess.session_id, bad)
                report.moved_to_incomplete.append(target)
                report.chunks_incomplete += 1

            if chunk.valid:
                end_time = chunk.start_time + timedelta(seconds=chunk.duration_seconds)
                primary = next(iter(chunk.audio_paths.values()))
                ac = AudioChunk(
                    chunk_seq=chunk.chunk_seq,
                    session_id=sess.session_id,
                    start_time=chunk.start_time,
                    end_time=end_time,
                    expected_duration_seconds=cfg.chunk_seconds,
                    actual_duration_seconds=chunk.duration_seconds,
                    audio_path=primary,
                    audio_paths=dict(chunk.audio_paths),  # type: ignore[arg-type]
                    audio_sources=list(chunk.audio_paths.keys()),  # type: ignore[arg-type]
                )
                worker.submit(chunk_to_job(ac, cfg) | {"incomplete": True})
                report.chunks_valid += 1
        # Lock cleanup + dir cleanup attempted lazily; actual removal happens after
        # successful transcription (worker deletes WAV unless --keep-audio, then dir
        # becomes empty and `cleanup_session_dir` removes it on next opportunity).
        try:
            (sess.audio_dir / ".lock").unlink(missing_ok=True)
        except OSError:
            pass
        cleanup_session_dir(sess.audio_dir)
    return report
