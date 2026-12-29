// huske website — the shared shell: the mark, icons, Nav, Footer, theme,
// GitHub stars, copy buttons, the engine install tabs. Every page loads it.

const GH = "https://github.com/tiagomoraes/huske";

// Huske for iPhone on the App Store. The id is App Store Connect's Apple ID
// for the app record (docs/research/app-store-distribution.md).
const IOS_APP_STORE_URL = "https://apps.apple.com/us/app/huske-for-iphone/id6838172707";

// Stable asset name published by the release workflow from v0.11 on.
const APP_DOWNLOAD_URL = "https://github.com/tiagomoraes/huske/releases/latest/download/Huske.app.zip";

// ---- The mark: one thickness, round caps, 27 · 19 · 11 on a common start.
// `levels` turns the three lines into the toolbar's live meter, the way the
// app's LiveMark does: width = max(5.5, w · (0.3 + 0.7 · level)).
const MARK_LINES = [[27.5, 27], [38, 19], [48.5, 11]];
const Mark = ({ size = 26, spine = "var(--signal)", className, levels }) => (
  <svg viewBox="0 0 64 64" width={size} height={size} aria-hidden="true" className={className}>
    <rect x="13.25" y="9.5" width="5.5" height="44.5" rx="2.75" fill={spine}/>
    {MARK_LINES.map(([y, w], i) => (
      <rect key={y} x="23.75" y={y} height="5.5" rx="2.75" fill="currentColor"
        width={levels ? Math.max(5.5, w * (0.3 + 0.7 * levels[i])) : w}/>
    ))}
  </svg>
);

// The menu bar glyph: one colour, the spine plays the state (MenuBarGlyph.swift).
const MenuGlyph = ({ state = "idle" }) => (
  <svg viewBox="0 0 14 16" aria-hidden="true" fill="currentColor">
    {state === "recording" && <><circle cx="1.925" cy="2" r="1.4"/><rect x="1" y="4.6" width="1.85" height="10.8" rx="0.925"/></>}
    {state === "paused" && <><rect x="0.5" y="0.6" width="1.65" height="14.8" rx="0.825"/><rect x="2.95" y="0.6" width="1.65" height="14.8" rx="0.825"/></>}
    {state === "idle" && <rect x="1" y="0.6" width="1.85" height="14.8" rx="0.925"/>}
    {state === "paused"
      ? <><rect x="6.1" y="6.55" width="7.3" height="1.85" rx="0.925"/><rect x="6.1" y="10.05" width="5.26" height="1.85" rx="0.925"/><rect x="6.1" y="13.55" width="3.14" height="1.85" rx="0.925"/></>
      : <><rect x="4.5" y="6.55" width="8.9" height="1.85" rx="0.925"/><rect x="4.5" y="10.05" width="6.3" height="1.85" rx="0.925"/><rect x="4.5" y="13.55" width="3.7" height="1.85" rx="0.925"/></>}
  </svg>
);

// ---- Line icons, one stroke weight, drawn after the SF Symbols the apps use.
const Icon = ({ children, sw = 1.5, vb = 16 }) => (
  <svg viewBox={`0 0 ${vb} ${vb}`} fill="none" stroke="currentColor" strokeWidth={sw} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {children}
  </svg>
);
const SunIcon = () => <Icon><circle cx="8" cy="8" r="3"/><path d="M8 1.5V3M8 13v1.5M14.5 8H13M3 8H1.5M12.6 3.4l-1 1M4.4 11.6l-1 1M12.6 12.6l-1-1M4.4 4.4l-1-1"/></Icon>;
const MoonIcon = () => <Icon><path d="M13.5 9.6A5.8 5.8 0 1 1 6.4 2.5a4.7 4.7 0 0 0 7.1 7.1z"/></Icon>;
const MenuIcon = () => <Icon><path d="M2.5 5.5h11M2.5 10.5h11"/></Icon>;
const CloseIcon = () => <Icon><path d="M4 4l8 8M12 4l-8 8"/></Icon>;
const CopyGlyph = () => <Icon sw={1.4}><rect x="5.2" y="5.2" width="8.6" height="8.6" rx="2"/><path d="M10.8 5.2V4a1.8 1.8 0 0 0-1.8-1.8H4A1.8 1.8 0 0 0 2.2 4v5a1.8 1.8 0 0 0 1.8 1.8h1.2"/></Icon>;
const CheckGlyph = () => <Icon sw={1.7}><path d="M3 8.6l3 3 7-7.2"/></Icon>;
const ChevGlyph = () => <Icon sw={1.7}><path d="M6 3.5L10.5 8 6 12.5"/></Icon>;
const ChevDown = () => <Icon sw={1.6}><path d="M4 6l4 4 4-4"/></Icon>;
const ArrowGlyph = () => <svg className="arrow" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M3 8h9.5M8.5 4l4 4-4 4"/></svg>;
const DownloadGlyph = () => <Icon sw={1.7}><path d="M8 2.5v7.8M4.8 7.4L8 10.6l3.2-3.2M3 13.5h10"/></Icon>;

const GhGlyph = () => (
  <svg viewBox="0 0 16 16" fill="currentColor" aria-hidden="true">
    <path d="M8 0C3.58 0 0 3.58 0 8a8 8 0 0 0 5.47 7.59c.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2 .37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8z"/>
  </svg>
);
const StarGlyph = () => (
  <svg viewBox="0 0 16 16" fill="currentColor" aria-hidden="true">
    <path d="M8 1.2l2.1 4.3 4.7.7-3.4 3.3.8 4.7L8 11.9l-4.2 2.3.8-4.7L1.2 6.2l4.7-.7L8 1.2z"/>
  </svg>
);

// ---- Motion and visibility helpers ----
function usePrefersReducedMotion() {
  const [reduced, setReduced] = React.useState(() => {
    try { return window.matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (e) { return false; }
  });
  React.useEffect(() => {
    let mq;
    try { mq = window.matchMedia("(prefers-reduced-motion: reduce)"); } catch (e) { return undefined; }
    const on = () => setReduced(mq.matches);
    mq.addEventListener?.("change", on);
    return () => mq.removeEventListener?.("change", on);
  }, []);
  return reduced;
}

// True while the element is on screen (or once, with `once`).
function useInView(ref, { once = false, rootMargin = "0px", threshold = 0 } = {}) {
  const [seen, setSeen] = React.useState(false);
  React.useEffect(() => {
    const el = ref.current;
    if (!el || !("IntersectionObserver" in window)) { setSeen(true); return undefined; }
    const io = new IntersectionObserver(([e]) => {
      if (e.isIntersecting) { setSeen(true); if (once) io.disconnect(); }
      else if (!once) setSeen(false);
    }, { rootMargin, threshold });
    io.observe(el);
    return () => io.disconnect();
  }, [ref, once, rootMargin, threshold]);
  return seen;
}

// ---- Copy to clipboard ----
const CopyButton = ({ text, label = "Copy", mini = false }) => {
  const [copied, setCopied] = React.useState(false);
  React.useEffect(() => {
    if (!copied) return undefined;
    const id = setTimeout(() => setCopied(false), 1400);
    return () => clearTimeout(id);
  }, [copied]);
  return (
    <button
      type="button"
      className={`copy ${mini ? "mini" : ""} ${copied ? "copied" : ""}`}
      onClick={() => { navigator.clipboard?.writeText(text); setCopied(true); }}
      aria-label={copied ? "Copied" : `${label}: ${text}`}
    >
      {copied ? <CheckGlyph/> : <CopyGlyph/>}
      {!mini && <span>{copied ? "Copied" : label}</span>}
    </button>
  );
};

// The page renders after Babel compiles it, too late for the browser's own
// jump to a #fragment; make that jump once the sections exist.
function useScrollToHash() {
  React.useEffect(() => {
    const id = decodeURIComponent(window.location.hash.slice(1));
    if (!id) return undefined;
    const t = setTimeout(() => {
      const el = document.getElementById(id);
      if (el) el.scrollIntoView();
    }, 0);
    return () => clearTimeout(t);
  }, []);
}

// A block of commands, one row each, each with its own copy button.
const Term = ({ lines }) => (
  <div className="term">
    {lines.map((l) => (
      <div className="term-line" key={l.cmd}>
        <code><span className="prompt" aria-hidden="true">$</span>{l.cmd}</code>
        {l.note && <span className="note">{l.note}</span>}
        <CopyButton text={l.cmd} mini/>
      </div>
    ))}
  </div>
);

// A file or snippet with its path and a copy button.
const CodeBlock = ({ path, code }) => (
  <div className="codeblock">
    <div className="codeblock-head"><span>{path}</span><CopyButton text={code}/></div>
    <pre><code>{code}</code></pre>
  </div>
);

// ---- The engine on its own, for terminals, SSH and agents ----
const INSTALL_TABS = [
  { id: "uv", label: "uv", cmd: "uv tool install huske", note: "An isolated tool environment. The fastest way." },
  { id: "pipx", label: "pipx", cmd: "pipx install huske", note: "If you already use pipx for command-line tools." },
  { id: "brew", label: "Homebrew", cmd: "brew install tiagomoraes/huske/huske", note: "From the huske tap." },
];

const InstallTabs = () => {
  const [active, setActive] = React.useState("uv");
  const tab = INSTALL_TABS.find((t) => t.id === active);
  const onKey = (e) => {
    const i = INSTALL_TABS.findIndex((t) => t.id === active);
    const step = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
    if (!step) return;
    e.preventDefault();
    const next = INSTALL_TABS[(i + step + INSTALL_TABS.length) % INSTALL_TABS.length];
    setActive(next.id);
    e.currentTarget.querySelector(`[data-id="${next.id}"]`)?.focus();
  };
  return (
    <div className="install">
      <div className="install-tabs" role="tablist" aria-label="Install the engine with" onKeyDown={onKey}>
        {INSTALL_TABS.map((t) => (
          <button key={t.id} data-id={t.id} type="button" role="tab" id={`tab-${t.id}`} aria-controls="install-panel"
            aria-selected={active === t.id} tabIndex={active === t.id ? 0 : -1} onClick={() => setActive(t.id)}>
            {t.label}
          </button>
        ))}
      </div>
      <div className="install-line" role="tabpanel" id="install-panel" aria-labelledby={`tab-${tab.id}`}>
        <code><span className="prompt" aria-hidden="true">$</span>{tab.cmd}</code>
        <CopyButton text={tab.cmd}/>
      </div>
      <p className="install-foot">
        {tab.note} Python {HUSKE_PYTHONS[0]}–{HUSKE_PYTHONS[HUSKE_PYTHONS.length - 1]}, macOS 13 or later.
      </p>
    </div>
  );
};

// ---- Live GitHub star count (cached, fails quiet) ----
const STARS_CACHE_KEY = "huske-stars";
const STARS_TTL_MS = 5 * 60 * 1000; // refetch at most every 5 min per visitor

function formatStars(n) {
  if (n >= 1000) {
    const k = n / 1000;
    return `${k >= 10 ? Math.round(k) : k.toFixed(1).replace(/\.0$/, "")}k`;
  }
  return String(n);
}

function useGitHubStars(repo = "tiagomoraes/huske") {
  const [stars, setStars] = React.useState(() => {
    try {
      const raw = localStorage.getItem(STARS_CACHE_KEY);
      if (!raw) return null;
      const { n } = JSON.parse(raw);
      return typeof n === "number" ? n : null;
    } catch (e) { return null; }
  });
  React.useEffect(() => {
    let fresh = false;
    try {
      const raw = localStorage.getItem(STARS_CACHE_KEY);
      if (raw) {
        const { t } = JSON.parse(raw);
        fresh = typeof t === "number" && Date.now() - t < STARS_TTL_MS;
      }
    } catch (e) {}
    if (fresh) return undefined;
    let alive = true;
    fetch(`https://api.github.com/repos/${repo}`)
      .then((r) => (r.ok ? r.json() : Promise.reject(r.status)))
      .then((d) => {
        if (!alive || typeof d.stargazers_count !== "number") return;
        setStars(d.stargazers_count);
        try {
          localStorage.setItem(STARS_CACHE_KEY, JSON.stringify({ n: d.stargazers_count, t: Date.now() }));
        } catch (e) {}
      })
      .catch(() => {});
    return () => { alive = false; };
  }, [repo]);
  return stars;
}

// ---- Theme ----
// An explicit choice (the toggle) is remembered; until then the site follows
// the system appearance, like the Mac and iPhone apps do.
function systemTheme() {
  try {
    return window.matchMedia("(prefers-color-scheme: light)").matches ? "light" : "dark";
  } catch (e) { return "dark"; }
}

function useTheme() {
  const [chosen, setChosen] = React.useState(() => {
    try { return localStorage.getItem("huske-theme"); } catch (e) { return null; }
  });
  const [system, setSystem] = React.useState(systemTheme);
  React.useEffect(() => {
    let mq;
    try { mq = window.matchMedia("(prefers-color-scheme: light)"); } catch (e) { return undefined; }
    const onChange = () => setSystem(systemTheme());
    mq.addEventListener?.("change", onChange);
    return () => mq.removeEventListener?.("change", onChange);
  }, []);
  const theme = chosen || system;
  React.useEffect(() => {
    document.documentElement.setAttribute("data-theme", theme);
  }, [theme]);
  const setTheme = (t) => {
    setChosen(t);
    try { localStorage.setItem("huske-theme", t); } catch (e) {}
  };
  return [theme, setTheme];
}

const ThemeToggle = ({ theme, setTheme }) => (
  <button
    type="button"
    className="icon-btn"
    onClick={() => setTheme(theme === "dark" ? "light" : "dark")}
    aria-label={theme === "dark" ? "Use the light theme" : "Use the dark theme"}
    title={theme === "dark" ? "Light theme" : "Dark theme"}
  >
    {theme === "dark" ? <SunIcon/> : <MoonIcon/>}
  </button>
);

// ---- Nav ----
// `base` prefixes the landing page's anchors so the shared Nav works on inner
// pages: "" on the landing page, "../" on /docs/, /privacy/ and /support/.
// `docsHref` is the docs page: "docs/" from the root, "./" on the docs page.
function useFloating(threshold = 24) {
  const [floating, setFloating] = React.useState(false);
  React.useEffect(() => {
    const on = () => setFloating(window.scrollY > threshold);
    on();
    window.addEventListener("scroll", on, { passive: true });
    return () => window.removeEventListener("scroll", on);
  }, [threshold]);
  return floating;
}

// The compact Download appears while none of the page's own download
// buttons is in view (and anywhere on pages that don't have one). `ids` is
// space-separated.
function useCtaHidden(ids) {
  const [hidden, setHidden] = React.useState(!ids);
  React.useEffect(() => {
    const els = (ids || "").split(/\s+/).map((id) => id && document.getElementById(id)).filter(Boolean);
    if (!els.length || !("IntersectionObserver" in window)) { setHidden(true); return undefined; }
    const seen = new Map();
    const io = new IntersectionObserver((entries) => {
      entries.forEach((e) => seen.set(e.target, e.isIntersecting));
      setHidden(![...seen.values()].some(Boolean));
    }, { rootMargin: "-64px 0px 0px 0px" });
    els.forEach((el) => io.observe(el));
    return () => io.disconnect();
  }, [ids]);
  return hidden;
}

const Nav = ({ theme, setTheme, base = "", docsHref = "docs/", current, watch }) => {
  const stars = useGitHubStars();
  const floating = useFloating();
  const ctaHidden = useCtaHidden(watch);
  const menuRef = React.useRef(null);
  const links = [
    { href: `${base}#iphone`, label: "iPhone" },
    { href: docsHref, label: "Docs", id: "docs" },
    { href: `${docsHref}#changelog`, label: "Changelog" },
  ];
  React.useEffect(() => {
    const onKey = (e) => { if (e.key === "Escape" && menuRef.current?.open) menuRef.current.open = false; };
    const onDown = (e) => { if (menuRef.current?.open && !menuRef.current.contains(e.target)) menuRef.current.open = false; };
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown);
    return () => { document.removeEventListener("keydown", onKey); document.removeEventListener("pointerdown", onDown); };
  }, []);
  const close = () => { if (menuRef.current) menuRef.current.open = false; };
  return (
    <header className={`nav ${floating ? "is-floating" : ""} ${ctaHidden ? "show-cta" : ""}`}>
      <nav className="nav-bar" aria-label="Main">
        <a href={base || "#top"} className="brand" aria-label="huske, home">
          <Mark/>
          <span>huske</span>
        </a>
        <div className="nav-links">
          {links.map((l) => (
            <a key={l.label} href={l.href} aria-current={current && l.id === current ? "page" : undefined}>{l.label}</a>
          ))}
        </div>
        <div className="nav-tools">
          <ThemeToggle theme={theme} setTheme={setTheme}/>
          <a className="gh" href={GH} target="_blank" rel="noopener" aria-label={stars == null ? "huske on GitHub" : `huske on GitHub, ${stars} stars`}>
            <GhGlyph/>
            <span className="label">GitHub</span>
            {stars != null && <span className="stars" aria-hidden="true"><StarGlyph/>{formatStars(stars)}</span>}
          </a>
          <a className="btn btn-ink btn-sm nav-cta" href={APP_DOWNLOAD_URL}><DownloadGlyph/>Download</a>
          <details className="nav-menu" ref={menuRef}>
            <summary className="icon-btn" aria-label="Menu"><MenuIcon/></summary>
            <div className="nav-sheet" onClick={close}>
              {links.map((l) => <a key={l.label} href={l.href}>{l.label}</a>)}
              <a href={`${base}privacy/`}>Privacy</a>
              <a href={`${base}support/`}>Support</a>
              <a className="btn btn-ink sheet-cta" href={APP_DOWNLOAD_URL}><DownloadGlyph/>Download for Mac</a>
            </div>
          </details>
        </div>
      </nav>
    </header>
  );
};

// ---- Footer ----
const Footer = ({ base = "", docsHref = "docs/", gloss = true }) => (
  <footer className="foot">
    <div className="page">
      <div className="foot-grid">
        <div className="foot-about">
          <a href={base || "#top"} className="brand"><Mark/><span>huske</span></a>
          <p>Records on your Mac and your iPhone, and writes down what was said on your Mac. Open source, MIT licensed.</p>
        </div>
        <div>
          <h2>Product</h2>
          <ul>
            <li><a href={`${base}#iphone`}>Huske for iPhone</a></li>
            <li><a href={`${docsHref}#how`}>How it works</a></li>
            <li><a href={`${docsHref}#transcription`}>Transcription</a></li>
            <li><a href={`${docsHref}#search`}>Cloud sync</a></li>
            <li><a href={`${base}privacy/`}>Privacy policy</a></li>
            <li><a href={docsHref}>Docs</a></li>
          </ul>
        </div>
        <div>
          <h2>Reference</h2>
          <ul>
            <li><a href={`${GH}/blob/main/CHANGELOG.md`} target="_blank" rel="noopener">CHANGELOG.md</a></li>
            <li><a href={`${GH}/blob/main/docs/macos-app.md`} target="_blank" rel="noopener">The Mac app</a></li>
            <li><a href={`${GH}/blob/main/ios/README.md`} target="_blank" rel="noopener">The iPhone app</a></li>
            <li><a href={`${GH}/blob/main/docs/transcription-models.md`} target="_blank" rel="noopener">Transcription models</a></li>
            <li><a href={`${GH}/blob/main/specs/001-huske-recorder/contracts/transcript-format.md`} target="_blank" rel="noopener">Transcript format</a></li>
            <li><a href="https://pypi.org/project/huske/" target="_blank" rel="noopener">PyPI</a></li>
          </ul>
        </div>
        <div>
          <h2>Community</h2>
          <ul>
            <li><a href={GH} target="_blank" rel="noopener">Source</a></li>
            <li><a href={`${GH}/issues`} target="_blank" rel="noopener">Issues</a></li>
            <li><a href={`${GH}/blob/main/CONTRIBUTING.md`} target="_blank" rel="noopener">Contributing</a></li>
            <li><a href={`${GH}/blob/main/SECURITY.md`} target="_blank" rel="noopener">Security</a></li>
            <li><a href={`${base}support/`}>Support</a></li>
          </ul>
        </div>
      </div>
      <div className="foot-meta">
        <span>huske v{HUSKE_VERSION}</span>
        <span>Built by tiagomoraes</span>
        <span>MIT license</span>
        {gloss && <span>huske, Norwegian for “to remember”</span>}
      </div>
    </div>
  </footer>
);

Object.assign(window, {
  GH, IOS_APP_STORE_URL, APP_DOWNLOAD_URL,
  Mark, MenuGlyph, Icon, SunIcon, MoonIcon, MenuIcon, CloseIcon, CopyGlyph, CheckGlyph, ChevGlyph, ChevDown,
  ArrowGlyph, DownloadGlyph, GhGlyph, StarGlyph,
  usePrefersReducedMotion, useInView, useScrollToHash,
  CopyButton, Term, CodeBlock, InstallTabs,
  useGitHubStars, formatStars, useTheme, ThemeToggle, Nav, Footer,
});
