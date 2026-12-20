"""Byte progress read from huggingface_hub's own bars (hf-xet writes a file
only once it is whole, so a folder watch sees nothing until the end)."""

from __future__ import annotations

from typing import Any

import pytest

from huske.transcribe import models_cli
from huske.transcribe.catalog import ModelSpec
from huske.transcribe.hub_progress import ByteProgress


def test_records_the_byte_bars_and_ignores_the_file_count() -> None:
    progress = ByteProgress()
    bar = progress.tqdm_class()
    files = bar(total=2, desc="Fetching 2 files")
    files.update(1)
    assert progress.bytes == 0, "a file count is not bytes"
    transfer = bar(total=100, unit="B", desc="Downloading bytes", disable=True)
    transfer.update(40)
    assert (progress.bytes, progress.total) == (40, 100), "recorded even with bars disabled"
    rebuilt = bar(total=100, unit="B", desc="Reconstructing")
    rebuilt.update(10)
    assert progress.bytes == 40, "the furthest bar wins"


def test_download_reports_the_hub_bytes_when_the_folder_shows_none(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    import huggingface_hub

    def fake_snapshot(repo: str, **kw: Any) -> str:
        bar = kw["tqdm_class"](total=0, unit="B", desc="Downloading bytes")
        bar.total = 123
        bar.update(123)
        return "/nonexistent"

    monkeypatch.setattr(huggingface_hub, "snapshot_download", fake_snapshot)
    monkeypatch.setattr(models_cli, "_repo_total_bytes", lambda repo, patterns=None: None)
    seen: list[tuple[int, int | None]] = []
    spec = ModelSpec(id="x", family="whisper", repo="someone/whisper-nowhere", name="x")
    models_cli.download(spec, lambda done, total: seen.append((done, total)))
    assert seen[-1] == (123, 123)
