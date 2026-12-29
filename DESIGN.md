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
   directly on the canvas separated by delicate hairlines. Settings live in the
   system's grouped `Form`s; a soft borderless `well` groups the few remaining
   control clusters (the inspector, the player). Never bordered card stacks.
2. **Colour only when it means something.** ~95% neutral canvas and ink.
   `signal` red appears strictly for active recording (the REC shutter, live
   dot, armed Stop pill, and the live trace tip), and always as a flat, solid
   fill: never a glow, a gradient sheen or a coloured shadow. Never use amber,
   decorative accent fills, or green "done" chips — done is the calm default
   state.
3. **Liquid Glass belongs to the control layer, never content.** The system
   draws its own chrome (sidebar, toolbar, sheets, menus, popovers, the iPhone
   navigation and bottom bars), and Huske paints nothing behind it. Custom
   glass appears only where a control floats over content: the macOS Record
   button that morphs into the transport (one glass), the command palette, and
   the iPhone recorder deck / mini transport. Never glass on glass (inside a
   glass popover, controls are fills), never glass on reading surfaces. Every
   macOS 26 / iOS 26 API sits behind `#if compiler(>=6.2)` + `#available`, with
   Apple materials as the fallback. Rationale and audit:
   `docs/design/liquid-glass-proposal.md`.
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
| `sidebarSelection` (macOS) | `#1C1E22` @ 8.5% | `#F2F3F5` @ 11% | The selected sidebar row's pill (hover: `selection` × 0.6) |
| `ink` | `#1C1E22` | `#F2F3F5` | Primary text and primary button fill |
| `ink2` | `#555962` (iOS) / `#5C6068` (macOS) | `#A6ABB4` (iOS) / `#A3A8B0` (macOS) | Secondary text: metadata, durations, excerpts, explanations (≥ 4.5:1 WCAG AA) |
| `ink3` | `#70757F` (iOS) / `#8E929A` (macOS) | `#838993` (iOS) / `#6E737B` (macOS) | Tertiary marks: margin timecodes, chevrons, non-essential hints |
| `signal` | `#E0452B` | `#FF5B40` | **Recording only** (REC disc, live dot, armed Stop pill, trace tip) |
| `onSignal` | `#FFFFFF` | `#FFFFFF` | Text/glyphs on `signal` |
| `accent` | `#B4472F` | `#D4644D` | Muted brick, both apps: switches, selected Settings tab, focus rings, links (“Show Original”, “Sync Now”). Darker and quieter than `signal`; never recording, never selection |
| `ok` | `#2B7A52` | `#5BC48F` | Connected / synced indicator, copied confirmation |
| `warn` | `#96600F` | `#E3A64F` | Attention notices, call interruption pause |
| `err` | `#C8283E` | `#FF6F7D` | Crimson — distinct from `signal` red so errors never read as recording |
| `info` | = `ink2` | = `ink2` | Informational notices: neutral, since information is neither a problem nor an action |

Both apps declare their own accent colour (`AccentColor` in
`macos/Assets/Assets.xcassets`, compiled by `build-app.sh` and named by
`NSAccentColorName`; the iOS asset catalog's global accent), so switches, the
selected Settings tab, focus rings and links take the muted brick `accent`, not
the system blue. Code reads it as `Color.accentColor`, never a literal. macOS
applies it while the person's accent is Multicolor (the default); a colour they
chose in System Settings wins. Both palettes carry Increase Contrast variants.
`signal` stays the one bright red, and only recording uses it. Live Activity /
Dynamic Island always renders on obsidian (`#111316`, 88% opacity on Lock
Screen).

**Selection is contrast, never colour or weight** (after Linear). At rest a
sidebar row's label and symbol are `ink2`; hovered or selected, both rise to
`ink`, and the neutral pill tells the two apart (`selection` × 0.6 for hover,
`sidebarSelection` for selected). Weight, symbol width and variant never
change, and nothing shows the system's accent-filled selection
(`List(selection:)` turns a focused row solid brick): the sidebar and the
Transcripts list draw their own wash, and the Transcripts rows keep their
type hierarchy under it. The red recording dot is the sidebar's only colour.
This departs on purpose from the HIG default of accent-tinted sidebar icons.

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

The app icon is one Icon Composer file for both apps, `design/icon/Huske.icon`:
the mark as two Liquid Glass pieces (spine and lines, same geometry) at 92% on
an obsidian tile (`#1C1E22`; dark tile `#111316` with a `#FF5B40` spine). The
system draws the specular edge, the neutral shadow and all six appearances;
translucency stays off (it greyed the lines) and the shadow is never coloured.
Tinted and clear: spine white, lines 62% white. `actool` from Xcode 26+
compiles it into `Assets.car` plus flat images for macOS 14–15 and iOS 18
(`build-app.sh` uses absolute paths: actool's helper resolves relative ones
against its own folder). `design/icon/export.sh` renders every appearance with
Apple's `ictool`. While recording, the Dock tile adds a red dot to the icon.

---

## Geometry & elevation

- **Concentric radii:** inner radius = outer radius − inset.
  - macOS: `4 / 6 / 8 / 14 pt`, full `Capsule` for buttons and toolbar chrome.
  - iOS: `8 / 16 / 20 / 28 pt`, `38 pt` continuous corners on the floating active
    recording deck (concentric with iPhone display corners at 12 pt inset),
    full `Capsule` for buttons and status pills.
- **No bordered card grids:** native grouped `Form`s on both platforms and
  hairline-separated rows; nothing boxed around settings.
- **The system draws the window (macOS):** no transparent-titlebar tricks or
  painted window backgrounds; `canvas` sits only under content. Lists take the
  hard scroll edge, documents the soft one (`scrollEdge(.hard / .soft)`).
- **Concentric inside glass:** shapes nested in a glass surface follow it
  (`Concentric.rect(minimum:)`, `ConcentricRectangle` on macOS 26).

---

## Buttons: the system's

The authorial capsule family (Primary / Secondary / Stop / SubtleSignal,
CompactPill, CircleIcon, `WellGroup`) is gone on both platforms. Buttons are
the system's styles at standard sizes with Title Case labels:

- **One shape: the capsule**, at every control size, as on the toolbar's glass.
  Set once at each window's root (`capsuleButtons()` on macOS,
  `.buttonBorderShape(.capsule)` on iOS); icon-only controls are circles.
  Never set another border shape on a text button.
- `.bordered` / `.borderedProminent` (on macOS through
  `systemButtonStyle(prominent:)`, which also draws a stand-in for offscreen
  renders); one prominent action per screen.
- `.glass` / `.glassProminent` only on controls floating over content. Record
  is the one tinted glass (`signal`), and it morphs into the plain transport.
- `.plain` for rows that draw their own wash; inside glass popovers, controls
  are fills, never more glass.
- Icon-only buttons always carry a tooltip and an accessibility label.
- The REC shutter is the one drawn control: a hairline ring around a flat
  `signal` disc, never glass (`ShutterFace` on iPhone, shared with the Live
  Activity; `PopoverRecordControl` in the Mac menu bar popover).

---

## Motion

Ease-out quint `cubic-bezier(0.22, 1, 0.36, 1)` across both platforms:

- `easeFast`: `160 ms` (hover, press, instant state toggles)
- `ease`: `240 ms` (view state transitions)
- `settle`: `420 ms` (arriving transcript lines, panes)
- `morph`: `.smooth(duration: 0.42)` (idle Record ↔ live toolbar transport)
- `fold`: `.smooth(duration: 0.45)` (iPhone deck ↔ mini transport)
- Clocks roll their digits (`.contentTransition(.numericText())`); they stay
  still under Reduce Motion.
- Hand-drawn washes and highlights fade when the window is inactive
  (`WindowActive`), as the system's own selection does; state (recording red)
  stays.

**Reduce Motion:** every animation routes through `.motion(_:value:)` /
`withMotion(...)`, replacing movement with a 120 ms crossfade. Pulsing dots
become static (zero background animation loop when idle or under Reduce Motion),
and the live trace flattens cleanly while levels still read out numerically.

---

## Platform specifics

### macOS (`macos/`)

- **Navigation:** three sidebar destinations (`Now`, `Transcripts`, `iPhone`,
  ⌘1–3). The sidebar footer holds Settings (also ⌘, and the app menu), drawn
  as a row by the row rule (`ink2` at rest, `ink` and the faint pill under the
  pointer), with a quiet update note above it when a newer app exists. With
  the sidebar collapsed, the Transcripts list widens to at least 280 pt so the
  toolbar title, which then starts after the window buttons, ends inside it.
- **Toolbar:** the pane's title and subtitle, the pane's own controls, search,
  and Record last at the trailing edge. Idle, Record is a `signal`-tinted glass
  button; recording, the same glass morphs into the transport (live
  `LogoMark`, tabular timer, Pause, two-step armed Stop), and the microphone
  and session details join the toolbar.
- **Now:** meeting header, large tabular clock, the "Still water" live trace,
  live serif lines, and the native inspector.
- **Transcripts:** a split inside the detail: the conversation list (220–300 pt,
  day sections, hand-drawn neutral selection, arrow keys) and the New York
  serif document, with "Show Original" beside the cleanup note and dotted
  underlines on cleanup edits. Copy, `⋯` and Search live in the toolbar; Copy
  Transcript, Show Original and Pause/Resume Recording are also menu commands.
- **Menu bar popover:** the system's glass window; inside it controls are
  fills. Idle, it leads with the shutter (`PopoverRecordControl`, 34 pt nested
  concentric in a borderless capsule well), "Start Recording" with a plain
  `⌘R`, and the microphone it will use; meetings offer Join and Join and
  Record. Recording: live clock, serif excerpt, Pause and Stop.
- **Settings:** the system's grouped `Form` in six tabs (General, Recording,
  Transcription, Sync, Calendar, Engine).
- **Dock and notifications:** a red dot on the Dock icon while recording;
  notification actions in Title Case.

### iOS (`ios/` & `ios/HuskeLiveActivity/`)

- **Library:** the system navigation bar with the large title "Recordings" and
  a subtitle saying where recordings sync; no logo header. A bottom bar holds
  search · shutter · Mac (the Mac button carries the connection dot). Search
  matches titles and what was said. Day sections with New York serif excerpts
  and proportional `StateRing` states; swipe / context menu / VoiceOver
  `Try Again` on failed items.
- **Recorder:** the flat shutter (no glass) opens an untinted glass deck
  (editable title, light tabular clock rolling whole seconds, "Still water"
  trace, status line, Stop + Pause) that folds into a mini transport above the
  bottom bar (`Brand.fold`). Text on glass uses only the hierarchical styles
  (`.primary` / `.secondary` / `.tertiary`).
- **Recording Detail:** Copy · Share · More as one glass group in the bar; the
  player floats at the bottom with a soft scroll edge; tapping a margin time
  plays from there; New York serif transcript. Relative times use
  non-breaking spaces so "25 minutes ago" never splits.
- **Mac & Pairing:** a system sheet with a grouped `Form` (medium detent when
  paired, large while pairing) and the system close button; delete dialogs
  anchor to the control that asked; dark-enforced VisionKit QR scanner.
- **Live Activity & Dynamic Island:** obsidian palette, tabular clock handling
  both `MM:SS` and `H:MM:SS` on save, camera-safe concise expanded leading
  state, Always-On Display luminance dimming, a Stop drawn with the app's
  `ShutterFace`, and `huske://recording/<id>` deep linking back to the live
  recorder.
