"""System-audio overflow is counted on the audio thread and reported by the consumer."""

from __future__ import annotations

from datetime import datetime

import numpy as np

from huske.capture.system_audio import SystemAudioStream


def test_overflow_is_reported_once_from_drain_not_per_callback() -> None:
    events: list[tuple[str, str]] = []
    stream = SystemAudioStream(on_event=lambda s, m: events.append((s, m)), max_queued_blocks=4)
    block = np.zeros(480, dtype=np.float32)
    for _ in range(100):
        stream._ingest(block, datetime.now().astimezone())
    assert events == []  # nothing logged from the capture callback
    assert len(stream.drain_available()) == 4
    assert events == [("warn", "system-audio buffer overflow — dropped 96 block(s)")]
    stream.drain_available()
    assert len(events) == 1  # the count resets
