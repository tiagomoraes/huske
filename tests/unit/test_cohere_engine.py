"""Unit tests for the Cohere Transcribe 2 engine (no model weights needed)."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

import numpy as np

from huske.transcribe.engines import build_engine
from huske.transcribe.engines.cohere import CohereEngine, _words_to_segments


@dataclass
class _FakeConfig:
    word_timestamp_layer: int | None = 8
    word_boundary_layer: int | None = 18


@dataclass
class _FakeSTTOutput:
    text: str
    segments: list[dict[str, Any]] = field(default_factory=list)


class _FakeCohereModel:
    def __init__(
        self,
        outputs: list[_FakeSTTOutput] | None = None,
        *,
        with_alignment: bool = True,
        fail_word_timestamps: bool = False,
    ) -> None:
        self.config = _FakeConfig(
            word_timestamp_layer=8 if with_alignment else None,
            word_boundary_layer=18 if with_alignment else None,
        )
        self._outputs = list(outputs or [])
        self._fail_word_timestamps = fail_word_timestamps
        self.calls: list[dict[str, Any]] = []

    def generate(self, audio: Any, **kwargs: Any) -> _FakeSTTOutput:
        self.calls.append({"audio_len": len(audio), **kwargs})
        if self._fail_word_timestamps and kwargs.get("word_timestamps"):
            raise ValueError("Not enough audio frames for the transcript's CTC labels")
        if self._outputs:
            return self._outputs.pop(0)
        return _FakeSTTOutput(text="", segments=[])


def _speech_array(seconds: float = 2.0) -> np.ndarray:
    t = np.linspace(0, seconds, int(16000 * seconds), dtype=np.float32)
    return (0.2 * np.sin(2 * np.pi * 220.0 * t)).astype(np.float32)


def test_build_engine_creates_cohere_engine() -> None:
    engine = build_engine(
        "cohere",
        repo="mlx-community/cohere-transcribe-2.0-nano-bf16",
        label="cohere:transcribe-2.0-nano-bf16",
        language="pt",
    )
    assert isinstance(engine, CohereEngine)
    assert engine.model_label == "cohere:transcribe-2.0-nano-bf16"


def test_empty_and_silent_audio_skip_model_load() -> None:
    engine = CohereEngine()
    loaded = False

    def fail_load() -> Any:
        nonlocal loaded
        loaded = True
        raise AssertionError("model should not be loaded for empty or silent audio")

    engine._ensure_model = fail_load  # type: ignore[method-assign]
    assert engine.transcribe(np.zeros(0, dtype=np.float32)) == []
    assert engine.transcribe(np.zeros(16000, dtype=np.float32)) == []
    assert loaded is False


def test_transcribe_groups_words_into_sentence_and_pause_segments() -> None:
    fake = _FakeCohereModel(
        [
            _FakeSTTOutput(
                text="Bom dia pessoal. Tudo bem? Vamos começar.",
                segments=[
                    {
                        "start": 0.0,
                        "end": 8.0,
                        "text": "Bom dia pessoal. Tudo bem? Vamos começar.",
                        "words": [
                            {"word": "Bom", "start": 0.1, "end": 0.4},
                            {"word": "dia", "start": 0.4, "end": 0.7},
                            {"word": "pessoal.", "start": 0.7, "end": 1.2},
                            {"word": "Tudo", "start": 1.4, "end": 1.7},
                            {"word": "bem?", "start": 1.7, "end": 2.1},
                            {"word": "Vamos", "start": 4.0, "end": 4.5},
                            {"word": "começar.", "start": 4.5, "end": 5.2},
                        ],
                    }
                ],
            )
        ]
    )
    engine = CohereEngine(language="pt")
    engine._model = fake

    segments = engine.transcribe(_speech_array(5.5))
    assert [(s.start, s.end, s.text) for s in segments] == [
        (0.1, 1.2, "Bom dia pessoal."),
        (1.4, 2.1, "Tudo bem?"),
        (4.0, 5.2, "Vamos começar."),
    ]
    assert fake.calls[0]["language"] == "pt"
    assert fake.calls[0]["transcript_mode"] == "clean"
    assert fake.calls[0]["word_timestamps"] is True


def test_pause_splits_unpunctuated_words() -> None:
    words = [
        {"word": "hello", "start": 0.0, "end": 0.4},
        {"word": "world", "start": 0.5, "end": 0.9},
        {"word": "later", "start": 2.5, "end": 2.9},
        {"word": "speech", "start": 3.0, "end": 3.4},
    ]
    segments = _words_to_segments(words, language="en")
    assert [(s.start, s.end, s.text) for s in segments] == [
        (0.0, 0.9, "hello world"),
        (2.5, 3.4, "later speech"),
    ]


def test_cjk_words_join_without_spaces() -> None:
    words = [
        {"word": "こん", "start": 0.0, "end": 0.3},
        {"word": "にちは\u3002", "start": 0.3, "end": 0.8},
        {"word": "元気ですか\uff1f", "start": 1.0, "end": 1.8},
    ]
    segments = _words_to_segments(words, language="ja")
    assert [s.text for s in segments] == ["こんにちは\u3002", "元気ですか\uff1f"]


def test_set_options_switches_language_and_transcript_mode() -> None:
    fake = _FakeCohereModel(
        [
            _FakeSTTOutput(text="um hello", segments=[{"start": 0.0, "end": 1.0, "text": "um hello"}]),
            _FakeSTTOutput(text="hello", segments=[{"start": 0.0, "end": 1.0, "text": "hello"}]),
        ]
    )
    engine = CohereEngine(language="en")
    engine._model = fake

    engine.set_options(language="pt", vocabulary=None, transcript_mode="verbatim")
    engine.transcribe(_speech_array(1.0))
    assert fake.calls[0]["language"] == "pt"
    assert fake.calls[0]["transcript_mode"] == "verbatim"

    # An unsupported language falls back to auto rather than raising inside mlx-audio.
    engine.set_options(language="sv", vocabulary=None, transcript_mode="clean")
    engine.transcribe(_speech_array(1.0))
    assert fake.calls[1]["language"] == "auto"
    assert fake.calls[1]["transcript_mode"] == "clean"


def test_alignment_value_error_falls_back_to_chunk_timestamps() -> None:
    fake = _FakeCohereModel(
        [
            _FakeSTTOutput(
                text="curto",
                segments=[{"start": 0.0, "end": 0.5, "text": "curto"}],
            )
        ],
        fail_word_timestamps=True,
    )
    engine = CohereEngine(language="pt")
    engine._model = fake

    segments = engine.transcribe(_speech_array(0.5))
    assert [(s.start, s.end, s.text) for s in segments] == [(0.0, 0.5, "curto")]
    assert [c["word_timestamps"] for c in fake.calls] == [True, False]


def test_checkpoint_without_alignment_heads_skips_word_timestamps() -> None:
    fake = _FakeCohereModel(
        [_FakeSTTOutput(text="plain", segments=[{"start": 0.0, "end": 1.0, "text": "plain"}])],
        with_alignment=False,
    )
    engine = CohereEngine(language="en")
    engine._model = fake

    segments = engine.transcribe(_speech_array(1.0))
    assert [s.text for s in segments] == ["plain"]
    assert fake.calls[0]["word_timestamps"] is False


def test_unload_clears_resident_model() -> None:
    engine = CohereEngine()
    engine._model = _FakeCohereModel()
    engine.unload()
    assert engine._model is None
