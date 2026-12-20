# Contract: Transcript File Format

**Status**: Phase 1 design — frozen for v1
**Source**: `spec.md` FR-014, FR-015, FR-016, FR-017, FR-018; `research.md` R6, R7

This is the contract a downstream LLM agent (e.g., Claude Code) consumes. Anything described here is stable for v1.

---

## Directory layout

```text
<output_root>/                            # default: ~/huske/transcripts/
├── 2026-05-06/
│   ├── 084500_8a3f2c19_001.md
│   ├── 090000_8a3f2c19_002.md
│   └── …
├── 2026-05-07/
│   ├── 091500_b71e0440_001.md
│   ├── 093000_b71e0440_002.md
│   └── …
├── README.md                             # auto-generated; documents this layout
└── AGENTS.md                             # auto-generated; reading rules for coding agents
```

- One directory per local calendar date (`YYYY-MM-DD`) of the chunk's **start time**.
- A chunk that straddles midnight stays in its start-date folder; metadata records the actual window.
- Lexicographic sort of filenames within a folder = chronological order.

---

## Filename format

```
<HHMMSS>_<sessionid8>_<chunk_seq:03d>.md
```

| Component | Meaning |
|---|---|
| `HHMMSS` | Chunk start time, 24h, local tz, no separators. |
| `sessionid8` | First 8 chars of the session id (`<hash>` portion of `YYYYMMDDTHHMMSS_<hash>`). Disambiguates rapid restarts (FR-017). |
| `chunk_seq` | Zero-padded sequence number within the session, starting at `001`. |

Example: `091500_8a3f2c19_002.md` = chunk 2 of session `8a3f2c19`, started at 09:15:00 local.

**Disambiguation guarantee**: Two chunks from different sessions cannot collide because `sessionid8` differs (with overwhelming probability). Two chunks from the same session cannot collide because `chunk_seq` is monotonic. Two sessions started within the same second produce different `sessionid8` values (random suffix).

---

## File format

UTF-8 Markdown with YAML frontmatter. Both blocks are mandatory.

### Frontmatter

```yaml
---
session_id: 20260507T091500_8a3f2c19
chunk_seq: 2
date: 2026-05-07
start_time: 2026-05-07T09:30:00-03:00
end_time: 2026-05-07T09:45:00-03:00
duration_seconds: 900
duration_actual_seconds: 900.0
gap_seconds: 0.0
audio_sources:
  - microphone
  - system
model: parakeet:tdt-0.6b-v3
language: pt
incomplete: false
huske_version: 0.5.0
---
```

| Key | Type | Notes |
|---|---|---|
| `session_id` | string | Full session id. |
| `chunk_seq` | integer | Within session, ≥1. |
| `date` | YYYY-MM-DD | Local date of `start_time`. |
| `start_time`, `end_time` | ISO 8601 with offset | Always tz-aware. The actual recorded window — with speech-gated segmentation, this is bounded by speech, not a fixed clock. |
| `duration_seconds` | integer | Speech-gated: the chunk's recorded length (≈ `duration_actual_seconds`), since the chunk closed naturally on a pause or the cap. Legacy fixed-interval mode: the configured chunk duration (`chunk_minutes`·60). |
| `duration_actual_seconds` | float | Seconds of audio actually recorded in the chunk. |
| `gap_seconds` | float | Total silence/disconnect gaps within the chunk; 0 if continuous. |
| `audio_sources` | list[string] | Subset of `["microphone", "system"]`. Reflects what was effectively captured (may shrink if a source dropped mid-chunk). |
| `model` | string | `<family>:<model>`, e.g. `parakeet:tdt-0.6b-v3` (default), `mlx-whisper:large-v3-turbo` or `mlx-whisper:large-v3-turbo-q4`. The model part is the repo name without the family prefix or `-mlx` (ADR 0014), so values written before the model catalog are unchanged. |
| `language` | string | The *configured* language (ISO 639-1), or `auto` when none was set. Note this records intent, not a detection: only the `whisper` engine can be pinned to a language: Parakeet infers one per decode window, does not report it, and can disagree with this field on code-switched speech. An imported recording may carry its own language (`huske import --language`), which then appears here. |
| `incomplete` | boolean | `true` if produced from recovery, graceful-stop short chunk, or partial transcription. |
| `huske_version` | string | Semver of the producing huske binary. |
| `origin` | string, optional | Imported recordings only: `phone` (handed over by Huske.app from the iPhone) or `file` (`huske import`, `huske inbox add`). |
| `device` | string, optional | Imported recordings only, when known: the recording device's name. |
| `title` | string, optional | Imported recordings only, when given: the recording's title. |
| `import_id` | string, optional | Imported recordings only: the engine-inbox item id the transcript came from. |
| `meeting_title` | string, optional | The calendar meeting the transcript overlaps (ADR 0016), when Huske.app has a calendar connected and `calendar_metadata` is not `off`. |
| `meeting_id` | string, optional | With `meeting_title`: a stable id for that meeting occurrence. Every chunk of one meeting carries the same value. |
| `meeting_start`, `meeting_end` | ISO 8601 with offset, optional | With `meeting_title`: the meeting's scheduled window, in the transcript's timezone. |
| `meeting_attendees` | list[string], optional | Only with `calendar_metadata = "attendees"`: invitees' display names, excluding the recording person. Never e-mail addresses. |
| `postprocessed_by` | string, optional | Only on a transcript cleaned up by an LLM (`distill_enabled`): `<provider>:<model>`, e.g. `apple:apple-on-device`, `mlx:mlx-community/Qwen3.5-0.8B-4bit`, `anthropic:claude-haiku-5-5`. Absent means the body is the raw ASR output. |
| `postprocessed_at` | string, optional | With `postprocessed_by`: ISO 8601 time of the cleanup. |
| `raw_transcript` | string, optional | With `postprocessed_by`: filename of the sibling `<name>.asr.txt` holding the untouched ASR transcript (same format). Local only; never synced. |
| `call_app` | string, optional | Only when the chunk was recorded during a call Huske could read (ADR 0015): `meet`, `teams` or `discord`. |
| `speakers` | list[string], optional | With `call_app`: the names given to `system` runs in this chunk, in the order first heard. Absent when no run was named. |
| `participants` | list[string], optional | With `call_app`: everyone else the call app showed during the chunk, named on a run or not. Never includes the person recording. |

The three `post…`/`raw_transcript` keys are written together, after every
other key, and only by the optional LLM cleanup (ADR 0013); a re-run replaces
them instead of adding more.

The three call keys (`call_app`, `speakers`, `participants`) follow
`huske_version` on live transcripts recorded during a Google Meet, Microsoft
Teams or Discord call, with `call_names` on and Huske.app's helper allowed to
read the call window (ADR 0015). Every other transcript is written without them.

The `meeting_*` keys come from Huske.app's calendar snapshot
(`specs/003-calendar/contracts/calendar-snapshot.md`): the worker matches the
transcript's `start_time`–`end_time` against it when writing, so live chunks,
recovered chunks and imported recordings all get them. They appear after
`huske_version` and any import keys, and never replace a key already present
(an import's own `title` stays). Values are always written on a single line.

The four import keys (`origin`, `device`, `title`, `import_id`) appear only on transcripts of **imported recordings**
(the engine inbox, `specs/002-phone-sync/contracts/inbox.md`), after
`huske_version`; live-capture transcripts never carry them. An import is split
into pieces of at most `chunk_minutes` at quiet points, so it produces one
transcript per piece exactly like live chunks: `session_id` is deterministic
for the item (`<started_at local YYYYMMDDTHHMMSS>_<first 8 hex of sha1(import_id)>`),
`chunk_seq` runs 1…N, `audio_sources` is `[microphone]`, and a retry rewrites
the same filenames.

> **Chunk boundaries (v0.9+).** By default huske segments on *speech activity*,
> not a fixed clock: a chunk opens when speech is first heard and closes after a
> configurable pause (`silence_split_seconds`, default 60 s) or at the
> `chunk_minutes` cap. Silence between chunks is not recorded, so there are no
> large near-empty files and a conversation is not cut mid-sentence at an
> arbitrary 15-minute tick. Setting `speech_gated = false` restores the legacy
> fixed-interval rotation. Filenames, frontmatter keys, and sort order are
> unchanged.
>
> **Custom dictionary and cleanup (ADR 0013).** With a `vocabulary` /
> `vocabulary_replacements` configured, the body already reflects the
> deterministic dictionary pass (case-insensitive whole-word replacements and
> distinctive casing such as `OKR`). With `distill_enabled`, the raw `.md` is
> written first, snapshotted to `<name>.asr.txt`, then atomically rewritten
> with corrected run texts — timestamps, sources, run boundaries and every
> other frontmatter key are unchanged — and marked with `postprocessed_by`.
> If cleanup fails, the raw `.md` stays as written.
>
> **Echo handling (v0.9+, AEC3 since v0.15).** When mic + system audio are
> recorded on speakers, the system output that bleeds into the mic is handled in
> two stages so it is not transcribed a second time on the `mic` side: acoustic
> echo *cancellation* (`echo_cancel`, default on — WebRTC AEC3 against the
> system channel, with both channels captured on one clock) removes the bleed
> from the mic audio before transcription, and a transcript-level dedup
> (`echo_dedup`, default `drop`) removes any residual mic run — whole line or
> partial fragment — that duplicates a near-simultaneous system run. In
> `annotate` mode a surviving mic echo is tagged `mic · echo` (see Body). The
> dedup is one-way: the local voice and the clean system line are never removed.
>
> **Silence is not transcribed (v0.16+).** With `asr_skip_silence` (default on)
> each source's silent stretches are cut out, with padding, before the model
> runs, and the model's timestamps are mapped back onto the source's own
> timeline — so every `[HH:MM:SS · source]` stamp and `segments` time still
> refers to the recording, exactly as if the whole file had been transcribed.
> A source with no speech produces no lines, and a chunk with no speech in any
> source is not sent to the model at all (as before, no transcript file is
> written for it; its chunk number is simply absent from the day's files).
>
> **Speaker names (v0.17+, ADR 0015).** During a Google Meet, Microsoft Teams
> or Discord call, a `system` run may carry the name the call app showed for
> whoever was talking: `[09:30:08 · system · Ana Ruiz]`. A run gets a name only
> when the app marked that one person for more than half of it, or when the call
> has just one other person; anything less certain stays plain `system`. A
> change of name starts a new run. Names never contain `[`, `]`, `·` or `|`.

### Body

```markdown
# 09:30 – 09:45 (Wed 2026-05-07)

[09:30:00 · system] Olá, vamos começar a reunião.

[09:30:01 · mic] Oi, tudo certo.

[09:30:08 · system] Hoje queria revisar o roadmap.
```

- The H1 line is human-readable and may be reformatted; tooling should rely on the frontmatter, not the heading.
- Each contiguous run of same-source segments is one paragraph prefixed with `[HH:MM:SS · <source>]`, where:
  - `HH:MM:SS` is the local-time start of the run's first segment (chunk `start_time` plus the segment offset within its WAV) — it is the run's head, not periodic.
  - `<source>` is `mic` for microphone or `system` for system audio. When the
    cross-channel echo de-duplication runs in `annotate` mode, a mic run
    identified as speaker bleed of a system run is tagged `mic · echo`; in the
    default `drop` mode such runs are removed entirely and never appear.
  - A `system` run the call app named carries the name as a third part:
    `system · Ana Ruiz` (ADR 0015). Readers that know only `mic`/`system`
    should take the part before the second ` · ` as the source.
- Runs are formed from segments sorted ascending by start time; consecutive
  same-source segments are merged into one run. Concurrent segments from
  different sources appear back-to-back in source order, making overlapping
  speech (e.g., you and a remote participant talking at once) visible to the
  reader.
- A run is also broken when it would otherwise exceed an internal cap
  (~90 s of segment span) so long single-source monologues keep periodic
  timestamp anchors instead of collapsing every interior segment behind one
  head timestamp.
- A chunk with no detected speech does not produce a transcript file. Readers
  should continue to tolerate legacy files whose body is
  `_(no speech detected)_`.

---

## Auto-generated `README.md`

Huske writes (and refreshes if missing) a `<output_root>/README.md` that documents this layout for any tool or human pointed at the directory:

```markdown
# Huske transcripts

This directory is managed by `huske`. Each subdirectory is a
local calendar date in `YYYY-MM-DD` form, holding all transcripts whose chunk
start time falls on that date. Each `.md` file is a single transcribed audio
chunk; filenames sort chronologically (`HHMMSS_<sessionid8>_<seq>.md`). The
YAML frontmatter at the top of each file is the authoritative metadata.

To query: an LLM agent can be pointed at this directory and asked to
read files by date/time. No bespoke tooling is required.
```

---

## What downstream consumers can rely on

1. **Stable filename glob**: `<output_root>/<YYYY-MM-DD>/<HHMMSS>_<id>_<seq>.md`.
2. **Stable frontmatter keys** listed above. New keys may be added; existing keys will not be removed in v1.x.
3. **Authoritative time window** is `start_time` / `end_time` in frontmatter, not filename.
4. **Sort order**: directory listing sort = chronological order, both within a day and across days.
5. **Companion files**: the transcript itself is a single self-contained `.md` file. Audio is not a sibling unless `--keep-audio`. When LLM cleanup is enabled (opt-in, off by default), a `<name>.asr.txt` snapshot of the uncorrected Markdown and a `<name>.statements.json` skip-hash sidecar may sit beside the transcript; they are derived and not part of the Git sync surface. The published `.md` may be the cleaned-up body, in which case its frontmatter names the provider (`postprocessed_by`) and the raw file (`raw_transcript`). See `docs/adr/0005-llm-distillation.md` and `docs/adr/0013-transcript-quality-language-dictionary-llm-cleanup.md`.

## What is NOT a contract

- The exact paragraphing inside the body (depends on the model).
- The wording of the H1 heading.
- The presence of optional inline timestamps (future flag).
- The schema of the sidecar log files in `~/huske/logs/`.
