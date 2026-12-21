# huske — design system ("Água parada" / Still water)

Source of truth for Huske across **macOS** (`macos/Sources/Huske/Theme.swift`,
`Glass.swift`, `Components.swift`), **iOS & Live Activity** (`ios/Shared/Brand.swift`,
`ios/Huske/UI/Glass.swift`, `Components.swift`), and the **website** (`website/`,
migrating from the legacy warm-paper/IBM Plex tokens to this system).

Huske is a calm, local-first recording instrument — not a crowded dashboard.
Its visual philosophy draws from Dieter Rams / Braun tactile minimalism and
modern Apple editorial craft (`anarlog.so`, `craft.do`, Things): cool neutral
surfaces, quiet hierarchy carried by typography, Liquid Glass reserved strictly
for floating controls, and **one signal red that means "recording" and nothing
else**.

---

## Core principles

1. **Still water — content is the interface.** Transcripts and recordings sit
   directly on the canvas separated by delicate hairlines. Soft borderless
   wells (`well`) group related controls or settings without heavy bordered card
   stacks.
2. **Colour only when it means something.** ~95% neutral canvas and ink.
   `signal` red appears strictly for active recording (the REC shutter, live
   dot, armed Stop pill, and the live trace tip), and always as a flat, solid
   fill: never a glow, a gradient sheen or a coloured shadow. Never use amber,
   decorative accent fills, or green "done" chips — done is the calm default
   state.
3. **Liquid Glass belongs to floating chrome, never content.** Toolbar clusters,
   floating macOS popovers, the iPhone header Mac pill, and the active
   recording deck use native Liquid Glass on macOS 26 /
   iOS 26 (falling back to Apple materials with a top-lit hairline on earlier
   OS versions). Reading surfaces and lists stay flat and opaque.
4. **Native Apple typography carries the hierarchy.** Zero bundled third-party
   web fonts in the native apps. What people said is set in serif (New York)
   with tabular timecodes in the margin; interface chrome uses SF Pro; paths
   and commands use SF Mono.
5. **State is a glyph and plain words, never a capsule badge.** A 11–12 pt
   `StateRing` fills proportionally as a recording moves through the pipeline
   (`waiting` → `held` → `progress` arc → disappears once transcribed, letting
   the serif excerpt speak for itself). Copy always speaks in the user's terms
   ("On your Mac", "Waiting for your Mac", "piece"), never raw engine internals
   or CLI errors (`afconvert`, `OSStatus`, `TLS-PSK`, `Bonjour`).
6. **Hardware continuity.** The recorder feels physical: a circular REC shutter
   that morphs in place into a rounded red Stop square, a large light tabular
   elapsed clock, and the signature "Still water" single-line live trace whose
   newest sound ripples at a red tip on the right and settles flat into the
   past.

---

## Color tokens

Dual-surface light/dark pairs. On iOS, `Brand.dynamic` also responds to
**Increase Contrast** (`accessibilityContrast == .high`).

| Role | Light | Dark | Usage |
|---|---|---|---|
| `canvas` | `#FCFCFD` | `#111316` | Window and screen ground (including transparent titlebar chrome on macOS) |
| `well` | `#F2F3F5` | `#1A1D21` | Borderless grouped wells (player well, settings groups, inspector sections) |
| `raised` | `#FFFFFF` | `#24272C` | Lifted surfaces, secondary light pills, popovers |
| `field` / `sunken` | `#FFFFFF` / `#E6E8EB` | `#111316` / `#0B0D10` | Text inputs, console wells, sunken tracks |
| `scrubberTrack` (iOS) | `#D2D6DE` | `#343944` | Legible audio scrubber groove inside `well` |
| `hairline` | `#E6E8EB` | `#2A2E34` | The single 1 px / 0.5 pt divider across lists, tables, and control edges |
| `selection` | `#1C1E22` @ 7.5% | `#F2F3F5` @ 8.5–9% | Neutral hover and selected row wash |
| `ink` | `#1C1E22` | `#F2F3F5` | Primary text and primary button fill |
| `ink2` | `#555962` (iOS) / `#5C6068` (macOS) | `#A6ABB4` (iOS) / `#A3A8B0` (macOS) | Secondary text: metadata, durations, excerpts, explanations (≥ 4.5:1 WCAG AA) |
| `ink3` | `#70757F` (iOS) / `#8E929A` (macOS) | `#838993` (iOS) / `#6E737B` (macOS) | Tertiary marks: margin timecodes, chevrons, non-essential hints |
| `signal` | `#E0452B` | `#FF5B40` | **Recording only** (REC disc, live dot, armed Stop pill, trace tip) |
| `onSignal` | `#FFFFFF` | `#FFFFFF` | Text/glyphs on `signal` |
| `accent` (macOS) | `#B4472F` | `#D4644D` | Muted brick: switches, selected Settings tab, the selected sidebar row's symbol, focus rings, links. Darker and quieter than `signal`, never used for recording |
| `ok` | `#2B7A52` | `#5BC48F` | Connected / synced indicator, copied confirmation |
| `warn` | `#96600F` | `#E3A64F` | Attention notices, call interruption pause |
| `err` | `#C8283E` | `#FF6F7D` | Crimson — distinct from `signal` red so errors never read as recording |
| `info` | = `ink2` | = `ink2` | Informational notices: neutral, since information is neither a problem nor an action |

On macOS, the app declares its own accent colour (`AccentColor` in
`macos/Assets/Assets.xcassets`, compiled by `build-app.sh` and named by
`NSAccentColorName`), so switches, the selected Settings tab and focus rings take the muted brick
`accent`, not the system blue. The sidebar never shows the system's filled
selection: its selected row is a neutral `sidebarSelection` pill drawn by the
row itself, with only the symbol in `accent`, the same whether or not the
window has focus. Code reads it
as `Color.accentColor`, never a literal. macOS applies it while the person's
accent is Multicolor (the default); a colour they chose in System Settings
wins. It is a light touch for controls only: `signal` stays the one bright red,
and only recording uses it. On iOS, app tint is monochrome `Brand.ink`
and Live Activity / Dynamic Island always renders on obsidian (`#111316`, 88%
opacity on Lock Screen).

---

## Typography

Native apps use Apple system faces exclusively (no bundled fonts). On the web,
mirror this pairing cleanly with system SF / crisp grotesque UI, an editorial
serif for transcripts, and tabular numerals for time.

| Role | Face | Usage |
|---|---|---|
| **UI (`ui`)** | SF Pro (`design: .default`) | Headings, navigation, buttons, labels, metadata |
| **Reading (`reading`)** | New York (`design: .serif`) | What people said — transcripts, live lines, list excerpts |
| **Figures (`figures`)** | SF Pro `.monospacedDigit()` | Live elapsed clocks (light weight, tight tracking), durations, timecodes |
| **Code (`code`)** | SF Mono (`design: .monospaced`) | File paths, CLI commands, and diagnostic details only |

### Accessibility & Dynamic Type

- iOS uses Dynamic Type–scaling text styles (`.ui(_:_:)`, `.reading(_:_:)`,
  `.figures(_:_:)`) plus `@ScaledMetric` for hero clocks, step badges, and
  transcript margins. At `isAccessibilitySize` (AX1–AX5), headers, metadata rows,
  transcript headers, and timecodes stack vertically so nothing clips or collides.
- All interactive iOS hit targets meet the 44 pt HIG minimum.

---

## Mark & App Icon

`LogoMark` lives on a **48-unit continuous pill grid** (radius `2.75 u`):

- Vertical recording spine: `(5.25, 1.5, 5.5, 44.5)` in `signal` red (or `ink3`
  in `QuietMark` empty states).
- Three receding transcript lines: `(15.75, 19.5, 27, 5.5)`,
  `(15.75, 30.0, 19, 5.5)`, `(15.75, 40.5, 11, 5.5)` in `ink` (or `#F2F3F5` on
  the obsidian `#1C1E22` app icon tile).

Generated identically for macOS (`macos/scripts/generate-icon.swift`) and iOS
(`ios/scripts/generate-icon.swift`).

---

## Geometry & elevation

- **Concentric radii:** inner radius = outer radius − inset.
  - macOS: `4 / 6 / 8 / 14 pt`, full `Capsule` for buttons and toolbar chrome.
  - iOS: `8 / 16 / 20 / 28 pt`, `38 pt` continuous corners on the floating active
    recording deck (concentric with iPhone display corners at 12 pt inset),
    full `Capsule` for buttons and status pills.
- **No bordered card grids:** use `WellGroup` (borderless `well` fill) on iOS
  and native grouped `Form` / hairline-separated rows on macOS.
- **Seamless window chrome (macOS):** transparent titlebar with
  `titlebarSeparatorStyle = .none` and window background matched to
  `Theme.canvasNSColor` so there is never a two-tone grey band under the
  toolbar.

---

## Authorial button family

Both macOS (`Theme.swift`) and iOS (`Components.swift`) share one sculptural
`Capsule` button vocabulary:

- **`PrimaryButtonStyle`**: high-contrast `ink` capsule (`#1C1E22` light /
  `#F2F3F5` dark) with `canvas` label, top-lit specular hairline, and soft lift.
  One primary action per screen.
- **`SecondaryButtonStyle`**: calm frosted capsule (`well` / `raised` in light,
  8% white top-lit glass fill in dark) with a 0.5 pt hairline rim.
- **`StopButtonStyle` / `SubtleSignalButtonStyle` (macOS)**: signal-red
  specular capsule for primary Record / armed Stop, and ruby-tinted frosted
  capsule for Stop beside Pause in the menu bar popover.
- **`CompactPillButtonStyle` (iOS)**: Dynamic-Type–scaling inline capsule with
  44 pt touch target for document actions (`Copy`, `Try Again`).
- **`CircleIconButtonStyle` (iOS)**: tactile circular hardware controls for
  recorder and audio playback transport (`52 pt` secondary, `58 pt` primary
  play/pause, `76 pt` REC/Stop shutter).
- **Sizes & casing:**
  - macOS button heights: `small 26 pt` / `regular 30 pt` / `large 34 pt`,
    Title Case labels (Apple rules), text-only on labelled buttons (icons only
    on icon-only buttons, which always carry a tooltip).
  - iOS primary/secondary capsules: `minHeight: 50 pt`.

---

## Motion

Ease-out quint `cubic-bezier(0.22, 1, 0.36, 1)` across both platforms:

- `easeFast`: `160 ms` (hover, press, instant state toggles)
- `ease`: `240 ms` (view state transitions)
- `settle`: `420 ms` (arriving transcript lines, panes)
- `morph`: `.smooth(duration: 0.42)` (shutter ↔ active deck, idle disc ↔
  live toolbar transport)

**Reduce Motion:** every animation routes through `.motion(_:value:)` /
`withMotion(...)`, replacing movement with a 120 ms crossfade. Pulsing dots
become static (zero background animation loop when idle or under Reduce Motion),
and the live trace flattens cleanly while levels still read out numerically.

---

## Platform specifics

### macOS (`macos/`)

- **Navigation:** three sidebar destinations (`Now`, `Transcripts`, `iPhone`,
  ⌘1–3) plus `Settings…` (⌘,) pinned at the bottom.
- **Toolbar transport:** single red Record disc when idle; morphs into a Liquid
  Glass capsule with live `LogoMark`, tabular timer, Pause, and two-step armed
  Stop with symmetric concentric padding. Clicking the timer jumps to Now only
  when viewing another pane.
- **Now:** calm canvas with meeting header, large tabular clock, flowing
  "Still water" live trace, live serif lines, and a collapsible native
  inspector (`ⓘ`) for dB meters, queue, memory, activity sentences, and
  screenshots/cleanup toggles.
- **Transcripts:** conversation list on canvas + New York serif document with
  dotted underlines on cleanup edits (hover reveals original wording);
  Original/Cleaned, Copy, `⋯`, and Search live in the trailing toolbar.
- **Menu bar popover:** 304 pt Liquid Glass window. Idle, it leads with one
  record control: the iPhone's shutter (hairline ring around a flat `signal`
  disc, no gloss, glow or inner dot) nested concentric at the leading end of a
  borderless capsule well (34 pt shutter + 8 pt inset = 25 pt capsule radius),
  "Start Recording" with a plain `⌘R`, and the microphone it will use. Pressed
  and while the engine starts, the disc closes into Stop's rounded square and
  the ring turns; with no usable engine the disc is unlit and the line says
  why. Meetings offer only Join and Join and Record (the shutter is Record).
  Recording, it shows the live clock + serif excerpt + twin Pause/Stop
  capsules; full-width Control Center–style footer rows close both.
- **Settings:** six native grouped `Form` tabs (General, Recording,
  Transcription, Sync, Calendar, Engine).

### iOS (`ios/` & `ios/HuskeLiveActivity/`)

- **Home & Library:** `Huske` mark + floating Liquid Glass Mac status pill at
  top; hairline-separated day sections with New York serif excerpts and
  proportional `StateRing` states; leading swipe / context menu / VoiceOver
  `Try Again` on failed items.
- **Floating hardware recorder:** the Mac's shutter at 76 pt, a 4 pt hairline
  ring around a flat, solid 56 pt `signal` disc (no gloss, glow or glass) that
  tucks in under the finger and closes in place into a 30 pt rounded Stop
  square, over a clean bottom scrim; morphs into a concentric 38 pt
  tinted Liquid Glass deck with editable title, scaled light tabular clock,
  100-sample flowing "Still water" trace, status line, and centered Stop +
  Pause controls.
- **Recording Detail:** scroll-revealed navigation title, borderless
  `PlayerWell` with live-updating 44 pt scrubber + 24 pt ±15 s skip icons +
  haptics, `Copy` pill with in-place confirmation, New York serif transcript
  with scaling margin timecodes, and details footer.
- **Mac & Pairing:** borderless well groups, tap-to-focus device/Mac naming,
  dark-enforced VisionKit QR scanner with Apple Code Scanner dim cutout, and
  plain local-network privacy copy.
- **Live Activity & Dynamic Island:** obsidian palette, tabular clock handling
  both `MM:SS` and `H:MM:SS` on save, camera-safe concise expanded leading
  state, Always-On Display luminance dimming, and `huske://recording/<id>` deep
  linking back to the live recorder.
