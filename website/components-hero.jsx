// huske website — the hero: a still-water scene lit by the visitor's own
// clock, and a working replica of Huske.app rising into it. The replica
// follows the redesigned app: Record in the toolbar, Now with the Still Water
// trace, Transcripts with cleanup underlines, the iPhone pane, Settings and
// the menu bar window. Every conversation and device name is made up.

// ---- Light: dawn 5–8, day 8–16, dusk 16–19, night otherwise; ?light= wins.
const LIGHTS = ["dawn", "day", "dusk", "night"];
const lightForHour = (h) => (h >= 5 && h < 8 ? "dawn" : h >= 8 && h < 16 ? "day" : h >= 16 && h < 19 ? "dusk" : "night");
function useLight() {
  const [light] = React.useState(() => {
    try {
      const p = new URLSearchParams(window.location.search).get("light");
      if (LIGHTS.includes(p)) return p;
    } catch (e) {}
    return lightForHour(new Date().getHours());
  });
  return light;
}

// A painted lake: three ridges that grow paler and softer with distance (the
// rounded walls of a fjord, not peaks), mist where they meet the water, their
// reflection loosened by a breath of wind and fading toward the viewer, a
// horizon that dissolves at the edges, and grain. The horizon sits at y 462.
const RIDGE_FAR = "M0 470 L0 400 C120 396 220 388 330 380 C430 372 520 352 600 336 C650 326 690 318 730 322 C780 328 820 350 880 366 C960 386 1080 392 1232 386 L1232 470Z";
const RIDGE_MID = "M-10 470 L-10 360 C30 352 70 330 110 318 C160 302 200 286 250 282 C300 278 336 292 372 306 C410 320 440 338 480 340 C520 342 548 330 584 334 C630 340 668 372 720 398 C760 418 800 440 860 458 L860 470Z";
const RIDGE_NEAR = "M600 470 C640 452 680 420 720 392 C760 364 800 318 846 290 C880 270 910 258 944 256 C982 254 1010 268 1040 286 C1072 304 1100 312 1136 310 C1172 308 1204 300 1242 304 L1242 470Z";
const Scene = ({ id }) => (
  <svg className="scene" viewBox="0 0 1232 700" preserveAspectRatio="xMidYMid slice" aria-hidden="true" focusable="false">
    <defs>
      <linearGradient id={`${id}-sky`} x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" style={{ stopColor: "var(--s1)" }}/>
        <stop offset="0.62" style={{ stopColor: "var(--s2)" }}/>
        <stop offset="1" style={{ stopColor: "var(--s3)" }}/>
      </linearGradient>
      <linearGradient id={`${id}-water`} x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" style={{ stopColor: "var(--w1)" }}/>
        <stop offset="1" style={{ stopColor: "var(--w2)" }}/>
      </linearGradient>
      <linearGradient id={`${id}-mist`} x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" style={{ stopColor: "var(--s3)", stopOpacity: 0 }}/>
        <stop offset="1" style={{ stopColor: "var(--s3)", stopOpacity: 0.62 }}/>
      </linearGradient>
      <linearGradient id={`${id}-line`} x1="0" y1="0" x2="1" y2="0">
        <stop offset="0" stopColor="#fff" stopOpacity="0"/>
        <stop offset="0.5" stopColor="#fff"/>
        <stop offset="1" stopColor="#fff" stopOpacity="0"/>
      </linearGradient>
      <linearGradient id={`${id}-depth-fade`} x1="0" y1="462" x2="0" y2="690" gradientUnits="userSpaceOnUse">
        <stop offset="0" stopColor="#fff"/>
        <stop offset="1" stopColor="#fff" stopOpacity="0"/>
      </linearGradient>
      <mask id={`${id}-depth`} maskUnits="userSpaceOnUse" x="0" y="462" width="1232" height="238">
        <rect y="462" width="1232" height="238" fill={`url(#${id}-depth-fade)`}/>
      </mask>
      <filter id={`${id}-far`}><feGaussianBlur stdDeviation="3"/></filter>
      <filter id={`${id}-mid`}><feGaussianBlur stdDeviation="1.2"/></filter>
      <filter id={`${id}-near`}><feGaussianBlur stdDeviation="0.6"/></filter>
      <filter id={`${id}-ripple`} x="-2%" y="-2%" width="104%" height="104%">
        <feTurbulence type="fractalNoise" baseFrequency="0.002 0.06" numOctaves="2" seed="7" result="wind"/>
        <feDisplacementMap in="SourceGraphic" in2="wind" scale="10" xChannelSelector="R" yChannelSelector="G" result="moved"/>
        <feGaussianBlur in="moved" stdDeviation="1 3"/>
      </filter>
      <filter id={`${id}-grain`} x="0" y="0" width="100%" height="100%">
        <feTurbulence type="fractalNoise" baseFrequency="0.8" numOctaves="2" stitchTiles="stitch"/>
        <feColorMatrix values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 0.07 0"/>
      </filter>
    </defs>
    <rect width="1232" height="700" fill={`url(#${id}-sky)`}/>
    <path d={RIDGE_FAR} style={{ fill: "var(--ridge-far)" }} filter={`url(#${id}-far)`}/>
    <path d={RIDGE_MID} style={{ fill: "var(--ridge-mid)" }} filter={`url(#${id}-mid)`}/>
    <path d={RIDGE_NEAR} style={{ fill: "var(--ridge-near)" }} filter={`url(#${id}-near)`}/>
    <rect y="372" width="1232" height="92" fill={`url(#${id}-mist)`}/>
    <rect y="462" width="1232" height="238" fill={`url(#${id}-water)`}/>
    <g mask={`url(#${id}-depth)`}>
      <g opacity="0.3" filter={`url(#${id}-ripple)`} transform="matrix(1 0 0 -1 0 924)">
        <path d={RIDGE_MID} style={{ fill: "var(--ridge-mid)" }}/>
        <path d={RIDGE_NEAR} style={{ fill: "var(--ridge-near)" }}/>
      </g>
    </g>
    <rect y="461.3" width="1232" height="1.4" fill={`url(#${id}-line)`} opacity="0.5"/>
    <rect x="120" y="507.5" width="520" height="1.5" fill={`url(#${id}-line)`} opacity="0.09" filter={`url(#${id}-near)`}/>
    <rect x="660" y="547.5" width="420" height="1.5" fill={`url(#${id}-line)`} opacity="0.07" filter={`url(#${id}-near)`}/>
    <rect width="1232" height="700" filter={`url(#${id}-grain)`}/>
  </svg>
);

// ---- Simulated levels, shared by the trace and the toolbar mark ----
// 30 samples a second of a speech-like envelope (the app's preview formula),
// smoothed with the app's attack (50 ms) and release (220 ms).
const TRACE_CAP = 320;
const levels = (() => {
  const buf = new Float32Array(TRACE_CAP);
  const subs = new Set();
  let seq = 0, smooth = 0, mic = 0, sys = 0, raf = 0, last = 0, acc = 0;
  const env = (k) => Math.min(1, 0.18 + Math.max(0, Math.sin(k * 0.045) * 0.8 + Math.sin(k * 0.13) * 0.35) * 0.62);
  const follow = (v, t) => v + (t - v) * (t > v ? 0.49 : 0.14);
  const step = () => {
    seq += 1;
    const turn = 0.5 + 0.5 * Math.sin(seq * 0.012);
    const m = env(seq) * (0.3 + 0.7 * turn);
    const s = env(seq + 61) * (0.3 + 0.7 * (1 - turn));
    smooth = follow(smooth, Math.max(m, s));
    mic = follow(mic, m);
    sys = follow(sys, s);
    buf[seq % TRACE_CAP] = smooth;
  };
  for (let i = 0; i < TRACE_CAP; i += 1) step();
  const frame = (t) => {
    raf = requestAnimationFrame(frame);
    if (!last) last = t;
    acc += Math.min(0.25, (t - last) / 1000);
    last = t;
    let n = 0;
    while (acc >= 1 / 30) { acc -= 1 / 30; step(); n += 1; }
    if (n) subs.forEach((fn) => fn());
  };
  return {
    buf,
    get seq() { return seq; },
    get mic() { return mic; },
    get sys() { return sys; },
    subscribe(fn) {
      subs.add(fn);
      if (!raf) { last = 0; raf = requestAnimationFrame(frame); }
      return () => {
        subs.delete(fn);
        if (!subs.size && raf) { cancelAnimationFrame(raf); raf = 0; }
      };
    },
  };
})();

const cssVar = (el, name, fallback) => (getComputedStyle(el).getPropertyValue(name) || "").trim() || fallback;

// The Still Water trace (RecordView.swift, TraceDrawing): newest sample at the
// right, older ones calmed by a falloff, one stroke, a lit tip.
const LiveTrace = ({ live, lit }) => {
  const wrap = React.useRef(null);
  const cv = React.useRef(null);
  const size = React.useRef({ w: 0, h: 0, dpr: 1 });
  const reduced = usePrefersReducedMotion();
  const visible = useInView(wrap);
  const draw = React.useCallback(() => {
    const c = cv.current;
    const { w, h, dpr } = size.current;
    if (!c || !w) return;
    const ctx = c.getContext("2d");
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    const flat = !live || reduced;
    const mid = h / 2;
    const right = w - 4;
    const stepX = 2.2;
    const reach = h / 2 - 3;
    ctx.fillStyle = cssVar(c, "--hairline", "#E6E8EB");
    ctx.fillRect(0, Math.round(mid - 0.5), right, 1);
    const seq = levels.seq;
    const n = Math.min(TRACE_CAP, Math.floor(right / stepX) + 1);
    const xs = new Array(n);
    const ys = new Array(n);
    for (let j = 0; j < n; j += 1) {
      const x = right - j * stepX;
      const fall = Math.pow(Math.max(0, x) / right, 2.4);
      const k = seq - j;
      const carrier = Math.sin(k * 0.62) * 0.6 + Math.sin(k * 0.21) * 0.4;
      const lvl = flat ? 0 : levels.buf[((k % TRACE_CAP) + TRACE_CAP) % TRACE_CAP];
      xs[n - 1 - j] = x;
      ys[n - 1 - j] = mid - reach * lvl * fall * carrier;
    }
    ctx.beginPath();
    ctx.moveTo(xs[0], ys[0]);
    for (let i = 1; i < n - 1; i += 1) {
      ctx.quadraticCurveTo(xs[i], ys[i], (xs[i] + xs[i + 1]) / 2, (ys[i] + ys[i + 1]) / 2);
    }
    ctx.lineTo(xs[n - 1], ys[n - 1]);
    ctx.lineWidth = 1.6;
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.strokeStyle = cssVar(c, "--ink", "#1C1E22");
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(xs[n - 1], ys[n - 1], 3.6, 0, Math.PI * 2);
    ctx.fillStyle = lit ? cssVar(c, "--signal", "#E0452B") : cssVar(c, "--ink-3", "#70757F");
    ctx.fill();
  }, [live, lit, reduced]);

  React.useEffect(() => {
    const c = cv.current;
    if (!c || !("ResizeObserver" in window)) return undefined;
    const ro = new ResizeObserver(() => {
      const r = c.getBoundingClientRect();
      const dpr = Math.min(2, window.devicePixelRatio || 1);
      size.current = { w: r.width, h: r.height, dpr };
      c.width = Math.max(1, Math.round(r.width * dpr));
      c.height = Math.max(1, Math.round(r.height * dpr));
      draw();
    });
    ro.observe(c);
    return () => ro.disconnect();
  }, [draw]);

  React.useEffect(() => {
    draw();
    if (!live || reduced || !visible) return undefined;
    return levels.subscribe(draw);
  }, [draw, live, reduced, visible]);

  React.useEffect(() => {
    const mo = new MutationObserver(() => draw());
    mo.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
    return () => mo.disconnect();
  }, [draw]);

  return <div className="trace" ref={wrap}><canvas ref={cv}/></div>;
};

// The toolbar mark: the three lines meter max(mic, system), mic, system.
const LiveMark = ({ live, paused }) => {
  const ref = React.useRef(null);
  const reduced = usePrefersReducedMotion();
  const visible = useInView(ref);
  React.useEffect(() => {
    const svg = ref.current;
    if (!svg) return undefined;
    const rects = svg.querySelectorAll("rect.l");
    const set = (vals) => vals.forEach((v, i) => rects[i].setAttribute("width", Math.max(5.5, MARK_LINES[i][1] * (0.3 + 0.7 * v)).toFixed(2)));
    if (!live || reduced || !visible) { set([1, 1, 1]); return undefined; }
    return levels.subscribe(() => set([Math.max(levels.mic, levels.sys), levels.mic, levels.sys]));
  }, [live, reduced, visible]);
  return (
    <svg ref={ref} viewBox="0 0 64 64" aria-hidden="true">
      <rect x="13.25" y="9.5" width="5.5" height="44.5" rx="2.75" fill={paused ? "var(--ink-3)" : "var(--signal)"}/>
      {MARK_LINES.map(([y, w]) => <rect key={y} className="l" x="23.75" y={y} width={w} height="5.5" rx="2.75" fill="currentColor"/>)}
    </svg>
  );
};

// ---- App glyphs, drawn after the SF Symbols the app uses ----
const G = {
  waveform: <Icon sw={1.4}><path d="M2 6.6v2.8M4.5 4.2v7.6M7 2.2v11.6M9.5 5v6M12 3.6v8.8M14.3 6.6v2.8"/></Icon>,
  doc: <Icon sw={1.3}><path d="M4 1.9h5.1L12.4 5.2v8.9H4z"/><path d="M9 1.9v3.3h3.4M6 8.3h4.4M6 10.8h4.4"/></Icon>,
  iphone: <Icon sw={1.3}><rect x="4.4" y="1.4" width="7.2" height="13.2" rx="1.9"/><path d="M7.1 12.5h1.8"/></Icon>,
  gear: <Icon sw={1.3}><circle cx="8" cy="8" r="2.1"/><path d="M8 1.6v1.7M8 12.7v1.7M1.6 8h1.7M12.7 8h1.7M3.5 3.5l1.2 1.2M11.3 11.3l1.2 1.2M3.5 12.5l1.2-1.2M11.3 4.7l1.2-1.2"/><circle cx="8" cy="8" r="4.4"/></Icon>,
  mic: <Icon sw={1.3}><rect x="5.6" y="1.6" width="4.8" height="7.8" rx="2.4"/><path d="M3.6 7.6a4.4 4.4 0 0 0 8.8 0M8 12v2.3"/></Icon>,
  info: <Icon sw={1.2}><circle cx="8" cy="8" r="6.3"/><path d="M8 7.2v4"/><circle cx="8" cy="4.9" r="0.35" fill="currentColor"/></Icon>,
  more: <svg viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><circle cx="3.5" cy="8" r="1.2"/><circle cx="8" cy="8" r="1.2"/><circle cx="12.5" cy="8" r="1.2"/></svg>,
  pause: <svg viewBox="0 0 12 12" fill="currentColor" aria-hidden="true"><rect x="2" y="1.2" width="2.8" height="9.6" rx="0.9"/><rect x="7.2" y="1.2" width="2.8" height="9.6" rx="0.9"/></svg>,
  stop: <svg viewBox="0 0 12 12" fill="currentColor" aria-hidden="true"><rect x="1.6" y="1.6" width="8.8" height="8.8" rx="1.8"/></svg>,
  play: <svg viewBox="0 0 12 12" fill="currentColor" aria-hidden="true"><path d="M3 1.6v8.8c0 .5.5.8.9.5l6.6-4.4a.6.6 0 0 0 0-1L3.9 1.1c-.4-.3-.9 0-.9.5z"/></svg>,
  copy: <Icon sw={1.3}><rect x="5.2" y="5.2" width="8.4" height="8.4" rx="1.8"/><path d="M10.8 5.2V4a1.7 1.7 0 0 0-1.7-1.7H4.1A1.7 1.7 0 0 0 2.4 4v5a1.7 1.7 0 0 0 1.7 1.7h1.1"/></Icon>,
  folder: <Icon sw={1.3}><path d="M1.9 4.4c0-.7.5-1.2 1.2-1.2h3.1l1.4 1.6h5.3c.7 0 1.2.5 1.2 1.2v5.7c0 .7-.5 1.2-1.2 1.2H3.1c-.7 0-1.2-.5-1.2-1.2z"/></Icon>,
  window: <Icon sw={1.3}><rect x="2" y="3" width="12" height="10" rx="2"/><path d="M2 6h12"/></Icon>,
  power: <Icon sw={1.4}><path d="M8 2.2v5.2"/><path d="M4.6 4.4a5 5 0 1 0 6.8 0"/></Icon>,
  camera: <Icon sw={1.3}><path d="M2.2 5.6c0-.7.5-1.2 1.2-1.2h1.8l1-1.4h3.6l1 1.4h1.8c.7 0 1.2.5 1.2 1.2v6c0 .7-.5 1.2-1.2 1.2H3.4c-.7 0-1.2-.5-1.2-1.2z"/><circle cx="8" cy="8.5" r="2.3"/></Icon>,
  pencil: <Icon sw={1.3}><path d="M3 13.2h10M4 10.6l6.7-6.7 1.6 1.6-6.7 6.7-2.2.6z"/></Icon>,
  lock: <Icon sw={1.3}><rect x="3.6" y="7" width="8.8" height="6.6" rx="1.6"/><path d="M5.6 7V5.2a2.4 2.4 0 0 1 4.8 0V7"/></Icon>,
  waves: <Icon sw={1.3}><circle cx="8" cy="8" r="1" fill="currentColor"/><path d="M5.4 5.4a3.7 3.7 0 0 0 0 5.2M10.6 5.4a3.7 3.7 0 0 1 0 5.2M3.4 3.4a6.5 6.5 0 0 0 0 9.2M12.6 3.4a6.5 6.5 0 0 1 0 9.2"/></Icon>,
  check: <Icon sw={1.6}><path d="M3.2 8.4l3 3 6.6-6.8"/></Icon>,
  alert: <Icon sw={1.4}><circle cx="8" cy="8" r="6.2"/><path d="M8 4.8v3.8"/><circle cx="8" cy="11" r="0.4" fill="currentColor"/></Icon>,
  quote: <Icon sw={1.3}><path d="M2.5 4.5h11M2.5 8h7M2.5 11.5h9"/></Icon>,
  sync: <Icon sw={1.3}><path d="M13 6.4A5.2 5.2 0 0 0 3.6 5M3 9.6a5.2 5.2 0 0 0 9.4 1.4"/><path d="M3.4 2.6V5.2H6M12.6 13.4v-2.6H10"/></Icon>,
  calendar: <Icon sw={1.3}><rect x="2.2" y="3.2" width="11.6" height="10.6" rx="2"/><path d="M2.2 6.6h11.6M5.4 1.8v2.6M10.6 1.8v2.6"/></Icon>,
  cpu: <Icon sw={1.3}><rect x="4" y="4" width="8" height="8" rx="1.4"/><path d="M6.2 1.8V4M9.8 1.8V4M6.2 12v2.2M9.8 12v2.2M1.8 6.2H4M1.8 9.8H4M12 6.2h2.2M12 9.8h2.2"/></Icon>,
  right: <Icon sw={1.4}><path d="M3 8h9M8.6 4.6 12 8l-3.4 3.4"/></Icon>,
};

// The state ring the app draws beside a recording on its way.
const Ring = ({ p }) => (
  <svg className="ring" viewBox="0 0 16 16" aria-hidden="true">
    <circle cx="8" cy="8" r="6" fill="none" stroke={p == null ? "var(--ink-3)" : "var(--hairline-strong)"} strokeWidth="1.6"/>
    {p != null && <circle cx="8" cy="8" r="6" fill="none" stroke="var(--ink)" strokeWidth="1.6" strokeLinecap="round" strokeDasharray={`${(p * 37.7).toFixed(1)} 40`} transform="rotate(-90 8 8)"/>}
  </svg>
);

const Toggle = ({ on: initial = true, label }) => {
  const [on, setOn] = React.useState(initial);
  return <button type="button" role="switch" className="toggle" aria-checked={on} aria-label={label} onClick={() => setOn((v) => !v)}/>;
};

// ---- time helpers ----
const fmtClock = (s) => {
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const ss = String(Math.floor(s % 60)).padStart(2, "0");
  return h ? `${h}:${String(m).padStart(2, "0")}:${ss}` : `${String(m).padStart(2, "0")}:${ss}`;
};
// Times never break across lines ("2:01 AM" stays whole).
const hhmm = (d) => d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }).replace(/\s/g, "\u00a0");

// ---- The recorder: one session shared by the window and the menu bar ----
const SAID_SCRIPT = [
// It loops: Ana's last question leads back into Marta's first line.
  { who: "Marta", tx: "…and retention has been flat since October, which is why I’d rather wait a week." },
  { who: "Ana", tx: "So we ship the mobile build on Friday and keep the retention review for next week." },
  { who: "You", tx: "Agreed. I’ll move the Kubernetes upgrade to Monday so it doesn’t collide with the release." },
  { who: "Marta", tx: "Can you post the OKR dashboard link in Slack after the call?" },
  { who: "You", tx: "Sure. Ana, could you look at the pricing page before Friday?" },
  { who: "Ana", tx: "Yes. Marta, do you still want the retention numbers before we decide?" },
];

// `idle` starts the session stopped, for the menu bar fold.
function useRecorder({ idle = false } = {}) {
  const reduced = usePrefersReducedMotion();
  const [state, setState] = React.useState(idle ? "idle" : "recording");
  const [elapsed, setElapsed] = React.useState(idle ? 0 : 25 * 60 + 31);
  const [armed, setArmed] = React.useState(false);
  const [said, setSaid] = React.useState(idle ? { n: 0, upTo: null } : { n: 3, upTo: 25 * 60 + 2 });
  const [session, setSession] = React.useState(() => {
    const start = new Date(Date.now() - (25 * 60 + 31) * 1000);
    return { title: "Weekly product sync", meta: `Google Meet · with Ana and Marta · started ${hhmm(start)}`, first: true };
  });
  const elapsedRef = React.useRef(elapsed);
  elapsedRef.current = elapsed;

  React.useEffect(() => {
    if (state !== "recording") return undefined;
    const id = setInterval(() => setElapsed((s) => s + 1), 1000);
    return () => clearInterval(id);
  }, [state]);

  React.useEffect(() => {
    if (state !== "recording" || reduced) return undefined;
    const id = setInterval(() => {
      setSaid((s) => ({ n: s.n + 1, upTo: Math.max(0, elapsedRef.current - 14) }));
      setSession((s) => (s.first ? { ...s, first: false } : s));
    }, 7000);
    return () => clearInterval(id);
  }, [state, reduced]);

  React.useEffect(() => {
    if (!armed) return undefined;
    const id = setTimeout(() => setArmed(false), 3000);
    return () => clearTimeout(id);
  }, [armed]);

  const actions = {
    pause: () => setState((s) => (s === "recording" ? "paused" : s)),
    resume: () => setState((s) => (s === "paused" ? "recording" : s)),
    stop: () => {
      if (!armed) { setArmed(true); return; }
      setArmed(false);
      setState("idle");
    },
    stopNow: () => { setArmed(false); setState("idle"); },
    // A meeting name when recording starts from Join and Record.
    record: (meeting) => {
      const t = hhmm(new Date());
      const named = typeof meeting === "string";
      setElapsed(0);
      setSaid({ n: 0, upTo: null });
      setSession({ title: named ? meeting : `Recording ${t}`, meta: named ? `Google Meet · started ${t}` : `Started ${t}`, first: false });
      setArmed(false);
      setState("recording");
    },
  };
  return { state, elapsed, armed, said, session, actions };
}

const saidLines = (said) => {
  const out = [];
  for (let i = Math.max(0, said.n - 3); i < said.n; i += 1) out.push({ key: i, ...SAID_SCRIPT[i % SAID_SCRIPT.length] });
  return out;
};

// The newest line settles in word by word (blur 6 → 0, 3 px, 420 ms, 28 ms apart).
const Settle = ({ text, delay = 0, on }) => {
  if (!on) return text;
  return text.split(/(\s+)/).map((w, i) => (
    /\s+/.test(w) ? w : <span key={i} className="wd" style={{ "--i": i / 2, animationDelay: `calc(${delay}ms + ${i / 2} * 28ms)` }}>{w}</span>
  ));
};

// ---- Toolbar: the Record control ----
const RecordControl = ({ rec, onShowNow }) => {
  const { state, elapsed, armed, actions } = rec;
  if (state === "idle") {
    return (
      <div className="rc">
        <button type="button" className="rc-record" onClick={() => actions.record()} title="Record (⌘R)"><i/>Record</button>
      </div>
    );
  }
  const paused = state === "paused";
  return (
    <div className="rc">
      <div className="rc-live">
        <button type="button" className={`rc-clock ${paused ? "paused" : ""}`} onClick={onShowNow}
          aria-label={paused ? `Paused at ${fmtClock(elapsed)}. Show Now` : `Recording, ${fmtClock(elapsed)}. Show Now`}>
          <LiveMark live={!paused} paused={paused}/>
          <span aria-hidden="true">{fmtClock(elapsed)}</span>
        </button>
        <span className="rc-div" aria-hidden="true"/>
        {paused
          ? <button type="button" className="rc-btn" onClick={actions.resume} aria-label="Resume" title="Resume">{G.play}</button>
          : <button type="button" className="rc-btn" onClick={actions.pause} aria-label="Pause" title="Pause">{G.pause}</button>}
        {armed
          ? <button type="button" className="rc-stop-armed" onClick={actions.stop} aria-label="Stop recording">Stop</button>
          : <button type="button" className="rc-btn" onClick={actions.stop} aria-label="Stop" title="Stop (click twice)">{G.stop}</button>}
      </div>
    </div>
  );
};

// ---- Now ----
const NowPane = ({ rec }) => {
  const reduced = usePrefersReducedMotion();
  const { state, elapsed, said, session, actions } = rec;
  if (state === "idle") {
    return (
      <div className="app-pane">
        <div className="idle-now">
          <Mark size={46} spine="var(--ink-3)"/>
          <h4>Ready when you are</h4>
          <p>MacBook Pro Microphone, and what your Mac plays</p>
          <p className="keyhint"><kbd>⌘R</kbd>to record ·<kbd>⌘.</kbd>to stop</p>
          <p className="recover">Recover Audio Left by a Crash…</p>
        </div>
      </div>
    );
  }
  const paused = state === "paused";
  const lines = saidLines(said);
  return (
    <div className="app-pane">
      <div className="ptitle">
        <div><h3>{session.title}</h3><p>{session.meta}</p></div>
      </div>
      <div className="now-stage">
        <div className={`clock ${paused ? "paused" : ""}`} role="timer" aria-label={`Elapsed ${fmtClock(elapsed)}`}>{fmtClock(elapsed)}</div>
        <div className="now-state">
          <i className={`breath ${paused ? "paused" : ""}`} aria-hidden="true"/>
          {paused ? "Paused. Nothing is being recorded." : "Recording MacBook Pro Microphone and what your Mac plays"}
        </div>
        <LiveTrace live={!paused} lit={!paused}/>
      </div>
      <div className="said" aria-live="polite">
        {lines.length === 0 && <p className="said-empty">Listening. Lines appear here once someone speaks.</p>}
        {lines.map((l, i) => {
          const isNew = i === lines.length - 1;
          const cls = isNew ? "new" : i === 0 && lines.length === 3 ? "old" : "";
          return (
            <div key={l.key} className={`said-line ${cls}`}>
              <span className="who">{l.who}</span>
              <span className={`tx ${isNew && !reduced ? "settle" : ""}`}>
                <Settle text={l.tx} on={isNew && !reduced} delay={session.first ? 900 : 0}/>
              </span>
            </div>
          );
        })}
        {said.upTo != null && lines.length > 0 && <p className="said-foot">Transcribed up to {fmtClock(said.upTo)} · more on the way</p>}
      </div>
    </div>
  );
};

// ---- Transcripts ----
// What the cleanup changed: [cleaned, heard]. The heard words are the
// transcriber's own output (lowercase, no punctuation), as in the app.
const DOC_LINES = [
  { tc: "00:00", who: "Ana Ruiz", parts: ["Okay, I think everyone’s here. Two things today: the mobile release and the retention numbers Marta pulled on Monday."] },
  { tc: "00:19", who: "Marta Alves", parts: ["Retention has been flat since October. Nothing alarming, but I’d rather understand it before we change onboarding again."] },
  { tc: "00:52", who: "You", parts: ["Then let’s not tie the two together. The build is ready; the review can wait a week without costing us anything."] },
  { tc: "07:18", who: "Ana Ruiz", parts: ["So we ship the mobile build on Friday and keep the retention review for next week."], raw: "so we ship the mobile build on friday and keep the retention review for next week" },
  { tc: "07:36", who: "You", parts: ["Agreed. I’ll move the ", ["Kubernetes", "cube ernetes"], " upgrade to Monday so it doesn’t collide with the release."], raw: "agreed i'll move the cube ernetes upgrade to monday so it doesn't collide with the release" },
  { tc: "07:53", who: "Marta Alves", parts: ["Can you post the ", ["OKR dashboard", "okay are dash board"], " link in Slack after the call?"], raw: "can you post the okay are dash board link in slack after the call" },
];

let fixIds = 0;
const Fix = ({ cleaned, heard }) => {
  const [id] = React.useState(() => `heard-${(fixIds += 1)}`);
  return (
    <span className="fix" tabIndex={0} aria-describedby={id}>
      {cleaned}
      <span className="heard" role="tooltip" id={id}>Heard: <b>{heard}</b></span>
    </span>
  );
};

const lineText = (l, original) => (original && l.raw
  ? l.raw
  : l.parts.map((p, i) => (Array.isArray(p) ? <Fix key={i} cleaned={p[0]} heard={p[1]}/> : p)));

const TranscriptsPane = () => {
  const [original, setOriginal] = React.useState(false);
  return (
    <div className="app-pane tr">
      <div className="tr-list" aria-hidden="true">
        <p className="tr-day">Today</p>
        <div className="tr-row on"><div className="t">Weekly product sync<span>15 min</span></div><p className="x">“Okay, I think everyone’s here. Two things today…”</p></div>
        <div className="tr-row"><div className="t">Idea: inbox triage<span>1 min</span></div><p className="x">“Okay, quick idea before I forget it: the inbox…”</p></div>
        <div className="tr-row"><div className="t">Supplier call<span>22 min</span></div><p className="x">“Thanks for making time. We wanted to go over…”</p></div>
        <p className="tr-day">Yesterday</p>
        <div className="tr-row"><div className="t">Hiring loop debrief<span>31 min</span></div><p className="x">“I think the take-home told us more than the…”</p></div>
        <div className="tr-row"><div className="t">Standup<span>9 min</span></div><p className="x">“Nothing blocking on my side, the export job…”</p></div>
      </div>
      <div className="tr-doc">
        <div className="tr-doc-head">
          <h3>Weekly product sync</h3>
        </div>
        <p className="tr-meta">Today, 10:02 · 15 min · Ana, Marta and you</p>
        <p className="tr-note">
          {original ? "What the transcriber heard, before cleanup." : "Cleaned up with Apple Intelligence."}
          <button type="button" className="tr-show" onClick={() => setOriginal(!original)}>{original ? "Show Cleaned" : "Show Original"}</button>
        </p>
        <div className="tr-lines">
          {DOC_LINES.map((l) => (
            <div className="tr-line" key={l.tc}>
              <span className="tc">{l.tc}</span>
              <div><p className="who">{l.who}</p><p className="tx">{lineText(l, original)}</p></div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
};

// ---- iPhone ----
const PhonePane = () => (
  <div className="app-pane ph-pane">
    <div className="ph-sec">
      <h4>Paired</h4>
      <div className="ph-row">{G.iphone}<div className="main"><b>Work iPhone</b><span>Paired Nov 10</span></div><div className="end"><span className="seen"><i/>Last seen 4 minutes ago</span></div></div>
    </div>
    <div className="ph-sec">
      <h4>On the way</h4>
      <div className="ph-row"><Ring p={0.42}/><div className="main"><b>Voice memo — groceries<small>2 min</small></b><span>Work iPhone</span></div><div className="end">Arriving, 42%</div></div>
      <div className="ph-row"><Ring p={0.66}/><div className="main"><b>Walk &amp; talk with Ana<small>9 min</small></b><span>Work iPhone</span></div><div className="end">Transcribing, 66%</div></div>
    </div>
    <div className="ph-sec">
      <h4>Recent</h4>
      <div className="ph-row">{G.check}<div className="main"><b>1:1 with Marta<small>45 min</small></b><span>Work iPhone</span></div><div className="end">Yesterday<button type="button" className="abtn">Open</button></div></div>
      <div className="ph-row"><span className="ico err" aria-label="Couldn’t transcribe">{G.alert}</span><div className="main"><b>Lecture — week 9<small>1 h 30 min</small></b><span>Huske couldn’t read this recording’s audio.</span></div><div className="end"><span className="err">Couldn’t transcribe</span><button type="button" className="abtn">Try Again</button></div></div>
    </div>
    <div className="ph-sec">
      <h4>Receiving</h4>
      <div className="ph-row">{G.waves}<div className="main"><b>Receive recordings from iPhone</b><span>Over your local network, and peer-to-peer Wi‑Fi when you’re away from it.</span></div><div className="end"><Toggle label="Receive recordings from iPhone"/></div></div>
      <div className="ph-row"><span className="ico" aria-hidden="true"><i className="reach"/></span><div className="main"><b>Your iPhone can reach this Mac as “Studio MacBook Pro”</b></div></div>
    </div>
  </div>
);

// ---- Settings (⌘,) ----
const Popup = ({ children }) => <span className="popup">{children}<ChevDown/></span>;
const Row = ({ t, d, c }) => (
  <div className="frow">
    <div className="lab">{t}{d && <small>{d}</small>}</div>
    {c && <div className="ctl">{c}</div>}
  </div>
);
const Group = ({ h, children }) => (
  <React.Fragment>
    {h && <p className="fgroup-h">{h}</p>}
    <div className="fgroup">{children}</div>
  </React.Fragment>
);

const SETTINGS_TABS = [
  { id: "general", label: "General", icon: G.gear },
  { id: "recording", label: "Recording", icon: G.mic },
  { id: "transcription", label: "Transcription", icon: G.quote },
  { id: "sync", label: "Sync", icon: G.sync },
  { id: "calendar", label: "Calendar", icon: G.calendar },
  { id: "engine", label: "Engine", icon: G.cpu },
];

const SettingsBody = ({ tab }) => {
  switch (tab) {
    case "general":
      return (
        <React.Fragment>
          <Group h="Startup">
            <Row t="Open Huske at login" c={<Toggle label="Open Huske at login"/>}/>
            <Row t="Start recording when Huske opens" d="With both on, your Mac records from the moment you log in." c={<Toggle on={false} label="Start recording when Huske opens"/>}/>
          </Group>
          <Group h="Updates">
            <Row t="Check for new versions" d="Once a day Huske asks GitHub for the latest release number. Nothing else is sent, and no audio, transcript or identifier leaves this Mac." c={<Toggle label="Check for new versions"/>}/>
          </Group>
        </React.Fragment>
      );
    case "recording":
      return (
        <React.Fragment>
          <Group h="Sources">
            <Row t="Microphone" c={<Popup>System default</Popup>}/>
            <Row t="Record what your Mac plays" d="Calls and videos, with echo removed from the microphone." c={<Toggle label="Record what your Mac plays"/>}/>
            <Row t="Remove echo" d="Takes what your speakers play out of the microphone, so remote voices aren’t written twice. Headphones don’t need it." c={<Toggle label="Remove echo"/>}/>
          </Group>
          <Group h="Silence and length">
            <Row t="Skip long silences" c={<Toggle label="Skip long silences"/>}/>
            <Row t="Pause that ends a piece" c={<Popup>1 minute</Popup>}/>
            <Row t="Longest piece" c={<Popup>15 minutes</Popup>}/>
          </Group>
          <Group h="Storage">
            <Row t="Keep the audio" c={<Toggle on={false} label="Keep the audio"/>}/>
          </Group>
        </React.Fragment>
      );
    case "sync":
      return (
        <React.Fragment>
          <Group h="Account">
            <Row t="Connected as @you" d="With the Huske Sync app: contents of the repositories you share with it, and nothing else." c={<button type="button" className="abtn">Disconnect</button>}/>
          </Group>
          <Group h="Publishing to">
            <Row t="you/huske-transcripts" d="Private" c={<button type="button" className="abtn">Change…</button>}/>
            <Row t="Sync now" d="Publishes anything new without waiting." c={<button type="button" className="abtn">Sync Now</button>}/>
          </Group>
          <Group h="Read it from your AI tools">
            <Row t="Search over MCP" d="Run huske-mcp on a small server for search that answers while this Mac sleeps." c={<button type="button" className="abtn">Deployment Guide</button>}/>
          </Group>
        </React.Fragment>
      );
    case "calendar":
      return (
        <React.Fragment>
          <Group h="Calendars">
            <Row t={<span className="check"><i style={{ background: "#3B6EA8" }}/>Work</span>} c={<Toggle label="Work calendar"/>}/>
            <Row t={<span className="check"><i style={{ background: "#2B7A52" }}/>Personal</span>} c={<Toggle on={false} label="Personal calendar"/>}/>
          </Group>
          <Group h="Meetings">
            <Row t="Remind me about meetings" d="Click a reminder to join the call. Huske records only when you choose Join and Record or Record Only from its Options." c={<Toggle label="Remind me about meetings"/>}/>
            <Row t="When" c={<Popup>At the start</Popup>}/>
            <Row t="Show the next meeting in the menu bar" d="From 15 minutes before it starts, next to the Huske mark." c={<Toggle on={false} label="Show the next meeting in the menu bar"/>}/>
          </Group>
          <Group h="Transcripts">
            <Row t="Name meetings in transcripts" d="Added to each transcript’s frontmatter, so search finds a meeting by its name. E-mail addresses and call links are never written." c={<Popup>Meeting name</Popup>}/>
          </Group>
        </React.Fragment>
      );
    case "engine":
      return (
        <React.Fragment>
          <Group h="Check setup">
            <Row t={<span className="check"><i/>Microphone</span>} c="Allowed"/>
            <Row t={<span className="check"><i/>What your Mac plays</span>} c="Core Audio tap"/>
            <Row t={<span className="check"><i/>Speech model</span>} c="Downloaded"/>
            <Row t={<span className="check"><i/>Transcripts folder</span>} c="Writable"/>
          </Group>
          <Group h="Engine in use">
            <Row t={`huske ${HUSKE_VERSION}`} d="Found automatically." c={<button type="button" className="abtn">Check Setup</button>}/>
          </Group>
        </React.Fragment>
      );
    default:
      return (
        <React.Fragment>
          <Group h="Speech to text">
            <Row t="Model" d="Locks the language you choose · 14 languages · 941 MB · Downloaded" c={<React.Fragment><span style={{ color: "var(--ink)" }}>Cohere Transcribe 2 Nano</span><button type="button" className="abtn">Change…</button></React.Fragment>}/>
            <Row t="Language" c={<Popup>English</Popup>}/>
            <Row t="Style" d="Leaves out fillers and repetitions." c={<Popup>Clean</Popup>}/>
            <Row t="Unload the model when idle" d="After two idle minutes, so macOS can take its memory back." c={<Toggle label="Unload the model when idle"/>}/>
          </Group>
          <Group h="Cleanup">
            <Row t="Clean up transcripts" d="Fixes punctuation, misheard words and your dictionary’s spellings with Apple Intelligence. The original is always kept." c={<Toggle label="Clean up transcripts"/>}/>
            <Row t="Runs on" c={<Popup>Apple Intelligence</Popup>}/>
          </Group>
          <Group h="Dictionary">
            <div className="chips">{["Kubernetes", "OKR", "Huske", "Marta Alves", "SwiftUI", "Keychain"].map((w) => <span className="chip" key={w}>{w}</span>)}</div>
          </Group>
          <Group h="Corrections">
            <Row t={<span className="pair"><span className="from">cube ernetes</span>{G.right}<span>Kubernetes</span></span>}/>
            <Row t={<span className="pair"><span className="from">okay are</span>{G.right}<span>OKR</span></span>}/>
          </Group>
        </React.Fragment>
      );
  }
};

const SettingsWindow = ({ onClose }) => {
  const [tab, setTab] = React.useState("transcription");
  const ref = React.useRef(null);
  const title = SETTINGS_TABS.find((t) => t.id === tab).label;
  React.useEffect(() => {
    // Focus the window itself, as a dialog does; Tab reaches the tabs from there.
    ref.current?.focus({ preventScroll: true });
    const onKey = (e) => { if (e.key === "Escape") onClose(); };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [onClose]);
  return (
    <div className="settings" ref={ref} role="dialog" tabIndex={-1} aria-label={`Settings, ${title}`}>
      <div className="settings-top">
        <div className="lights"><button type="button" onClick={onClose} aria-label="Close Settings"/><i/><i/></div>
        <h3>{title}</h3>
        <div className="settings-tabs" role="tablist" aria-label="Settings">
          {SETTINGS_TABS.map((t) => (
            <button key={t.id} type="button" role="tab" aria-selected={tab === t.id} onClick={() => setTab(t.id)}>
              {t.icon}{t.label}
            </button>
          ))}
        </div>
      </div>
      <div className="settings-body" role="tabpanel" aria-label={title}>
        <SettingsBody tab={tab}/>
      </div>
    </div>
  );
};

// ---- The menu bar window ----
function useMeetingTimes() {
  return React.useMemo(() => {
    const now = new Date();
    const next = new Date(now.getTime() + 12 * 60000);
    next.setSeconds(0, 0);
    const later = new Date(next);
    later.setMinutes(30, 0, 0);
    later.setHours(later.getHours() + 2);
    const last = new Date(later.getTime() + 2 * 3600000);
    return { next: hhmm(next), later: hhmm(later), last: hhmm(last) };
  }, []);
}

const PopMenu = ({ onOpen, onSettings }) => (
  <React.Fragment>
    <div className="pop-sep"/>
    <div className="pop-menu">
      <button type="button" onClick={onOpen}>{G.window}Open Huske</button>
      <button type="button">{G.folder}Transcripts Folder</button>
      <button type="button" onClick={onSettings}>{G.gear}Settings…<kbd>⌘,</kbd></button>
    </div>
    <div className="pop-sep"/>
    <div className="pop-menu"><button type="button" className="quit">{G.power}Quit Huske<kbd>⌘Q</kbd></button></div>
  </React.Fragment>
);

const MenuWindow = ({ rec, onOpen, onSettings, style, label = "Huske menu" }) => {
  const t = useMeetingTimes();
  const { state, elapsed, said, session, actions } = rec;
  if (state === "idle") {
    return (
      <div className="pop" style={style} role="dialog" aria-label={label}>
        <div className="pop-head"><Mark size={17}/><b>Huske</b><span>Ready</span></div>
        <div className="pop-pad">
          <button type="button" className="pop-start" onClick={() => actions.record()}>
            <span className="disc" aria-hidden="true"><i/></span>
            <span><b>Start Recording</b><span>Microphone &amp; Mac audio</span></span>
            <kbd>⌘R</kbd>
          </button>
        </div>
        <div className="pop-sep"/>
        <p className="pop-lab">Next meeting</p>
        <div className="pop-meet"><div><b>Weekly sync</b><span>{t.next}, in 12 min</span></div></div>
        <div className="pop-pad"><div className="pop-actions">
          <button type="button" className="abtn">Join</button>
          <button type="button" className="abtn" onClick={() => actions.record("Weekly sync")}>Join and Record</button>
        </div></div>
        <p className="pop-lab" style={{ marginTop: 12 }}>Later today</p>
        <div className="pop-later">
          <div><time>{t.later}</time><span>Interview: backend engineer</span></div>
          <div><time>{t.last}</time><span>Call with the architect</span></div>
        </div>
        <PopMenu onOpen={onOpen} onSettings={onSettings}/>
      </div>
    );
  }
  const paused = state === "paused";
  const lines = saidLines(said);
  const latest = lines.length ? lines[lines.length - 1].tx : "Listening. Lines appear here once someone speaks.";
  return (
    <div className="pop" style={style} role="dialog" aria-label={label}>
      <div className="pop-live-title"><b>{session.title}</b><LiveMark live={!paused} paused={paused}/></div>
      <div className={`pop-clock ${paused ? "paused" : ""}`}>{fmtClock(elapsed)}</div>
      <p className="pop-said">{latest}</p>
      <div className="pop-transport">
        {paused
          ? <button type="button" className="pause" onClick={actions.resume}>{G.play}Resume</button>
          : <button type="button" className="pause" onClick={actions.pause}>{G.pause}Pause</button>}
        <button type="button" className="stop" onClick={actions.stopNow}>{G.stop}Stop</button>
      </div>
      <div className="pop-toggles">
        <div>{G.camera}Screenshots<Toggle on={false} label="Screenshots"/></div>
        <div>{G.pencil}Transcript cleanup<Toggle label="Transcript cleanup"/></div>
      </div>
      {session.title !== "Weekly sync" && (
        <React.Fragment>
          <div className="pop-sep"/>
          <p className="pop-lab">Next meeting</p>
          <div className="pop-meet"><div><b>Weekly sync</b><span>{t.next}, in 12 min</span></div><button type="button" className="abtn">Join</button></div>
        </React.Fragment>
      )}
      <PopMenu onOpen={onOpen} onSettings={onSettings}/>
    </div>
  );
};

// ---- The window ----
const PANES = [
  { id: "now", label: "Now", icon: G.waveform },
  { id: "transcripts", label: "Transcripts", icon: G.doc },
  { id: "iphone", label: "iPhone", icon: G.iphone },
];

const MacWindow = ({ rec, pane, setPane, settings, setSettings }) => {
  const recording = rec.state !== "idle";
  return (
    <div className="app">
      <aside className="app-side" aria-label="Huske sidebar">
        <div className="lights" aria-hidden="true"><i/><i/><i/></div>
        {PANES.map((p) => (
          <button key={p.id} type="button" className="side-item" aria-current={pane === p.id ? "page" : undefined} onClick={() => setPane(p.id)}>
            {p.icon}{p.label}
            {p.id === "now" && recording && <span className={`dot ${rec.state === "paused" ? "paused" : ""}`} aria-label={rec.state === "paused" ? "paused" : "recording"}/>}
            {p.id === "iphone" && <span className="badge" aria-label="2 on the way">2</span>}
          </button>
        ))}
        <div className="side-foot">
          <button type="button" className="side-item" aria-expanded={settings} onClick={() => setSettings(true)}>{G.gear}Settings</button>
        </div>
      </aside>
      <div className="app-main">
        <div className="app-bar">
          <div className="bar-title">
            {pane === "now" && <><b>Now</b>{!recording && <span>Nothing is recording</span>}</>}
            {pane === "transcripts" && <><b>Transcripts</b><span>5 recordings</span></>}
            {pane === "iphone" && <><b>iPhone</b><span>Recordings from your iPhone become transcripts</span></>}
          </div>
          <div className="seg pane-switch" role="group" aria-label="Show">
            {PANES.map((p) => <button key={p.id} type="button" aria-pressed={pane === p.id} onClick={() => setPane(p.id)}>{p.label}</button>)}
          </div>
          <div className="bar-items">
            {pane === "now" && recording && <span className="pill-tools" aria-hidden="true"><span>{G.mic}</span><span>{G.info}</span></span>}
            {pane === "transcripts" && <>
              <span className="pill-tools" aria-hidden="true"><span>{G.copy}</span><span>{G.more}</span></span>
              <span className="bar-search" aria-hidden="true">Search</span>
            </>}
            {pane === "iphone" && <span className="pill-tools" aria-hidden="true"><span className="plus">+</span></span>}
            <RecordControl rec={rec} onShowNow={() => setPane("now")}/>
          </div>
        </div>
        {pane === "now" && <NowPane rec={rec}/>}
        {pane === "transcripts" && <TranscriptsPane/>}
        {pane === "iphone" && <PhonePane/>}
      </div>
    </div>
  );
};

const MenuBar = ({ rec, open, setOpen, menus = true, countdown }) => {
  const [now, setNow] = React.useState(() => new Date());
  React.useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 15000);
    return () => clearInterval(id);
  }, []);
  const state = rec.state === "idle" ? "idle" : rec.state === "paused" ? "paused" : "recording";
  return (
    <div className="menubar">
      {menus && <span className="app-name">Huske</span>}
      {menus && <span className="menus" aria-hidden="true"><span>File</span><span>Edit</span><span>View</span><span>Window</span><span>Help</span></span>}
      <div className="right">
        <button type="button" className="mb-item" aria-expanded={open} aria-label={`Huske menu, ${state === "idle" ? "not recording" : state}`}
          onClick={() => setOpen((o) => !o)}>
          <MenuGlyph state={state}/>
          {countdown && <span className="count-text">{countdown}</span>}
        </button>
        <time dateTime={now.toISOString()}>{now.toLocaleString([], { weekday: "short", hour: "numeric", minute: "2-digit" })}</time>
      </div>
    </div>
  );
};

const MacStage = () => {
  const light = useLight();
  const rec = useRecorder();
  const [pane, setPane] = React.useState("now");
  const [settings, setSettings] = React.useState(false);
  const [menu, setMenu] = React.useState(false);
  const closeSettings = React.useCallback(() => setSettings(false), []);
  return (
    <React.Fragment>
      <div className="stage" data-light={light} role="group" aria-label="A working replica of Huske.app, recording a meeting">
        <Scene id="hero"/>
        <MenuBar rec={rec} open={menu} setOpen={setMenu}/>
        {menu && <MenuWindow rec={rec} style={{ right: 96 }} onOpen={() => { setMenu(false); setPane("now"); }} onSettings={() => { setMenu(false); setSettings(true); }}/>}
        <div className="win">
          <MacWindow rec={rec} pane={pane} setPane={setPane} settings={settings} setSettings={setSettings}/>
          {settings && <SettingsWindow onClose={closeSettings}/>}
        </div>
      </div>
      <p className="stage-note fine">A working replica of Huske.app. Pause, stop, open Settings or the menu bar. The meeting is made up.</p>
    </React.Fragment>
  );
};

const Hero = () => (
  <section className="hero" id="top" aria-labelledby="hero-title">
    <div className="page">
      <h1 className="display" id="hero-title">Everything said, quietly kept.</h1>
      <div className="hero-row">
        <p className="lede">Huske listens to your Mac and your iPhone and writes down what was said, on your Mac, as files you own.</p>
        <div className="hero-get" id="hero-get">
          <div className="actions">
            <a className="btn btn-ink btn-lg" href={APP_DOWNLOAD_URL}><DownloadGlyph/>Download for Mac</a>
            <a className="link" href={IOS_APP_STORE_URL}>Get it for iPhone</a>
          </div>
          <p className="fine hero-fine">Free and open source · v{HUSKE_VERSION} · macOS 14 or later, Apple silicon</p>
        </div>
      </div>
    </div>
    <MacStage/>
  </section>
);

Object.assign(window, {
  Hero, Scene, useLight, useRecorder, MenuBar, MenuWindow, Fix, LiveTrace, LiveMark, G, Ring, Toggle, fmtClock,
});
