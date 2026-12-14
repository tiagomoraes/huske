"""Transcription model catalog, family registry and model resolution."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from huske.config import RuntimeConfig
from huske.transcribe import catalog
from huske.transcribe.catalog import ModelSpec, resolve_model
from huske.transcribe.engines import FAMILIES


def test_every_catalog_entry_is_well_formed() -> None:
    models = catalog.models()
    assert models, "the catalog must not be empty"
    ids = [m.id for m in models]
    assert len(ids) == len(set(ids)), "catalog ids must be unique"
    repos = [m.repo for m in models]
    assert len(repos) == len(set(repos)), "catalog repos must be unique"
    defaults = [m for m in models if m.default]
    assert len(defaults) == 1
    for m in models:
        assert m.family in FAMILIES, f"{m.id}: unknown family {m.family!r}"
        assert m.name and m.summary and m.repo
        assert m.speed in catalog.SPEEDS, m.id
        assert m.accuracy in catalog.ACCURACIES, m.id
        if m.languages is not None:
            assert m.languages, m.id
            from huske.languages import WHISPER_LANGUAGES

            assert set(m.languages) <= set(WHISPER_LANGUAGES), m.id


def test_default_model_is_todays_default() -> None:
    assert catalog.default_model().id == "cohere-transcribe-2-nano"
    assert catalog.default_model().repo == "mlx-community/cohere-transcribe-2.0-nano-bf16"
    assert resolve_model(RuntimeConfig()).repo == "mlx-community/cohere-transcribe-2.0-nano-bf16"
    # Back-compat: a pre-Cohere config that only set `parakeet_model` keeps using Parakeet.
    assert (
        resolve_model(RuntimeConfig(parakeet_model="mlx-community/parakeet-tdt-0.6b-v2")).repo
        == "mlx-community/parakeet-tdt-0.6b-v2"
    )


@pytest.mark.parametrize(
    ("size", "repo", "label"),
    [
        ("tiny", "mlx-community/whisper-tiny-mlx", "mlx-whisper:tiny"),
        ("base", "mlx-community/whisper-base-mlx", "mlx-whisper:base"),
        ("small", "mlx-community/whisper-small-mlx", "mlx-whisper:small"),
        ("medium", "mlx-community/whisper-medium-mlx", "mlx-whisper:medium"),
        ("large-v3", "mlx-community/whisper-large-v3-mlx", "mlx-whisper:large-v3"),
        ("large-v3-turbo", "mlx-community/whisper-large-v3-turbo", "mlx-whisper:large-v3-turbo"),
    ],
)
def test_legacy_whisper_settings_resolve_to_the_same_model_and_label(
    size: str, repo: str, label: str
) -> None:
    spec = resolve_model(RuntimeConfig(asr_engine="whisper", model=size))  # type: ignore[arg-type]
    assert spec.family == "whisper" and spec.repo == repo
    assert spec.label == label  # transcripts keep their `model:` value


def test_legacy_parakeet_repo_resolves_to_its_catalog_entry() -> None:
    spec = resolve_model(
        RuntimeConfig(asr_engine="parakeet", parakeet_model="mlx-community/parakeet-tdt-0.6b-v2")
    )
    assert spec.in_catalog and spec.languages == ("en",)
    assert spec.label == "parakeet:tdt-0.6b-v2"


def test_asr_model_wins_over_legacy_keys() -> None:
    cfg = RuntimeConfig(asr_engine="parakeet", asr_model="whisper-large-v3-turbo")
    spec = resolve_model(cfg)
    assert spec.family == "whisper" and spec.id == "whisper-large-v3-turbo"


def test_asr_model_accepts_a_catalog_repo() -> None:
    spec = resolve_model(RuntimeConfig(asr_model="mlx-community/whisper-large-v3-turbo"))
    assert spec.id == "whisper-large-v3-turbo"


def test_an_unlisted_repo_is_an_ad_hoc_model_with_an_inferred_family() -> None:
    spec = resolve_model(RuntimeConfig(asr_model="someone/parakeet-tdt-0.6b-v9"))
    assert not spec.in_catalog
    assert spec.family == "parakeet" and spec.repo == "someone/parakeet-tdt-0.6b-v9"
    assert spec.label == "parakeet:tdt-0.6b-v9"
    whisper = resolve_model(RuntimeConfig(asr_model="someone/whisper-large-v4"))
    assert whisper.family == "whisper" and whisper.label == "mlx-whisper:large-v4"


def test_family_is_read_from_a_local_model_folder(tmp_path: Path) -> None:
    folder = tmp_path / "my-model"
    folder.mkdir()
    (folder / "config.json").write_text(json.dumps({"n_mels": 128, "n_text_ctx": 448}))
    spec = resolve_model(RuntimeConfig(asr_model=str(folder)))
    assert spec.family == "whisper" and spec.repo == str(folder)
    nemo = tmp_path / "nemo-model"
    nemo.mkdir()
    (nemo / "config.json").write_text(
        json.dumps({"target": "nemo.collections.asr.models.rnnt_bpe_models.EncDecRNNTBPEModel"})
    )
    assert resolve_model(RuntimeConfig(asr_model=str(nemo))).family == "parakeet"


def test_an_unknown_model_is_rejected_by_the_config() -> None:
    with pytest.raises(ValueError, match="which engine"):
        RuntimeConfig(asr_model="someone/mystery-asr")
    with pytest.raises(ValueError):
        RuntimeConfig(asr_model="not a model")


def test_language_support_is_per_model() -> None:
    nano = catalog.by_id("cohere-transcribe-2-nano")
    assert nano.language_support("pt") == "pinned"
    assert nano.language_support("ja") == "pinned"
    assert nano.language_support("sv") == "unsupported"
    v3 = catalog.by_id("parakeet-tdt-0.6b-v3")
    assert v3.language_support("pt") == "detected"
    assert v3.language_support("ja") == "unsupported"
    v2 = catalog.by_id("parakeet-tdt-0.6b-v2")
    assert v2.language_support("pt") == "unsupported"
    turbo = catalog.by_id("whisper-large-v3-turbo")
    assert turbo.language_support("pt") == "pinned"
    assert turbo.language_support("ja") == "pinned"


def test_families_declare_their_capabilities() -> None:
    assert FAMILIES["cohere"].pins_language is True
    assert FAMILIES["cohere"].dictionary == "none"
    assert FAMILIES["whisper"].pins_language is True
    assert FAMILIES["whisper"].dictionary == "prompt"
    assert FAMILIES["parakeet"].pins_language is False
    assert FAMILIES["parakeet"].dictionary == "boost"


def test_legacy_settings_for_a_model() -> None:
    assert catalog.legacy_settings(catalog.by_id("whisper-large-v3-turbo")) == {
        "asr_engine": "whisper",
        "model": "large-v3-turbo",
    }
    assert catalog.legacy_settings(catalog.by_id("parakeet-tdt-0.6b-v2")) == {
        "asr_engine": "parakeet",
        "parakeet_model": "mlx-community/parakeet-tdt-0.6b-v2",
    }
    q4 = ModelSpec(
        id="x", family="whisper", repo="mlx-community/whisper-large-v3-turbo-q4", name="x"
    )
    assert catalog.legacy_settings(q4) == {"asr_engine": "whisper"}


def test_layout_problem_checks_the_files_a_family_needs() -> None:
    whisper = ModelSpec(id="x", family="whisper", repo="openai/whisper-large-v3", name="x")
    assert catalog.layout_problem(whisper, ["config.json", "model.safetensors", "pytorch_model.bin"])
    assert catalog.layout_problem(whisper, ["config.json", "weights.npz"]) is None
    parakeet = ModelSpec(id="y", family="parakeet", repo="a/parakeet-x", name="y")
    assert catalog.layout_problem(parakeet, ["config.json", "model.safetensors"]) is None
    assert catalog.layout_problem(parakeet, ["model.nemo"])
    cohere = ModelSpec(id="c", family="cohere", repo="a/cohere-x", name="c")
    assert catalog.layout_problem(cohere, ["config.json", "model.safetensors", "tokenizer.json"]) is None
    assert catalog.layout_problem(cohere, ["config.json", "model.safetensors"])


def test_layout_problem_reads_a_local_folder(tmp_path: Path) -> None:
    (tmp_path / "config.json").write_text("{}")
    spec = ModelSpec(id="z", family="whisper", repo=str(tmp_path), name="z")
    assert catalog.layout_problem(spec)
    (tmp_path / "weights.safetensors").write_text("")
    assert catalog.layout_problem(spec) is None


def test_a_transformers_entry_loads_from_its_converted_folder(tmp_path: Path) -> None:
    spec = ModelSpec(id="pt-ft", family="whisper", repo="someone/whisper-pt-ft", name="PT",
                     source_format="transformers")
    pointed = catalog.with_models_root(spec, tmp_path)
    assert pointed.load_from == str(tmp_path / "whisper-pt-ft")
    assert catalog.is_downloaded(pointed) is False
    folder = tmp_path / "whisper-pt-ft"
    folder.mkdir()
    (folder / "config.json").write_text("{}")
    (folder / "weights.safetensors").write_text("")
    assert catalog.is_downloaded(pointed) is True
    native = catalog.by_id("whisper-large-v3-turbo")
    assert catalog.with_models_root(native, tmp_path).load_from == native.repo


def test_converted_folders_are_listed_as_local_models(tmp_path: Path) -> None:
    folder = tmp_path / "my-ptbr"
    folder.mkdir()
    (folder / "config.json").write_text(json.dumps({"n_mels": 128, "n_text_ctx": 448}))
    (folder / "huske-model.json").write_text(json.dumps({"source": "someone/whisper-ptbr"}))
    (tmp_path / "not-a-model").mkdir()
    [local] = catalog.local_models(tmp_path)
    assert local.family == "whisper" and local.repo == str(folder)
    assert "someone/whisper-ptbr" in local.summary


def test_layout_problem_suggests_converting_a_transformers_whisper() -> None:
    spec = ModelSpec(id="x", family="whisper", repo="someone/whisper-large-v3-pt", name="x")
    message = catalog.layout_problem(spec, ["config.json", "model.safetensors", "tokenizer.json"])
    assert message is not None and "huske models convert someone/whisper-large-v3-pt" in message


# -- Hugging Face links, family inference, quantized builds ---------------------


@pytest.mark.parametrize(
    "link",
    [
        "https://huggingface.co/mlx-community/whisper-large-v3-turbo",
        "https://huggingface.co/mlx-community/whisper-large-v3-turbo/",
        "http://huggingface.co/mlx-community/whisper-large-v3-turbo/tree/main",
        "https://huggingface.co/mlx-community/whisper-large-v3-turbo/blob/main/config.json",
        "https://huggingface.co/mlx-community/whisper-large-v3-turbo/resolve/main/weights.npz",
        "https://www.huggingface.co/mlx-community/whisper-large-v3-turbo?library=mlx#files",
        "huggingface.co/mlx-community/whisper-large-v3-turbo",
        "hf.co/mlx-community/whisper-large-v3-turbo",
        "  HTTPS://HuggingFace.co/mlx-community/whisper-large-v3-turbo  ",
    ],
)
def test_a_pasted_link_names_the_repo(link: str) -> None:
    assert catalog.normalize_model_ref(link) == "mlx-community/whisper-large-v3-turbo"
    assert catalog.lookup(link).id == "whisper-large-v3-turbo"


@pytest.mark.parametrize(
    "value", ["whisper-large-v3-turbo", "someone/whisper-x", "~/huske/models/x", "./x", "/tmp/x"]
)
def test_ids_repos_and_folders_are_left_alone(value: str) -> None:
    assert catalog.normalize_model_ref(value) == value


@pytest.mark.parametrize(
    ("link", "match"),
    [
        ("https://github.com/someone/whisper-x", "only Hugging Face links"),
        ("ftp://huggingface.co/someone/whisper-x", "isn't a web link"),
        ("https://huggingface.co/datasets/someone/speech", "dataset"),
        ("https://huggingface.co/spaces/someone/demo", "Space"),
        ("https://huggingface.co/someone", "doesn't point at a model"),
    ],
)
def test_links_that_are_not_models_are_refused(link: str, match: str) -> None:
    with pytest.raises(ValueError, match=match):
        catalog.normalize_model_ref(link)


def test_an_ad_hoc_link_is_stored_as_owner_and_name() -> None:
    cfg = RuntimeConfig(asr_model="https://huggingface.co/someone/whisper-large-v4/tree/main")
    assert cfg.asr_model == "someone/whisper-large-v4"
    spec = resolve_model(cfg)
    assert spec.id == "someone/whisper-large-v4" and spec.family == "whisper"


def test_the_owner_names_the_family_when_the_repo_name_does_not() -> None:
    assert catalog.infer_family("distil-whisper/distil-large-v3") == "whisper"
    assert catalog.lookup("distil-whisper/distil-large-v3").family == "whisper"


def test_a_cached_config_names_the_family(monkeypatch: pytest.MonkeyPatch) -> None:
    nemo = {"target": "nemo.collections.asr.models.EncDecRNNTBPEModel"}
    monkeypatch.setattr(
        catalog, "_cached_config", lambda repo: nemo if repo == "acme/asr-v9" else None
    )
    assert catalog.lookup("acme/asr-v9").family == "parakeet"
    with pytest.raises(catalog.UnknownFamilyError) as info:
        catalog.lookup("acme/other-asr")
    assert info.value.repo == "acme/other-asr"


@pytest.mark.parametrize(
    ("config", "family"),
    [
        ({"n_mels": 128, "n_text_ctx": 448}, "whisper"),
        ({"model_type": "whisper", "num_mel_bins": 128}, "whisper"),
        ({"model_type": "cohere_asr_v2"}, "cohere"),
        ({"target": "nemo.collections.asr.models.EncDecRNNTBPEModel"}, "parakeet"),
        ({"model_type": "wav2vec2"}, None),
        ("not a dict", None),
    ],
)
def test_family_from_config(config: object, family: str | None) -> None:
    assert catalog.family_from_config(config) == family


def test_lookup_online_reads_the_config_from_hugging_face(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    import huggingface_hub

    config = tmp_path / "config.json"
    fetched: list[str] = []

    def fake_download(repo: str, filename: str) -> str:
        fetched.append(f"{repo}/{filename}")
        return str(config)

    monkeypatch.setattr(catalog, "_cached_config", lambda repo: None)
    monkeypatch.setattr(huggingface_hub, "hf_hub_download", fake_download)
    config.write_text(json.dumps({"n_mels": 80, "n_text_ctx": 448}))
    spec = catalog.lookup_online("https://huggingface.co/acme/asr-v9")
    assert spec.family == "whisper" and spec.repo == "acme/asr-v9" and not spec.in_catalog
    assert fetched == ["acme/asr-v9/config.json"]
    config.write_text(json.dumps({"model_type": "wav2vec2"}))
    with pytest.raises(ValueError, match="isn't a model any Huske engine runs"):
        catalog.lookup_online("acme/asr-v10")
    # Names that say the family never touch the network.
    assert catalog.lookup_online("acme/whisper-x").family == "whisper"
    assert len(fetched) == 2


def test_quantized_entries_know_their_width_and_their_compact_build() -> None:
    for full in catalog.models():
        if full.compact is None:
            continue
        compact = catalog.by_id(full.compact)
        assert compact.family == full.family and compact.bits == 4, full.id
        assert full.bits is None and full.quantizable
        assert not compact.quantizable
    assert catalog.by_id("whisper-large-v3").compact == "whisper-large-v3-q4"
    assert catalog.by_id("whisper-large-v3-q8").bits == 8
    assert not catalog.by_id("parakeet-tdt-0.6b-v3").quantizable  # parakeet-mlx: full precision


def test_a_quantized_local_copy_is_listed_with_its_width_and_size(tmp_path: Path) -> None:
    folder = tmp_path / "whisper-large-v3-q4"
    folder.mkdir()
    (folder / "config.json").write_text(
        json.dumps(
            {"n_mels": 128, "n_text_ctx": 448, "quantization": {"group_size": 64, "bits": 4}}
        )
    )
    (folder / "weights.safetensors").write_bytes(b"\0" * 2_000_000)
    (folder / "huske-model.json").write_text(
        json.dumps({"source": "mlx-community/whisper-large-v3-mlx", "bits": 4})
    )
    stopped = tmp_path / "whisper-medium-q4.tmp"  # a copy stopped midway
    stopped.mkdir()
    (stopped / "config.json").write_text(json.dumps({"n_mels": 80, "n_text_ctx": 448}))
    [local] = catalog.local_models(tmp_path)
    assert local.bits == 4 and not local.quantizable and local.size_mb == 2
    assert "4-bit copy of mlx-community/whisper-large-v3-mlx" in local.summary
    assert catalog.lookup(str(folder)).bits == 4


def test_downloads_fetch_only_what_the_runtime_reads() -> None:
    assert catalog.download_patterns("whisper") == [
        "config.json", "weights.npz", "weights.safetensors"
    ]
    assert catalog.download_patterns("parakeet") == ["config.json", "model.safetensors"]
    assert catalog.download_patterns("nope") is None


def test_local_snapshot_prefers_the_cache(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    import huggingface_hub

    calls: list[dict[str, object]] = []
    (tmp_path / "config.json").write_text("{}")

    def fake_snapshot(repo: str, **kwargs: object) -> str:
        calls.append(kwargs)
        return str(tmp_path)

    monkeypatch.setattr(huggingface_hub, "snapshot_download", fake_snapshot)
    # Cached but incomplete (no weights): goes to the network, still filtered.
    assert catalog.local_snapshot("acme/whisper-x", "whisper") == str(tmp_path)
    assert [c.get("local_files_only") for c in calls] == [True, None]
    assert calls[1]["allow_patterns"] == catalog.download_patterns("whisper")
    calls.clear()
    (tmp_path / "weights.npz").write_text("")
    assert catalog.local_snapshot("acme/whisper-x", "whisper") == str(tmp_path)
    assert len(calls) == 1  # served from the cache, no network
    assert catalog.local_snapshot(str(tmp_path), "whisper") == str(tmp_path)


def test_a_model_downloaded_with_patterns_counts_as_downloaded(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    """huggingface_hub 1.x refuses an unfiltered local lookup when *any* repo
    file is missing — and downloads fetch only the runtime's files, so
    `whisper-large-v3-mlx-4bit` (which also ships a model.safetensors for
    another runtime) read as "not downloaded" right after downloading it."""
    import huggingface_hub

    (tmp_path / "config.json").write_text("{}")
    (tmp_path / "weights.npz").write_text("")

    def fake_snapshot(repo: str, **kwargs: object) -> str:
        if kwargs.get("local_files_only") and not kwargs.get("allow_patterns"):
            raise RuntimeError("IncompleteSnapshotError: model.safetensors is missing")
        return str(tmp_path)

    monkeypatch.setattr(huggingface_hub, "snapshot_download", fake_snapshot)
    spec = catalog.by_id("whisper-large-v3-q4")
    assert catalog.is_downloaded(spec) is True
    assert catalog.cached_snapshot(spec.repo, "whisper") == tmp_path
    assert catalog.cached_snapshot(spec.repo, "parakeet") is None  # no model.safetensors
