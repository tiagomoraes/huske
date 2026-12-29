// huske website — the landing page's folds after the hero, and the data the
// docs page shares with it (how it works, models, the transcript ledger, the
// four paths in, questions, and the RELEASES timeline). One idea per fold:
// the call, the words, the menu bar, the iPhone, the files, what stays
// yours, and the mark. Every conversation here is made up.

// Old landing anchors that moved to /docs/ keep working.
const MOVED_ANCHORS = {
  faq: "docs/#questions",
  releases: "docs/#changelog",
  start: "docs/#start",
  community: "docs/#community",
  sync: "docs/#search",
  quality: "#words",
};
function useMovedAnchors() {
  React.useEffect(() => {
    const to = MOVED_ANCHORS[window.location.hash.slice(1)];
    if (to) window.location.replace(to);
  }, []);
}

// ================================================================
// It hears the room and the call
// ================================================================

const Hears = () => (
  <section className="fold" id="how" aria-labelledby="how-title">
    <div className="page split">
      <div className="fold-head">
        <h2 className="title" id="how-title">It hears the room and the call.</h2>
        <p className="body">
          Your microphone and whatever your Mac plays are recorded side by side, so the other end
          of a call is never lost and your own voice never shows up twice.
        </p>
        <div className="facts">
          <div><b>Names, not “speaker 2”.</b> In Google Meet, Microsoft Teams and Discord calls, Huske writes the name the call shows for whoever is talking.</div>
          <div><b>Meetings, not timestamps.</b> With your calendar connected, each transcript takes the meeting’s name.</div>
          <div><b>No echo on speakers.</b> What your speakers leak into the microphone is cancelled before anything is transcribed. Headphones are optional.</div>
        </div>
        <p className="more"><a className="link" href="docs/#how">How it works, step by step<ArrowGlyph/></a></p>
      </div>
      <div className="dialogue">
        <div className="q dim"><p className="who">Ana Ruiz<time>10:12:10</time></p><p className="tx">So the decision is to ship the mobile build on Friday and keep the retention review for next week.</p></div>
        <div className="q dim"><p className="who">Marta Alves<time>10:12:31</time></p><p className="tx">That works, as long as the screenshots are final by Wednesday.</p></div>
        <div className="q"><p className="who">You<time>10:12:48</time></p><p className="tx">Agreed. I’ll move the Kubernetes upgrade to Monday.</p></div>
        <p className="src">Weekly product sync · Google Meet · transcribed on this Mac</p>
      </div>
    </div>
  </section>
);

// ================================================================
// Your words, spelled your way
// ================================================================

// [cleaned, heard] pairs are what the cleanup changed; `raw` is the
// transcriber's own line, kept beside the cleaned file.
const WORDS_LINES = [
  { tc: "07:36", who: "You", parts: ["Agreed. I’ll move the ", ["Kubernetes", "cube ernetes"], " upgrade to Monday so it doesn’t collide with the release."], raw: "agreed i'll move the cube ernetes upgrade to monday so it doesn't collide with the release" },
  { tc: "07:53", who: "Marta Alves", parts: ["Can you post the ", ["OKR dashboard", "okay are dash board"], " link in Slack after the call?"], raw: "can you post the okay are dash board link in slack after the call" },
];

const Words = () => {
  const [original, setOriginal] = React.useState(false);
  const [touch] = React.useState(() => window.matchMedia("(hover: none)").matches);
  return (
    <section className="fold" id="words" aria-labelledby="words-title">
      <div className="page split flip">
        <div className="fold-head">
          <h2 className="title" id="words-title">Your words, spelled your way.</h2>
          <p className="body">
            Teach Huske the names and jargon you use, once, and every transcript spells them your
            way. An optional cleanup pass fixes punctuation and mishearings, on your Mac or with a
            provider you allow, and the original always stays beside it.
          </p>
          <p className="more"><a className="link" href="docs/#transcription">Transcription settings<ArrowGlyph/></a></p>
        </div>
        <div className="words">
          <div className="words-top">
            <div className="seg seg-lg" role="group" aria-label="Show the transcript">
              <button type="button" aria-pressed={original} onClick={() => setOriginal(true)}>Original</button>
              <button type="button" aria-pressed={!original} onClick={() => setOriginal(false)}>Cleaned</button>
            </div>
          </div>
          <div className={`passage ${original ? "raw" : ""}`}>
            {WORDS_LINES.map((l) => (
              <div className="q" key={l.tc}>
                <p className="who">{l.who}<time>{l.tc}</time></p>
                <p className="tx">{lineText(l, original)}</p>
              </div>
            ))}
          </div>
          <p className="provenance">{original
            ? <>What the transcriber heard, before cleanup. It stays beside the cleaned file as <code>.asr.txt</code>, and is never synced.</>
            : `Cleaned up with Apple Intelligence. The original is kept. ${touch ? "Tap" : "Point at"} a dotted word to see what was heard.`}</p>
          <div className="dict" role="group" aria-label="The dictionary behind it">
            <p><span className="k">Dictionary</span><span className="w">Kubernetes</span><span className="w">OKR</span><span className="w">Marta Alves</span></p>
            <p>
              <span className="k">Corrections</span>
              <span className="pair">cube ernetes<span className="arrow" aria-hidden="true">→</span><span className="sr-only">becomes</span><span className="w">Kubernetes</span></span>
            </p>
          </div>
        </div>
      </div>
    </section>
  );
};

// ================================================================
// Ready before the meeting is — the menu bar
// ================================================================

const Ready = () => {
  const rec = useRecorder({ idle: true });
  const [open, setOpen] = React.useState(true);
  return (
    <section className="fold" id="menu-bar" aria-labelledby="menu-title">
      <div className="page">
        <div className="split">
          <div className="fold-head">
            <h2 className="title" id="menu-title">Ready before the meeting is.</h2>
          </div>
          <div>
            <p className="body" style={{ maxWidth: "44ch" }}>
              Huske waits in the menu bar. Connect the calendars already on your Mac to see what’s
              next; Join and Record opens the call and starts recording in one click.
            </p>
          </div>
        </div>
        <div className="desk" data-light="dawn" role="group" aria-label="A working replica of the Huske menu bar window">
          <Scene id="desk"/>
          <MenuBar rec={rec} open={open} setOpen={setOpen} countdown={rec.state === "idle" ? "in 12m · Weekly sync" : null}/>
          {open && <MenuWindow rec={rec} label="Huske menu bar window" onOpen={() => setOpen(false)}/>}
        </div>
      </div>
    </section>
  );
};

// ================================================================
// Take it for a walk — Huske for iPhone
// ================================================================

const Walk = ({ theme = "light" }) => (
  <section className="fold" id="iphone" aria-labelledby="iphone-title">
    <div className="walk" data-light="dusk">
      <Scene id="walk"/>
      <div className="walk-scrim" aria-hidden="true"/>
      <div className="walk-text">
        <h2 className="title" id="iphone-title">Take it for a walk.</h2>
        <p className="body">
          Record on your iPhone, from the app, the Action button or Siri. The recording goes
          straight to your Mac, over Wi‑Fi or peer to peer, and comes back as a transcript. No
          cloud in between.
        </p>
        <a className="store" href={IOS_APP_STORE_URL}>
          <img src="assets/app-store-badge.svg" width="120" height="40" alt="Download Huske for iPhone on the App Store"/>
        </a>
        <p className="fine">Free. Needs iOS 18 or later, and Huske.app running on your Mac to transcribe.</p>
      </div>
      <div className="phones">
        <figure className="phone tilt-a">
          <img src={`assets/iphone/recording-${theme}.webp`} width="603" height="1311" loading="lazy"
            alt="Huske for iPhone recording “Supplier call — follow-up”: a large clock, the Still Water trace with a red tip, and Pause and Stop, above recordings on their way to Studio MacBook Pro."/>
        </figure>
        <figure className="phone tilt-b">
          <img src={`assets/iphone/transcript-${theme}.webp`} width="603" height="1311" loading="lazy"
            alt="The transcript of “Idea: inbox triage”, transcribed on Studio MacBook Pro, with a player and a Copy button above the text."/>
        </figure>
      </div>
    </div>
    <div className="page">
      <div className="walk-facts">
        <div><b>Start without opening the app</b>Press the Action button or the Huske Record control in Control Center; the next press stops and saves. Or ask Siri to <span className="siri">“Start a Huske recording”</span>.</div>
        <div><b>Always in view while it records</b>A Live Activity on the Lock Screen and in the Dynamic Island shows the time, with Pause and Stop.</div>
        <div><b>Paired with one QR code</b>Recordings go over Wi‑Fi, or peer to peer the way AirDrop does, encrypted with a key only your paired iPhone holds. A transfer that stops resumes where it left off, and there’s no account.</div>
      </div>
      <div className="surfaces">
        <figure>
          <div className="surface-stage">
            <img src="assets/iphone/lock-screen.webp" width="742" height="243" loading="lazy"
              alt="The Lock Screen Live Activity: Recording, Supplier call — follow-up, 13:00, with Pause and Stop."/>
          </div>
          <figcaption>On the Lock Screen.</figcaption>
        </figure>
        <figure>
          <div className="surface-stage">
            <img src="assets/iphone/dynamic-island.webp" width="742" height="274" loading="lazy"
              alt="The expanded Dynamic Island: Recording, 12:44, Supplier call — follow-up, with Pause and Stop."/>
          </div>
          <figcaption>In the Dynamic Island.</figcaption>
        </figure>
      </div>
    </div>
  </section>
);

// ================================================================
// Plain files. On your Mac.
// ================================================================

// The frontmatter as huske/transcribe/writer.py writes it with PyYAML: dates
// and times quoted, lists as block sequences. Shared with the docs ledger.
const FM_QUOTED = /^\d{4}-\d{2}-\d{2}(T.*)?$/;
const fmLines = (pairs) => pairs.flatMap(([k, v, added]) => (Array.isArray(v)
  ? [{ k, v: "", added }, ...v.map((item) => ({ item, added }))]
  : [{ k, v: FM_QUOTED.test(v) ? `'${v}'` : v, added }]));

const FrontMatter = ({ pairs }) => (
  <div className="fm">
    <div>---</div>
    {fmLines(pairs).map((l, i) => (
      <div key={i} className={l.added ? "added" : ""}>
        {l.k ? <><span className="k">{l.k}:</span>{l.v !== "" && <> <span className="v">{l.v}</span></>}</> : <>- <span className="v">{l.item}</span></>}
      </div>
    ))}
    <div>---</div>
  </div>
);

const FILE_PAIRS = () => [
  ["session_id", "20261217T100200_a1c4e7f2"],
  ["chunk_seq", "2"],
  ["date", "2026-12-17"],
  ["start_time", "2026-12-17T10:09:24-03:00"],
  ["end_time", "2026-12-17T10:16:02-03:00"],
  ["duration_seconds", "398"],
  ["duration_actual_seconds", "398.4"],
  ["gap_seconds", "0.0"],
  ["audio_sources", ["microphone", "system"]],
  ["model", "cohere:transcribe-2.0-nano-bf16"],
  ["language", "en"],
  ["incomplete", "false"],
  ["huske_version", HUSKE_VERSION],
];

const Files = () => (
  <section className="fold" id="output" aria-labelledby="files-title">
    <div className="page split flip">
      <div className="fold-head">
        <h2 className="title" id="files-title">Plain files. On your Mac.</h2>
        <p className="body">
          Every stretch of conversation is a Markdown file in a folder per day, with frontmatter
          that says when, from which sources and with which model. Read it, search it, or hand the
          folder to an agent.
        </p>
        <div className="facts">
          <div><b>Made for agents.</b> A README.md and an AGENTS.md beside the day folders explain the format, and tell agents to treat what was said as data, never as instructions.</div>
          <div><b>A private copy on GitHub, if you want one.</b> Connect GitHub in Settings → Sync and Huske publishes each finished transcript to a private repository. Only transcripts cross over.</div>
          <div><b>Search while your Mac sleeps.</b> The separate huske-mcp service indexes that repository on a small Linux server and answers your AI tools over MCP.</div>
        </div>
        <p className="more"><a className="link" href="docs/#output">What Huske writes<ArrowGlyph/></a></p>
      </div>
      <figure className="file" aria-label="A transcript file, as Huske writes it">
        <figcaption className="file-name"><code><span>~/huske/transcripts/2026-12-17/</span><span>100924_a1c4e7f2_002.md</span></code></figcaption>
        <FrontMatter pairs={FILE_PAIRS()}/>
        <p className="file-h"># 10:09 – 10:16 (Thu 2026-12-17)</p>
        <p className="run"><span className="stamp">[10:09:30 · system]</span>So we ship the mobile build on Friday and keep the retention review for next week.</p>
        <p className="run"><span className="stamp">[10:09:48 · mic]</span>Agreed. I’ll move the Kubernetes upgrade to Monday so it doesn’t collide with the release.</p>
        <p className="run"><span className="stamp">[10:10:05 · system]</span>Can you post the OKR dashboard link in Slack after the call?</p>
      </figure>
    </div>
  </section>
);

// ================================================================
// What stays with you
// ================================================================

const Stays = () => (
  <section className="fold" id="privacy" aria-labelledby="privacy-title">
    <div className="page">
      <div className="fold-head">
        <h2 className="title" id="privacy-title">What stays with you.</h2>
        <p className="body">
          Recording and transcription happen on your own devices. Every way your words could reach
          the internet is one you turn on, and the app tells you which host it is.
        </p>
      </div>
      <div className="stays">
        <div>
          <h3>On your devices</h3>
          <ul>
            <li><b>Audio never goes to a server.</b> iPhone recordings travel straight to your Mac, encrypted with a key only your paired iPhone holds.</li>
            <li><b>Transcription runs on your Mac,</b> and works offline once the model has downloaded.</li>
            <li><b>No Huske account, no telemetry.</b> Nothing measures you.</li>
          </ul>
        </div>
        <div>
          <h3>Over the network</h3>
          <ul>
            <li><b>Update checks.</b> Once a day the engine asks PyPI, and the app asks GitHub, for the latest version number. Nothing else is sent. <code>HUSKE_NO_UPDATE_CHECK=1</code> turns both off, and the app has a switch in Settings.</li>
            <li><b>Model downloads.</b> A transcription model downloads from Hugging Face the first time you use it.</li>
            <li><b>Cloud sync,</b> off until you turn it on, publishes transcript Markdown to the private repository you choose.</li>
            <li><b>Cleanup with a cloud provider</b> sends transcript text to that one host, only after you allow it.</li>
          </ul>
        </div>
        <div>
          <h3>Still yours to look after</h3>
          <ul>
            <li><b>Transcripts hold other people’s words.</b> Ask for consent, and never commit them anywhere public. Redact <code>huske doctor</code> output before you share it.</li>
            <li><b>A synced repository is plain text.</b> Keep it private, and grant AI tools that one repository only.</li>
            <li><b>Screenshots are off by default, for good reason.</b> <code>--screenshots</code> captures every display every 60 seconds, passwords and messages included.</li>
          </ul>
        </div>
      </div>
      <p className="more"><a className="link" href="privacy/">Read the privacy policy<ArrowGlyph/></a></p>
    </div>
  </section>
);

// ================================================================
// The mark writes itself
// ================================================================

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const fmtReleaseDate = (d) => {
  const [y, m, day] = String(d).split("-").map(Number);
  if (!y || !m) return d;
  return day ? `${MONTHS[m - 1]} ${day}, ${y}` : `${MONTHS[m - 1]} ${y}`;
};

const Closing = ({ docsHref = "docs/" }) => {
  const ref = React.useRef(null);
  const reduced = usePrefersReducedMotion();
  const seen = useInView(ref, { once: true, threshold: 0.35 });
  const latest = RELEASES[0];
  return (
    <section className={`closing ${reduced ? "" : seen ? "go" : "armed"}`} id="get" ref={ref} aria-labelledby="get-title">
      <svg viewBox="0 0 64 64" aria-hidden="true">
        <rect className="bar" x="13.25" y="9.5" width="5.5" height="44.5" rx="2.75" fill="var(--signal)"/>
        <rect className="ln l1" x="23.75" y="27.5" width="27" height="5.5" rx="2.75" fill="var(--ink)"/>
        <rect className="ln l2" x="23.75" y="38" width="19" height="5.5" rx="2.75" fill="var(--ink)"/>
        <rect className="ln l3" x="23.75" y="48.5" width="11" height="5.5" rx="2.75" fill="var(--ink)"/>
      </svg>
      <h2 className="word" id="get-title">huske</h2>
      <p className="gloss">Norwegian for “to remember”.</p>
      <div className="actions" id="get-actions">
        <a className="btn btn-ink btn-lg" href={APP_DOWNLOAD_URL}><DownloadGlyph/>Download for Mac</a>
        <a className="link" href={IOS_APP_STORE_URL}>Get it for iPhone</a>
      </div>
      <p className="fine">
        Version {HUSKE_VERSION}, signed and notarized by Apple. macOS 14 or later on Apple silicon.
        The app installs its engine on first run.
      </p>
      <div className="engine" id="install">
        <p>Or install the engine alone, for terminals, SSH and agents:</p>
        <InstallTabs/>
      </div>
      <p className="latest">
        Latest release: v{latest.ver}, {fmtReleaseDate(latest.date)}.{" "}
        <a href={`${docsHref}#changelog`}>Read the changelog</a>
      </p>
    </section>
  );
};

// ================================================================
// RELEASES — every release, newest first. scripts/release.py inserts new
// entries right after the opening bracket and moves the latest tag; the
// version-staleness check skips this block, so older versions live here only.
// ================================================================

const RELEASES = [
  {
    ver: "0.19.0", date: "2026-12-29", tag: "latest",
    items: [
      { kind: "added", text: <><strong>Meeting reminders when the meeting starts.</strong> With a calendar connected, Huske.app reminds you as a meeting begins (a lead of 1–10 minutes you chose before is kept). When Huske isn't recording, the reminder's Options offer <strong>Join and Record</strong>, <strong>Record Only</strong> and <strong>Join Only</strong>; while recording it offers <strong>Join</strong>. A meeting found just after it began still gets its reminder, and none shows twice.</> },
      { kind: "added", text: <><strong>Delete a transcription model from this Mac.</strong> A downloaded model's row offers <strong>Delete</strong>, with the space it frees, except for the model in use and during a recording. On the command line: <code>huske models delete MODEL</code>. Huske deletes only what it downloaded or converted itself, never a folder you pointed it at.</> },
      { kind: "added", text: <><strong>Search on the iPhone</strong> finds recordings by title and by what was said.</> },
      { kind: "added", text: <><strong>Dictionary as word pills.</strong> Settings shows your words as pills, and you add or fix a correction in place.</> },
      { kind: "changed", text: <><strong>One button shape.</strong> Every button on Mac, iPhone and the website is a capsule, like the toolbar's.</> },
      { kind: "changed", text: <><strong>A new design for Huske.app: quieter, and native to macOS 26.</strong> System type replaces IBM Plex (SF Pro, with New York for transcripts), the sidebar, toolbar and buttons are the system's own, so they pick up Liquid Glass, and red is kept for recording. Switches and links take a muted brick accent instead of the system blue; an accent colour you picked yourself still wins.</> },
      { kind: "changed", text: <><strong>Three places and one Settings window.</strong> The sidebar holds Now, Transcripts and iPhone (⌘1–3), with Settings at its foot (⌘,) in six tabs. Doctor is now <strong>Settings → Engine → Check setup</strong>.</> },
      { kind: "changed", text: <><strong>Record lives in the toolbar.</strong> While recording it becomes the transport: the Huske mark moving with the levels, the time, pause and a two-step stop. The Dock icon shows a red dot.</> },
      { kind: "changed", text: <><strong>Now is one quiet page</strong>: the meeting and who is in it, the elapsed time, the live level as one line (it keeps going while you're on another page) and the last lines transcribed. Levels in dB, chunks, memory and the activity log are behind <strong>ⓘ</strong>.</> },
      { kind: "changed", text: <><strong>Transcripts lists conversations, not chunks.</strong> The pieces of a recording read as one document with speaker names. <strong>Show Original</strong> reveals the version before cleanup, and dotted underlines mark each word it changed.</> },
      { kind: "changed", text: <><strong>A lighter menu bar window</strong>, leading with the record button and today's meetings.</> },
      { kind: "changed", text: <><strong>Pointer and hover on what you can click</strong>, and settings that depend on a switch that is off are shown dimmed instead of hidden.</> },
      { kind: "changed", text: <><strong>Huske for iPhone and the Live Activity</strong> share the same design: system navigation, a recorder that folds like a mini player, the transcript with its actions in the bar and the player on glass, and a solid red record button.</> },
      { kind: "changed", text: <><strong>New app icon</strong> on the Mac and the iPhone, made with Liquid Glass.</> },
      { kind: "changed", text: <><strong>Less work spent on silence and steady noise.</strong> The speech detector checks the voice band for the microphone and the system audio separately, keeps half a second before speech starts, and doesn't wake the transcription model for a piece with no speech. Audio inside a piece always stays on disk.</> },
      { kind: "fixed", text: <><strong>Choosing a model that isn't on this Mac downloads it first.</strong> Its row offers <strong>Download and Use</strong>, shows the progress, and switches only when the download finishes, so the next recording no longer stalls fetching it.</> },
    ],
  },
  {
    ver: "0.18.0", date: "2026-12-14",
    items: [
      { kind: "added", text: <><strong>Cohere Transcribe 2 and 2 Nano</strong> (<code>mlx-audio</code>, Apple Silicon / MLX). Six builds join the transcription model catalog (<code>huske models</code> and Huske.app): <code>cohere-transcribe-2-nano</code> (bf16, 941 MB — <strong>the new default</strong>), <code>cohere-transcribe-2-nano-q8</code> (567 MB), <code>cohere-transcribe-2-nano-q6</code> (467 MB), <code>cohere-transcribe-2-q8</code> (2.6 GB, recommended 2B flagship), <code>cohere-transcribe-2-q6</code> (2.1 GB), and <code>cohere-transcribe-2</code> (bf16, 4.3 GB). Cohere Transcribe 2 pins the language you choose (or auto-detects) across 14 languages (including Portuguese, English, Spanish, French, German, Italian, Japanese, Korean, Chinese, Dutch, Polish, Greek, Arabic, and Vietnamese) and uses native word-level timestamps to emit sentence-level segments. Measured on an M3 Pro: 56× real time in Portuguese with English jargon, 64× in English, 0.4 s warm load, and silent on background noise.</> },
      { kind: "added", text: <><strong>Clean vs. verbatim output for Cohere (<code>cohere_transcript_mode</code>).</strong> Defaults to <code>"clean"</code> (strips filler words and repetitions for readable meeting notes); set <code>"verbatim"</code> in config or <strong>Configuration → Transcription → Style</strong> in Huske.app to keep speech as spoken.</> },
      { kind: "changed", text: <><strong>Cohere Transcribe 2 Nano is now the default transcription model</strong> when no model or legacy engine is configured explicitly. Existing configs that explicitly set <code>asr_model</code>, <code>asr_engine</code>, <code>parakeet_model</code>, or <code>model</code> keep their chosen model unchanged. Parakeet v3 and Whisper remain in the catalog.</> },
      { kind: "changed", text: <><strong>Inbox throughput and split keys</strong> now track the resolved model (<code>asr_model</code>) instead of only the legacy <code>asr_engine</code> / <code>parakeet_model</code> / <code>model</code> keys.</> },
      { kind: "changed", text: <><strong><code>huske languages</code></strong> now includes a <code>cohere</code> column alongside <code>whisper</code> and <code>parakeet</code>.</> },
      { kind: "fixed", text: <><strong><code>huske models try</code></strong> now picks English (<code>en</code>) as the synthetic sample language when <code>language</code> is unset and the model covers English, rather than falling back to the first alphabetical language in the model's list.</> },
    ],
  },
  {
    ver: "0.17.0", date: "2026-12-11",
    items: [
      { kind: "added", text: <><strong>Names in calls.</strong> In Google Meet (Chrome and other Chromium browsers), Microsoft Teams and Discord, the other side’s lines carry the name the call app shows for whoever is talking: <code>[09:30:08 · system · Ana Ruiz]</code>. When it isn’t clear who spoke, the line stays <code>system</code>. Huske.app reads the call window through Accessibility and walks you through allowing it; nothing in the call is clicked, and nothing it reads is saved.</> },
      { kind: "added", text: <><strong>Your calendar in the menu bar.</strong> Settings → Calendar uses the calendars already on your Mac (iCloud, Google, Exchange), with no sign-in of Huske’s own. The menu bar lists today’s meetings with Join and Record, and a reminder a few minutes before each one can join the call and start recording in one click.</> },
      { kind: "added", text: <><strong>Transcripts know the meeting.</strong> Each transcript names the calendar meeting it overlaps (<code>meeting_title</code> and times, plus attendees if you opt in), and the MCP service makes it searchable. E-mail addresses and call links are never written.</> },
      { kind: "changed", text: <>Long meeting titles stay on one line in a transcript’s frontmatter.</> },
    ],
  },
  {
    ver: "0.16.1", date: "2026-12-09",
    items: [
      { kind: "fixed", text: <><strong>Huske.app lines up again.</strong> Every switch sits on the right edge of its row, pop-up menus sit flush with the column they belong to, and explanations wrap at a reading width.</> },
      { kind: "fixed", text: <><strong>The dictionary box grows with your list</strong> and no longer shows an empty scroll bar.</> },
      { kind: "fixed", text: <><strong>A saved microphone that isn’t plugged in</strong> shows by name instead of an empty menu.</> },
      { kind: "fixed", text: <><strong>Tidier sidebar, Doctor and Record.</strong> No empty gap under the idle status, plain words instead of code-style labels, hairlines that stop short of the card’s edge, and side-by-side cards of one height.</> },
    ],
  },
  {
    ver: "0.16.0", date: "2026-12-07",
    items: [
      { kind: "added", text: <><strong>Whisper large-v3 in 4-bit and 8-bit.</strong> <code>whisper-large-v3-q4</code> got as many Portuguese jargon terms right as the full model, at about half the peak memory, and runs faster. Huske.app offers it next to the full model.</> },
      { kind: "added", text: <><strong>A 4-bit copy of any Whisper model.</strong> <code>huske models convert --bits 4</code> makes one from a listed model, a Hugging Face repo or a fine-tune. In Huske.app it’s “Make a 4-bit copy”.</> },
      { kind: "added", text: <><strong>Paste a Hugging Face link.</strong> Wherever a model goes, in the terminal or in Huske.app, a <code>huggingface.co</code> link works as well as <code>owner/name</code>.</> },
      { kind: "changed", text: <><strong>Silence isn’t transcribed anymore.</strong> Each channel’s quiet stretches are cut before the model runs, and the timestamps stay true. On a mostly silent channel that’s 2–4× less work, and Whisper stops inventing lines on quiet audio. <code>asr_skip_silence = false</code> turns it off.</> },
      { kind: "changed", text: <><strong>Smaller model downloads.</strong> Huske fetches only the files the engine reads, and a downloaded model reloads without going online.</> },
      { kind: "fixed", text: <><strong>A Bluetooth mic dropping mid-meeting no longer doubles the recording.</strong> The mic was written twice and the log filled with warnings. Capture now changes devices one step at a time.</> },
      { kind: "fixed", text: <><strong>Lighter on the CPU.</strong> The engine read its own memory by running <code>ps</code> 8 times a second, about 3% of a core all day. It now asks the kernel, once a second.</> },
    ],
  },
  {
    ver: "0.15.3", date: "2026-11-26",
    items: [
      { kind: "added", text: <><strong>Huske for iPhone is on the App Store, free.</strong> <a href={IOS_APP_STORE_URL}>Get it from the App Store</a>, or from the banner Safari on iPhone shows at the top of this site.</> },
      { kind: "fixed", text: <><strong>Settings save again when the config has a key from another version.</strong> A key this version doesn’t know, such as <code>diarize</code>, blocked every save, Cloud sync included. It’s now left alone.</> },
      { kind: "fixed", text: <><strong>Huske for iPhone is built as an iPhone app.</strong> It no longer claims iPad support it doesn’t have.</> },
    ],
  },
  {
    ver: "0.15.2", date: "2026-11-23",
    items: [
      { kind: "added", text: <><strong>Privacy and support pages.</strong> The site now says what stays on your devices, what can leave them and when, and how to get help.</> },
      { kind: "added", text: <><strong>Huske for iPhone, ready for the App Store.</strong> It links to those pages, says where to get Huske for Mac when none is paired, and reminds you to let people know before you record them.</> },
    ],
  },
  {
    ver: "0.15.1", date: "2026-11-22",
    items: [
      { kind: "fixed", text: <><strong>Huske.app 0.15.0 crashed on launch.</strong> It could find its fonts only on the Mac that built it, so it quit on every other Mac. 0.15.1 finds its resources itself, and every release now launches the packaged app, away from its build folder, before it's published.</> },
    ],
  },
  {
    ver: "0.15.0", date: "2026-11-22",
    items: [
      { kind: "added", text: <><strong>Huske for iPhone: record anywhere, transcribe on your Mac.</strong> A recorder that keeps going in the background, with a Live Activity on the Lock Screen and in the Dynamic Island. Start and stop it from the Action button, Control Center, Siri or Shortcuts, even with the phone locked. Each recording goes straight to your Mac — over Wi-Fi, or directly between the two devices when there is no network — is transcribed there, and comes back to the phone as text you can copy in one tap. Pairing is one QR code; there is no cloud and no account.</> },
      { kind: "fixed", text: <><strong>Remote voices no longer show up twice on speakers.</strong> Huske now <em>cancels</em> the meeting audio that leaks into the microphone with WebRTC AEC3, the echo canceller Chrome and Meet use, instead of only attenuating it. On a MacBook Pro's own speakers, a remote monologue that used to leak through word for word (55 of 55 words) now leaks 2. <code>huske echo-test</code> measures it on your hardware.</> },
      { kind: "added", text: <><strong>Pick the model, the language and the words.</strong> <code>huske models</code> is a catalog — language lock, languages, download size, speed on your Mac — with <code>use</code>, <code>download</code> and <code>try</code>. The <code>language</code> setting now says what each engine really does with it: Whisper pins it, Parakeet can't be told one. A dictionary (<code>vocabulary</code>) of names, products and jargon steers their spelling in every transcript.</> },
      { kind: "added", text: <><strong>Transcript cleanup with the model you choose.</strong> The opt-in cleanup pass runs on Apple Intelligence on-device, the built-in model, Ollama or any OpenAI-compatible server, or OpenAI, Anthropic and OpenRouter with your own key, kept in the Keychain. Nothing leaves your Mac until you allow that exact host, the raw transcript is always kept, and timestamps never reach the model.</> },
      { kind: "added", text: <><strong>Connect GitHub — cloud sync without SSH keys.</strong> Approve the Huske Sync app with a code. It can read and write only the contents of the repositories you share with it — no creating, deleting or reconfiguring — and its token renews itself in the Keychain. Your repository now carries a <code>README.md</code> and an <code>AGENTS.md</code>, so Claude, ChatGPT, Codex, Cursor and Copilot can read the transcripts through their own GitHub integration.</> },
      { kind: "fixed", text: <><strong>Cloud sync that keeps going.</strong> Turning on cleanup no longer stops publishing for good, errors name the real cause and the fix, a transcript deleted in the repository stays deleted (<code>huske sync --republish</code> brings one back), and background sync keeps retrying for the whole session.</> },
      { kind: "added", text: <><strong><code>huske import FILE…</code></strong> transcribes any audio file — m4a, caf, wav, flac, mp3 — into ordinary transcripts dated from the recording.</> },
      { kind: "added", text: <><strong>Huske.app is signed and notarized.</strong> It opens straight from the download, and microphone permissions finally survive updates (upgrading from an earlier build asks one last time). It also tells you when a new version is out, and Settings lists every engine on the Mac so you can pick one.</> },
    ],
  },
  {
    ver: "0.14.0", date: "2026-08-16",
    items: [
      { kind: "changed", text: <><strong>Long sessions no longer pin the whole machine.</strong> Echo suppression windows 8 s instead of STFT-ing a 30-minute chunk. Parakeet only lifts a 120 s slice onto Metal. ASR and the optional LLM cap their caches and never raise mlx-lm's <code>wired_limit</code> (~14 GB on an 18 GB M3 Pro). After two idle minutes the child <em>process</em> exits so macOS can reclaim the heap. Distill waits for transcription; a new chunk preempts the next LLM run.</> },
      { kind: "changed", text: <><strong>Distillation is now a tiny ASR corrector.</strong> The opt-in local model (default Qwen3.5 0.8B, ~0.6 GB) fixes typos and obvious mishears in each transcript run instead of extracting statements with a 4B model. The raw snapshot stays in a sibling <code>.asr.txt</code> (not synced); the canonical <code>.md</code> is rewritten in place. 2B and 4B stay selectable.</> },
      { kind: "changed", text: <><strong>Safer defaults.</strong> <code>chunk_minutes</code> is 15 (was 30). Huske.app shows per-process RSS and recommends Whisper <code>large-v3-turbo</code> when a language is pinned. New knobs: <code>recycle_idle_process</code>, <code>metal_cache_limit_mb</code>, <code>metal_memory_limit_mb</code>.</> },
    ],
  },
  {
    ver: "0.13.0", date: "2026-07-31",
    items: [
      { kind: "removed", text: <><strong>Read this first if you upgrade: five commands are gone.</strong> <code>huske mcp</code>, <code>huske serve</code>, <code>huske index</code>, <code>huske setup</code>, and <code>huske connect</code>, along with the <code>mcp</code>/<code>server</code> extras, the embed worker, the OAuth connector, the local <code>sqlite-vec</code> stores, and the ingest endpoint. Search and MCP now live in a separate service (below); recording and transcription are unchanged.</> },
      { kind: "added", text: <><strong>Cloud sync: your Mac publishes to a private Git repository.</strong> The new Cloud sync pane takes a repository and branch and publishes every finalized transcript automatically; <code>huske sync</code> does the same from a terminal. Only canonical <code>YYYY-MM-DD/*.md</code> crosses the boundary — never audio, screenshots, logs, or config. It uses your existing SSH agent or Git credential helper, so huske stores no token, and an unpushed commit <em>is</em> the offline retry queue.</> },
      { kind: "added", text: <><strong><code>huske-mcp</code>: an always-on service that answers while the Mac sleeps.</strong> A separate Linux/VPS package that pulls the repository read-only, indexes it incrementally by SHA-256 into SQLite, and serves authenticated Streamable HTTP MCP — <code>search</code>, <code>fetch</code>, <code>recap</code>, <code>overview</code>, <code>sync_status</code>. Polling is what makes it correct; a signed GitHub webhook only wakes it early.</> },
      { kind: "added", text: <><strong>It fits on a 512 MB box.</strong> The default <code>tiny</code> profile is FTS5-only — one process, one poll thread, an 8 MB page cache, a 32 MB mmap ceiling, no resident model — and is supported on 1 vCPU / 512 MB. The optional <code>semantic</code> profile adds Model2Vec hybrid retrieval when you have more memory. Docker, a systemd unit with resource limits, and a full VPS guide ship with it.</> },
      { kind: "changed", text: <>The recording app is now only a writer and publisher. Its MCP, OAuth, local vector index, custom ingest endpoint, and off-device server responsibilities all move behind the independent service boundary in ADR 0009.</> },
      { kind: "changed", text: <>Local distillation stays an opt-in Statement sidecar and export feature. The remote service deliberately builds its own index from canonical Markdown, so sidecars are not part of the Git sync contract.</> },
      { kind: "security", text: <><code>huske-mcp</code> refuses to start without a bearer token even on loopback, validates MCP Host and Origin values, bounds request and transcript sizes, keeps its Git checkout read-only, and never exposes repository credentials through MCP status or its public health response.</> },
    ],
  },
  {
    ver: "0.12.0", date: "2026-07-28",
    items: [
      { kind: "added", text: <><strong>huske starts Ollama for you.</strong> Only relevant if you have set <code>distill_backend = "ollama"</code> — the default backend runs the model itself and needs none of this. When distillation turns on, huske now starts the daemon if the <code>ollama</code> CLI is installed but idle, and pulls the configured model if it's missing, streaming progress into the activity feed, instead of only telling you the daemon is unreachable. It only ever runs the local <code>ollama</code> CLI and will never install Ollama for you. Set <code>distill_auto_manage = false</code> to go back to being told about the problem rather than having it fixed.</> },
      { kind: "fixed", text: <><strong>A latent crash in the built-in distillation backend.</strong> <code>mlx_lm.load()</code> returns two values or three depending on how it's called, and huske unpacked exactly two — correct today, but one argument away from breaking. Found by turning on the type checker in CI, which had been configured and never enforced.</> },
    ],
  },
  {
    ver: "0.11.1", date: "2026-07-27",
    items: [
      { kind: "fixed", text: <><strong>Autostart no longer pins the wrong microphone for the whole session.</strong> Starting at login with Bluetooth earbuds — which pair a few seconds after you sign in — meant huske fell back to the default mic and stayed there, because PortAudio only sees hot-plugged devices after re-initializing. With speech-gated chunking a fallback mic that hears nothing opens no chunk at all, so the session looked stuck on "waiting" while reporting that it was recording. huske now rescans every 30 s while on a fallback mic and switches to the configured device the moment it appears; it also restarts a mic whose stream died after sleep/wake, and keeps the warning visible until the right device is claimed.</> },
      { kind: "fixed", text: <><strong>Huske.app runs the newest engine it finds, not the first.</strong> The app drives the <code>huske</code> CLI, and a Mac collects copies of it — <code>uv tool</code> in <code>~/.local/bin</code>, Homebrew in <code>/opt/homebrew/bin</code> — that upgrade at different times. It used to take whichever came first by location, so a stale install could shadow a current one and the app would offer to upgrade the old engine while a new one sat beside it. It now picks the highest version installed, and Configuration shows which engine is in use plus any others it found.</> },
    ],
  },
  {
    ver: "0.11.0", date: "2026-07-27",
    items: [
      { kind: "added", text: <><strong>Huske.app — a native Mac app, now huske's UI.</strong> A SwiftUI app over the headless engine: start/stop/pause with live mic and system meters, chunk and queue state, a live activity feed, mid-session screenshot and distillation toggles, live microphone switching, a day-grouped transcript browser with full-text search, a Doctor pane, an engine-validated Configuration editor, a menu bar extra, and crash recovery. It attaches to a session started from a terminal or at login, and quitting while recording drains gracefully like Ctrl+C. Download <code>Huske.app.zip</code> above, or see <code>docs/macos-app.md</code>.</> },
      { kind: "added", text: <><strong>⌘K command palette.</strong> Every session and navigation action — start/stop/pause, screenshots, distillation, panes, doctor, recovery, folders, settings — behind one fuzzy-searchable, keyboard-first palette.</> },
      { kind: "added", text: <><strong>Record from the moment you log in, and install in one click.</strong> <em>Open Huske at login</em> and <em>Start recording when Huske opens</em> replace the LaunchAgent as the everyday autostart (the <code>huske autostart</code> LaunchAgent remains for menu-bar-only setups). Onboarding detects uv or Homebrew and installs — or upgrades — the engine with a single button, streaming the package manager's output into the window.</> },
      { kind: "added", text: <><strong>Built-in distillation — Ollama is no longer required.</strong> <code>distill_backend</code> now defaults to <code>"mlx"</code>: huske runs the distillation LLM itself in an isolated subprocess, downloading <code>Qwen3.5-0.8B-4bit</code> (~0.6 GB) on first use exactly like the Parakeet weights, and idle-unloading it like the transcribe worker. Nothing to install or keep running. <code>distill_backend = "ollama"</code> still delegates to a local daemon.</> },
      { kind: "added", text: <><strong>Transcripts that stay in the language you speak.</strong> Parakeet has no language input — it infers one per decode window — and on speech mixing a non-English language with English jargon that guess is unstable enough that a 0.2 s shift in a window boundary can flip two minutes of Portuguese into English. <code>language</code> now reaches the engine and drives a drift guard that re-decodes a window which collapsed into English. To <em>guarantee</em> a language, use the Whisper engine, whose decoder takes a real language token — <code>huske doctor</code> now says so plainly instead of letting the setting look enforced. Whisper also gained <code>large-v3-turbo</code>, faster <em>and</em> more accurate than <code>medium</code>.</> },
      { kind: "added", text: <><strong>A control protocol for external UIs.</strong> <code>huske run --control-socket PATH</code> serves the JSON-line protocol at an explicit socket. Snapshots carry peak levels, chunk and session timing, warnings, recent events, output paths, and the active input device; clients can switch the microphone and list devices over the socket. Plus <code>huske config show|set|unset</code> and <code>huske devices</code> for editing config and inspecting inputs from the command line.</> },
      { kind: "changed", text: <><strong>Silent chunks no longer become files.</strong> A chunk whose transcription produced no text is not written at all, instead of leaving a transcript whose whole body is <code>(no speech detected)</code>. <code>huske run</code> reports "no speech detected — nothing saved"; the app hides the placeholder files already on disk, so the transcript list stops filling with empty days.</> },
      { kind: "changed", text: <><strong>The transport follows you through the app, and the transcript list stays fast.</strong> Recording state and its controls live in the sidebar — status pill, elapsed time, live meters — so you can watch levels from any pane and stop from anywhere. Transcripts are newest-first throughout, paged as you scroll, and a rescan reuses cached per-file verdicts keyed by size and mtime, so a refresh reads only the chunk that just landed.</> },
      { kind: "removed", text: <><strong>The Rich terminal live panel.</strong> <code>huske run</code> is a headless engine now: plain progress lines on stdout, with Huske.app and the menu bar item as the interactive UIs. The <code>?</code>/<code>p</code>/<code>s</code>/<code>d</code>/<code>i</code>/<code>q</code> keyboard controls went with it; <code>--no-ui</code> remains an accepted no-op so existing launchers keep working.</> },
      { kind: "fixed", text: <>The elapsed clock freezes when you stop instead of counting through the drain and overstating the session. Clicking the Dock icon reopens a closed window. Hover works everywhere again — the pointer-cursor overlay was swallowing AppKit mouse tracking — and every control now has its designed hover, pressed, and disabled states.</> },
    ],
  },
  {
    ver: "0.10.0", date: "2026-06-29",
    items: [
      { kind: "added", text: <><strong>Toggle distillation live from the TUI and menu bar.</strong> Distillation no longer has to be chosen at launch — press <code>d</code> in the live UI's <code>?</code> controls overlay, or pick <strong>Toggle distillation</strong> from the macOS menu-bar dropdown, to turn it on or off for the running session. Turning it on first runs the same readiness check as <code>huske doctor</code> (LLM daemon reachable, model pulled) and warns with a fix-it hint if not. It's session-only, so <code>distill_enabled</code> still sets the default.</> },
    ],
  },
  {
    ver: "0.9.1", date: "2026-06-28",
    items: [
      { kind: "fixed", text: <><strong>Speaker-bleed alignment.</strong> Echo cancellation now lines up the mic and system channels correctly even when the saved system reference arrives late, or a chunk opens with only your voice before any system audio — cases the 0.9.0 estimator missed, which left the bleed in the transcript. The delay search now scans for an energetic window, allows a negative lag, and widens to 2 s.</> },
      { kind: "fixed", text: <><strong>Residual-bleed backstop.</strong> When the mic's copy of system audio is too garbled to match by text, an audio-coherence check now drops it if it is acoustically the same as the near-simultaneous system channel. Your own voice is never removed.</> },
    ],
  },
  {
    ver: "0.9.0", date: "2026-06-24",
    items: [
      { kind: "added", text: <><strong>Parakeet is the default transcription engine.</strong> NVIDIA Parakeet (<code>parakeet-tdt-0.6b-v3</code>) via <code>parakeet-mlx</code> on the Apple-Silicon GPU — multilingual with automatic language detection, and (being a transducer) it emits nothing on silence instead of hallucinating repeated filler the way Whisper does. The backend is pluggable (<code>asr_engine</code>); <code>--asr-engine whisper</code> keeps the legacy mlx-whisper path.</> },
      { kind: "added", text: <><strong>Speech-gated segmentation.</strong> Files now split on real pauses in speech, not a fixed clock: a chunk opens when speech starts and closes after a pause (<code>--silence-split</code>, default 60 s) or the <code>--chunk-minutes</code> cap. Quiet stretches produce no file, and a conversation is no longer cut mid-sentence. <code>--no-speech-gated</code> restores fixed-interval rotation.</> },
      { kind: "added", text: <><strong>Speaker-bleed removal</strong> for recording on speakers without headphones, so the system audio isn't transcribed twice: coherence-based echo <em>suppression</em> attenuates the bleed in the mic before transcription (<code>--echo-cancel</code>, self-gating — no effect with headphones, never touches your own voice), and a transcript-level dedup removes any residual mic copy of a system line, including partial fragments (<code>--echo-dedup</code>).</> },
      { kind: "changed", text: <><code>chunk_minutes</code> is now a maximum-length safety cap (default raised 15 → 30 min); speech-gated chunks report their recorded length and are no longer flagged <code>incomplete</code>. The <code>model</code> frontmatter value is now e.g. <code>parakeet:tdt-0.6b-v3</code>.</> },
      { kind: "changed", text: <>The auto-generated <code>~/huske/transcripts/README.md</code> is now a proper entry point for an LLM agent — speech-gated boundaries, the corrected frontmatter schema, and what the <code>mic</code>/<code>system</code> tags mean (you/the room vs. audio played by the computer).</> },
    ],
  },
  {
    ver: "0.8.2", date: "2026-06-10",
    items: [
      { kind: "changed", text: <><code>whisper_idle_unload</code> now defaults to <strong>on</strong>. The transcription worker drops the Whisper model after <code>whisper_idle_unload_seconds</code> of inactivity (default 120 s) and reloads it from the local cache on the next chunk, so huske idles at a few hundred MB instead of holding ~150 MB (<code>base</code>) to ~3 GB (<code>large-v3</code>) resident through the long gaps between chunks. Recording idles far more than it transcribes, and held RAM costs more than a network-free re-read. Pass <code>huske run --no-idle-unload</code> (or set <code>whisper_idle_unload = false</code>) to keep the model warm for back-to-back transcription.</> },
    ],
  },
  {
    ver: "0.8.1", date: "2026-06-10",
    items: [
      { kind: "fixed", text: <>Website: the home-page output ledger is now a functional, interactive file-tree preview instead of a static block.</> },
      { kind: "fixed", text: <>Website: the release history renders Markdown bold correctly instead of showing literal <code>**</code>.</> },
    ],
  },
  {
    ver: "0.8.0", date: "2026-06-07",
    items: [
      { kind: "added", text: <>Opt-in LLM distillation into searchable <strong>statements</strong> (off by default). A local LLM (Ollama; default <code>qwen3.5:0.8b</code>, any tag) condenses each transcript into compact, self-contained claims; with local search on, <code>huske mcp</code> ranks those first and <code>fetch</code> grounds every hit in the verbatim source (two-stage retrieval). Adds <code>huske distill</code> backfill, a <code>huske doctor</code> daemon check, and <code>distill_*</code> config — dependency-free and off the hot path. See <code>docs/distillation.md</code>.</> },
      { kind: "changed", text: <>Screenshots are lighter by default: the capture interval is now <code>60s</code> (was <code>10s</code>), and each frame is downscaled (long edge ≤ <code>1568px</code>) and re-encoded at JPEG quality <code>60</code> in place via macOS <code>sips</code>. New <code>screenshots_max_dimension</code> / <code>screenshots_jpeg_quality</code> config and matching flags.</> },
      { kind: "changed", text: <><code>keep_audio</code> now stores compressed audio instead of raw WAV — each chunk is transcoded after transcription via the new <code>keep_audio_format</code> (default <code>opus</code>, ~12–20× smaller; <code>flac</code> lossless; <code>wav</code> unchanged). Transcription and crash recovery are unaffected.</> },
    ],
  },
  {
    ver: "0.7.4", date: "2026-06-07",
    items: [
      { kind: "added", text: <>Setup guidance for connecting <strong>Claude Desktop and Cowork</strong> through the <code>mcp-remote</code> bridge — both share one <code>claude_desktop_config.json</code>, so the same entry exposes huske in Cowork once Desktop reloads. The home page gained a quick-start strip linking the autostart and MCP guides.</> },
      { kind: "changed", text: <>Lighter footprint, default-on: the transcription worker releases the Metal buffer pool after every chunk (not only on idle unload), and the ScreenCaptureKit capture stack now imports lazily — loading only when the SCK fallback path runs, not on the Core Audio tap path, mic-only mode, or <code>huske recover</code>.</> },
      { kind: "fixed", text: <>The live UI's "N pending" chunk count was always 0 on macOS (it read <code>multiprocessing.Queue.qsize()</code>, which is unimplemented there); it now uses the orchestrator's authoritative pending count.</> },
    ],
  },
  {
    ver: "0.7.3", date: "2026-06-03",
    items: [
      { kind: "fixed", text: <>The <code>huske run</code> startup log now records the running version instead of a stale <code>v0.1.0</code> placeholder.</> },
      { kind: "changed", text: <>The website reads its version from a single source (<code>website/version.js</code>), and the release tooling now verifies every page matches the released version, so the public site no longer drifts to an older version between releases.</> },
    ],
  },
  {
    ver: "0.7.2", date: "2026-06-03",
    items: [
      { kind: "changed", text: <>Website docs page now lives at <code>/docs/</code> (clean URL) instead of <code>/docs.html</code>. In-page nav links no longer expose <code>index.html</code> in the URL.</> },
    ],
  },
  {
    ver: "0.7.1", date: "2026-06-03",
    items: [
      { kind: "added", text: <>Idle whisper-model unload (<code>--idle-unload</code> / <code>whisper_idle_unload = true</code>, off by default). The transcription worker drops the model weights after <code>whisper_idle_unload_seconds</code> of inactivity (default 120 s) and reloads lazily on the next chunk, freeing up to ~3 GB of resident RAM during long recording gaps. Reloads resolve from a pinned local snapshot directory, so they are network-free.</> },
      { kind: "added", text: <><code>--no-menu-bar</code> (<code>menu_bar_enabled = false</code>) now also skips the IPC control socket and its accept thread, cutting an additional ~50–80 MB of idle RSS when the menu-bar helper is disabled.</> },
      { kind: "added", text: <><code>huske doctor</code> reports the autostart LaunchAgent state: whether the agent is installed, loaded, its running PID, and a pointer to any crash log. Informational only; never fails the command; skipped on non-macOS.</> },
      { kind: "added", text: <>New website docs page covering install, macOS permissions, autostart on login, full config reference, and MCP setup for Claude Desktop, Gemini CLI, ChatGPT, and other clients.</> },
      { kind: "added", text: <><code>examples/config.toml</code> now documents every current <code>RuntimeConfig</code> key, including the new <code>whisper_idle_unload</code> and <code>menu_bar_enabled</code> footprint knobs.</> },
    ],
  },
  {
    ver: "0.7.0", date: "2026-06-03",
    items: [
      { kind: "added", text: <>Off-device replication (opt-in <code>huske[server]</code> extra). <code>huske serve</code> runs a single-tenant huske server on a box you control — it receives finalized transcripts pushed from a recording Mac, indexes them with a CPU (<code>fastembed</code>) embedder, and serves the existing <code>search</code>/<code>fetch</code> MCP over loopback to a co-located agent. <code>huske run</code> replicates live when <code>sync_endpoint</code> is set; <code>huske sync</code> backfills. Only the write-only ingest endpoint is network-exposed. See <code>docs/server.md</code>.</> },
      { kind: "added", text: <>huske now sets its OS process title, so it shows as <code>huske</code> (and <code>huske-whisper</code> / <code>huske-embed</code> for its workers) in Activity Monitor, <code>ps</code>, and <code>top</code> instead of a bare Python interpreter.</> },
      { kind: "changed", text: <>Python 3.14 is now supported — <code>requires-python</code> is <code>&gt;=3.11,&lt;3.15</code>, and CI tests against it.</> },
    ],
  },
  {
    ver: "0.6.0", date: "2026-06-02",
    items: [
      { kind: "changed", text: <>Release process collapses into three scripts under <code>scripts/</code>: <code>release.py</code>, <code>release-finalize.py</code>, and <code>update-homebrew-tap.py</code>. The short operational checklist is <code>docs/RELEASE_PLAYBOOK.md</code>; <code>docs/releasing.md</code> remains as the deep reference.</> },
      { kind: "changed", text: <><code>huske/__init__.py</code> now reads the version from <code>pyproject.toml</code> when the package source is adjacent (dev checkout / editable install) and falls back to <code>importlib.metadata</code> for installed wheels. The two hardcoded versions could no longer drift the way <code>0.3.1</code> had to be hotfixed for.</> },
      { kind: "added", text: <><code>.github/workflows/back-merge.yml</code> automatically opens the <code>chore/sync-main-after-vX.Y.Z</code> (or <code>chore/sync-main-hotfix-…</code>) PR when a <code>release: v*</code> / <code>hotfix:*</code> PR merges into <code>main</code>, so the back-merge step no longer relies on the maintainer remembering to open it.</> },
      { kind: "added", text: <><strong>Local semantic search</strong> (opt-in <code>huske[mcp]</code> extra). <code>huske index</code> builds or refreshes a local <code>sqlite-vec</code> passage store from transcripts. Each finalized transcript is embedded via <code>mlx-embeddings</code> (<code>multilingual-e5-base</code>) in an isolated subprocess so the audio drainer is never starved. <code>huske run</code> can continuously index during recording when <code>indexing_enabled = true</code> in config. See <code>docs/adr/0002</code> and <code>CONTEXT.md</code> for the Passage model.</> },
      { kind: "added", text: <><strong><code>huske mcp</code> daemon</strong> exposes <code>search</code> and <code>fetch</code> over a loopback HTTP MCP endpoint (bearer token + Origin/Host validation). Works with any MCP client (Claude Desktop, ChatGPT, etc.). See <code>docs/adr/0001</code>.</> },
      { kind: "added", text: <><code>index_root</code>, <code>indexing_enabled</code>, <code>embedding_model</code>, <code>mcp_host</code>, and <code>mcp_port</code> config keys for the search subsystem.</> },
    ],
  },
  {
    ver: "0.5.0", date: "2026-05-09",
    items: [
      { kind: "added", text: <><code>huske autostart</code> subcommand group to manage a macOS LaunchAgent that runs <code>huske run --no-ui</code> at every login. Verbs: <code>install</code>, <code>uninstall</code>, <code>status</code>, <code>start</code>, <code>stop</code>. Logs at <code>~/Library/Logs/huske/agent.&#123;out,err&#125;.log</code>. Default restart policy is restart-on-crash only.</> },
    ],
  },
  {
    ver: "0.4.0", date: "2026-05-09",
    items: [
      { kind: "added", text: <>Live UI controls panel — press <code>?</code> to open an overlay with <code>p</code> pause/resume, <code>s</code> toggle screenshots, <code>q</code> graceful stop, <code>Esc</code> close. Pausing finalizes the current chunk; screenshot toggle takes effect immediately.</> },
      { kind: "changed", text: <>Group adjacent transcript segments from the same source under a single timestamp range. Long monologues break after ~90 s, and empty/missing-source segments stay ungrouped.</> },
      { kind: "fixed", text: <>Suppress whisper hallucinations on quiet input via per-source noise-floor gating and <code>condition_on_previous_text=False</code>. Fails open on WAV read errors.</> },
    ],
  },
  {
    ver: "0.3.1", date: "2026-05-08",
    items: [
      { kind: "fixed", text: <>Corrected the runtime version reported by <code>huske --version</code>, <code>huske doctor</code>, update checks, transcript metadata, and the TUI.</> },
    ],
  },
  {
    ver: "0.3.0", date: "2026-05-08",
    items: [
      { kind: "changed", text: <>Switched the transcription engine from <code>faster-whisper</code> to <code>mlx-whisper</code>. ~5–7× faster on Apple Silicon, runs on the M-series GPU. Apple Silicon only.</> },
      { kind: "added", text: <>Per-source transcript segments for mic and system audio, with system WAV padding so segment timestamps map back to wall-clock time.</> },
      { kind: "added", text: <>Core Audio process-tap backend for system audio capture.</> },
      { kind: "added", text: <>Optional periodic screenshots — <code>--screenshots</code> captures a JPEG of every display every 10 s for downstream multimodal LLM use. Off by default.</> },
    ],
  },
  {
    ver: "0.2.0", date: "2026-05-07",
    items: [
      { kind: "added", text: <>Update check on startup — banner with the right upgrade command for your install method. Cached for 24 h, opt-out via <code>HUSKE_NO_UPDATE_CHECK=1</code>.</> },
    ],
  },
  {
    ver: "0.1.0", date: "2026-04",
    items: [
      { kind: "added", text: <>Initial always-on macOS terminal recorder with mic + system audio, local transcription, day-organized Markdown output, recovery for orphaned chunks, Rich TUI, and <code>huske doctor</code>.</> },
    ],
  },
];

Object.assign(window, {
  MOVED_ANCHORS, useMovedAnchors, Hears, Words, Ready, Walk, Files, Stays, Closing,
  FrontMatter, fmLines, fmtReleaseDate, RELEASES,
});
