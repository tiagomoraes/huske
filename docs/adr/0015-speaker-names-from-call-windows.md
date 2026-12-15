---
status: accepted
date: 2026-12-11
---

# Speaker names from call windows

## Context

A Huske transcript knows two speakers: `mic` (the person recording) and
`system` (everything the Mac plays). In a call of five, every remote voice is
`system`, and a reader can't tell who promised what.

Two ways to name voices were weighed:

1. **Voice clustering (diarization)**: embed each stretch of speech and group
   similar voices. It works anywhere, in-room recordings too, but it only finds
   "speaker 1, speaker 2". Names need enrollment or a guess, and it costs a
   second model in memory.
2. **The call app's own marks**: a call app already shows everyone's name and
   marks who is talking (Meet's ring, Teams' purple frame, Discord's green
   name). macOS Accessibility can read that window. It names people exactly,
   costs no model, and needs no audio. It only works while a call app is on
   screen, and the marks are build details the apps change without notice.

Yogurt (https://github.com/frigadehq/yogurt, MIT) ships the second approach for
Zoom, Teams, Meet and Webex, and its authors measured each app on real calls.
Their readers, attribution rules and test trees are the base of this work.

## Decision

Name `system` lines from the call window. Start with **Google Meet** (in a
Chromium browser), **Microsoft Teams** and **Discord**. Zoom and in-room voice
clustering may follow; neither is part of this decision.

### Shape

- **`huske-callwatch`** (Swift, `macos/Sources/HuskeCallWatch`, readers in
  `macos/Sources/HuskeCallNames`) ships in `Huske.app/Contents/Helpers`, next
  to `huske-apple-llm`. It is a sensor for the engine, the same pattern as ADR
  0013. It is not app logic, so ADR 0006 holds: the app supervises and
  configures, the engine decides.
- The engine starts it with `huske-callwatch watch` while it records system
  audio (`huske/callnames/watcher.py`), and stops it on pause and stop by
  closing its stdin.
- The helper asks Core Audio which processes run input (macOS 14.2+ process
  objects, one client for the whole watch). Only while a known call app holds
  the mic does it read that app's call window: about every 400 ms, bounded to
  4,000 elements and 2 s per reading. It prints one JSON line per reading:
  who is in the call, who is marked as talking, and which one is "me".
- **Parsing happens in Swift.** A Teams window is thousands of elements;
  shipping raw trees to Python would cost the engine's GIL and the audio
  drainer's time. The engine receives a few names per reading.
- **Attribution happens in the transcription worker**
  (`huske/callnames/attribution.py`, a port of Yogurt's rules). The engine
  hands each chunk's readings to its job, already put on the chunk's own clock
  with a per-app lag taken off. Pure functions, unit-tested without macOS.

### When a line gets a name

Never a guess. A `system` line is named when one of these holds:

- the app marked one other person as talking for more than half of it (a
  reading holds for 2 s at most);
- the call has exactly one other person, and the person recording is known.

Several people marked at once, only the person recording marked, the app not
read, or a stage showing fewer people than a minute ago: the line stays
`system`. A mark that sits on one tile for minutes while others come and go is
a pinned tile, not talk, and is dropped. Echo lines and `mic` lines are never
named.

### What is written

- Body: `[09:30:08 · system · Ana Ruiz]`. A change of name starts a new run.
  Names lose the characters that delimit a line head (`[`, `]`, `·`, `|`).
- Frontmatter (additive): `call_app`, `speakers` (names given to lines),
  `participants` (everyone else shown during the chunk).
- Readers that know only `mic`/`system` read the part before the second ` · `.
  The engine's search, export and distill round-trip, the VPS service and the
  app all parse the name.

### Privacy

- Readings stay in memory (the last 20 minutes) and are never written to disk.
  The engine log gets counts only (`call_names_chunk app=meet lines=12
  named=9`), because logs end up in issues.
- Nothing in the call app is clicked or changed. The helper asks Chromium and
  Electron to build their page tree (`AXManualAccessibility`,
  `AXEnhancedUserInterface`), as screen readers do. It turns the second one back
  off when the call ends or the watch stops, because it can slow window
  animations.
- The person's own names (`my_names`, plus the Mac account's full name) are
  never given to the other side.

### Permission

macOS asks for Accessibility on behalf of the app that started the process. The
engine started by Huske.app runs the helper, so the permission is Huske.app's,
and the app can check it and ask for it itself. While names are on and the
permission is missing, the app opens a guide once (never again on its own):
asking puts Huske in the Accessibility list with its switch off, the app opens
that pane, and it polls `AXIsProcessTrusted()` until the switch flips, since
macOS has no callback for it. "Allow…" in the call warning and in
Configuration → Calls asks right away and reopens the guide. `huske run` from a
terminal uses the terminal's permission.

The app macOS asks is the *responsible* process, and the list in System
Settings shows apps by name, so "allow Huske" can mislead. Huske can already
be on there for one copy while another copy started the engine: a development
build, or one signed differently. Then the switch for "Huske" stays on and
names still fail. So with `not-trusted` the helper reports that app as
`responsible` (name, path, bundle ID), using the kernel's
`responsibility_get_pid_responsible_for_pid`. That call is private, so it is
looked up at run time, and without it the message stays generic. The engine's
warning, and `huske doctor`, name the app: the installed Huske, another copy
of Huske at a given path, or Terminal. Once Huske.app itself is allowed, its
banner shows those words instead of "Allow…".

The helper reports `not-trusted` only while a call app holds the mic. Someone
who never allows it sees the warning during calls, not all day.

## Consequences

- **The marks are build details.** Meet's talking class (`v5h6Xc`), Teams'
  (`vdi-frame-occlusion`) and Discord's CSS-module families (`voiceUser`,
  `usernameSpeaking`, `speaking`) can change in any release. Every rule fails
  towards reading nothing, so a changed app gives plain `system` lines, never
  wrong names. Fixing one is a reader change plus a test tree.
- **What each app needs:**
  - **Meet** is read only while its tab is the front tab of a browser window.
    Chrome builds the tree for that tab alone, so a call in a background tab
    gives plain lines.
  - **Teams** is read from its call window, found by the hang-up button.
  - **Discord** is read from the voice channel list in the sidebar. Only the
    channel the person is connected to carries talking marks. DM calls draw
    their people in the page and are not read yet.
- **Per-app lag** (`APP_LAG_MS`: about 650 ms for Meet and Teams, 450 ms for
  Discord) estimates how late an app marks someone. It should be tuned against
  real calls.
- Huske.app gains a second nested helper to sign and notarize
  (`cloud.tiagomoraes.huske.callwatch`).
- `call_names` defaults to on. Without Huske.app's helper (a CLI-only
  install), off macOS, or without the permission, transcripts are written
  exactly as before.
