# huske website

Public website for huske, deployed to GitHub Pages from this directory.

## Local preview

The site is plain static files — no build step. Serve with any static server:

```bash
python -m http.server 8000 --directory website
# then open http://localhost:8000
```

## Stack

- Static HTML, one stylesheet (`site.css`) and JSX components. There is no
  build step.
- Four pages: the landing `index.html` (served at `/`), the docs page
  `docs/index.html` (served at `/docs/`), and the privacy policy and support
  pages `privacy/index.html` and `support/index.html`. Each page is a
  directory index, which is what gives the clean URLs: GitHub Pages has no
  rewrite engine and `.nojekyll` is set. The inner pages link to shared assets
  with `../`, so they resolve both locally and under a project base path. The
  App Store product page and the iPhone app link to `/privacy/` and
  `/support/`: keep those URLs stable.
- React 18 (UMD) + Babel Standalone via unpkg, JSX compiled in the browser.
- Type: the system UI font (SF on Apple devices) for the interface, Schibsted
  Grotesk for display headings, an editorial serif (New York where the system
  has it, Source Serif 4 otherwise) for what people said, and the system
  monospace only for commands, paths and file contents. The two web fonts are
  subset woff2 files under `fonts/`, with their OFL licences beside them.
- Logo assets under `assets/`. Their geometry matches the app icon generators
  in `macos/scripts/` and `ios/scripts/`.
- Follows the system appearance; the theme toggle's choice persists in
  `localStorage` (`huske-theme`).

The Babel-in-browser approach keeps the site dependency-free (no `npm`, no
toolchain) at the cost of a one-time ~1 MB compiler download. Acceptable for a
small static site; revisit if it grows.

## Deploy

`.github/workflows/pages.yml` publishes this directory to GitHub Pages on
every push to `main` that touches `website/`. Manual runs via
`workflow_dispatch`.

To enable: in the repo settings under **Pages**, set the source to **GitHub
Actions** (one-time setup).

## Editing

Each page loads its component files via `<script type="text/babel">`. They
share one global scope, so top-level names must be unique across the files a
page loads:

- `components-shell.jsx` — shared by every page: `Mark`, `Nav` (floating
  glass bar, mobile menu sheet, theme toggle, live GitHub stars), `Footer`,
  `CopyButton`, `Term`, `CodeBlock`, `InstallTabs`, and small hooks
  (`useInView`, `usePrefersReducedMotion`, `useScrollToHash`).
- `components-hero.jsx` — landing only: the hero and its stage, a working
  HTML replica of Huske.app (toolbar Record control, the Now page with the
  Still Water trace, Transcripts with dotted cleanup marks, the iPhone pane,
  Settings) under a menu bar whose popover also works. The meeting is made up.
- `components-sections.jsx` — the landing's folds after the hero (`Hears`,
  `Words`, `Ready`, `Walk`, `Files`, `Stays`, `Closing`), the shared
  `FrontMatter` renderer, and `RELEASES`. Old landing anchors that moved,
  to the docs (`#faq`, `#releases`, `#start`, …) or within the page
  (`#quality` → `#words`), are redirected by `MOVED_ANCHORS`; add an entry
  there when you move a section.
- `components-docs.jsx` — the docs page: sticky contents with scroll-spy (a
  jump menu on narrow screens), setup paths, install, first run, how it
  works, iPhone, transcription, configuration reference, the interactive
  transcript ledger, cloud sync, VPS and MCP, questions and the changelog.
- `components-legal.jsx` — the privacy policy and support pages. The policy
  must stay true to what the apps send: change it in the same pull request as
  any change to what leaves a device.

The visual language is "Água parada" (still water), shared with the Mac and
iPhone apps: a near-white canvas (`#FCFCFD`, dark `#111316`), quiet wells and
hairlines instead of bordered cards, full-capsule buttons, restrained glass
only on floating controls, sentence case, no eyebrow labels. Signal red
(`#E0452B`, dark `#FF5B40`) means recording and nothing else. Motion eases out
(`cubic-bezier(0.22, 1, 0.36, 1)`) and `prefers-reduced-motion` goes straight
to the result. The painted lake scenes share their palettes through
`data-light` (`dawn`, `day`, `dusk`, `night`); the hero follows the visitor's
clock, and `?light=` overrides it for review. Every conversation shown on the
site is made up.

### iPhone images

`assets/iphone/*.webp` come from the iOS app's DEBUG demo mode (synthetic
recordings, a fake "Studio MacBook Pro"), captured on a simulator with the
`HuskeScreenshots` UI tests and `xcrun simctl io … screenshot`. The recording
and transcript screens ship in `-light` and `-dark` variants that follow the
site theme. To refresh them, see "Demo mode" in `ios/README.md`. Never use
screenshots of real recordings, and don't publish `Huske --render-screens`
output from the Mac app as-is: it includes the host Mac's name. That is why
the Mac app appears on the site as an HTML replica.

### Version — single source of truth

`version.js` defines `window.HUSKE_VERSION` (and `HUSKE_PYTHONS`). Every page
loads it as a plain `<script>` before React, so every component reads it as a
global — `v{HUSKE_VERSION}` — exactly like `React` / `ReactDOM` from the UMD
bundles. **Change the one line in `version.js` to update the version
everywhere**: the footer, the hero's download note, the replica's Settings,
the closing fold, the sample transcript frontmatter and the docs.
`HUSKE_PYTHONS` likewise drives
the engine install notes and the docs facts list — update that array when
`requires-python` changes.

Never hardcode a version in a component; the historical `RELEASES` timeline in
`components-sections.jsx` is the one intentional exception. `scripts/release.py`
patches `version.js` and inserts the new `RELEASES` entry automatically, and
`python scripts/check-website-version.py` confirms the whole site (plus the
README install-pin) is in sync and no page still mentions a previous version.

Other hardcoded copy worth keeping in sync with the rest of the repo (the
release checklist in the root `CLAUDE.md` requires a deep pass on every
release):

- Release timeline data lives in `RELEASES` in `components-sections.jsx`.
  The landing shows the latest release; the docs changelog shows every entry.
- The GitHub star count in `Nav` (`.gh .stars`) is live — fetched from the
  GitHub API at runtime via `useGitHubStars`, cached in `localStorage` for 5
  minutes, and hidden if the API is unreachable.
- Commands, flags, defaults and config keys in the docs (`COMMON_CONFIG`,
  `ADVANCED_CONFIG`, `MODELS`) should match `huske/config.py` and the model
  catalog.
