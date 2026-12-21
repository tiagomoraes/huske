# Huske.app — the native macOS app

Huske.app is huske's UI. The engine itself is headless: the app supervises the
`huske` command-line engine and renders its control plane in a real window —
it never re-implements recording or transcription logic (see
`docs/adr/0006-native-macos-app.md` and
`docs/adr/0007-app-first-retire-the-tui.md`).

## What it does

The main window has three places in its sidebar (**Now**, **Transcripts**,
**iPhone**, ⌘1–3). Everything that is a setting lives in the Settings window
(⌘, or **Settings** at the foot of the sidebar), in six tabs: **General**,
**Recording**, **Transcription**, **Sync**, **Calendar**, and **Engine**.

- **Record control** — the window's toolbar carries it on every page: a red
  **Record** button when idle; while recording, the Huske mark moving with
  the levels, the elapsed time, pause, and a two-step stop (click once to
  arm, again to stop). Clicking the time opens Now.
- **Now** — the live session as one quiet page: the meeting's name and who
  is in it, the elapsed time, the live level drawn as a single line, and the
  last few lines transcribed (in New York, with who said them and "Transcribed
  up to 25:02"). Switch the microphone from the menu beside the title without
  restarting. The **ⓘ** button opens the session details: per-source levels,
  the current piece and transcription queue, memory, the activity log, and the
  mid-session switches for periodic screenshots and transcript cleanup.
  Engine warnings show as notices with the fix beside them.
- **Attach** — if a session is already recording (started by `huske run` in a
  terminal or by the login LaunchAgent), the app finds its control socket and
  becomes a remote control for it.
- **Transcripts** — your conversations, grouped by day: the chunks of one
  recording (same session, meeting and source) read as one document, with its
  title, length and first words in the list. The document is set in New York
  with who spoke and when (counted from the start of the conversation).
  Search, **Copy Text** and the **⋯** menu live in the window toolbar; a
  raw-Markdown view, Show in Finder, and open-in-editor are in the **⋯** menu
  and each row's context menu. A cleaned-up transcript says which model
  cleaned it ("Cleaned up with Apple Intelligence"), marks each word cleanup
  changed with a dotted underline (hover it to see what was heard), and has
  an **Original / Cleaned** switch in the toolbar that shows the untouched
  transcript from the sibling `.asr.txt`.
- **Sync** (Settings → Sync) — configures a private Git repository, branch, and automatic
  transcript publishing without requiring a terminal. **Connect GitHub** signs
  in with the Huske Sync GitHub App (a code entered on GitHub, no SSH), lists
  the private repositories shared with it, and publishes to the one chosen;
  "Use an SSH key instead" keeps the manual repository URL. “Sync now” invokes the
  same `huske sync` path used by the recording engine. A background sync
  problem stays visible in the tab (and as a session warning) until a clean
  run clears it. The tab explains how AI tools read the repository through
  their own GitHub integration and links to the separate `huske-mcp` VPS
  deployment guide; the app never starts an MCP server itself.
- **iPhone** — pairs an iPhone with a QR code, receives its recordings and
  follows each one to its transcript (`docs/adr/0011-iphone-recorder-and-mac-sync.md`).
  The pane answers "why isn't it syncing": whether your iPhone can reach this
  Mac right now (and what to do when it can't, e.g. turn on Local Network
  access), when each paired iPhone was last in contact, and what looks like
  an earlier pairing left behind by an iPhone that paired again. A recording
  that couldn't be transcribed says why in a sentence, with **Try Again**.
  The **⋯** menu on the reachability row has **Copy Details**, which copies
  that state with the recent log, and **Show Log**, which reveals
  `~/Library/Application Support/Huske/PhoneSync/sync.log` — a small rotating
  log (under 400 KB) of states, recording IDs, sizes and errors, never titles,
  audio or transcript text. An iPhone can only reach the Mac while Huske runs,
  so once one is paired the app offers to open at login (it never turns that on
  by itself), and it keeps the Mac from idle-sleeping only while a recording is
  arriving, being handed to the transcriber, or being transcribed by the app's
  own `huske inbox process` pass.
- **Engine** (Settings → Engine) — which `huske` engine the app drives (see
  [Which engine the app drives](#which-engine-the-app-drives)), and **Check
  setup**, which runs `huske doctor --json` and renders every check with its
  fix-it hint, plus the input-device inventory.
- **Recording** and **Transcription** (Settings) — edit
  `~/.config/huske/config.toml` through `huske config set`, so every change is
  validated by the engine itself. Explicitly-set keys are marked with a dot.
  Recording covers audio, calls, chunking, storage and extras; Transcription
  serves transcript quality (see [Transcript quality](#transcript-quality)):
  **Language**, **Dictionary**, and **Transcript cleanup**.
- **Menu bar extra** — a small glass window: while recording, the meeting's
  title, the elapsed time, the last line transcribed, Pause and Stop,
  and the screenshot and cleanup switches; when idle, **Record**. The main
  window can be closed while recording continues. With a calendar connected it
  also shows the meeting happening now (or next) and the rest of today, each
  with **Join and Record**, **Join** and **Record**.
- **Calendar** (Settings → Calendar, ADR 0016) — reads the calendars already on
  this Mac through EventKit: iCloud, Google, Exchange, anything in System
  Settings → Internet Accounts. There is no sign-in of Huske's own. Choose
  which calendars count and whether only meetings with a call link do. A
  calendar shared only as an ICS link works too: subscribe to it in Calendar
  (File → New Calendar Subscription, location **On My Mac**, auto-refresh
  every 5 minutes) and it shows up like any other.
  - **Reminders** are notifications at the start of a meeting (the default)
    or 1–10 minutes before it. A meeting Huske finds just after it started,
    because the Mac woke or Huske launched, gets its reminder at once. When
    Huske isn't recording, a reminder for a call offers **Join and record**,
    **Record only** and **Join only**. macOS gathers them in the
    notification's **Options** menu, shown on hover, with Join and record
    first. When Huske is already recording, it offers just **Join**. Without
    a call link it offers **Record**, or nothing while recording. Only an
    action that says record starts a recording. Clicking the notification
    itself joins the call, or opens Huske when there is no link. If Huske's
    notifications are banners, which leave the screen after a few seconds,
    Settings suggests the **Persistent** alert style.
  - **Menu bar countdown** ("in 4m · Weekly sync"), off by default.
  - **Meetings in transcripts.** The app writes a small snapshot of meetings
    (titles and attendee names, never e-mail addresses or call links) to
    `~/huske/calendar/events.json` (mode 0600). The engine names the overlapping
    meeting in each transcript's frontmatter (`meeting_title`, and with
    "Name and attendees", `meeting_attendees`). The transcript list and header
    show it. Disconnecting deletes the snapshot.
- **Recovery** — streams `huske recover` output for orphaned chunks after a
  crash.

Quitting the app while it owns a recording performs the same graceful stop as
Ctrl+C in the terminal: the current chunk is finalized and pending
transcriptions drain before the process exits.

## Transcript quality

All of these live in Settings → Transcription and write ordinary config keys; the app
adds no logic of its own (ADR 0006, ADR 0013, ADR 0014).

- **Model** — the Transcription card shows the model in use, what it's good
  at, and one line of facts (does it lock the language, how many languages,
  size, downloaded or not). "Change…" opens the list from `huske models
  --json`: each model with its summary, facts and measured speed; models that
  don't cover your language are dimmed and say so. Download with progress
  (and cancel), "Try on this Mac" (`huske models try`: speed and a sample
  transcript), or "Use". A full-precision Whisper model also offers a
  compact version: "Use the 4-bit build" when the catalog has one, else
  "Make a 4-bit copy" (`huske models convert --bits 4`), which then becomes
  the model in use. "Another model" takes any Hugging Face repo, link
  (`https://huggingface.co/owner/name`) or folder — new Parakeet and Whisper
  models work without an app update; the engine checks the repo's format
  before accepting it, and for a Whisper fine-tune in the `transformers`
  layout (most language fine-tunes) it offers "Convert and use" (`huske
  models convert`). The choice applies from the next recording. See
  [transcription-models.md](transcription-models.md).
- **Language** — pick the spoken language. The line under it says what the
  engine will do with it: Whisper transcribes in that language only; Parakeet
  can't be told the language, so Huske uses it to catch stretches that slip
  into English, and the app suggests Whisper large-v3-turbo when the language
  must be locked.
- **Dictionary** — "Words" (reorderable pills, most important first →
  `vocabulary`) and "Corrections" (heard as → write as →
  `vocabulary_replacements`). Corrections apply to every transcript. With
  Parakeet, a switch lets it listen for the words while transcribing
  (`parakeet_word_boost`; slower).
- **Calls** (engines with `call_names`): "Name who's talking" in Google Meet,
  Microsoft Teams and Discord calls (ADR 0015), the Accessibility permission
  it needs, and "Your names", how call apps show you. While names are on and
  macOS hasn't allowed them, the app opens a short guide once: it puts Huske in
  the Accessibility list, opens that pane, and ticks off each step as the
  switch flips. The warning a call raises without it, and the Calls card, both
  have an "Allow…" button back into the guide. The engine runs the bundled
  `Huske.app/Contents/Helpers/huske-callwatch`, announced as
  `HUSKE_CALLWATCH_HELPER`; macOS asks Huske for Accessibility because the app
  started the engine.
- **Transcript cleanup** — turn it on, then pick where it runs: Apple
  Intelligence, the built-in model, Ollama, an OpenAI-compatible server (LM
  Studio and others), or OpenAI / Anthropic / OpenRouter. The status line comes
  from `huske llm status --json` and explains in plain words what's missing
  (Apple Intelligence turned off, no API key, a server not answering…).
  - **API keys** go straight to your Keychain through `huske llm key set`
    (piped on stdin); the app never stores or shows them again.
  - **Cloud providers** show what will be sent and to which host; nothing
    leaves your Mac until you press "Allow sending to …"
    (`huske llm allow-cloud`). "Stop sending" revokes it.
  - **Try it** cleans up two made-up lines with the chosen model
    (`huske llm test`) — nothing from your transcripts.

Apple Intelligence runs through a helper inside the app bundle
(`Huske.app/Contents/Helpers/huske-apple-llm`); the app tells the engine where
it is (`HUSKE_APPLE_LLM_HELPER`). The engine also finds it in `/Applications`
when it runs on its own (e.g. from the login LaunchAgent). Engines without
`huske llm` keep the older cleanup card and a note to update.

## Requirements

- macOS 14+ (Apple Silicon, same as the engine).
- The `huske` CLI installed — `uv tool install huske` or
  `brew install tiagomoraes/huske/huske`. The app auto-detects it and picks the
  newest one it finds; see [Which engine the app drives](#which-engine-the-app-drives).

## Which engine the app drives

A Mac accumulates `huske` installs — a `uv tool`, a Homebrew keg, a checkout's
virtualenv — and they upgrade on different days. The app drives exactly one:

- **Auto-detect (default)** — the *newest* engine among `~/.local/bin`,
  `/opt/homebrew/bin`, `/usr/local/bin`, and `PATH`. Newest by parsed version,
  never by string: `0.9.0` does not sort above `0.11.0`.
- **Pinned** — Settings (⌘,) → **Engine** → **Choose…**, or **Use** beside
  any engine the app found. A pin is never second-guessed; **Auto-detect**
  drops it.

Settings lists every engine found, with its version and origin and which one is
in use — so "why is Huske running a version I already upgraded past?" has an
answer on screen instead of in a terminal.

### When the engine is not usable

Three situations, told apart because they need different fixes:

| Screen | What it means | What ends it |
| --- | --- | --- |
| *Welcome to huske* | no `huske` anywhere on this Mac | install with uv or Homebrew — one click when either is already present |
| *Huske can't run this engine* | the selected binary will not execute. Usually a checkout whose virtualenv was rebuilt: the console script survives, its `#!` interpreter does not | switch to another installed engine, drop the pin, or rebuild the checkout |
| *Your huske engine needs an update* | it runs, and predates `--control-socket` | upgrade with the package manager that owns *that* engine |

The upgrade button appears only when a package manager actually owns the engine
in use. It used to appear regardless, so `uv tool upgrade huske` was offered for
engines uv had never seen — the command exits 0 having upgraded a *different*
install, and the screen the user was staring at never changed. An engine that
cannot execute now says so, names the missing interpreter, and offers the
working engines sitting next to it.

## Updates

- **The app** — *Huske → Check for Updates…*, plus a once-a-day background
  check that puts a quiet `Update vX.Y.Z` chip under the nav rail, linking to
  the release. It asks GitHub for one release's version number and sends
  nothing else. Switch it off in Settings → *Updates*, or set
  `HUSKE_NO_UPDATE_CHECK=1` to silence the app and the engine's PyPI banner
  together.
- **The engine** — upgraded by whichever manager installed it
  (`uv tool upgrade huske`, `brew upgrade huske`). The app runs that command
  for you when it owns the engine in use.

App and engine version independently, and that is fine: the app feature-probes
whatever engine it finds, so a newer app with an older engine degrades to a
clear message instead of a broken session.

## Building

```bash
cd macos
swift test                # HuskeKit unit tests
./scripts/build-app.sh    # → macos/dist/Huske.app (signed; ad-hoc without a cert)
open dist/Huske.app
```

The bundle version is stamped from `pyproject.toml` — the repo's single
source of truth. The app icon is generated from the brand mark at build time
and cached under `macos/.cache/`. The script also builds `huske-apple-llm`
and `huske-callwatch` into `Contents/Helpers` and signs them before the app
(hardened runtime, no entitlements). It needs an SDK with FoundationModels (Xcode 26+); with an
older SDK the helper still builds, reports `not_built`, and the script warns —
or fails, with `HUSKE_REQUIRE_APPLE_LLM=1`, which releases set. The release
job builds on the `macos-26` runner with the newest stable Xcode ≥ 26
(`macos/scripts/select-xcode.sh`), and a CI job does the same on every PR.

The script signs with a `Developer ID Application` identity when one is in the
keychain and ad-hoc otherwise, so a contributor without a certificate still
gets a working build. Both paths apply the hardened runtime and
`macos/Huske.entitlements` — the microphone entitlement is only load-bearing
under the hardened runtime, and without it TCC denies the engine's mic access
*without prompting*. Releases are notarized on top of that
(`macos/scripts/notarize-app.sh`); see
[ADR 0010](adr/0010-developer-id-signing-and-notarization.md) and
[releasing.md](releasing.md).

Development conveniences:

```bash
swift build && HUSKE_APP_DEMO=1 .build/debug/Huske   # scripted fake session, no engine
.build/debug/Huske --render-screens /tmp/screens     # offscreen PNGs of key screens
.build/debug/Huske --render-screens /tmp/screens --live --only config
                                                     # real windows: AppKit controls as shipped
HUSKE_INTEROP_PYTHON=../.venv/bin/python swift test --filter PythonInterop
```

The last command runs the cross-language contract test: the Swift client
against the real Python `ControlServer`.

## Permissions

When the app starts a session, macOS attributes the microphone and
screen/audio-capture permission prompts to **Huske.app** (the engine runs as
its child). Approve both in System Settings → Privacy & Security the first
time. Sessions started from a terminal keep their existing terminal-level
grants.

The calendar is asked for only when you press **Connect Calendar** (full
access, Privacy & Security → Calendars), and notifications only when meeting
reminders are first turned on. A `swift run` development build has no app
bundle, so it can use neither: the Calendar settings say so.

## How it talks to the engine

```
Huske.app ──spawns──▶ huske run --no-ui --control-socket ~/…/huske/app-xxxx.sock
                      (--no-ui is a compat no-op on current engines — ADR 0007)
     ▲                        │
     └── JSON lines ◀─────────┘   state snapshots at ~8 Hz, commands upstream
```

The protocol is the same one the bundled menu bar helper uses
(`huske/ipc/protocol.py`), extended with richer state in v2. Attach mode
scans `~/Library/Application Support/huske/control-*.sock` for engine-owned
sessions. Transcripts, config, doctor, devices, and recovery go through the
documented `.md` contract and the `huske config show/set/unset`,
`huske doctor --json`, `huske devices --json`, `huske models … --json`,
`huske llm … --json`, `huske languages --json`, and `huske recover` commands.
