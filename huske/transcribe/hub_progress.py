"""Byte progress for huggingface_hub downloads.

huggingface_hub 2.x downloads through hf-xet, which writes a file only once it
is whole, so watching the cache or target folder sees nothing until the very
end. Its own "Downloading bytes" bar is the real progress: pass
:meth:`ByteProgress.tqdm_class` as ``snapshot_download(tqdm_class=…)`` and
read :attr:`ByteProgress.bytes`. Older versions draw no byte bar there (only a
file count), so callers keep their folder watch and take the larger of the two.
"""

from __future__ import annotations

import io
from typing import Any


class _Sink(io.TextIOBase):
    """Where the recorded bars draw: nowhere."""

    def write(self, text: str) -> int:
        return len(text)


class ByteProgress:
    """The furthest any byte bar of one download has got, and its total."""

    def __init__(self) -> None:
        self.bytes = 0
        self.total = 0

    def tqdm_class(self) -> type:
        from tqdm.auto import tqdm

        progress = self

        class _Recorder(tqdm):  # type: ignore[misc]
            def __init__(self, *args: Any, **kwargs: Any) -> None:
                # Recorded, never drawn, even when progress bars are disabled.
                kwargs["file"] = _Sink()
                kwargs["disable"] = False
                super().__init__(*args, **kwargs)

            def update(self, n: float | None = 1) -> bool | None:
                shown: bool | None = super().update(n)
                if self.unit == "B":
                    progress.bytes = max(progress.bytes, int(self.n))
                    if self.total:
                        progress.total = max(progress.total, int(self.total))
                return shown

        return _Recorder
