"""The transcription model catalog and the one place models are resolved.

``models.toml`` (next to this file) lists the models Huske offers by name:
what each is good at, which languages it covers, how big the download is,
and how fast it ran on a reference Mac. It is data on purpose — a new model of
an existing family is one entry, no code. Any compatible Hugging Face repo or
local folder also works without a catalog entry (an *ad-hoc* model), so a model
released today can be tried today: ``huske models use owner/new-model`` — or the
link pasted from the browser, ``huske models use https://huggingface.co/owner/new-model``
(:func:`normalize_model_ref` turns it into ``owner/new-model``).

:func:`resolve_model` turns a ``RuntimeConfig`` into one :class:`ModelSpec`.
Every consumer — the ASR worker, ``huske doctor``, the language checks, the
CLI and Huske.app — goes through it, so the precedence lives here:

1. ``asr_model`` (a catalog id, a repo, or a local path), when set;
2. otherwise the legacy keys: ``asr_engine`` + ``parakeet_model`` / ``model``,
   which keep working unchanged and map onto the same catalog entries (and so
   onto the same ``model:`` frontmatter labels as before).
"""

from __future__ import annotations

import json
import os
import re
import shutil
import stat
import tomllib
from dataclasses import dataclass, field, replace
from functools import cache
from pathlib import Path
from typing import Any

from huske.languages import WHISPER_LANGUAGES, LanguageSupport

CATALOG_PATH = Path(__file__).with_name("models.toml")

SPEEDS = ("fastest", "fast", "moderate", "slow")
ACCURACIES = ("basic", "good", "very good", "best")

#: Legacy ``model`` sizes (whisper) → catalog ids.
WHISPER_SIZES: dict[str, str] = {
    "tiny": "whisper-tiny",
    "base": "whisper-base",
    "small": "whisper-small",
    "medium": "whisper-medium",
    "large-v3": "whisper-large-v3",
    "large-v3-turbo": "whisper-large-v3-turbo",
}

_REPO_RE = re.compile(r"^[A-Za-z0-9][\w.-]*/[\w.-]+$")

#: Hosts a pasted model link may point at.
_HF_HOSTS = frozenset({"huggingface.co", "www.huggingface.co", "hf.co"})


class UnknownFamilyError(ValueError):
    """``lookup`` can't tell from names (or a cached config) which family runs a repo."""

    def __init__(self, message: str, repo: str | None = None) -> None:
        super().__init__(message)
        self.repo = repo


def normalize_model_ref(value: str) -> str:
    """A Hugging Face link → ``owner/name``; anything else comes back stripped.

    Takes what people paste from the browser: ``https://huggingface.co/owner/name``
    with or without the scheme, ``hf.co/…``, a trailing ``/tree/<rev>``,
    ``/blob/…`` or ``/resolve/…``, a query or a fragment. The revision is
    dropped: Huske always uses the repo's main branch. Raises ``ValueError`` for
    a link to another site, or to a Hugging Face dataset or Space.
    """
    text = value.strip()
    head, sep, rest = text.partition("://")
    if sep:
        if head.lower() not in ("http", "https"):
            raise ValueError(f"{text!r} isn't a web link to a Hugging Face model")
    else:
        rest = text
    host, _, path = rest.partition("/")
    host = host.lower()
    if not sep and host not in _HF_HOSTS:
        return text  # an id, an owner/name repo or a local folder
    if host not in _HF_HOSTS:
        raise ValueError(
            f"only Hugging Face links work here ({host} isn't huggingface.co); "
            "or give the repo as owner/name"
        )
    path = re.split(r"[?#]", path, maxsplit=1)[0]
    parts = [p for p in path.split("/") if p]
    if parts and parts[0] in ("datasets", "spaces"):
        kind = "dataset" if parts[0] == "datasets" else "Space"
        raise ValueError(f"that link is a Hugging Face {kind}, not a model")
    if len(parts) < 2:
        raise ValueError(
            f"{text!r} doesn't point at a model: expected huggingface.co/owner/name"
        )
    repo = f"{parts[0]}/{parts[1]}"
    if not _REPO_RE.match(repo):
        raise ValueError(f"{repo!r} isn't a Hugging Face repo name")
    return repo


@dataclass(frozen=True)
class ModelSpec:
    """One transcription model: catalog entry or ad-hoc repo/folder."""

    id: str
    family: str
    repo: str
    name: str
    summary: str = ""
    #: Language codes the model transcribes; ``None`` = every code the family knows.
    languages: tuple[str, ...] | None = None
    size_mb: int | None = None
    speed: str | None = None
    accuracy: str | None = None
    #: A measured speed, e.g. "58x real time on an M3 Pro".
    measured: str | None = None
    note: str = ""
    default: bool = False
    recommended: bool = False
    in_catalog: bool = True
    #: ``mlx`` (loads as published) or ``transformers`` (a Whisper fine-tune
    #: Huske converts on download into ``models_root``, see convert.py).
    source_format: str = "mlx"
    #: Where a converted model lives (set by :func:`with_models_root`).
    local_path: str | None = None
    #: Quantized weight width (4, 8), or ``None`` for full precision / unknown.
    bits: int | None = None
    #: Catalog id of this model's published 4-bit build, when there is one.
    compact: str | None = None
    extra: dict[str, Any] = field(default_factory=dict, compare=False)

    @property
    def load_from(self) -> str:
        """What the family's runtime loads: the converted folder, else the repo."""
        return self.local_path or self.repo

    @property
    def needs_conversion(self) -> bool:
        return self.source_format == "transformers"

    @property
    def quantizable(self) -> bool:
        """Can ``huske models convert --bits`` make a compact copy of it?

        Only Whisper: parakeet-mlx loads full-precision weights only.
        """
        return self.family == "whisper" and self.bits is None

    @property
    def short_name(self) -> str:
        """Repo tail without the family prefix or ``-mlx``: ``large-v3-turbo``."""
        from huske.transcribe.engines import FAMILIES

        tail = self.repo.rstrip("/").rsplit("/", 1)[-1]
        fam = FAMILIES.get(self.family)
        if fam and fam.repo_prefix and tail.startswith(fam.repo_prefix):
            tail = tail[len(fam.repo_prefix) :]
        return tail.removesuffix("-mlx")

    @property
    def label(self) -> str:
        """The transcript's ``model:`` value, e.g. ``parakeet:tdt-0.6b-v3``."""
        from huske.transcribe.engines import FAMILIES

        fam = FAMILIES.get(self.family)
        prefix = fam.label_prefix if fam else self.family
        return f"{prefix}:{self.short_name}"

    @property
    def pins_language(self) -> bool:
        from huske.transcribe.engines import FAMILIES

        fam = FAMILIES.get(self.family)
        return bool(fam and fam.pins_language)

    @property
    def language_codes(self) -> tuple[str, ...]:
        if self.languages is not None:
            return self.languages
        return tuple(WHISPER_LANGUAGES)

    def language_support(self, code: str) -> LanguageSupport:
        if code not in self.language_codes:
            return "unsupported"
        return "pinned" if self.pins_language else "detected"


def _spec_from_entry(entry: dict[str, Any]) -> ModelSpec:
    known = {
        "id", "family", "repo", "name", "summary", "languages", "size_mb", "speed",
        "accuracy", "measured", "note", "default", "recommended", "source_format", "bits",
        "compact",
    }
    langs = entry.get("languages")
    return ModelSpec(
        id=str(entry["id"]),
        family=str(entry["family"]),
        repo=str(entry["repo"]),
        name=str(entry["name"]),
        summary=str(entry.get("summary", "")),
        languages=tuple(str(c) for c in langs) if isinstance(langs, list) else None,
        size_mb=int(entry["size_mb"]) if entry.get("size_mb") is not None else None,
        speed=entry.get("speed"),
        accuracy=entry.get("accuracy"),
        measured=entry.get("measured"),
        note=str(entry.get("note", "")),
        default=bool(entry.get("default", False)),
        recommended=bool(entry.get("recommended", False)),
        source_format=str(entry.get("source_format", "mlx")),
        bits=int(entry["bits"]) if entry.get("bits") is not None else None,
        compact=str(entry["compact"]) if entry.get("compact") else None,
        extra={k: v for k, v in entry.items() if k not in known},
    )


@cache
def _load(path: Path = CATALOG_PATH) -> tuple[ModelSpec, ...]:
    with path.open("rb") as handle:
        data = tomllib.load(handle)
    return tuple(_spec_from_entry(e) for e in data.get("model", []))


def models() -> list[ModelSpec]:
    """Every catalog model, in catalog order."""
    return list(_load())


def default_model() -> ModelSpec:
    return next(m for m in _load() if m.default)


def by_id(model_id: str) -> ModelSpec:
    for m in _load():
        if m.id == model_id:
            return m
    raise KeyError(model_id)


def by_repo(repo: str) -> ModelSpec | None:
    wanted = repo.rstrip("/").lower()
    for m in _load():
        if m.repo.lower() == wanted:
            return m
    return None


def family_from_config(data: Any) -> str | None:
    """The family a model's ``config.json`` belongs to, or ``None``.

    mlx-whisper folders carry ``ModelDimensions`` (``n_mels``…); a
    ``transformers`` Whisper says ``model_type: whisper`` (it then needs
    ``huske models convert``); Parakeet configs are NeMo's, naming a
    ``nemo.collections.asr`` target.
    """
    if not isinstance(data, dict):
        return None
    if "n_mels" in data or "n_text_ctx" in data or data.get("model_type") == "whisper":
        return "whisper"
    if str(data.get("model_type", "")).startswith("cohere_asr"):
        return "cohere"
    if "nemo" in str(data.get("target", "")).lower():
        return "parakeet"
    return None


def config_bits(data: Any) -> int | None:
    """Quantized width recorded in a ``config.json`` (mlx ``quantization``), if any."""
    if not isinstance(data, dict):
        return None
    quant = data.get("quantization")
    if isinstance(quant, dict) and isinstance(quant.get("bits"), int):
        return int(quant["bits"])
    return None


def _read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def _cached_config(repo: str) -> Any:
    """``repo``'s ``config.json`` if it is in the Hugging Face cache. No network."""
    try:
        from huggingface_hub import try_to_load_from_cache

        found = try_to_load_from_cache(repo, "config.json")
    except Exception:
        return None
    return _read_json(Path(found)) if isinstance(found, str) else None


def _is_path(text: str) -> bool:
    return text.startswith(("/", "~", "."))


def infer_family(value: str) -> str | None:
    """The family that can load ``value`` (a repo id or a local folder). No network.

    A folder answers with its ``config.json``. A repo answers by name — its own
    name first, then its owner (``distil-whisper/distil-large-v3``) — and, when
    the names say nothing, with its ``config.json`` if that is in the Hugging
    Face cache (``huske models use`` fetches it for such repos).
    """
    from huske.transcribe.engines import FAMILIES

    path = Path(value).expanduser()
    if path.is_dir():
        found = family_from_config(_read_json(path / "config.json"))
        if found is not None:
            return found
    parts = value.rstrip("/").rsplit("/", 2)
    tail = parts[-1].lower()
    owner = parts[-2].lower() if len(parts) > 1 and not _is_path(value) else ""
    for text in (tail, owner):
        for name in FAMILIES:
            if text and name in text:
                return name
    if not _is_path(value) and _REPO_RE.match(value):
        return family_from_config(_cached_config(value))
    return None


def _adhoc_spec(text: str, family: str) -> ModelSpec:
    repo = str(Path(text).expanduser()) if _is_path(text) else text
    bits = config_bits(_read_json(Path(repo) / "config.json")) if _is_path(text) else None
    spec = ModelSpec(id=text, family=family, repo=repo, name=text, in_catalog=False, bits=bits)
    return replace(spec, name=spec.short_name)


def with_cached_bits(spec: ModelSpec) -> ModelSpec:
    """Fill in an ad-hoc repo's quantized width from its cached ``config.json``.

    Kept out of :func:`lookup` so resolving the model at every session start
    never imports the Hugging Face client; the ``huske models`` commands call it.
    """
    if spec.in_catalog or spec.bits is not None or _is_path(spec.repo):
        return spec
    bits = config_bits(_cached_config(spec.repo))
    return replace(spec, bits=bits) if bits else spec


def lookup(value: str) -> ModelSpec:
    """A catalog id, a catalog repo, a Hugging Face link, or an ad-hoc repo/folder
    → :class:`ModelSpec`.

    Raises ``ValueError`` when ``value`` is neither listed nor loadable by a
    known family — checked without network access (:class:`UnknownFamilyError`
    when only the family is in doubt; :func:`lookup_online` can settle that).
    """
    text = normalize_model_ref(value)
    if not text:
        raise ValueError("asr_model cannot be empty")
    try:
        return by_id(text)
    except KeyError:
        pass
    listed = by_repo(text)
    if listed is not None:
        return listed
    is_path = _is_path(text)
    if not is_path and not _REPO_RE.match(text):
        raise ValueError(
            f"{text!r} is not a model Huske knows: use an id from `huske models`, a "
            "Hugging Face repo (owner/name) or its link, or a local folder"
        )
    family = infer_family(text)
    if family is None:
        from huske.transcribe.engines import FAMILIES

        raise UnknownFamilyError(
            f"Huske can't tell which engine runs {text!r} (it knows: "
            f"{', '.join(FAMILIES)}). Repos are matched by name, folders by their "
            "config.json.",
            repo=None if is_path else text,
        )
    return _adhoc_spec(text, family)


def probe_family(repo: str) -> str | None:
    """Fetch ``repo``'s ``config.json`` from Hugging Face and name its family.

    One small download into the Hugging Face cache, so later offline lookups
    (the config validator, every session start) recognise the repo too.
    Raises ``ValueError`` when the repo or its config can't be fetched.
    """
    try:
        from huggingface_hub import hf_hub_download

        path = hf_hub_download(repo, "config.json")
    except Exception as exc:
        name = type(exc).__name__
        if name in ("RepositoryNotFoundError", "GatedRepoError"):
            raise ValueError(f"{repo} doesn't exist on Hugging Face (or isn't public)") from exc
        if name == "EntryNotFoundError":
            raise ValueError(f"{repo} has no config.json, so it isn't a model Huske runs") from exc
        raise ValueError(f"couldn't read {repo} from Hugging Face: {name}") from exc
    return family_from_config(_read_json(Path(path)))


def lookup_online(value: str) -> ModelSpec:
    """:func:`lookup`, asking Hugging Face when a repo's name doesn't give its family.

    Used where the network is fine (``huske models use|try|download|convert``),
    never by the config validator or a recording session.
    """
    try:
        return lookup(value)
    except UnknownFamilyError as exc:
        if exc.repo is None:
            raise
        family = probe_family(exc.repo)
        if family is None:
            from huske.transcribe.engines import FAMILIES

            raise ValueError(
                f"{exc.repo} isn't a model any Huske engine runs (it knows: "
                f"{', '.join(FAMILIES)}): its config.json isn't a format Huske recognises"
            ) from exc
        return _adhoc_spec(exc.repo, family)


#: Files each family's runtime reads; a download fetches only these, so a repo
#: that also ships builds for other runtimes doesn't cost twice the disk.
_DOWNLOAD_PATTERNS: dict[str, list[str]] = {
    "cohere": [
        "config.json",
        "model.safetensors",
        "model-*.safetensors",
        "model.safetensors.index.json",
        "tokenizer.json",
        "tokenizer_config.json",
        "processor_config.json",
        "generation_config.json",
        "special_tokens_map.json",
    ],
    "whisper": ["config.json", "weights.npz", "weights.safetensors"],
    "parakeet": ["config.json", "model.safetensors"],
}


def download_patterns(family: str) -> list[str] | None:
    """``allow_patterns`` for a family's download (``None``: everything)."""
    patterns = _DOWNLOAD_PATTERNS.get(family)
    return list(patterns) if patterns else None


def local_snapshot(repo: str, family: str) -> str:
    """A folder holding ``repo``'s weights for ``family``: the cache when present
    (no network), else a download of just the files the runtime reads.

    A local folder comes back unchanged.
    """
    if _is_path(repo) or Path(repo).is_dir():
        return str(Path(repo).expanduser())
    cached = cached_snapshot(repo, family)
    if cached is not None:
        return str(cached)
    from huggingface_hub import snapshot_download

    return str(snapshot_download(repo, allow_patterns=download_patterns(family)))


def cached_snapshot(repo: str, family: str) -> Path | None:
    """The cached folder with everything ``family``'s runtime reads, else ``None``.

    No network. Asks only for the runtime's files: downloads fetch just those,
    and huggingface_hub 1.x refuses a cached snapshot with *any* repo file
    missing (``IncompleteSnapshotError``) when no pattern narrows the check.
    """
    try:
        from huggingface_hub import snapshot_download

        folder = Path(
            snapshot_download(
                repo, allow_patterns=download_patterns(family), local_files_only=True
            )
        )
        names = {p.name for p in folder.iterdir()} if folder.is_dir() else set()
    except Exception:
        return None
    needed = _LAYOUTS.get(family)
    if needed is None:
        has_weights = any(n.endswith((".safetensors", ".npz")) for n in names)
        return folder if "config.json" in names and has_weights else None
    return folder if all(names & set(group) for group in needed) else None


DEFAULT_MODELS_ROOT = Path.home() / "huske" / "models"


def converted_folder(spec: ModelSpec, models_root: Path | None = None) -> Path:
    """Where a converted copy of ``spec`` lives (or will live)."""
    root = Path(models_root or DEFAULT_MODELS_ROOT).expanduser()
    return root / spec.repo.rstrip("/").rsplit("/", 1)[-1]


def hub_cache_root() -> Path:
    """Where huggingface_hub caches downloads (``HF_HUB_CACHE``)."""
    from huggingface_hub.constants import HF_HUB_CACHE

    return Path(HF_HUB_CACHE)


@cache
def _scan_hub(root: str) -> Any:
    from huggingface_hub import scan_cache_dir

    return scan_cache_dir(root)


def _hub_repo(repo: str) -> Any | None:
    """huggingface_hub's own record of ``repo`` in its cache, or ``None``.

    Sizes and deletes go through it because it knows the cache's layout: in
    huggingface_hub 2.x a repo's folder only *links* to its weights, which live
    once in a cache-wide shared blob store, so deleting the folder alone would
    free nothing."""
    if repo.startswith(("/", "~", ".")):
        return None
    try:
        scan = _scan_hub(str(hub_cache_root()))
    except Exception:  # no cache yet, or one this huggingface_hub can't read
        return None
    return next((r for r in scan.repos if r.repo_type == "model" and r.repo_id == repo), None)


def _local_copies(spec: ModelSpec, models_root: Path | None) -> list[Path]:
    """Copies of ``spec`` Huske converted or quantized into ``models_root``.
    Never a folder someone pointed Huske at (one outside ``models_root``)."""
    root = Path(models_root or DEFAULT_MODELS_ROOT).expanduser().resolve()

    def ours(path: Path) -> Path | None:
        # Resolved, so a symlink out of models_root is not ours either.
        try:
            resolved = path.expanduser().resolve()
        except OSError:
            return None
        inside = resolved != root and resolved.is_relative_to(root)
        return resolved if inside and resolved.is_dir() else None

    if spec.repo.startswith(("/", "~", ".")):
        folder = ours(Path(spec.repo))
        return [folder] if folder else []
    folder = ours(Path(spec.local_path)) if spec.local_path else None
    return [folder] if folder else []


def disk_bytes(paths: list[Path]) -> int:
    """Bytes of the regular files under ``paths`` (symlinks skipped)."""
    total = 0
    for base in paths:
        for folder, _dirs, files in os.walk(base):
            for name in files:
                try:
                    info = os.lstat(os.path.join(folder, name))
                except OSError:
                    continue
                if stat.S_ISREG(info.st_mode):
                    total += info.st_size
    return total


def model_footprint(spec: ModelSpec, models_root: Path | None = None) -> int | None:
    """Bytes on disk that :func:`delete_model` would remove: what Huske put
    there itself, its Hugging Face download or a copy in ``models_root``.
    ``None`` when there is none. No network."""
    folders = _local_copies(spec, models_root)
    repo = _hub_repo(spec.repo)
    if not folders and repo is None:
        return None
    return disk_bytes(folders) + (int(repo.size_on_disk) if repo is not None else 0)


def delete_model(spec: ModelSpec, models_root: Path | None = None) -> int | None:
    """Delete what Huske put on disk for ``spec``; the bytes freed, or ``None``
    when there was nothing. A weight file another cached repo also uses stays."""
    folders = _local_copies(spec, models_root)
    repo = _hub_repo(spec.repo)
    if not folders and repo is None:
        return None
    freed = disk_bytes(folders)
    for folder in folders:
        shutil.rmtree(folder)
    if repo is not None:
        root = hub_cache_root()
        strategy = _scan_hub(str(root)).delete_revisions(
            *(revision.commit_hash for revision in repo.revisions))
        freed += int(strategy.expected_freed_size)
        strategy.execute()
        # The repo's lock folder, which the strategy leaves behind.
        shutil.rmtree(root / ".locks" / Path(repo.repo_path).name, ignore_errors=True)
        _scan_hub.cache_clear()
    return freed


def with_models_root(spec: ModelSpec, models_root: Path | None) -> ModelSpec:
    """Point a model that needs conversion at its converted folder."""
    if not spec.needs_conversion:
        return spec
    return replace(spec, local_path=str(converted_folder(spec, models_root)))


def local_models(models_root: Path | None) -> list[ModelSpec]:
    """Models converted into ``models_root`` that aren't catalog entries."""
    root = Path(models_root or DEFAULT_MODELS_ROOT).expanduser()
    if not root.is_dir():
        return []
    listed = {converted_folder(m, root) for m in _load() if m.needs_conversion}
    out: list[ModelSpec] = []
    for folder in sorted(p for p in root.iterdir() if p.is_dir()):
        if folder in listed or not (folder / "config.json").exists():
            continue
        if folder.name.endswith(".tmp"):  # a conversion that was stopped midway
            continue
        family = infer_family(str(folder))
        if family is None:
            continue
        meta = _read_json(folder / "huske-model.json")
        meta = meta if isinstance(meta, dict) else {}
        source = str(meta.get("source") or "")
        bits = config_bits(_read_json(folder / "config.json"))
        if bits and source:
            summary = f"A {bits}-bit copy of {source}, made on this Mac."
        elif source:
            summary = f"Converted from {source}"
        else:
            summary = ""
        out.append(
            ModelSpec(
                id=str(folder), family=family, repo=str(folder), name=folder.name,
                summary=summary, in_catalog=False, bits=bits, size_mb=_weights_mb(folder),
            )
        )
    return out


def _weights_mb(folder: Path) -> int | None:
    total = sum(
        p.stat().st_size
        for p in folder.iterdir()
        if p.is_file() and p.suffix in (".safetensors", ".npz")
    )
    return round(total / 1_000_000) if total else None


def resolve_model(cfg: Any) -> ModelSpec:
    """The model ``cfg`` transcribes with (see the module docstring)."""
    return with_models_root(_resolve(cfg), getattr(cfg, "models_root", None))


_DEFAULT_PARAKEET_REPO = "mlx-community/parakeet-tdt-0.6b-v3"


def _resolve(cfg: Any) -> ModelSpec:
    chosen = getattr(cfg, "asr_model", None)
    if chosen:
        return lookup(str(chosen))
    engine = getattr(cfg, "asr_engine", None)
    fields_set = getattr(cfg, "model_fields_set", None)
    # Back-compat: a pre-Cohere config that only set `parakeet_model` (relying on
    # `asr_engine` having defaulted to "parakeet") still resolves to Parakeet.
    if (
        engine == "cohere"
        and isinstance(fields_set, set)
        and "asr_engine" not in fields_set
        and "parakeet_model" in fields_set
    ):
        engine = "parakeet"
    if engine == "whisper":
        size = str(getattr(cfg, "model", "base"))
        return by_id(WHISPER_SIZES.get(size, "whisper-base"))
    if engine == "parakeet":
        repo = str(getattr(cfg, "parakeet_model", "") or _DEFAULT_PARAKEET_REPO)
        listed = by_repo(repo)
        if listed is not None:
            return listed
        spec = ModelSpec(id=repo, family="parakeet", repo=repo, name=repo, in_catalog=False)
        return replace(spec, name=spec.short_name)
    return default_model()


def legacy_settings(spec: ModelSpec) -> dict[str, str]:
    """Equivalent legacy keys, so older engines sharing the config agree."""
    if spec.family == "parakeet":
        return {"asr_engine": "parakeet", "parakeet_model": spec.repo}
    if spec.family == "whisper":
        sizes = {v: k for k, v in WHISPER_SIZES.items()}
        out = {"asr_engine": "whisper"}
        if spec.in_catalog and spec.id in sizes:
            out["model"] = sizes[spec.id]
        return out
    return {}


def is_downloaded(spec: ModelSpec) -> bool:
    """True when the weights are on disk (HF cache or a local folder). No network."""
    if spec.needs_conversion:
        folder = Path(spec.local_path or converted_folder(spec)).expanduser()
        return (folder / "config.json").exists() and (folder / "weights.safetensors").exists()
    path = Path(spec.repo).expanduser()
    if spec.repo.startswith(("/", "~", ".")):
        return path.is_dir()
    return cached_snapshot(spec.repo, spec.family) is not None


#: Files each family's runtime needs to load a model (any one of each group).
_LAYOUTS: dict[str, tuple[tuple[str, ...], ...]] = {
    "cohere": (
        ("config.json",),
        ("model.safetensors", "model.safetensors.index.json"),
        ("tokenizer.json",),
    ),
    "whisper": (("config.json",), ("weights.npz", "weights.safetensors")),
    "parakeet": (("config.json",), ("model.safetensors",)),
}


def layout_problem(spec: ModelSpec, files: list[str] | None = None) -> str | None:
    """Why ``spec``'s repo/folder can't be loaded by its family, or ``None``.

    Names alone don't prove compatibility: ``openai/whisper-large-v3`` is a
    PyTorch checkpoint mlx-whisper can't read. Checks the file list — the local
    folder, or the Hugging Face listing (one small request). Returns ``None``
    when the listing can't be fetched (offline): loading will tell then.
    """
    needed = _LAYOUTS.get(spec.family)
    if not needed:
        return None
    if files is None:
        path = Path(spec.repo).expanduser()
        if spec.repo.startswith(("/", "~", ".")):
            if not path.is_dir():
                return f"{spec.repo} is not a folder"
            files = [p.name for p in path.iterdir()]
        else:
            try:
                from huggingface_hub import HfApi

                files = list(HfApi().list_repo_files(spec.repo))
            except Exception as exc:
                if type(exc).__name__ in ("RepositoryNotFoundError", "GatedRepoError"):
                    return f"{spec.repo} doesn't exist on Hugging Face (or isn't public)"
                return None
    names = {f.rsplit("/", 1)[-1] for f in files}
    if spec.needs_conversion:
        return None  # converted on download
    transformers_layout = "model.safetensors" in names or "model.safetensors.index.json" in names
    if spec.family == "whisper" and transformers_layout and not names & set(needed[1]):
        return (
            f"{spec.repo} is a transformers checkpoint; convert it first: "
            f"huske models convert {spec.repo}"
        )
    for group in needed:
        if not names & set(group):
            from huske.transcribe.engines import FAMILIES

            label = FAMILIES[spec.family].label if spec.family in FAMILIES else spec.family
            return (
                f"{spec.repo} isn't in the format {label} loads (it has no "
                f"{' or '.join(group)}); look for an MLX build of it"
            )
    return None
