# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Shared tool-agnostic agent rules live in [AGENTS.md](AGENTS.md). Public
contribution rules live in [CONTRIBUTING.md](CONTRIBUTING.md).

## Project Shape

- Python CLI package in `huske/` (entry point: `huske.cli:app`, exposed as
  the `huske` console script — subcommands: `run` (headless engine), `recover`,
  `doctor`, `devices`, `config`, `models`, `languages`, `llm`, `distill`,
  `export`, and `sync`). There is no
  terminal UI anymore — the macOS app is the face; `--no-ui` survives as a
  hidden no-op (ADR 0007).
- Native macOS app in `macos/` (SwiftPM: `HuskeKit` library + `Huske` SwiftUI
  executable + XCTests). It is a shell over the engine's control socket and
  CLI — never re-implement pipeline logic there (ADR 0006). Build/test with
  `cd macos && swift build && swift test`; package with
  `macos/scripts/build-app.sh`. When you add snapshot fields or commands to
  `huske/ipc/protocol.py`, mirror them in
  `macos/Sources/HuskeKit/ControlProtocol.swift` (add-only, defaulted) and
  update both test suites. CI enforces this: the `swift` job runs
  `PythonInteropTests`, which drives the real `ControlServer` with the Swift
  client, so an unmirrored rename fails the build. Run it locally with
  `HUSKE_INTEROP_PYTHON=$(command -v python3) PYTHONPATH=$PWD swift test
  --filter PythonInterop` from `macos/` (it needs an *absolute* interpreter
  path — `Foundation.Process` does not search `PATH`).
- Which engine the app drives is decided by version, not install location:
  `BinaryLocator` probes every candidate and picks the newest, since a Mac
  often has several engines that upgrade at different times. Never compare
  version strings lexically (`0.9.0` > `0.11.0`); use `EngineVersion`. See the
  0.11.1 amendment in `docs/adr/0006-native-macos-app.md`.
- iPhone recorder app in `ios/` (SwiftUI, iOS 18+, generated with XcodeGen via
  `ios/scripts/generate.sh`). Recordings sync to Huske.app over the shared
  `HuskeSync` library (`macos/Sources/HuskeSync`: Bonjour + peer-to-peer,
  TLS-PSK pairing by QR) and reach the engine through the inbox CLI
  (`huske inbox add|process|status|retry`, `huske/inbox/`). Contracts:
  `specs/002-phone-sync/contracts/`; decision: ADR 0011. Wire changes land on
  both ends in `HuskeSync`. The two apps update separately, so additive
  features are announced as `capabilities` in `hello`/`welcome`; only a
  breaking change bumps `protocolVersion` (the Mac answers min(client, server)).
  See "Versioning and capabilities" in `sync-protocol.md`.
- Unit and integration tests in `tests/`.
- Product specs and contracts in `specs/001-huske-recorder/`.
- Public contributor documentation in `README.md`, `CONTRIBUTING.md`, and
  `docs/`.

## Architecture

`huske run` is one orchestrator (`huske/run_loop.py`) wiring together four
modules that pass audio through a single pipeline:

1. **`capture/`** runs the mic (sounddevice / PortAudio thread) and system
   audio (Core Audio tap / ScreenCaptureKit on macOS) in parallel. A mixer
   thread drains both ring buffers every 50 ms and forwards each source to the
   sink *separately* (one WAV per source, frame-aligned on the mic clock — not
   summed on disk). It runs `capture/vad.py` (an adaptive energy VAD) on the
   combined signal once per tick and passes the speech verdict to the sink. If
   system audio fails, capture degrades to mic-only with a sticky warning.
2. **`chunker/rotator.py`** is that sink. It writes per-source WAVs under
   `audio_root/<session>/`. With `speech_gated` (default) it opens a chunk when
   speech starts and closes it after `silence_split_seconds` of silence or the
   `chunk_minutes` cap — so silent gaps aren't recorded; `speech_gated = false`
   restores fixed-interval rotation. Calls `on_finalized(AudioChunk)` per file.
3. **`transcribe/worker.py`** is a `multiprocessing` (spawn) subprocess. It
   builds the engine for the resolved model (`transcribe/catalog.py`:
   `asr_model` or the legacy keys) through the family registry in
   `transcribe/engines/` — `parakeet` (default, via `parakeet-mlx`) or
   `whisper` (`mlx-whisper`); models are data in `transcribe/models.toml`,
   ADR 0014 — transcribes each
   per-source WAV, tags segments with their source, runs `transcribe/dedup.py`
   to drop mic echo of system audio, and renders the transcript. MLX inference
   releases the GIL but model loads / audio decode do not, so it must not run
   in the main process or it would starve the audio drainer. The orchestrator
   `submit()`s jobs and `poll_result()`s asynchronously. Audio is loaded +
   resampled to 16 kHz via `soundfile`+`soxr` (no ffmpeg).
4. **`transcribe/writer.py`** writes the Markdown transcript with YAML
   frontmatter under `output_root/YYYY-MM-DD/`. The contract for that
   filename and frontmatter is in
   `specs/001-huske-recorder/contracts/transcript-format.md` — keep them in sync.

Echo: with mic + system on speakers, `capture/synced_capture.py` records both
from one Core Audio aggregate (mic = clock, tap drift-compensated) so they stay
sample-aligned, and the worker cancels the bleed with WebRTC AEC3
(`transcribe/aec.py`, `livekit` binding) before transcription — ADR 0012. AEC3
needs the reference to lead the echo (~170 ms) and is gated off without an
echo path; `huske echo-test` measures it on real hardware.

`recovery/scanner.py` runs at startup and on `huske recover`: it scans
`audio_root/` for orphaned WAVs from a prior crash, submits the valid ones
to the worker, and moves invalid ones to `incomplete/`. `session.py` holds
a per-session lockfile that recovery uses to detect orphans.

`RenderState` (in `models.py`) is the live session state the orchestrator
updates at ~8 Hz; `build_control_snapshot()` serializes it onto the control
socket for the macOS app and the menu bar helper. Only the orchestrator
mutates it. (The Rich terminal panel that used to render it was removed —
ADR 0007; `huske run` prints plain progress lines instead.)

`config.py` merges YAML config + CLI overrides into a single immutable
`RuntimeConfig` (Pydantic). `paths.py` derives every filesystem path from
that config; do not hardcode paths elsewhere.

## Cloud sync + isolated MCP service

ADR 0009 replaces the in-app MCP/search server and custom HTTP ingest path.

- `huske/sync/` is the base-install Git publisher. `GitPublisher` owns a
  dedicated checkout, copies only canonical transcript Markdown under
  `transcripts/` (plus a managed root `README.md`/`AGENTS.md`), pulls/rebases
  before committing, and pushes through the user's existing Git/SSH
  credentials. A ledger in the checkout's `.git` records what Huske published,
  so it may replace its own copies (distillation rewrites) but never a copy
  changed in the repository, and never re-adds one deleted there.
  `SyncWorker` keeps this off the audio hot path, coalesces bursts, and retries
  retryable failures on a capped backoff. The transcript tree is the durable
  outbox.
- `sync_auth = "github-app"` signs in with the **Huske Sync** GitHub App
  (`huske/sync/github.py`, `credentials.py`, `account.py`; `huske sync login |
  logout | status | repos | use`). It uses the device flow with no client
  secret, keeps the token in the Keychain, and requests Contents and Metadata
  only. Huske.app's Connect GitHub renders those commands' `--json`. Tests
  must use `MemoryTokenStore` or a throwaway keychain, never the login
  keychain.
- The recording CLI exposes `huske sync`; Huske.app's Settings → Sync tab owns the
  everyday configuration. There is no `huske mcp`, `huske serve`, `huske
  index`, `huske setup`, or `huske connect` command.
- `services/huske_mcp/` is a separate Python distribution for Linux/VPS. It
  pulls the private Git repository, incrementally rebuilds a SQLite index, and
  serves authenticated stateless Streamable HTTP MCP.
- The VPS poller is the consistency mechanism. A signed GitHub webhook only
  wakes it early.
- The default `tiny` profile is FTS5-only and has hard cache/mmap ceilings for
  512 MB boxes. The optional `semantic` profile uses Model2Vec + hybrid RRF and
  needs more memory.
- Keep the source checkout read-only, its SQLite database outside Git, and the
  service's unconditional bearer-token refusal.

The independent service has its own package, tests, Dockerfile, and systemd
unit. Run its tests with:

```bash
PYTHONPATH=services/huske_mcp pytest services/huske_mcp/tests
```

## Core Commands

```bash
# Install (editable, with dev extras)
uv pip install -e ".[dev]"

# Test the separately packaged VPS service
PYTHONPATH=services/huske_mcp pytest services/huske_mcp/tests

# CI baseline — what PRs must pass
pytest tests/unit
pytest tests/integration/test_pipeline_no_whisper.py tests/integration/test_smoke.py
ruff check .
mypy huske

# Run a single test
pytest tests/unit/test_chunker.py::test_rotation_at_boundary_produces_finalized_chunk -xvs
```

When touching `macos/` (or `huske/ipc/` — the app consumes its wire format), CI
also runs `swift build`, `swift test`, and the cross-language contract. Locally,
from `macos/`:

```bash
swift build && swift test
HUSKE_INTEROP_PYTHON=$(command -v python3) PYTHONPATH=$PWD/.. \
  swift test --filter PythonInterop
```

Additional local quality checks:

```bash
ruff check .
mypy huske
```

Ruff and Mypy are **CI gates** (the `Lint & types` job) as of 0.11.2 — both were
clean, so keep them that way rather than accumulating a new baseline.

**Run mypy from an environment that has the dependencies installed** —
`ignore_missing_imports = true` turns an absent package into `Any`, and every
error involving it vanishes. An interpreter missing `mlx-lm` hid a real
`Too many values to unpack` in `distill/mlx_backend.py` that CI caught on the
first run of this gate. Use the repo venv (`.venv/bin/mypy huske`), not whatever
`python` happens to resolve to.

The isolated service has its own dependency boundary under
`services/huske_mcp`; do not add its Linux/VPS dependencies to the macOS
recording engine.

Optional integration checks:

```bash
pytest tests/integration/test_system_audio.py
pytest tests/integration/test_real_whisper.py
```

## Privacy Rules

- Never commit generated audio, transcripts, logs, local config, model caches,
  credentials, or screenshots containing private content.
- Use synthetic audio and redacted paths in tests and examples.
- Treat `huske doctor` output as potentially sensitive.

## Implementation Notes

- Preserve the local architecture: capture, chunking, transcription, recovery,
  and UI are separate modules.
- Prefer focused patches and tests over broad refactors.
- Keep user-facing docs, examples, and specs aligned when behavior changes.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `tiagomoraes/huske`, driven by the `gh` CLI.
See `docs/agents/issue-tracker.md`.

### Triage labels

Canonical kebab-case triage vocabulary (`needs-triage`, `needs-info`,
`ready-for-agent`, `ready-for-human`, `wontfix`), separate from the topical
labels in `docs/issue-triage.md`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one root `CONTEXT.md` spanning engine, app, and service, plus
system-wide ADRs in `docs/adr/`. See `docs/agents/domain.md`.

## Branching

Use the Gitflow naming rules in [AGENTS.md](AGENTS.md):

- Branch from `develop` for normal work and target PRs back to `develop`.
- Use `feat/<name>`, `fix/<name>`, `chore/<name>`, `docs/<name>`,
  `test/<name>`, `refactor/<name>`, `perf/<name>`, or `ci/<name>` for normal
  work.
- Use `release/vX.Y.Z` for release-prep branches from `develop`.
- Use `hotfix/<name>` only for urgent fixes branched from `main`; sync the fix
  back to `develop` after release.
- Keep branch slugs lowercase, ASCII, and kebab-case.

## Release Notes

The operational checklist is [docs/RELEASE_PLAYBOOK.md](docs/RELEASE_PLAYBOOK.md).
The deep reference is [docs/releasing.md](docs/releasing.md); the shared
agent summary is in [AGENTS.md](AGENTS.md).

Claude must not perform release operations unless the user explicitly asks for
release or release-prep work. When asked, it is one command:

```bash
uv run scripts/ship.py X.Y.Z             # --install also updates this Mac
uv run scripts/ship.py X.Y.Z --dry-run   # report only
```

It opens and merges the release-prep and promotion PRs once CI passes, tags,
creates the GitHub release, follows the workflows and verifies the signed app.
The workflows do the rest: PyPI, `Huske.app.zip`, the Homebrew tap (built and
tested before the push), the iPhone upload and its App Store submission (set to
release itself once approved), the back-merge, and reruns of jobs that got no
runner. Running `ship.py` publishes all of it, so asking for a release is what
authorizes those merges and pushes.

The scripts handle the version bump, CHANGELOG move, website updates
(`website/version.js` `HUSKE_VERSION` — the single string the whole site
reads — plus the README install-pin and a new `components-sections.jsx`
RELEASES entry with `tag: "latest"` rotation), and PR creation. Both the
package (`huske/__init__.py` reads `pyproject.toml`) and the website
(`website/version.js`) have a single source of truth — **do not hardcode
version strings anywhere else.** Every component renders `v{HUSKE_VERSION}`,
so the Nav, Footer, hero eyebrow, live-demo header, sample transcript
frontmatter, and "supported target" FAQ all move together; the historical
`RELEASES` timeline is the one intentional place older versions live.

**The release-prep script verifies the site itself**: after the bump it runs
`scan_stale_website_versions` and fails the release if any page still mentions
the previous version. Run the same sweep by hand any time:

```bash
python scripts/check-website-version.py        # checks the site against pyproject.toml
```

It looks **everywhere** on the site (and the README install-pin) for the
previous version — ignoring only the historical `RELEASES` timeline — and
confirms `HUSKE_VERSION`, the newest `RELEASES` entry, and the install-pin all
match `pyproject.toml`. A non-zero exit lists every offending `file:line`.

Still confirm by hand each release:

- **Supported Python versions** live in `HUSKE_PYTHONS` (`website/version.js`)
  and must match `requires-python` in `pyproject.toml`; they render in the
  hero install foot, install-section sub copy, and docs facts list.
- **Any other shipped-behavior copy** (commands, flags, defaults, config keys,
  feature claims) touched by the release must be reflected on the site.
- After the `RELEASES` entry is added, load the page
  (`python -m http.server --directory website`) to confirm it renders.

When the playbook does not fit (manual debugging, partial release, etc.),
fall back to the steps in [docs/releasing.md](docs/releasing.md).
- Right after the promotion PR merges to `main`, back-merge `main` into
  `develop` so the new merge commit and tag are reachable from `develop`.
  Use a temp branch (`chore/sync-main-after-vX.Y.Z` from `develop`, with
  `git merge origin/main --no-ff` applied locally), never `head=main` —
  otherwise `delete_branch_on_merge: true` auto-deletes `main`. Merge the
  resulting PR with **"Create a merge commit"**, not "Squash and merge",
  or `main`'s tip is not added to `develop`'s ancestry and the "out of
  date" warning persists. The same applies after a hotfix.
- Tag only the merged `main` commit with `vX.Y.Z`.
- Create GitHub releases only from existing tags, using `gh release create`
  with `--verify-tag`.
- Let `.github/workflows/release.yml` build GitHub release assets and publish
  PyPI through trusted publishing. Do not use PyPI API tokens.
- After PyPI is live, update the Homebrew tap in
  `tiagomoraes/homebrew-huske`. Preserve its custom formula structure: most
  Python dependencies are pinned wheels, and PyAV (`av`) is built from sdist
  against Homebrew `ffmpeg`.
- Validate tap changes with `brew style`, `brew audit --strict --online`,
  `brew install --build-from-source`, and `brew test`.
- Never push directly to `main` or `develop`, never force-push release tags, and
  never move a published tag.
