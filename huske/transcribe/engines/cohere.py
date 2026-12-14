"""Cohere Transcribe 2 transcription engine via ``mlx-audio``.

Cohere Transcribe 2 (``cohere-transcribe-2.0``, 2.15B) and Cohere Transcribe 2
Nano (``cohere-transcribe-2.0-nano``, 450M) are Conformer-encoder /
Transformer-decoder ASR models running natively on Apple Silicon via MLX
(``mlx-audio``).

Unlike Parakeet, Cohere Transcribe 2 takes the spoken language as a prompt
token, so a configured ``language`` is **pinned** (no Portuguese-to-English
code-switch drift), while omitting it uses the model's built-in ``auto``
language detection. It covers 14 languages: Arabic, German, Greek, English,
Spanish, French, Italian, Japanese, Korean, Dutch, Polish, Portuguese,
Vietnamese, and Chinese.

Two capabilities shape how this engine integrates with Huske:

* **Transcript mode** — ``"clean"`` (default, removes filler words and
  disfluencies for readable meeting transcripts) or ``"verbatim"`` (keeps
  speech as spoken), controlled by ``cohere_transcript_mode``.
* **Word timestamps** — Cohere Transcribe 2 ships native encoder CTC and
  word-boundary alignment heads. ``mlx-audio`` decodes long audio in ~35 s
  quiet-boundary windows; we request ``word_timestamps=True`` and group the
  aligned words into sentence/pause-level :class:`Segment`s so transcript
  timestamps, mic/system interleaving, echo de-duplication, and call speaker
  attribution stay fine-grained.

Audio is received as a 16 kHz mono float32 NumPy array from the worker (decoded
via ``soundfile`` + ``soxr``, no ``ffmpeg``) and passed straight to
``model.generate``.
"""

from __future__ import annotations

import re
import unicodedata
from typing import TYPE_CHECKING, Any

from huske.languages import COHERE_LANGUAGES
from huske.transcribe.engines.base import (
    TARGET_SAMPLE_RATE,
    Segment,
    TranscriptionEngine,
)

if TYPE_CHECKING:
    import numpy as np
    import numpy.typing as npt

    from huske.transcribe.vocabulary import Vocabulary

#: Silence gap between consecutive aligned words that starts a new Segment.
_PAUSE_SPLIT_SECONDS = 1.0
#: Maximum duration of a single emitted Segment when punctuation is sparse.
_MAX_SEGMENT_SECONDS = 15.0
#: Peak amplitude below which an array is treated as digital silence.
_SILENCE_PEAK_FLOOR = 1e-5
#: Sentence-ending punctuation (Western + CJK).
_SENTENCE_END_RE = re.compile(r"[.!?\u3002\uff01\uff1f\u2026]+[\"')\]\u201d\u2019\xbb]*$")
#: Abbreviations / decimal tokens that shouldn't force a sentence break.
_NO_BREAK_DOT_RE = re.compile(r"^(?:\d+\.|[A-Za-zÀ-ÿ]\.)$")


def _short_model_name(repo: str) -> str:
    """``mlx-community/cohere-transcribe-2.0-nano-bf16`` -> ``transcribe-2.0-nano-bf16``."""
    tail = repo.rstrip("/").rsplit("/", 1)[-1]
    return tail.removeprefix("cohere-").removesuffix("-mlx")


def _is_cjk_char(ch: str) -> bool:
    cp = ord(ch)
    return (
        0x4E00 <= cp <= 0x9FFF
        or 0x3400 <= cp <= 0x4DBF
        or 0x3040 <= cp <= 0x30FF
        or 0x31F0 <= cp <= 0x31FF
        or 0xFF66 <= cp <= 0xFF9F
    )


def _uses_no_space(words: list[str], language: str | None) -> bool:
    if language in ("ja", "zh"):
        return True
    if language not in (None, "auto"):
        return False
    joined = "".join(words)
    letters = [ch for ch in joined if unicodedata.category(ch).startswith("L")]
    return bool(letters) and 2 * sum(_is_cjk_char(ch) for ch in letters) > len(letters)


def _is_sentence_end(token: str) -> bool:
    stripped = token.strip()
    if not stripped or not _SENTENCE_END_RE.search(stripped):
        return False
    return not _NO_BREAK_DOT_RE.match(stripped)


def _words_to_segments(
    words: list[dict[str, Any]], *, language: str | None = None
) -> list[Segment]:
    """Group aligned word dicts into sentence/pause-level :class:`Segment`s."""
    cleaned: list[tuple[float, float, str]] = []
    for item in words:
        token = str(item.get("word") or "").strip()
        if not token:
            continue
        start = float(item.get("start", 0.0) or 0.0)
        end = float(item.get("end", start) or start)
        cleaned.append((start, max(end, start), token))
    if not cleaned:
        return []

    no_space = _uses_no_space([t for _, _, t in cleaned], language)
    sep = "" if no_space else " "

    segments: list[Segment] = []
    buf_tokens: list[str] = []
    buf_start = cleaned[0][0]
    buf_end = cleaned[0][1]

    def flush() -> None:
        if not buf_tokens:
            return
        text = sep.join(buf_tokens).strip()
        if text:
            segments.append(Segment(start=buf_start, end=max(buf_end, buf_start), text=text))
        buf_tokens.clear()

    for start, end, token in cleaned:
        if buf_tokens:
            gap = start - buf_end
            span = end - buf_start
            if gap >= _PAUSE_SPLIT_SECONDS or span >= _MAX_SEGMENT_SECONDS:
                flush()
                buf_start = start
        else:
            buf_start = start
        buf_tokens.append(token)
        buf_end = max(buf_end, end) if len(buf_tokens) > 1 else end
        if _is_sentence_end(token):
            flush()

    flush()
    return segments


def _result_to_segments(result: Any, *, language: str | None = None) -> list[Segment]:
    """Turn an ``mlx_audio`` ``STTOutput`` into time-ordered :class:`Segment`s."""
    segments: list[Segment] = []
    raw_segments = getattr(result, "segments", None) or []
    for raw in raw_segments:
        if not isinstance(raw, dict):
            continue
        words = raw.get("words")
        if isinstance(words, list) and words:
            grouped = _words_to_segments(words, language=language)
            if grouped:
                segments.extend(grouped)
                continue
        text = str(raw.get("text") or "").strip()
        if not text:
            continue
        start = float(raw.get("start", 0.0) or 0.0)
        end = float(raw.get("end", start) or start)
        segments.append(Segment(start=start, end=max(end, start), text=text))
    if not segments:
        whole = str(getattr(result, "text", "") or "").strip()
        if whole:
            segments.append(Segment(start=0.0, end=0.0, text=whole))
    segments.sort(key=lambda s: s.start)
    return segments


class CohereEngine(TranscriptionEngine):
    """Transcribe with a Cohere Transcribe 2 model loaded through ``mlx-audio``."""

    def __init__(
        self,
        repo: str = "mlx-community/cohere-transcribe-2.0-nano-bf16",
        *,
        label: str | None = None,
        language: str | None = None,
        transcript_mode: str = "clean",
    ) -> None:
        self._repo = repo
        self._resolved: str | None = None
        self._language = language
        self._vocabulary: Vocabulary | None = None
        self._transcript_mode = transcript_mode if transcript_mode in ("clean", "verbatim") else "clean"
        self.model_label = label or f"cohere:{_short_model_name(repo)}"
        self._model: Any = None

    def set_options(
        self,
        *,
        language: str | None,
        vocabulary: Vocabulary | None,
        word_boost: bool = False,
        transcript_mode: str | None = None,
    ) -> None:
        self._language = language
        self._vocabulary = vocabulary
        if transcript_mode in ("clean", "verbatim"):
            self._transcript_mode = transcript_mode

    # -- model lifecycle ----------------------------------------------------

    def _model_path(self) -> str:
        if self._resolved is None:
            try:
                from huske.transcribe.catalog import local_snapshot

                self._resolved = local_snapshot(self._repo, "cohere")
            except Exception:
                return self._repo
        return self._resolved

    def _ensure_model(self) -> Any:
        if self._model is None:
            from mlx_audio.stt import load

            self._model = load(self._model_path())
        return self._model

    def unload(self) -> None:
        self._model = None
        try:
            import mlx.core as mx

            mx.clear_cache()
        except Exception:
            pass

    # -- transcription ------------------------------------------------------

    def _effective_language(self) -> str:
        if self._language and self._language in COHERE_LANGUAGES:
            return self._language
        return "auto"

    def _supports_word_timestamps(self, model: Any) -> bool:
        cfg = getattr(model, "config", None)
        return (
            cfg is not None
            and getattr(cfg, "word_timestamp_layer", None) is not None
            and getattr(cfg, "word_boundary_layer", None) is not None
        )

    def transcribe(self, audio: npt.NDArray[np.float32]) -> list[Segment]:
        import numpy as np

        if audio.size == 0:
            return []
        audio_np = np.ascontiguousarray(audio, dtype=np.float32)
        if float(np.abs(audio_np).max()) < _SILENCE_PEAK_FLOOR:
            return []

        model = self._ensure_model()
        lang = self._effective_language()
        use_words = self._supports_word_timestamps(model)
        kwargs: dict[str, Any] = {
            "language": lang,
            "transcript_mode": self._transcript_mode,
            "sample_rate": TARGET_SAMPLE_RATE,
            "word_timestamps": use_words,
        }
        try:
            result = model.generate(audio_np, **kwargs)
        except ValueError:
            if not use_words:
                raise
            # CTC word alignment can raise ValueError when a very short or
            # noisy clip emits more labels than encoder frames; fall back to
            # chunk-level timestamps rather than failing the chunk.
            kwargs["word_timestamps"] = False
            result = model.generate(audio_np, **kwargs)

        return _result_to_segments(result, language=lang)
